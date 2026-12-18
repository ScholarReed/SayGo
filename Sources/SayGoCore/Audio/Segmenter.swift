import Accelerate
import Foundation

public struct Segmenter: Sendable {
    public enum Output: Sendable, Equatable {
        case level(Double)
        case begin(Data)
        case audio(Data)
        case pause
        case resume
        case end
        case discard
    }

    public static let bytesPerFrame = 640
    private static let pauseFrames = 15
    private let threshold: Double
    private let tail: Int
    private var pending = Data()
    private var lead = Data()
    private var positives = 0
    private var loudFrames = 0
    private var quiet = 0
    private var count = 0
    private var suppressed = false
    private var meter: Double = 0
    private var meterTicks = 0
    private var floor = 0.0015

    public init(threshold: Double, silence: Double) {
        self.threshold = min(0.1, max(0.002, threshold))
        tail = max(20, min(100, Int((silence * 50).rounded())))
    }

    public mutating func consume(_ samples: Data) -> [Output] {
        pending.append(samples)
        var outputs: [Output] = []
        while pending.count >= Self.bytesPerFrame {
            let bytes = Data(pending.prefix(Self.bytesPerFrame))
            pending.removeFirst(Self.bytesPerFrame)
            let amplitude = Self.rms(bytes)
            meterTicks += 1
            meter = max(amplitude, meter)
            if meterTicks == 4 {
                outputs.append(.level(min(1, sqrt(meter) * 2.8)))
                meterTicks = 0
                meter = 0
            }
            let cutoff = max(threshold, floor * 3)
            let voice = amplitude >= (count == 0 ? cutoff : cutoff * 0.58)
            if suppressed {
                quiet = voice ? 0 : quiet + 1
                if quiet >= tail {
                    suppressed = false
                    quiet = 0
                }
                continue
            }
            if count == 0 {
                if !voice { floor = min(threshold * 0.6, 0.985 * floor + 0.015 * amplitude) }
                lead.append(bytes)
                if lead.count > 15 * Self.bytesPerFrame { lead.removeFirst(Self.bytesPerFrame) }
                positives = voice ? positives + 1 : max(positives - 1, 0)
                if positives >= 4 {
                    count = 1
                    loudFrames = positives
                    outputs.append(.begin(lead))
                    lead = Data()
                    positives = 0
                }
                continue
            }
            count += 1
            let wasPaused = quiet >= Self.pauseFrames && loudFrames >= 7
            quiet = voice ? 0 : quiet + 1
            if voice { loudFrames += 1 }
            if count >= 1200 {
                // 我丢弃整段超长语音，防止半句话被当成指令。
                outputs.append(.discard)
                suppressed = true
                count = 0
                quiet = 0
            } else {
                outputs.append(.audio(bytes))
                if voice && wasPaused { outputs.append(.resume) }
                if quiet == Self.pauseFrames && loudFrames >= 7 { outputs.append(.pause) }
                if quiet >= tail {
                    if loudFrames >= 7 { outputs.append(.end) } else { outputs.append(.discard) }
                    quiet = 0
                    count = 0
                }
            }
        }
        return outputs
    }

    private static func rms(_ pcm: Data) -> Double {
        pcm.withUnsafeBytes { raw in
            let input = raw.bindMemory(to: Int16.self)
            guard let start = input.baseAddress else { return 0 }
            let size = vDSP_Length(input.count)
            return withUnsafeTemporaryAllocation(of: Float.self, capacity: input.count) { floats in
                guard let out = floats.baseAddress else { return 0.0 }
                vDSP_vflt16(start, 1, out, 1, size)
                var result: Float = 0
                vDSP_rmsqv(out, 1, &result, size)
                return Double(result) / 32768
            }
        }
    }
}
