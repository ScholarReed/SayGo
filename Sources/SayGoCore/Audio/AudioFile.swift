import AVFoundation
import Foundation

public enum AudioFile {
    public static func decode(_ url: URL) throws -> Data {
        let input = try AVAudioFile(forReading: url)
        let format = input.processingFormat
        guard format.sampleRate >= 8_000, format.sampleRate <= 192_000, format.channelCount <= 8,
            input.length > 0, Double(input.length) / format.sampleRate <= 30.0,
            let out = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true),
            let converter = AVAudioConverter(from: format, to: out),
            let frame = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(input.length)),
            let target = AVAudioPCMBuffer(pcmFormat: out, frameCapacity: 480_000)
        else { throw ConnectionError.audio }
        try input.read(into: frame)
        let source = BufferSource(frame)
        var error: NSError?
        let status = converter.convert(to: target, error: &error) { _, flag in
            source.take(flag)
        }
        guard error == nil, status != .error, target.frameLength > 0, let pcm = target.int16ChannelData?[0] else {
            throw ConnectionError.audio
        }
        return Data(bytes: pcm, count: Int(target.frameLength) * 2)
    }
}

private final class BufferSource: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer: AVAudioPCMBuffer?
    init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }
    func take(_ flag: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
        lock.withLock {
            flag.pointee = buffer == nil ? .endOfStream : .haveData
            defer { buffer = nil }
            return buffer
        }
    }
}
