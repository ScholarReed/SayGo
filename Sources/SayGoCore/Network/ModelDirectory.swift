import Foundation

enum ServiceHTTP {
    static func make(
        _ material: KeyMaterial, path: String = "", body: Data? = nil,
        type: String = "application/json", query: [URLQueryItem] = []
    ) throws -> URLRequest {
        let profile = try material.profile.validated()
        guard !profile.service.builtIn,
            var parts = URLComponents(string: profile.base + (path.isEmpty ? "" : "/" + path))
        else { throw ConnectionError.address }
        if !query.isEmpty { parts.queryItems = query }
        guard let url = parts.url else { throw ConnectionError.address }
        var request = URLRequest(url: url, timeoutInterval: profile.service.loopback ? 8 : 22)
        if !material.secret.isEmpty {
            let key = material.secret
            switch profile.service.api {
            case .gemini, .geminiSpeech: request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
            case .anthropic:
                request.setValue(key, forHTTPHeaderField: "x-api-key")
                request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            case .volcFlash, .volcStream:
                request.setValue(key, forHTTPHeaderField: "X-Api-Key")
                request.setValue(profile.model, forHTTPHeaderField: "X-Api-Resource-Id")
                request.setValue(UUID().uuidString, forHTTPHeaderField: "X-Api-Request-Id")
            case .deepgram: request.setValue("Token " + key, forHTTPHeaderField: "Authorization")
            case .eleven: request.setValue(key, forHTTPHeaderField: "xi-api-key")
            default: request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
            }
        }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue(type, forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    static func data(_ request: URLRequest) async throws -> Data {
        try Task.checkCancellation()
        let (data, response) = try await DirectOnly.session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw ConnectionError.payload }
        guard (200...299).contains(http.statusCode) else { throw ConnectionError.status(http.statusCode) }
        if let value = http.value(forHTTPHeaderField: "X-Api-Status-Code"), value != "20000000" {
            throw ConnectionError.speech
        }
        guard data.count <= 8_388_608 else { throw ConnectionError.payload }
        return data
    }

    static func generatedText(_ obj: [String: Any]) -> String? {
        guard let candidate = (obj["candidates"] as? [[String: Any]])?.first,
            let content = candidate["content"] as? [String: Any],
            let parts = content["parts"] as? [[String: Any]],
            ["STOP", ""].contains(candidate["finishReason"] as? String ?? "")
        else { return nil }
        return parts.filter { $0["thought"] as? Bool != true }.compactMap { $0["text"] as? String }.joined()
    }
}

public enum ModelDirectory {
    public static func load(_ material: KeyMaterial) async throws -> [String] {
        let service = material.profile.service
        if service == .offlineSpeech { return SpeechPack.catalog.filter(\.present).map(\.id) }
        if !service.canList { return service.defaults }
        var all = Set<String>()
        var cursor: String?
        for _ in 0..<12 {
            var query = [URLQueryItem]()
            switch service.api {
            case .gemini, .geminiSpeech:
                query.append(.init(name: "pageSize", value: "500"))
                if let cursor { query.append(.init(name: "pageToken", value: cursor)) }
            case .anthropic:
                query.append(.init(name: "limit", value: "100"))
                if let cursor { query.append(.init(name: "after_id", value: cursor)) }
            default: break
            }
            var request = try ServiceHTTP.make(material, path: service == .ollama ? "tags" : "models", query: query)
            if service.loopback { request.timeoutInterval = 2.5 }
            let data = try await ServiceHTTP.data(request)
            let page = try parse(data, service: service)
            all.formUnion(page.models)
            guard let next = page.next, !next.isEmpty, next != cursor, next.utf8.count < 4096,
                all.count < 5000
            else { break }
            cursor = next
        }
        guard !all.isEmpty else { throw ConnectionError.model }
        return Array(all.sorted().prefix(5000))
    }

    static func parse(_ data: Data, service: Service) throws -> (models: [String], next: String?) {
        let decoded = try JSONSerialization.jsonObject(with: data)
        let root = decoded as? [String: Any] ?? [:]
        let records = (root["data"] ?? root["models"] ?? root["stt"] ?? decoded)
        guard let entries = records as? [[String: Any]] else { throw ConnectionError.payload }
        let items = entries.compactMap { row -> String? in
            let id = (row["id"] ?? row["name"] ?? row["model"] ?? row["model_id"]) as? String
            var model = service == .deepgram ? (row["canonical_name"] as? String ?? id) : id
            if service == .ollama { model = row["model"] as? String ?? id }
            guard var name = model else { return nil }
            if name.hasPrefix("models/") { name.removeFirst(7) }
            guard Profile.admissible(name) else { return nil }
            let n = name.lowercased()
            if let methods = row["supportedGenerationMethods"] as? [String], !methods.contains("generateContent") {
                return nil
            }
            if let kind = row["type"] as? String,
                ["image", "embedding", "moderation", "video", "tts", "rerank"].contains(kind.lowercased())
            {
                return nil
            }
            let audio = [
                "whisper", "asr", "speech-to-text", "transcrib", "sensevoice", "paraformer", "scribe_", "voxtral", "stt-",
            ].contains(where: n.contains)
            switch service {
            case .openaiLive: return n.contains("live-transcribe") || n.contains("realtime") && audio ? name : nil
            case .openaiVoice, .groqVoice, .qwenVoice, .mistralVoice, .siliconVoice:
                return audio && !n.contains("realtime") && !n.contains("live-transcribe") ? name : nil
            case .localASR, .customASR, .customLive, .deepgram: return name
            case .elevenVoice: return n.hasPrefix("scribe") || row["can_do_speech_to_text"] as? Bool == true ? name : nil
            case .geminiVoice: return n.hasPrefix("gemini-") && !n.contains("image") && !n.contains("tts") ? name : nil
            default:
                let blocked = [
                    "embedding", "rerank", "moderation", "-image", "dall-e", "tts-", "realtime", "sora-", "-audio", "-tts",
                ]
                guard !audio, !blocked.contains(where: n.contains) else { return nil }
                if let arch = row["architecture"] as? [String: Any], let out = arch["output_modalities"] as? [String],
                    !out.contains("text")
                {
                    return nil
                }
                return name
            }
        }
        let next =
            (root["nextPageToken"] as? String) ?? ((root["has_more"] as? Bool == true) ? root["last_id"] as? String : nil)
        return (items, next)
    }
}
