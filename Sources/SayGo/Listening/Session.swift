import AVFoundation
import AppKit
import SayGoCore
import ServiceManagement

@MainActor
extension Studio {
    func permissions() {
        microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        accessibility = AXIsProcessTrusted()
        loginEnabled = SMAppService.mainApp.status == .enabled
        loginReview = SMAppService.mainApp.status == .requiresApproval
        hasSkydive = Skydive.installed() != nil
    }

    func refreshDevices() async {
        devices = await Task.detached(priority: .utility) { InputDevice.available() }.value
    }

    func changeLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch { banner = "请到系统设置的登录项中确认 SayGo。" }
        permissions()
        if loginReview { SMAppService.openSystemSettingsLoginItems() }
    }

    func toggleListen() {
        if listening {
            stop()
            return
        }
        guard initComplete, !initializing, !anyCheck, editor == nil, !lab.busy else {
            banner = "请先完成当前操作。"
            return
        }
        permissions()
        guard canListen else {
            banner = "需要先配置语音和判断服务。"
            go(.services, service: linked.contains(preferences.voice) ? preferences.judge : preferences.voice)
            return
        }
        guard missingAccess.isEmpty else {
            openAccess(missingAccess)
            return
        }
        if preferences.delivery != .preview {
            guard hasSkydive else {
                banner = HandoffFault.missing.rawValue
                return
            }
        }
        let snapshot = preferences
        let id = UUID()
        generation = id
        phase = .starting
        banner = nil
        listener = Task {
            do {
                let voice = try await KeyVault.shared.read(snapshot.voiceProfile)
                let judge = try await KeyVault.shared.read(snapshot[snapshot.judge])
                guard generation == id, !Task.isCancelled else { return }
                var preload: Task<Void, Never>?
                defer { preload?.cancel() }
                if voice.profile.service == .offlineSpeech {
                    // 我先收音，再让转写和后台预热共用同一个推理上下文。
                    preload = Task { [self] in
                        do {
                            try await OfflineSpeech.shared.load(voice.profile.model)
                        } catch {
                            guard generation == id, !Task.isCancelled else { return }
                            banner = ConnectionError.from(error).rawValue
                            stop()
                        }
                    }
                }
                if voice.profile.service == .appleSpeech { try await SystemSpeech.requestPermission() }
                try Task.checkCancellation()
                guard generation == id else { return }
                let source = Microphone(snapshot)
                mic = source
                source.start()
                for await event in source.events {
                    guard generation == id, !Task.isCancelled else { return }
                    switch event {
                    case .active:
                        phase = .waiting
                    case .paused:
                        cancelSegment()
                        phase = .paused
                        meter.reset()
                    case .frame(let frame):
                        receive(frame, voice: voice, judge: judge, using: snapshot)
                    case .failed(let reason):
                        banner = reason.rawValue
                        stop()
                        return
                    }
                }
            } catch {
                guard generation == id else { return }
                banner = ConnectionError.from(error).rawValue
                stop()
            }
        }
    }

    func stop() {
        generation = UUID()
        cancelSegment()
        listener?.cancel()
        listener = nil
        mic?.close()
        mic = nil
        phase = .off
        meter.reset()
    }

    private func cancelSegment() {
        segmentID = UUID()
        stream?.finish(throwing: CancellationError())
        stream = nil
        worker?.cancel()
        worker = nil
        early?.cancel()
        early = nil
        speechEnded = nil
        transcript = ""
    }

    private func receive(_ event: Segmenter.Output, voice: KeyMaterial, judge: KeyMaterial, using snapshot: Preferences) {
        switch event {
        case .level(let level): meter.push(level)
        case .begin(let seed):
            guard worker == nil, phase == .waiting else { return }
            let (audio, channel) = RealTimeASR.Audio.makeStream(bufferingPolicy: .bufferingOldest(200))
            stream = channel
            channel.yield(seed)
            eventsDuringSpeech = 0
            let id = UUID()
            segmentID = id
            phase = .speech
            transcript = ""
            let start = ContinuousClock.now
            speechEnded = nil
            early = EarlyJudge(wakeWord: snapshot.wakeWord, using: judge)
            Judge.prepare(judge)
            worker = Task { [weak self] in
                guard let self else { return }
                await self.evaluate(id, snapshot: snapshot, voice: voice, judge: judge, audio: audio, start: start)
            }
        case .audio(let data):
            if let stream {
                eventsDuringSpeech += 1
                if case .dropped = stream.yield(data) {
                    banner = ConnectionError.buffer.rawValue
                    stop()
                }
            }
        case .pause:
            if stream != nil { early?.setPaused(true) }
        case .resume:
            if stream != nil { early?.setPaused(false) }
        case .end:
            if stream != nil { speechEnded = .now }
            stream?.finish()
            stream = nil
        case .discard:
            if stream != nil {
                if eventsDuringSpeech > 1100 { banner = ConnectionError.longSpeech.rawValue }
                cancelSegment()
                phase = .waiting
            }
        }
    }

    private func partial(_ text: String, _ id: UUID) {
        guard id == segmentID, phase == .speech else { return }
        transcript = text
        early?.update(text)
    }

    private func evaluate(
        _ id: UUID, snapshot: Preferences, voice: KeyMaterial, judge: KeyMaterial,
        audio: RealTimeASR.Audio, start: ContinuousClock.Instant
    ) async {
        defer {
            if id == segmentID {
                worker = nil
                stream = nil
                early?.cancel()
                early = nil
                transcript = ""
                phase = .waiting
            }
        }
        var entry = Entry(text: "", outcome: .skip, model: snapshot[snapshot.judge].title)
        do {
            let phrase = try await RealTimeASR.listen(audio, using: voice) { [weak self] text in
                await self?.partial(text, id)
            }
            try Task.checkCancellation()
            guard id == segmentID, !phrase.isEmpty else { return }
            guard stream == nil else { throw ConnectionError.payload }
            entry.text = phrase
            transcript = phrase
            let heard = ContinuousClock.now
            let ended = speechEnded ?? heard
            var timing = VoiceTiming(pause: Int(snapshot.silence * 1000))
            timing.speech = Int(ended.duration(to: heard) / .milliseconds(1))
            guard let command = Policy.candidate(phrase, wakeWord: snapshot.wakeWord) else {
                entry.detail = "缺少唤醒词或没有完整指令。"
                record(entry, start)
                return
            }
            phase = .thinking
            let verdict: Verdict
            if let early {
                verdict = try await early.verdict(for: command)
            } else {
                verdict = try await Judge.decide(command, using: judge)
            }
            try Task.checkCancellation()
            guard id == segmentID else { return }
            entry.score = verdict.confidence
            timing.intent = ServiceProbe.elapsed(heard)
            entry.timing = timing
            if !verdict.accepts(snapshot.sensitivity) {
                entry.detail = verdict.command ? "未达到指令阈值。" : "判定为日常对话。"
            } else if snapshot.delivery == .preview {
                entry.outcome = .command
                entry.detail = "当前设置为仅记录。"
            } else if !policy.reserve(command) {
                entry.detail = "12 秒内的重复指令已跳过。"
            } else {
                phase = .delivering
                let handoff = ContinuousClock.now
                defer {
                    timing.handoff = ServiceProbe.elapsed(handoff)
                    entry.timing = timing
                }
                defer { entry.ticket = tasks.lastVoice }
                do {
                    entry.outcome = try await tasks.deliverVoice(
                        command, mode: snapshot.delivery, retain: preferences.keepRecents)
                    if id == segmentID, let banner,
                        HandoffFault(rawValue: banner)?.continuesListening == true || banner == Outcome.unsentDetail
                    {
                        self.banner = nil
                    }
                } catch let fault as HandoffFault {
                    if fault.canRetry && id == segmentID && !Task.isCancelled {
                        policy.release(command)
                        entry.retryCommand = command
                        entry.retryMode = snapshot.delivery
                    }
                    throw fault
                }
                switch entry.outcome {
                case .draft: entry.detail = "请在 Skydive 中确认并发送。"
                case .unsent:
                    entry.detail = Outcome.unsentDetail
                    if id == segmentID { banner = entry.detail }
                default: entry.detail = "指令已提交，请到 Skydive 查看结果。"
                }
            }
            if id == segmentID { record(entry, start) }
        } catch {
            guard id == segmentID, !Task.isCancelled else { return }
            if let fault = error as? HandoffFault {
                entry.outcome = fault.outcome
                entry.detail = fault.rawValue
                record(entry, start)
                banner = entry.detail
                if !fault.continuesListening { stop() }
            } else {
                let fault = ConnectionError.from(error)
                if fault == .noSpeech { return }
                entry.outcome = .error
                entry.detail = fault.rawValue
                record(entry, start)
                banner = entry.detail
                stop()
            }
        }
    }

    private func record(_ entry: Entry, _ start: ContinuousClock.Instant) {
        guard preferences.keepRecents else { return }
        var item = entry
        item.elapsed = ServiceProbe.elapsed(start)
        if item.text.isEmpty { item.text = t("语音识别") }
        records.insert(item, at: 0)
        if records.count > 100 { records.removeLast(records.count - 100) }
    }

    func clearRecords() {
        tasks.clearVoice()
        records.removeAll()
        historySearch = ""
        filter = nil
        chosenRecord = nil
        copied = nil
    }
}
