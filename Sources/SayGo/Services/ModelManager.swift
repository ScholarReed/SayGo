import Foundation
import Observation
import SayGoCore

@MainActor @Observable
final class ModelManager {
    var busy = false
    var status: String?
    var completed = 0
    var total = 0
    var pack: SpeechPack?
    var picking: SpeechPack?
    var removing: SpeechPack?
    var failures = Set<Service>()
    @ObservationIgnored var work: Task<Void, Never>?
    func cancel() { work?.cancel() }

    func fetch(_ studio: Studio, local: Bool) {
        guard !busy, !studio.listening, !studio.lab.busy, !studio.anyCheck, studio.editor == nil else { return }
        let list = Service.allCases.filter {
            local ? $0.loopback : studio.linked.contains($0) && $0.canList
        }
        guard !list.isEmpty else {
            status = "请先连接支持发现模型的服务。"
            return
        }
        busy = true
        total = list.count
        completed = 0
        failures.removeAll()
        status = nil
        let saved = studio.preferences
        work = Task {
            defer {
                busy = false
                work = nil
            }
            await withTaskGroup(of: (Service, [String]?).self) { group in
                for service in list {
                    group.addTask {
                        do {
                            let key = try await KeyVault.shared.read(saved[service])
                            return (service, try await ModelDirectory.load(key))
                        } catch { return (service, nil) }
                    }
                }
                for await (service, result) in group {
                    guard !Task.isCancelled else { return }
                    completed += 1
                    guard let result, let first = result.first else {
                        failures.insert(service)
                        continue
                    }
                    var profile = saved[service]
                    guard studio.preferences[service] == profile else { continue }
                    // 我保留已选模型，防止服务端调整列表后切换到另一款计费模型。
                    if !studio.linked.contains(service) && !result.contains(profile.model) { profile.model = first }
                    profile.models = result.contains(profile.model) ? result : [profile.model] + result
                    profile.listedAt = Date()
                    studio.preferences[service] = profile
                    studio.linked.insert(service)
                }
            }
            if Task.isCancelled {
                status = "已取消"
                return
            }
            if local && total == failures.count {
                status = "未发现可用的本机服务，请先启动 Ollama 或 LM Studio。"
            } else if local {
                status = "已载入本机模型。"
            } else if failures.isEmpty {
                status = "模型列表已更新。"
            } else {
                status = "部分服务未返回模型，已保留原有选择。"
            }
        }
    }

    func install(_ target: SpeechPack, source: URL? = nil, studio: Studio) {
        guard !busy, !target.included, !studio.listening, !studio.anyCheck else { return }
        status = nil
        pack = target
        busy = true
        work = Task {
            defer {
                work = nil
                busy = false
                pack = nil
            }
            do {
                try await target.install(source: source)
                studio.preferences[.offlineSpeech].models = studio.choices(.offlineSpeech)
                studio.linked.insert(.offlineSpeech)
                status = "模型已安装并通过校验。"
            } catch {
                status = Task.isCancelled ? "已取消" : ConnectionError.from(error).rawValue
            }
        }
    }

    func remove(_ target: SpeechPack, studio: Studio) {
        guard !busy, !studio.listening, !studio.lab.busy, !studio.anyCheck, !target.included else { return }
        do {
            try target.remove()
            var profile = studio.preferences[.offlineSpeech]
            if profile.model == target.id { profile.model = SpeechPack.bundled.id }
            profile.models = studio.choices(.offlineSpeech)
            studio.preferences[.offlineSpeech] = profile
            studio.checks[.offlineSpeech] = .idle
            status = "已移除下载的模型。"
            Task { await OfflineSpeech.shared.release() }
        } catch {
            status = "移除失败，请检查文件权限。"
        }
        removing = nil
    }
}
