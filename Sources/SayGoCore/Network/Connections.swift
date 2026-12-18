import CryptoKit
import Foundation
import Security

public enum ConnectionError: String, Error, LocalizedError, Sendable, Equatable {
    case address = "请填写有效的 HTTPS 服务地址，移除参数和账号信息。"
    case model = "请检查模型名称或切换可用模型。"
    case key = "请填写此服务地址对应的密钥。"
    case keychain = "钥匙串访问失败，请解锁后重试。"
    case denied = "认证失败，请核对密钥和模型权限。"
    case quota = "服务额度不足，请检查账户余额。"
    case limit = "服务暂时限流，请稍后重试或切换模型。"
    case request = "请求被拒绝，请检查协议、地址和模型。"
    case service = "服务暂时不可用，请稍后重试。"
    case timeout = "连接超时，请检查网络后重试。"
    case offline = "连接失败，请检查网络和服务地址。"
    case payload = "结果格式异常，请检查模型或协议。"
    case speech = "语音服务拒绝请求，请核对语音密钥和资源类型。"
    case noSpeech = "没有识别出声音，请检查音量后再试。"
    case file = "请选择有效的密钥文件。"
    case localAddress = "本机服务请使用 127.0.0.1 或 localhost 和正确的端口。"
    case systemSpeech = "所选系统语音尚未就绪，请检查语言包和语音识别权限。"
    case systemModel = "系统模型暂不可用，请检查是否已开启并下载 Apple 智能。"
    case pack = "找不到模型或校验失败，请重新安装所选模型。"
    case audio = "请选择 30 秒以内的有效音频。"
    case buffer = "语音处理积压，已停止本次识别。请检查网络。"
    case longSpeech = "单次语音过长，请分成短句后再试。"
    case input = "请填写 1 到 2000 字的测试内容。"

    public var errorDescription: String? { rawValue }
    public static func status(_ code: Int) -> Self {
        switch code {
        case 401, 403: .denied
        case 402: .quota
        case 408, 504: .timeout
        case 429: .limit
        case 500...599: .service
        default: .request
        }
    }
    public static func from(_ error: Error) -> Self {
        if let e = error as? Self { return e }
        if let e = error as? URLError {
            return e.code == .timedOut ? .timeout : .offline
        }
        return .payload
    }
}

extension Profile {
    public func validated() throws -> Profile {
        var copy = self
        copy.model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.admissible(copy.model) else { throw ConnectionError.model }
        if let language = copy.language {
            guard language.range(of: #"\A[A-Za-z]{2,3}([_-][a-zA-Z0-9]{2,8}){0,3}\z"#, options: .regularExpression) != nil,
                service.isSpeech, service != .offlineSpeech || OfflineSpeech.languages.contains(language)
            else {
                throw ConnectionError.model
            }
        }
        if !service.configurableAddress {
            guard base == service.base else { throw ConnectionError.address }
            let valid = service == .offlineSpeech ? SpeechPack.catalog.map(\.id) : service.defaults
            guard valid.contains(copy.model) else { throw ConnectionError.model }
            copy.models = valid
        } else {
            var address = base.trimmingCharacters(in: .whitespacesAndNewlines)
            while address.hasSuffix("/") { address.removeLast() }
            guard var parts = URLComponents(string: address),
                address.count <= 256, let scheme = parts.scheme?.lowercased(),
                let host = parts.host?.lowercased(), !host.isEmpty, !host.contains("%"),
                parts.password == nil, parts.user == nil, parts.query == nil, parts.fragment == nil,
                parts.port.map({ (1...65535).contains($0) }) ?? true,
                parts.path.range(of: #"^(/[a-zA-Z0-9._-]{1,32})*$"#, options: .regularExpression) != nil,
                !parts.path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }),
                !parts.path.contains("sk-"), !parts.path.hasSuffix("/models"),
                !parts.path.hasSuffix("/chat/completions"), !parts.path.hasSuffix("/responses")
            else { throw ConnectionError.address }
            if service.loopback {
                guard ["127.0.0.1", "localhost", "[::1]", "::1"].contains(host), ["http", "https"].contains(scheme) else {
                    throw ConnectionError.localAddress
                }
            } else {
                guard scheme == "https" else { throw ConnectionError.address }
            }
            parts.scheme = scheme
            parts.host = host
            if parts.path.isEmpty && service != .perplexity { parts.path = service == .ollama ? "/api" : "/v1" }
            guard let normalized = parts.url?.absoluteString else { throw ConnectionError.address }
            copy.base = normalized
            if service.api != .openAI || service == .deepSeek { copy.dialect = .chat }
        }
        copy.models = Array(Set(([copy.model] + copy.models).prefix(5000).filter(Self.admissible))).sorted()
        return copy
    }

    public static func admissible(_ name: String) -> Bool {
        name.range(of: #"\A[a-zA-Z0-9@][a-zA-Z0-9@._:/+-]{0,191}\z"#, options: .regularExpression) != nil
            && !name.lowercased().hasPrefix("sk-") && !name.contains("://") && !name.contains("..")
            && !name.hasSuffix("/") && !name.contains("//")
    }

    public var account: String {
        let hash = SHA256.hash(data: Data(base.utf8)).map { String(format: "%02x", $0) }.joined()
        return service.rawValue + "." + hash
    }
}

public struct KeyMaterial: Sendable {
    public let profile: Profile
    let secret: String

    public init(_ profile: Profile, key: String) throws {
        self.profile = try profile.validated()
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty, profile.service.local {
            secret = ""
            return
        }
        guard !profile.service.builtIn, (profile.service.loopback ? 1 : 12) <= trimmed.utf8.count,
            trimmed.utf8.count <= 4096, trimmed.utf8.allSatisfy({ (33...126).contains($0) })
        else {
            throw ConnectionError.key
        }
        secret = trimmed
    }

    public func forProfile(_ newProfile: Profile) throws -> Self {
        let changed = try newProfile.validated()
        guard changed.account == profile.account else { throw ConnectionError.key }
        return try Self(changed, key: secret)
    }

    public static func read(from file: URL, for service: Service, template: Profile? = nil) throws -> Self {
        let metadata = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard metadata.isRegularFile == true, (metadata.fileSize ?? Int.max) <= 16_384 else { throw ConnectionError.file }
        let raw = try String(contentsOf: file, encoding: .utf8)
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{feff}")))
        guard !service.builtIn, template == nil || template?.service == service else { throw ConnectionError.file }
        var profile = template ?? Profile(service)
        if !raw.contains(where: \.isWhitespace), !raw.contains(":"), !raw.contains("{"),
            !raw.contains("=") || raw.hasSuffix("=")
        {
            return try Self(profile, key: raw)
        }
        var fields: [String: String] = [:]
        if raw.hasPrefix("{") {
            guard let json = try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any] else {
                throw ConnectionError.file
            }
            let target = (json[service.rawValue] as? [String: Any]) ?? json
            for (key, value) in target {
                if let value = value as? String { fields[key.lowercased()] = value }
            }
        } else {
            for row in raw.split(whereSeparator: \.isNewline) {
                guard let separator = row.firstIndex(where: { "=:：".contains($0) }) else { continue }
                let name = row[..<separator].trimmingCharacters(in: .whitespaces)
                    .lowercased().replacingOccurrences(of: "export ", with: "", options: .anchored)
                fields[name] = row[row.index(after: separator)...].trimmingCharacters(
                    in: CharacterSet(charactersIn: " \t\"'"))
            }
        }
        let vendor = service.environmentPrefix
        func field(_ names: String...) -> String? {
            names.compactMap { fields[$0] }.first
        }
        if service.configurableAddress,
            var base = field(vendor + "_base_url", "base_url", "baseurl", "api_base", "base", "url", "endpoint")
        {
            while base.hasSuffix("/") { base.removeLast() }
            for suffix in ["/chat/completions", "/responses", "/audio/transcriptions", "/models", "/messages", "/tags"]
            where base.hasSuffix(suffix) {
                base.removeLast(suffix.count)
                break
            }
            if profile.base != base {
                profile.base = base
                profile.models = [profile.model]
                profile.listedAt = nil
            }
        }
        if let model = field(vendor + "_model", "model", "model_id"), !model.isEmpty {
            profile.model = model
        }
        if let protocolName = field("dialect", "wire_api"), let choice = Dialect(rawValue: protocolName) {
            profile.dialect = choice
        }
        guard let key = field(vendor + "_api_key", "api_key", "apikey", "key", "x-api-key", "token", vendor + "_key") else {
            throw ConnectionError.file
        }
        return try Self(profile, key: key)
    }
}

public actor KeyVault {
    public static let shared = KeyVault()
    private func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.saygo.mac.services",
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false,
        ]
    }

    public func read(_ profile: Profile) throws -> KeyMaterial {
        let saved = try profile.validated()
        if saved.service.builtIn { return try KeyMaterial(saved, key: "") }
        var q = query(saved.account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let result = SecItemCopyMatching(q as CFDictionary, &value)
        if result == errSecItemNotFound {
            if saved.service.loopback { return try KeyMaterial(saved, key: "") }
            throw ConnectionError.key
        }
        guard result == errSecSuccess, let data = value as? Data, let key = String(data: data, encoding: .utf8)
        else { throw ConnectionError.keychain }
        return try KeyMaterial(saved, key: key)
    }

    public func store(_ material: KeyMaterial) throws {
        if material.profile.service.builtIn { return }
        if material.secret.isEmpty && material.profile.service.loopback {
            try remove(material.profile)
            return
        }
        var item = query(material.profile.account)
        let data = Data(material.secret.utf8)
        let status = SecItemUpdate(item as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw ConnectionError.keychain }
        item[kSecValueData as String] = data
        item[kSecAttrLabel as String] = "SayGo • " + material.profile.service.name
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw ConnectionError.keychain }
    }

    public func reuse(from source: Profile, for target: Profile) throws -> KeyMaterial {
        let from = try source.validated()
        let to = try target.validated()
        guard !to.service.local, !from.service.local,
            from.service.environmentPrefix == to.service.environmentPrefix,
            let host = URL(string: from.base), let newHost = URL(string: to.base),
            host.host == newHost.host, host.port == newHost.port, !to.service.environmentPrefix.isEmpty
        else {
            throw ConnectionError.key
        }
        return try KeyMaterial(to, key: read(from).secret)
    }

    public func remove(_ profile: Profile) throws {
        let result = SecItemDelete(query(try profile.validated().account) as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else { throw ConnectionError.keychain }
    }
}

final class DirectOnly: NSObject, URLSessionTaskDelegate, Sendable {
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 55
        return URLSession(configuration: config, delegate: DirectOnly(), delegateQueue: nil)
    }()
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        // 我只把认证头发给当前绑定的主机。
        completionHandler(nil)
    }
}
