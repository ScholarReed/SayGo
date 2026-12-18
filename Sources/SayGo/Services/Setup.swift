import SayGoCore
import SwiftUI

extension Service {
    func display(_ t: Words) -> String { t(name) }
}

extension Profile {
    func display(_ t: Words) -> String {
        guard service == .speech else { return title }
        return title + " · " + t(model.hasSuffix("duration") ? "按时长" : "按并发")
    }
}

enum ServiceProbe {
    static func check(_ material: KeyMaterial) async throws -> Int {
        let clock = ContinuousClock.now
        if material.profile.service == .offlineSpeech {
            try await OfflineSpeech.shared.load(material.profile.model)
        } else if material.profile.service.isSpeech {
            do {
                _ = try await RealTimeASR.transcribe(Data(count: 32000), using: material)
            } catch ConnectionError.noSpeech {
                // 我只发送一秒静音，服务确认收音即可。
                return elapsed(clock)
            }
        } else {
            _ = try await Judge.decide("请打开下载文件夹。", using: material)
        }
        return elapsed(clock)
    }

    static func elapsed(_ start: ContinuousClock.Instant) -> Int {
        let elapsed = start.duration(to: .now).components
        return Int(elapsed.seconds * 1000 + elapsed.attoseconds / 1_000_000_000_000_000)
    }
}

@MainActor
extension Studio {
    func setup() async {
        initializing = true
        defer { initializing = false }
        for service in preferences.savedServices {
            if service == .appleIntelligence && !LocalIntent.appleAvailable { continue }
            if service == .offlineSpeech {
                guard SpeechPack.bundled.present else {
                    banner = ConnectionError.pack.rawValue
                    continue
                }
                var voice = preferences[service]
                voice.models = choices(service)
                if !voice.models.contains(voice.model) {
                    voice.model = SpeechPack.bundled.id
                    banner = ConnectionError.pack.rawValue
                }
                preferences[service] = voice
            }
            do {
                _ = try await KeyVault.shared.read(preferences[service])
                linked.insert(service)
            } catch ConnectionError.key {
                linked.remove(service)
            } catch { banner = ConnectionError.from(error).rawValue }
        }
        recoverUnavailableSelection()
    }

    func recoverUnavailableSelection() {
        let valid =
            preferences.voice.isSpeech && !preferences.judge.isSpeech && linked.contains(preferences.voice)
            && linked.contains(preferences.judge)
        guard !valid, linked.isSuperset(of: [.offlineSpeech, .localIntent]) else { return }
        // 我保留已有的服务和密钥。模型变化时先记录，避免直接提交未确认的判断。
        var next = preferences
        next.voice = .offlineSpeech
        next.judge = .localIntent
        next.delivery = .preview
        preferences = next
        banner = "上次选择的服务不可用，已切换到内置模型和仅记录模式。"
    }

    func openEditor(_ service: Service) {
        guard !listening, !lab.busy, !anyCheck, !initializing else { return }
        let panel = ServiceEditor(preferences[service], hasKey: linked.contains(service))
        panel.activate = !panel.hasKey || service == preferences.voice || service == preferences.judge
        editor = panel
    }

    func cancelChecks() {
        for check in checking.values { check.cancel() }
    }

    func testService(_ service: Service) {
        guard !listening, !initializing, linked.contains(service), checking[service] == nil else { return }
        let profile = preferences[service]
        checks[service] = .running
        checking[service] = Task {
            defer { checking[service] = nil }
            do {
                let key = try await KeyVault.shared.read(profile)
                let elapsed = try await ServiceProbe.check(key)
                checks[service] = !Task.isCancelled && profile == preferences[service] ? .ok(elapsed) : .idle
            } catch {
                checks[service] =
                    Task.isCancelled || profile != preferences[service]
                    ? .idle : .failed(ConnectionError.from(error).rawValue)
            }
        }
    }

    func install(_ material: KeyMaterial) async throws {
        let service = material.profile.service
        let previous = preferences[service]
        guard !listening, !lab.busy else { throw ConnectionError.request }
        try await KeyVault.shared.store(material)
        preferences[service] = material.profile
        checks[service] = .idle
        linked.insert(service)
        if previous.account != material.profile.account {
            do { try await KeyVault.shared.remove(previous) } catch { banner = "新设置已保存，旧地址的密钥清理失败。请在钥匙串中移除。" }
        }
    }

    func forget(_ service: Service) async throws {
        try await KeyVault.shared.remove(preferences[service])
        linked.remove(service)
        preferences.reset(service)
        checks[service] = .idle
    }
}

@MainActor @Observable
final class ServiceEditor: Identifiable {
    enum Work { case saving, loading, testing, importing, forgetting }
    let id = UUID()
    let initial: Profile
    let hasKey: Bool
    var profile: Profile
    var typed = "" { didSet { if !typed.isEmpty { fromFile = nil } } }
    var fromFile: KeyMaterial?
    var work: Work?
    var error: String?
    var success: String?
    var askRemoval = false
    var showImport = false
    var confirmDiscard = false
    var activate = true
    var measured: Int?
    @ObservationIgnored var task: Task<Void, Never>?
    var service: Service { profile.service }
    var dirty: Bool {
        var settings = profile
        settings.models = initial.models
        settings.listedAt = initial.listedAt
        return initial != settings || !typed.isEmpty || fromFile != nil
    }
    var processing: Bool { work != nil }

    init(_ profile: Profile, hasKey: Bool) {
        self.initial = profile
        self.profile = profile
        self.hasKey = hasKey
    }

    func credentials() async throws -> KeyMaterial {
        let value = try profile.validated()
        if !typed.isEmpty { return try KeyMaterial(value, key: typed) }
        if let fromFile { return try fromFile.forProfile(value) }
        if value.service.builtIn || value.service.loopback && (!hasKey || value.account != initial.account) {
            return try KeyMaterial(value, key: "")
        }
        guard hasKey, value.account == initial.account else { throw ConnectionError.key }
        return try await KeyVault.shared.read(value)
    }

    func refreshCatalog(_ result: [String], studio: Studio) throws {
        guard let first = result.first else { throw ConnectionError.model }
        let missing = !result.contains(profile.model)
        let keepSelection = missing && hasKey && !dirty
        if missing && !keepSelection { profile.model = first }
        profile.models = keepSelection ? [profile.model] + result : result
        profile.listedAt = Date()
        if hasKey && !dirty && studio.preferences[service] == initial {
            studio.preferences[service] = profile
        }
        success = keepSelection ? "当前模型未出现在服务列表中，请确认后再保存。" : "模型列表已更新。"
    }

    private func loadAfterImport() async {
        work = .loading
        do {
            let available = try await ModelDirectory.load(credentials())
            try Task.checkCancellation()
            profile.models = available
            profile.listedAt = Date()
            if !available.contains(profile.model) { profile.model = available[0] }
            success = "已读取密钥和模型，保存后生效。"
        } catch {
            if !Task.isCancelled {
                success = nil
                self.error = "密钥已读取，模型列表获取失败。可以重试或从预设中选择。"
            }
        }
    }

    func resetMessage() {
        error = nil
        success = nil
        measured = nil
    }

    func useKey(from source: Profile) {
        guard !processing else { return }
        resetMessage()
        work = .importing
        task = Task {
            defer {
                self.work = nil
                task = nil
            }
            do {
                let key = try await KeyVault.shared.reuse(from: source, for: profile)
                try Task.checkCancellation()
                typed = ""
                fromFile = key
                success = "已读取密钥，保存后生效。"
                if service.canList { await loadAfterImport() }
            } catch {
                if !Task.isCancelled { self.error = ConnectionError.from(error).rawValue }
            }
        }
    }

    func perform(_ work: Work, studio: Studio, url: URL? = nil) {
        guard !processing, !studio.listening else { return }
        self.work = work
        resetMessage()
        task = Task {
            defer {
                self.work = nil
                self.task = nil
            }
            do {
                switch work {
                case .importing:
                    guard let url else { throw ConnectionError.file }
                    let kind = service
                    let template = profile
                    let data = try await Task.detached(priority: .userInitiated) {
                        let scoped = url.startAccessingSecurityScopedResource()
                        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                        return try KeyMaterial.read(from: url, for: kind, template: template)
                    }.value
                    try Task.checkCancellation()
                    typed = ""
                    fromFile = data
                    profile = data.profile
                    success = "已读取密钥，保存后生效。"
                    if service.canList && profile.base == initial.base { await loadAfterImport() }
                case .loading:
                    let result = try await Judge.models(credentials())
                    try Task.checkCancellation()
                    try refreshCatalog(result, studio: studio)
                case .testing:
                    let result = try await ServiceProbe.check(credentials())
                    try Task.checkCancellation()
                    measured = result
                case .saving:
                    let material = try await credentials()
                    try Task.checkCancellation()
                    try await studio.install(material)
                    if activate { studio.selectModel(service, material.profile.model) }
                    typed = ""
                    fromFile = nil
                    studio.editor = nil
                case .forgetting:
                    try await studio.forget(service)
                    studio.editor = nil
                }
            } catch {
                if !Task.isCancelled {
                    self.error = work == .importing ? ConnectionError.file.rawValue : ConnectionError.from(error).rawValue
                }
            }
        }
    }
}

enum SetupCommand {
    @MainActor static func configure(files: [String]) async -> Int32 {
        let state = Studio(storage: .standard)
        guard files.count == Service.initialImports.count else { return 2 }
        var status = Int32(0)
        for (service, path) in zip(Service.initialImports, files) {
            do {
                let source = try KeyMaterial.read(from: URL(fileURLWithPath: path), for: service)
                var profile = source.profile
                if service != .speech {
                    profile.models = try await Judge.models(source)
                    guard profile.models.contains(profile.model) else { throw ConnectionError.model }
                }
                try await state.install(source.forProfile(profile))
                print("\(service.rawValue) installed, \(profile.models.count) choices")
            } catch {
                print("\(service.rawValue) \(ConnectionError.from(error).rawValue)")
                status = 1
            }
        }
        if state.linked.contains(.speech) { state.preferences.voice = .speech }
        if state.linked.contains(.deepSeek) { state.preferences.judge = .deepSeek }
        guard UserDefaults.standard.synchronize() else { return 3 }
        return status
    }
}
