import Foundation
import SayGoLink

struct HandoffInspection: Sendable {
    enum State: String, Sendable {
        case ready, onDemand, focus, occupied, checking, permission, missing, identity, busy, voice, draft, editor,
            suspended, text
        var message: String {
            switch self {
            case .ready: "文字输入框已就绪，可以交接新指令。"
            case .onDemand: "Skydive 将在收到指令后唤醒。"
            case .focus: "文字框尚未聚焦，交接时会先核对焦点。"
            case .occupied: "有任务正在交接，请查看下方进度。"
            case .checking: "正在检查交接…"
            case .permission: HandoffFault.permission.rawValue
            case .missing: HandoffFault.missing.rawValue
            case .identity: HandoffFault.identity.rawValue
            case .busy: HandoffFault.busy.rawValue
            case .voice: HandoffFault.voice.rawValue
            case .draft: HandoffFault.draft.rawValue
            case .editor: HandoffFault.editor.rawValue
            case .suspended: HandoffFault.suspended.rawValue
            case .text: HandoffFault.text.rawValue
            }
        }
        var available: Bool { self == .ready || self == .onDemand }
    }
    let state: State
    let time = Date()
    let measurements: [String: Int]

    init(_ state: State, _ measurements: [String: Int] = [:]) {
        self.state = state
        self.measurements = measurements
    }

    var payload: JSON {
        [
            "state": .string(state.rawValue), "detail": .string(state.message),
            "measuredAt": .string(time.ISO8601Format()),
            "metrics": .object(measurements.mapValues { .number(Int64($0)) }),
        ]
    }
}
