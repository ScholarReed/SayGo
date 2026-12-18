import AVFoundation
import Foundation
@preconcurrency import Speech

public enum SystemSpeech {
    public static var supported: [String] {
        SFSpeechRecognizer.supportedLocales().map(\.identifier).sorted()
    }

    public static func requestPermission() async throws {
        let status = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { result in continuation.resume(returning: result) }
        }
        guard status == .authorized else { throw ConnectionError.systemSpeech }
    }

    static func transcribe(_ data: Data, language: String?, update: @escaping RealTimeASR.Update) async throws -> String {
        try await requestPermission()
        try Task.checkCancellation()
        let locale = language.map { Locale(identifier: $0) } ?? Locale.current
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable,
            recognizer.supportsOnDeviceRecognition
        else {
            throw ConnectionError.systemSpeech
        }
        let count = AVAudioFrameCount(data.count / 2)
        guard let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true),
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count), let input = buffer.int16ChannelData?[0]
        else {
            throw ConnectionError.audio
        }
        buffer.frameLength = count
        data.copyBytes(to: UnsafeMutableRawBufferPointer(start: input, count: data.count))
        let source = SFSpeechAudioBufferRecognitionRequest()
        source.requiresOnDeviceRecognition = true
        source.shouldReportPartialResults = true
        source.taskHint = .dictation
        let (results, channel) = AsyncThrowingStream<(String, Bool), any Error>.makeStream()
        let task = recognizer.recognitionTask(with: source) { result, error in
            if let result {
                channel.yield((result.bestTranscription.formattedString, result.isFinal))
                if result.isFinal { channel.finish() }
            } else if error != nil {
                channel.finish(throwing: ConnectionError.systemSpeech)
            }
        }
        defer {
            task.cancel()
            channel.finish()
        }
        source.append(buffer)
        source.endAudio()
        let timeout = Task {
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
            channel.finish(throwing: ConnectionError.timeout)
        }
        defer { timeout.cancel() }
        for try await (text, done) in results {
            try Task.checkCancellation()
            if done && !text.isEmpty { return text }
            await update(text)
        }
        try Task.checkCancellation()
        throw ConnectionError.noSpeech
    }
}
