import Foundation

struct LauncherState {
    enum Action: Equatable {
        case stop, stopLauncher, speak, send, voice, expand, hide

        static func parse(_ label: String) -> Self? {
            let name = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            switch name {
            case "stop skydive", "停止 skydive", "停止skydive": return .stopLauncher
            case "stop generating", "停止生成", "停止任务", "取消任务", "stop task", "cancel task": return .stop
            case "speak to skydive", "与 skydive 对话", "和 skydive 说话", "对 skydive 说话", "向 skydive 说话",
                "与 skydive 交谈", "开始语音输入", "与 skydive 说话":
                return .speak
            case "cancel voice", "cancel voice connection", "cancel voice input", "取消语音", "取消语音连接",
                "取消语音输入", "mute microphone", "unmute microphone", "麦克风静音", "静音麦克风", "将麦克风静音":
                return .voice
            case "send this request to skydive", "向 skydive 发送此请求", "将此请求发送给 skydive",
                "send to skydive", "发送给 skydive":
                return .send
            case "expand voice input", "展开语音输入": return .expand
            case "stop and hide composer", "停止并隐藏输入框", "停止并隐藏编辑器": return .hide
            default: return nil
            }
        }
    }

    struct Button {
        let action: Action
        let frame: CGRect?
        init?(_ labels: [String], frame: CGRect?, enabled: Bool) {
            guard enabled, frame?.isEmpty != true, let action = labels.lazy.compactMap(Action.parse).first else {
                return nil
            }
            self.action = action
            self.frame = frame
        }

        func sharesPosition(with other: Self) -> Bool {
            guard let a = frame, let b = other.frame else { return false }
            return abs(a.midX - b.midX) <= 4 && abs(a.midY - b.midY) <= 4
        }
    }

    var buttons: [Button] = []
    var editorCount = 0
    var launcher = false

    var taskStops: [Int] {
        buttons.indices.filter { i in
            let candidate = buttons[i]
            if candidate.action == .stop { return true }
            guard candidate.action == .stopLauncher else { return false }
            // 我只在同一启动窗、同一按钮位置且有唯一编辑框时排除透明的停止控件。
            return
                !(launcher && editorCount == 1
                && buttons.contains {
                    ($0.action == .speak || $0.action == .send) && candidate.sharesPosition(with: $0)
                })
        }
    }

    var restingEditor: Bool {
        guard launcher, editorCount == 1, taskStops.isEmpty else { return false }
        let slots = buttons.filter { $0.action != .hide }
        return buttons.count - slots.count <= 1 && slots.count == 2
            && slots.contains { $0.action == .stopLauncher } && slots.contains { $0.action == .speak }
    }

    func acceptsReturn(enabledButtons: Int) -> Bool {
        restingEditor && enabledButtons == buttons.count
    }

    var block: HandoffFault? {
        if buttons.contains(where: { $0.action == .voice }) { return .voice }
        if !taskStops.isEmpty { return .busy }
        return nil
    }

    static func visible(_ frame: CGRect?, among windows: [CGRect]?) -> Bool {
        guard let windows else { return true }
        guard let frame, !frame.isEmpty else { return false }
        return windows.contains {
            let overlap = frame.intersection($0)
            return !overlap.isNull && overlap.width >= frame.width * 0.8 && overlap.height >= frame.height * 0.8
        }
    }
}

struct LauncherWait {
    private var lastBlock: HandoffFault?
    private var consecutive = 0

    mutating func ready(block: HandoffFault?, editors: Int, elapsed: Duration) throws -> Bool {
        if let block {
            consecutive = block == lastBlock ? consecutive + 1 : 1
            lastBlock = block
            if elapsed >= .seconds(3) || (consecutive >= 3 && elapsed >= .milliseconds(650)) { throw block }
            return false
        }
        lastBlock = nil
        consecutive = 0
        if editors == 1 { return true }
        if elapsed >= .seconds(3) { throw HandoffFault.editor }
        return false
    }
}
