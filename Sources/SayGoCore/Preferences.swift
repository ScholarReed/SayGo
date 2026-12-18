import Foundation

public enum Dialect: String, Codable, CaseIterable, Sendable {
    case chat, responses
    public var name: String { self == .chat ? "Chat Completions" : "Responses" }
}

public struct Profile: Codable, Equatable, Sendable {
    public let service: Service
    public var base: String
    public var model: String
    public var models: [String]
    public var dialect: Dialect
    public var language: String?
    public var listedAt: Date?
    public init(_ service: Service) {
        self.service = service
        base = service.base
        model = service.defaultModel
        dialect = service == .gpt ? .responses : .chat
        models = service.defaults
    }

    public var title: String {
        if service == .offlineSpeech { return SpeechPack.catalog.first(where: { $0.id == model })?.title ?? "Whisper" }
        if service == .localIntent { return "SayGo Intent" }
        if service == .appleIntelligence || service == .appleSpeech { return "Apple" }
        if service == .volcFast { return "BigASR Flash" }
        if service == .speech { return model.contains("seedasr") ? "Seed-ASR 2.0" : "BigASR 1.0" }
        if model == "deepseek-flash" { return "DeepSeek Flash" }
        if model == "deepseek-v4-pro" { return "DeepSeek V4 Pro" }
        if model.hasPrefix("gpt-") { return "GPT-" + model.dropFirst(4) }
        return model
    }
}

public enum Delivery: String, CaseIterable, Codable, Sendable {
    case preview, draft, send
    public var title: String {
        switch self {
        case .preview: "仅记录"
        case .draft: "填入草稿"
        case .send: "自动发送"
        }
    }
}

public enum ThemeChoice: String, CaseIterable, Codable, Sendable {
    case system, light, dark
    public var title: String {
        switch self {
        case .system: "跟随系统"
        case .light: "浅色"
        case .dark: "深色"
        }
    }
}

public struct Preferences: Codable, Equatable, Sendable {
    public var speech = Profile(.speech)
    public var deepSeek = Profile(.deepSeek)
    public var gpt = Profile(.gpt)
    public var judge: Service = .localIntent
    private var recognizer: Service?
    private var profiles: [String: Profile]?
    public var voice: Service {
        get { recognizer ?? .speech }
        set { if newValue.isSpeech { recognizer = newValue } }
    }
    public var voiceProfile: Profile { self[voice] }
    public var savedServices: [Service] {
        Service.allCases.filter { Service.initialImports.contains($0) || $0.builtIn || profiles?[$0.rawValue] != nil }
    }
    public var delivery: Delivery = .preview
    public var sensitivity = 0.80
    public var voiceThreshold = 0.012
    public var silence = 0.80
    public var deviceID = ""
    public var wakeWord = ""
    public var pauseIfBusy = true
    public var textOnWake = true
    public var keepRecents = true
    public var startOnLaunch = false
    public var english = false
    public var theme: ThemeChoice = .system
    public var largeText = false
    public init() { recognizer = .offlineSpeech }
    public mutating func reset(_ service: Service) {
        if Service.initialImports.contains(service) {
            self[service] = Profile(service)
        } else {
            profiles?[service.rawValue] = nil
        }
        if voice == service { voice = .offlineSpeech }
        if judge == service { judge = .localIntent }
    }

    public subscript(_ service: Service) -> Profile {
        get {
            switch service {
            case .speech: speech
            case .deepSeek: deepSeek
            case .gpt: gpt
            default: profiles?[service.rawValue] ?? Profile(service)
            }
        }
        set {
            guard newValue.service == service else { return }
            switch service {
            case .speech: speech = newValue
            case .deepSeek: deepSeek = newValue
            case .gpt: gpt = newValue
            default:
                if profiles == nil { profiles = [:] }
                profiles?[service.rawValue] = newValue
            }
        }
    }
}
