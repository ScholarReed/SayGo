import AVFoundation
import AppKit
import ApplicationServices

/// SayGo 用到的三项系统权限。
enum AccessKind: String, CaseIterable, Identifiable {
    case microphone, accessibility, screen

    var id: Self { self }

    var title: String {
        switch self {
        case .microphone: "麦克风"
        case .accessibility: "辅助功能"
        case .screen: "屏幕录制"
        }
    }

    var reason: String {
        switch self {
        case .microphone: "听你说的指令"
        case .accessibility: "把指令交给 Skydive，并记录它的操作"
        case .screen: "显示任务执行时的电脑画面"
        }
    }

    var icon: String {
        switch self {
        case .microphone: "mic"
        case .accessibility: "shield-check"
        case .screen: "monitor-play"
        }
    }

    var pane: URL? {
        let name =
            switch self {
            case .microphone: "Privacy_Microphone"
            case .accessibility: "Privacy_Accessibility"
            case .screen: "Privacy_ScreenCapture"
            }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(name)")
    }

    /// 麦克风列表不接收拖放，只能拨开关。
    var draggable: Bool { self != .microphone }

    var granted: Bool {
        switch self {
        case .microphone: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        case .accessibility: AXIsProcessTrusted()
        case .screen: CGPreflightScreenCaptureAccess()
        }
    }

    /// 屏幕录制的新授权要换一个进程才读得到，我用自己的可执行文件再查一次。
    @concurrent func grantedNow() async -> Bool {
        if granted { return true }
        guard self == .screen, let program = Bundle.main.executableURL else { return false }
        let task = Process()
        task.executableURL = program
        task.arguments = ["--access", rawValue]
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { return false }
        task.waitUntilExit()
        return task.terminationStatus == 0
    }
}
