import SayGoCore
import SwiftUI

struct Trial: Identifiable {
    let id = UUID()
    var service: Service
    var model: String
    var verdict: Verdict?
    var error: String?
    var elapsed: Int
    var accepted = false
}

@MainActor @Observable
final class Lab {
    enum Run { case transcribing, comparing }
    var text = ""
    var compare = false
    var alternate: Service?
    func comparison(_ studio: Studio) -> Service? {
        let ready = Service.judges.filter { $0 != studio.preferences.judge && studio.linked.contains($0) }
        if let alternate, ready.contains(alternate) { return alternate }
        return ready.first
    }
    var importFile = false
    var trials = [Trial]()
    var work: Run?
    var error: String?
    var source: String?
    var partial = ""
    var busy: Bool { work != nil }
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var token = UUID()

    func edit(_ input: String) {
        guard !busy else { return }
        text = String(input.prefix(2001))
        source = nil
        trials.removeAll()
        error = nil
    }

    func cancel() {
        token = UUID()
        task?.cancel()
        task = nil
        partial = ""
        work = nil
    }

    func run(_ studio: Studio, url: URL? = nil) {
        guard !busy, !studio.listening else { return }
        error = nil
        trials = []
        let prefs = studio.preferences
        var providers = [prefs.judge]
        if compare {
            guard let other = comparison(studio) else {
                error = "请先在模型与服务中配置所选服务。"
                return
            }
            providers.append(other)
        }
        guard providers.allSatisfy(studio.linked.contains), url == nil || studio.linked.contains(prefs.voice)
        else {
            error = "请先在模型与服务中配置所选服务。"
            return
        }
        let id = UUID()
        token = id
        partial = ""
        work = url == nil ? .comparing : .transcribing
        task = Task { [self] in
            defer {
                if token == id {
                    task = nil
                    work = nil
                    partial = ""
                }
            }
            do {
                if let url {
                    let voice = try await KeyVault.shared.read(prefs.voiceProfile)
                    let audio = try await Task.detached(priority: .userInitiated) {
                        let scoped = url.startAccessingSecurityScopedResource()
                        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                        do { return try AudioFile.decode(url) } catch { throw ConnectionError.audio }
                    }.value
                    try Task.checkCancellation()
                    let transcript = try await RealTimeASR.transcribe(audio, using: voice) { [weak self] result in
                        await self?.update(result, for: id)
                    }
                    try Task.checkCancellation()
                    guard token == id else { return }
                    guard !transcript.isEmpty else { throw ConnectionError.noSpeech }
                    text = transcript
                    source = url.lastPathComponent
                    work = .comparing
                }
                let sentence = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard (1...2000).contains(sentence.count) else { throw ConnectionError.input }
                guard let input = Policy.candidate(sentence, wakeWord: prefs.wakeWord) else {
                    error = "缺少唤醒词或没有完整指令。"
                    return
                }
                await withTaskGroup(of: Trial.self) { group in
                    for provider in providers {
                        let profile = prefs[provider]
                        group.addTask {
                            let start = ContinuousClock.now
                            var result = Trial(service: provider, model: profile.title, elapsed: 0)
                            do {
                                let key = try await KeyVault.shared.read(profile)
                                let verdict = try await Judge.decide(input, using: key)
                                result.verdict = verdict
                                result.accepted = verdict.accepts(prefs.sensitivity)
                            } catch {
                                result.error = ConnectionError.from(error).rawValue
                            }
                            result.elapsed = ServiceProbe.elapsed(start)
                            return result
                        }
                    }
                    for await result in group where token == id && !Task.isCancelled {
                        trials.append(result)
                    }
                }
            } catch {
                if token == id, !Task.isCancelled { self.error = ConnectionError.from(error).rawValue }
            }
        }
    }

    private func update(_ value: String, for id: UUID) {
        if token == id { partial = value }
    }
}
