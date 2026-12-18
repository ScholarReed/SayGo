import ApplicationServices
import CoreGraphics
import Foundation

enum SubmitRoute: Equatable {
    case wait, button, focusedReturn, keepDraft

    static func choose(
        send: Bool, buttons: Int, exact: Bool, stable: Duration,
        recognized: Bool, focused: Bool, cancelled: Bool
    ) -> Self {
        guard send, !cancelled else { return .keepDraft }
        guard exact else { return .wait }
        if buttons == 1 { return .button }
        guard buttons == 0, recognized, focused, stable >= .milliseconds(130) else { return .wait }
        return .focusedReturn
    }
}

enum EditorFocus {
    case held, unavailable, moved
}

struct DraftReadback {
    enum Step: Equatable {
        case wait, blocked, exact, changed
    }

    private var seen = false

    // 写入后按钮会逐个切换，控件缺失或短暂忙碌只等下一次观测，目标或文字真的变了才放弃。
    mutating func next(editors: Int, sameTarget: Bool, blocked: Bool, value: String?, expected: String) -> Step {
        guard editors == 1 else { return .wait }
        guard sameTarget else { return .changed }
        guard let value else { return .wait }
        guard value.utf8.elementsEqual(expected.utf8) else { return value.isEmpty && !seen ? .wait : .changed }
        seen = true
        return blocked ? .blocked : .exact
    }
}

enum SubmissionProof: Equatable {
    case wait, sent, changed

    // value 来自写入时的编辑框，replacement 来自当前窗口里唯一的编辑框。
    static func judge(value: String?, expected: String, busy: Bool, editors: Int, replacement: String?) -> Self {
        if value == "" { return .sent }
        if busy && editors == 0 { return .sent }
        if let value { return value.utf8.elementsEqual(expected.utf8) ? .wait : .changed }
        return busy && editors == 1 && replacement == "" ? .sent : .wait
    }
}

struct SubmissionReadiness {
    private var started: ContinuousClock.Instant?
    private var heldOnce = false
    private(set) var lostFocus = false
    private(set) var stable: Duration = .zero

    mutating func next(
        send: Bool, buttons: Int, exact: Bool, resting: Bool, focus: EditorFocus, cancelled: Bool,
        now: ContinuousClock.Instant = .now
    ) -> SubmitRoute {
        // 我只用写入后的连续观测计时，空白栏的按钮会在输入时切换。
        // 启动窗的焦点可能晚于文字就位，拿到过焦点之后再移开才算丢失。
        if focus == .held { heldOnce = true }
        if focus == .moved && heldOnce { lostFocus = true }
        if exact && resting && focus == .held && buttons == 0 && !lostFocus {
            if started == nil { started = now }
            stable = started?.duration(to: now) ?? .zero
        } else {
            started = nil
            stable = .zero
        }
        return SubmitRoute.choose(
            send: send, buttons: buttons, exact: exact, stable: stable, recognized: resting,
            focused: focus == .held && !lostFocus, cancelled: cancelled)
    }
}

struct SubmitGuard {
    let pid: pid_t
    let editor: AXUIElement
    let window: AXUIElement

    private func belongs(_ item: AXUIElement) -> Bool {
        var owner: pid_t = 0
        return AXUIElementGetPid(item, &owner) == .success && owner == pid
    }

    private func same(_ lhs: AnyObject?, _ rhs: AXUIElement) -> Bool {
        guard let lhs, CFGetTypeID(lhs) == AXUIElementGetTypeID() else { return false }
        return CFEqual(lhs, rhs)
    }

    func focus(_ report: inout [String: Int]) -> EditorFocus {
        guard belongs(editor), belongs(window) else { return .moved }
        let root = AXUIElementCreateApplication(pid)
        let app = AXNode(root, [kAXFocusedWindowAttribute, kAXFocusedUIElementAttribute])
        let field = AXNode(
            editor, [kAXRoleAttribute, kAXFocusedAttribute, kAXWindowAttribute, kAXEnabledAttribute, "AXHidden"])
        let ownsWindow = same(field[kAXWindowAttribute], window)
        let focusedWindow = same(app[kAXFocusedWindowAttribute], window)
        let focusedElement = same(app[kAXFocusedUIElementAttribute], editor)
        let focused = field[kAXFocusedAttribute] as? Bool == true
        report["editorOwner"] = ownsWindow ? 1 : 0
        report["windowFocus"] = focusedWindow ? 1 : 0
        report["appEditorFocus"] = focusedElement ? 1 : 0
        report["fieldFocus"] = focused ? 1 : 0
        if field.hidden || !field.enabled
            || (field.role != nil && field.role != kAXTextAreaRole)
            || (field[kAXWindowAttribute] != nil && !ownsWindow)
            || (app[kAXFocusedWindowAttribute] != nil && !focusedWindow)
            || (app[kAXFocusedUIElementAttribute] != nil && !focusedElement)
            || field[kAXFocusedAttribute] as? Bool == false
        {
            return .moved
        }
        guard field.role == kAXTextAreaRole, ownsWindow, focusedWindow, focusedElement, focused else {
            return .unavailable
        }
        return .held
    }

    func prepareIfNeeded(_ report: inout [String: Int]) throws {
        if focus(&report) == .held { return }
        guard belongs(editor), belongs(window), !Task.isCancelled else { throw HandoffFault.editor }
        let field = AXNode(editor, [kAXRoleAttribute, kAXWindowAttribute, kAXValueAttribute])
        guard field.role == kAXTextAreaRole, same(field[kAXWindowAttribute], window),
            field.string(kAXValueAttribute) == ""
        else { throw HandoffFault.editor }
        report["focusRequested"] = 1
        if AXUIElementPerformAction(editor, kAXPressAction as CFString) != .success {
            report["focusUnavailable"] = 1
        }
    }

    func sendReturn(ifUnchanged text: String, report: inout [String: Int]) throws {
        guard let source = CGEventSource(stateID: .privateState),
            let down = CGEvent(keyboardEventSource: source, virtualKey: 36, keyDown: true),
            let up = CGEvent(keyboardEventSource: source, virtualKey: 36, keyDown: false)
        else { throw HandoffFault.changed }
        for key in [down, up] {
            key.flags = []
            key.setIntegerValueField(.keyboardEventAutorepeat, value: 0)
            key.setIntegerValueField(.eventTargetUnixProcessID, value: Int64(pid))
        }
        guard focus(&report) == .held,
            let final = AXNode(editor, [kAXValueAttribute]).string(kAXValueAttribute),
            final.utf8.elementsEqual(text.utf8), !Task.isCancelled
        else { throw HandoffFault.changed }
        // 我只把一次回车交给已核对的进程，发送后再也不尝试其他提交方式。
        down.postToPid(pid)
        up.postToPid(pid)
    }
}
