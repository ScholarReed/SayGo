import Foundation

public enum RealTimeASR {
    public typealias Audio = AsyncThrowingStream<Data, any Error>
    public typealias Update = @Sendable (String) async -> Void

    // 回调做成可选、不用空闭包当默认值：Xcode 26.6 的编译器在调用方生成这个默认值时会崩溃。
    public static func transcribe(_ pcm: Data, using material: KeyMaterial, update: Update? = nil) async throws
        -> String
    {
        guard !pcm.isEmpty, pcm.count <= 960_000, pcm.count % 2 == 0 else { throw ConnectionError.audio }
        let stream = Audio { continuation in
            continuation.yield(pcm)
            continuation.finish()
        }
        return try await listen(stream, using: material, replay: true, update: update ?? { _ in })
    }

    public static func listen(
        _ audio: Audio, using material: KeyMaterial,
        replay: Bool = false, update: @escaping Update
    ) async throws -> String {
        let api = material.profile.service.api
        guard api.handlesAudio else { throw ConnectionError.model }
        if api == .openaiLive || api == .qwenLive {
            return try await RealtimeSocket.listen(audio, using: material, update: update)
        }
        if api != .volcStream { return try await Transcription.collect(audio, using: material, update: update) }
        let request = try ServiceHTTP.make(material)
        let socket = DirectOnly.session.webSocketTask(with: request)
        socket.maximumMessageSize = 1_048_576
        try Task.checkCancellation()
        socket.resume()
        defer { socket.cancel(with: .normalClosure, reason: nil) }
        do {
            return try await withTaskCancellationHandler {
                try await withThrowingTaskGroup(of: String.self) { group in
                    group.addTask {
                        try await socket.send(.data(SpeechWire.start()))
                        var pending = Data()
                        for try await pcm in audio {
                            try Task.checkCancellation()
                            pending.append(pcm)
                            while pending.count > 6400 {
                                try Task.checkCancellation()
                                try await socket.send(.data(SpeechWire.request(pending.prefix(6400))))
                                pending.removeFirst(6400)
                                if replay { try await Task.sleep(for: .milliseconds(150)) }
                            }
                        }
                        try Task.checkCancellation()
                        try await socket.send(.data(SpeechWire.request(pending, end: true)))
                        try await Task.sleep(for: .seconds(9))
                        throw ConnectionError.timeout
                    }
                    group.addTask {
                        var transcript = ""
                        while !Task.isCancelled {
                            guard case .data(let payload) = try await socket.receive() else { throw ConnectionError.payload }
                            let part = try SpeechWire(payload)
                            let phrase = part.text.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !phrase.isEmpty, transcript != phrase {
                                transcript = phrase
                                await update(phrase)
                            }
                            if part.final { return transcript }
                        }
                        throw CancellationError()
                    }
                    group.addTask {
                        try await Task.sleep(for: .seconds(45))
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
            if let e = error as? URLError, e.code == .badServerResponse { throw ConnectionError.speech }
            throw error
        }
    }
}
