import AVFoundation
import CoreAudio
import Foundation
import SayGoCore

struct InputDevice: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    static func available() -> [Self] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external], mediaType: .audio,
            position: .unspecified
        ).devices.map { Self(id: $0.uniqueID, name: $0.localizedName) }
    }
}

enum MicFailure: String, Error {
    case missing = "找不到所选麦克风，请重新选择输入设备。"
    case format = "麦克风格式异常，请切换设备再试。"
    case start = "麦克风启动失败，请检查设备和权限。"
    case stopped = "采音已中断，请检查麦克风后重新开启。"
    case conflict = "无法检查麦克风使用情况，请检查系统音频服务。"
}

enum MicWatch {
    static func anotherUser() throws -> Bool {
        let selfPID = ProcessInfo.processInfo.processIdentifier
        let address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyDevices,
            mScope: kAudioObjectPropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain)
        let processes: [AudioHardwareProcess]
        do { processes = try AudioHardwareSystem.shared.processes } catch { throw MicFailure.conflict }
        for process in processes {
            do {
                guard try process.isRunningInput, try process.pid != selfPID else { continue }
                if try process.propertyDataSize(address: address) > 0 { return true }
            } catch {
                if (try? process.isRunningInput) == true { return true }
            }
        }
        return false
    }
}

enum MicEvent: Sendable {
    case active, paused
    case frame(Segmenter.Output)
    case failed(MicFailure)
}

private final class Tap: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    // 识别状态只从采音串行队列读写。
    private var gate: Segmenter
    let channel: AsyncStream<MicEvent>.Continuation
    var lastPacket = ContinuousClock.now

    init(_ prefs: Preferences, channel: AsyncStream<MicEvent>.Continuation) {
        self.channel = channel
        gate = Segmenter(threshold: prefs.voiceThreshold, silence: prefs.silence)
    }

    func captureOutput(
        _ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection
    ) {
        guard let fmt = CMSampleBufferGetFormatDescription(sampleBuffer),
            let stream = CMAudioFormatDescriptionGetStreamBasicDescription(fmt)?.pointee,
            stream.mSampleRate == 16000, stream.mChannelsPerFrame == 1, stream.mBitsPerChannel == 16,
            stream.mFormatID == kAudioFormatLinearPCM,
            stream.mFormatFlags & kAudioFormatFlagIsSignedInteger != 0,
            stream.mFormatFlags & kAudioFormatFlagIsBigEndian == 0,
            let block = CMSampleBufferGetDataBuffer(sampleBuffer)
        else {
            channel.yield(.failed(.format))
            return
        }
        let count = CMBlockBufferGetDataLength(block)
        guard count > 0, count < 1_048_576, count.isMultiple(of: 2) else { return }
        var pcm = Data(count: count)
        let result = pcm.withUnsafeMutableBytes { raw -> OSStatus in
            guard let dest = raw.baseAddress else { return -1 }
            return CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: count, destination: dest)
        }
        guard result == noErr else {
            channel.yield(.failed(.format))
            return
        }
        lastPacket = .now
        for frame in gate.consume(pcm) {
            if case .dropped = channel.yield(.frame(frame)) {
                channel.yield(.failed(.stopped))
                break
            }
        }
    }
}

final class Microphone: @unchecked Sendable {
    let events: AsyncStream<MicEvent>
    private let channel: AsyncStream<MicEvent>.Continuation
    private let queue = DispatchQueue(label: "com.saygo.capture", qos: .userInitiated)
    private var session: AVCaptureSession?
    private var watcher: DispatchSourceTimer?
    private var tap: Tap?
    private let prefs: Preferences
    private var pendingSince: ContinuousClock.Instant?
    private var paused = false
    private var closed = false

    init(_ prefs: Preferences) {
        self.prefs = prefs
        (events, channel) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(240))
    }

    func start() {
        queue.async { [self] in
            guard !closed else { return }
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: .milliseconds(450), leeway: .milliseconds(55))
            timer.setEventHandler { [weak self] in self?.tick() }
            watcher = timer
            timer.resume()
        }
    }

    func close() {
        channel.finish()
        queue.async { [self] in
            closed = true
            watcher?.cancel()
            watcher = nil
            releaseDevice()
        }
    }

    private func tick() {
        guard !closed else { return }
        do {
            if prefs.pauseIfBusy, try MicWatch.anotherUser() {
                if !paused {
                    channel.yield(.paused)
                    releaseDevice()
                }
                paused = true
                pendingSince = nil
                return
            }
            if paused {
                if pendingSince == nil { pendingSince = .now }
                guard let pendingSince, pendingSince.duration(to: .now) >= .milliseconds(900) else { return }
            }
            paused = false
            if session == nil {
                try openDevice()
            } else if let tap, tap.lastPacket.duration(to: .now) > .seconds(4) {
                throw MicFailure.stopped
            }
        } catch {
            channel.yield(.failed(error as? MicFailure ?? .start))
            close()
        }
    }

    private func openDevice() throws {
        let input = prefs.deviceID.isEmpty ? AVCaptureDevice.default(for: .audio) : AVCaptureDevice(uniqueID: prefs.deviceID)
        guard let input, input.isConnected, input.hasMediaType(.audio) else { throw MicFailure.missing }
        let capture = AVCaptureSession()
        let source = try AVCaptureDeviceInput(device: input)
        let output = AVCaptureAudioDataOutput()
        let delegate = Tap(prefs, channel: channel)
        capture.beginConfiguration()
        guard capture.canAddInput(source) else {
            capture.commitConfiguration()
            throw MicFailure.start
        }
        capture.addInput(source)
        guard capture.canAddOutput(output) else {
            capture.commitConfiguration()
            throw MicFailure.format
        }
        capture.addOutput(output)
        output.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000,
            AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        output.setSampleBufferDelegate(delegate, queue: queue)
        capture.commitConfiguration()
        capture.startRunning()
        guard capture.isRunning else { throw MicFailure.start }
        session = capture
        tap = delegate
        channel.yield(.active)
    }

    private func releaseDevice() {
        for output in session?.outputs ?? [] {
            (output as? AVCaptureAudioDataOutput)?.setSampleBufferDelegate(nil, queue: nil)
        }
        session?.stopRunning()
        session = nil
        tap = nil
    }
}
