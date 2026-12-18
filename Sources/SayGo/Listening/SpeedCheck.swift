import Foundation
import SayGoCore

struct VoiceTiming: Equatable {
    var pause = 0
    var speech = 0
    var intent = 0
    var handoff: Int?
    var total: Int { pause + speech + intent + (handoff ?? 0) }

    func summary(_ t: Words) -> String {
        func seconds(_ ms: Int) -> String { String(format: "%.1f\u{00A0}s", Double(ms) / 1000) }
        var parts = [
            t("说完后用时") + "\u{00A0}" + seconds(total), t("停顿") + "\u{00A0}" + seconds(pause),
            t("识别") + "\u{00A0}" + seconds(speech), t("判断") + "\u{00A0}" + seconds(intent),
        ]
        if let handoff { parts.append(t("交接") + "\u{00A0}" + seconds(handoff)) }
        return parts.joined(separator: " · ")
    }
}

/// 用当前选中的语音和判断服务按真实语速播放一段录音，只计时，不交接。
enum SpeedCheck {
    @MainActor static func run(file: String) async -> Int32 {
        do {
            guard let data = UserDefaults.standard.data(forKey: Studio.storageKey) else { throw ConnectionError.file }
            let prefs = try JSONDecoder().decode(Preferences.self, from: data)
            let voice = try await KeyVault.shared.read(prefs.voiceProfile)
            let judge = try await KeyVault.shared.read(prefs[prefs.judge])
            let pcm = try AudioFile.decode(URL(fileURLWithPath: file))
            print("voice \(prefs.voice.rawValue) · intent \(prefs.judge.rawValue) · pause \(prefs.silence) s")
            for round in 1...5 {
                for early in [false, true] {
                    let timing = try await measure(pcm, voice: voice, judge: judge, prefs: prefs, early: early)
                    print(
                        "\(round) early=\(early) speech=\(timing.0.speech) intent=\(timing.0.intent)"
                            + " total=\(timing.0.total) calls=\(timing.1) reused=\(timing.2)")
                }
            }
            return 0
        } catch {
            print("Speed check failed: \(ConnectionError.from(error).rawValue)")
            return 1
        }
    }

    @MainActor private static func measure(
        _ pcm: Data, voice: KeyMaterial, judge: KeyMaterial, prefs: Preferences, early: Bool
    ) async throws -> (VoiceTiming, Int, Bool) {
        let ahead = EarlyJudge(wakeWord: prefs.wakeWord, using: judge)
        if early { Judge.prepare(judge) }
        let (stream, pipe) = RealTimeASR.Audio.makeStream()
        let player = Task { @MainActor () -> ContinuousClock.Instant in
            var gate = Segmenter(threshold: prefs.voiceThreshold, silence: prefs.silence)
            let tail = Data(count: Segmenter.bytesPerFrame * Int(prefs.silence * 50 + 10))
            let input = pcm + tail
            var clock = ContinuousClock.now
            for offset in stride(from: 0, to: input.count, by: Segmenter.bytesPerFrame) {
                clock += .milliseconds(20)
                try await Task.sleep(until: clock, clock: .continuous)
                for output in gate.consume(Data(input[offset..<min(input.count, offset + Segmenter.bytesPerFrame)])) {
                    switch output {
                    case .begin(let seed): pipe.yield(seed)
                    case .audio(let data): pipe.yield(data)
                    case .pause: if early { ahead.setPaused(true) }
                    case .resume: if early { ahead.setPaused(false) }
                    case .end:
                        pipe.finish()
                        return .now
                    case .discard: throw ConnectionError.noSpeech
                    case .level: break
                    }
                }
            }
            pipe.finish()
            return .now
        }
        defer { player.cancel() }
        let text = try await RealTimeASR.listen(stream, using: voice) { partial in await ahead.update(partial) }
        let heard = ContinuousClock.now
        let ended = try await player.value
        guard let command = Policy.candidate(text, wakeWord: prefs.wakeWord) else { throw ConnectionError.noSpeech }
        _ = try await ahead.verdict(for: command)
        var timing = VoiceTiming(pause: Int(prefs.silence * 1000))
        timing.speech = Int(ended.duration(to: heard) / .milliseconds(1))
        timing.intent = ServiceProbe.elapsed(heard)
        return (timing, ahead.attempts + (ahead.reused ? 0 : 1), ahead.reused)
    }
}
