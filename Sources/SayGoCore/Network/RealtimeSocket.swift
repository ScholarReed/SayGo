import Foundation

enum RealtimeSocket {
    static func connection(_ key: KeyMaterial) throws -> URLRequest {
        let qwen = key.profile.service.api == .qwenLive
        let query =
            qwen
            ? URLQueryItem(name: "model", value: key.profile.model) : URLQueryItem(name: "intent", value: "transcription")
        var request = try ServiceHTTP.make(key, path: qwen ? "" : "realtime", query: [query])
        guard let url = request.url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw ConnectionError.address
        }
        parts.scheme = "wss"
        guard let endpoint = parts.url else { throw ConnectionError.address }
        request.url = endpoint
        request.timeoutInterval = 15
        return request
    }

    static func event(_ object: [String: Any]) throws -> URLSessionWebSocketTask.Message {
        .string(String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self))
    }

    static func configure(_ profile: Profile) throws -> URLSessionWebSocketTask.Message {
        var transcription = [String: String]()
        if let lang = profile.language { transcription["language"] = lang }
        let session: [String: Any]
        if profile.service.api == .qwenLive {
            session = [
                "input_audio_format": "pcm", "sample_rate": 16000, "turn_detection": NSNull(),
                "input_audio_transcription": transcription,
            ]
        } else {
            transcription["model"] = profile.model
            let input: [String: Any] = [
                "format": ["type": "audio/pcm", "rate": 24000],
                "turn_detection": NSNull(), "transcription": transcription,
            ]
            session = ["type": "transcription", "audio": ["input": input]]
        }
        return try event(["event_id": UUID().uuidString, "type": "session.update", "session": session])
    }

    // 我在相邻两个采样之间插值，保持麦克风的 16 kHz 采样链路独立于上游要求。
    static func pcm24(_ data: Data) -> Data {
        let n = data.count / 2
        guard n > 0 else { return Data() }
        var out = Data(capacity: n * 3)
        data.withUnsafeBytes { bytes in
            func sample(_ i: Int) -> Int {
                Int(Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: 2 * i, as: Int16.self)))
            }
            for index in 0..<(n * 3 / 2) {
                let i = index * 2 / 3
                let part = index * 2 % 3
                let value = (sample(i) * (3 - part) + sample(min(i + 1, n - 1)) * part) / 3
                withUnsafeBytes(of: Int16(value).littleEndian) { out.append(contentsOf: $0) }
            }
        }
        return out
    }

    private static func send(_ audio: RealTimeASR.Audio, to socket: URLSessionWebSocketTask, profile: Profile) async throws
        -> String
    {
        let qwen = profile.service.api == .qwenLive
        try await socket.send(configure(profile))
        var buffer = Data()
        func push(_ data: Data) async throws {
            let payload = (qwen ? data : pcm24(data)).base64EncodedString()
            try await socket.send(
                event(["type": "input_audio_buffer.append", "event_id": UUID().uuidString, "audio": payload]))
        }
        for try await packet in audio {
            try Task.checkCancellation()
            guard packet.count % 2 == 0, packet.count <= 960000 else { throw ConnectionError.audio }
            buffer.append(packet)
            while buffer.count >= 3200 {
                try await push(Data(buffer.prefix(3200)))
                buffer.removeFirst(3200)
            }
        }
        if !buffer.isEmpty { try await push(buffer) }
        try Task.checkCancellation()
        try await socket.send(event(["type": "input_audio_buffer.commit", "event_id": UUID().uuidString]))
        if qwen { try await socket.send(event(["type": "session.finish", "event_id": UUID().uuidString])) }
        try await Task.sleep(for: .seconds(14))
        throw ConnectionError.timeout
    }

    static func listen(_ audio: RealTimeASR.Audio, using key: KeyMaterial, update: @escaping RealTimeASR.Update) async throws
        -> String
    {
        let socket = DirectOnly.session.webSocketTask(with: try connection(key))
        socket.maximumMessageSize = 1_048_576
        try Task.checkCancellation()
        socket.resume()
        defer { socket.cancel(with: .normalClosure, reason: nil) }
        do {
            return try await withTaskCancellationHandler {
                try await withThrowingTaskGroup(of: String.self) { group in
                    group.addTask { try await send(audio, to: socket, profile: key.profile) }
                    group.addTask {
                        var partial = ""
                        var committed: String?
                        while !Task.isCancelled {
                            let data: Data
                            switch try await socket.receive() {
                            case .string(let str): data = Data(str.utf8)
                            case .data(let bytes): data = bytes
                            @unknown default: throw ConnectionError.payload
                            }
                            guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                                let kind = obj["type"] as? String
                            else { throw ConnectionError.payload }
                            if let committed, let id = obj["item_id"] as? String, committed != id { continue }
                            switch kind {
                            case "input_audio_buffer.committed": committed = obj["item_id"] as? String
                            case "conversation.item.input_audio_transcription.delta":
                                partial += obj["delta"] as? String ?? ""
                            case "conversation.item.input_audio_transcription.text":
                                partial = (obj["text"] as? String ?? "") + (obj["stash"] as? String ?? "")
                            case "conversation.item.input_audio_transcription.completed":
                                guard let final = obj["transcript"] as? String, final.count <= 2000 else {
                                    throw ConnectionError.payload
                                }
                                return final.trimmingCharacters(in: .whitespacesAndNewlines)
                            case "session.finished": throw ConnectionError.noSpeech
                            case "error", "conversation.item.input_audio_transcription.failed": throw ConnectionError.speech
                            default: continue
                            }
                            guard partial.count <= 4000 else { throw ConnectionError.longSpeech }
                            if !partial.isEmpty { await update(partial) }
                        }
                        throw CancellationError()
                    }
                    group.addTask {
                        try await Task.sleep(for: .seconds(48))
                        throw ConnectionError.timeout
                    }
                    defer {
                        group.cancelAll()
                        socket.cancel(with: .goingAway, reason: nil)
                    }
                    guard let result = try await group.next() else { throw ConnectionError.payload }
                    try Task.checkCancellation()
                    return result
                }
            } onCancel: {
                socket.cancel(with: .goingAway, reason: nil)
            }
        } catch {
            try Task.checkCancellation()
            if let response = socket.response as? HTTPURLResponse, response.statusCode >= 300 {
                throw ConnectionError.status(response.statusCode)
            }
            throw error
        }
    }
}
