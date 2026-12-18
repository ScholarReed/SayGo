import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// 只接收指定进程发出的输入事件，使用者自己的键盘和鼠标不会进入这里。
final class InputWatch: @unchecked Sendable {
    struct Raw: Sendable {
        let type: CGEventType
        let point: CGPoint
        let target: pid_t
        let code: Int64
        let flags: CGEventFlags
        let characters: String
        let secure: Bool
        let time: ContinuousClock.Instant
    }

    let events: AsyncStream<Raw>
    private let channel: AsyncStream<Raw>.Continuation
    private let pid: pid_t
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    @MainActor init?(pid: pid_t) {
        self.pid = pid
        (events, channel) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(600))
        let types: [CGEventType] = [.leftMouseDown, .rightMouseDown, .leftMouseDragged, .scrollWheel, .keyDown]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        guard
            let tap = CGEvent.tapCreate(
                tap: .cgAnnotatedSessionEventTap, place: .tailAppendEventTap, options: .listenOnly, eventsOfInterest: mask,
                callback: { _, type, event, info in
                    if let info { Unmanaged<InputWatch>.fromOpaque(info).takeUnretainedValue().receive(type, event) }
                    return Unmanaged.passUnretained(event)
                }, userInfo: Unmanaged.passUnretained(self).toOpaque())
        else {
            channel.finish()
            return nil
        }
        self.tap = tap
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func receive(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        guard event.getIntegerValueField(.eventSourceUnixProcessID) == Int64(pid) else { return }
        var characters = ""
        if type == .keyDown {
            var length = 0
            var buffer = [UniChar](repeating: 0, count: 64)
            event.keyboardGetUnicodeString(maxStringLength: 64, actualStringLength: &length, unicodeString: &buffer)
            characters = String(decoding: buffer.prefix(length), as: UTF16.self)
        }
        channel.yield(
            Raw(
                type: type, point: event.location,
                target: pid_t(truncatingIfNeeded: event.getIntegerValueField(.eventTargetUnixProcessID)),
                code: event.getIntegerValueField(.keyboardEventKeycode), flags: event.flags, characters: characters,
                secure: type == .keyDown && IsSecureEventInputEnabled(), time: .now))
    }

    @MainActor func stop() {
        channel.finish()
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
    }

    // 控件可能在点击后立刻变化，我在事件到达时马上辨认它的名称。
    @concurrent static func describe(_ raw: Raw, ms: Int) async -> InputSample? {
        let app = NSRunningApplication(processIdentifier: raw.target)?.localizedName ?? ""
        switch raw.type {
        case .scrollWheel: return .init(action: .scroll, app: app, ms: ms)
        case .leftMouseDragged: return .init(action: .drag, app: app, ms: ms)
        case .leftMouseDown, .rightMouseDown:
            return .init(
                action: raw.type == .rightMouseDown ? .right : .down, app: app,
                target: label(at: raw.point, in: raw.target), ms: ms)
        case .keyDown:
            guard let action = KeyName.parse(code: raw.code, flags: raw.flags, characters: raw.characters) else {
                return nil
            }
            var secure = false
            if case .text = action { secure = raw.secure || protected(raw.target) }
            return .init(action: action, app: app, secure: secure, ms: ms)
        default: return nil
        }
    }

    private static func protected(_ pid: pid_t) -> Bool {
        let app = AXNode(AXUIElementCreateApplication(pid), [kAXFocusedUIElementAttribute])
        guard let focused = app[kAXFocusedUIElementAttribute], CFGetTypeID(focused) == AXUIElementGetTypeID() else {
            return false
        }
        return AXNode(unsafeDowncast(focused, to: AXUIElement.self), [kAXSubroleAttribute]).string(kAXSubroleAttribute)
            == kAXSecureTextFieldSubrole
    }

    private static func label(at point: CGPoint, in pid: pid_t) -> String {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.2)
        var hit: AXUIElement?
        if AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit) == .success, let name = name(of: hit)
        {
            return name
        }
        // 菜单栏和系统浮层不属于事件的目标进程，再从整个屏幕找一次。
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.2)
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success else { return "" }
        return name(of: hit) ?? ""
    }

    private static func name(of hit: AXUIElement?) -> String? {
        var element = hit
        for _ in 0..<3 {
            guard let current = element else { break }
            let node = AXNode(
                current,
                [
                    kAXRoleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute, kAXParentAttribute,
                    kAXValueAttribute,
                ])
            var names = [node.string(kAXTitleAttribute), node.string(kAXDescriptionAttribute)]
            if node.role == kAXStaticTextRole { names.append(node.string(kAXValueAttribute)) }
            names.append(node.string(kAXHelpAttribute))
            if let name = names.compactMap({ $0?.trimmingCharacters(in: .whitespacesAndNewlines) }).first(where: {
                !$0.isEmpty
            }) {
                return String(name.prefix(60))
            }
            guard let parent = node[kAXParentAttribute], CFGetTypeID(parent) == AXUIElementGetTypeID(),
                ![kAXWindowRole, kAXApplicationRole].contains(node.role ?? "")
            else { break }
            element = unsafeDowncast(parent, to: AXUIElement.self)
        }
        return nil
    }

    /// 任务结束时读取目标窗口上的文字，用来核对结果。输入框和文档正文不读取。
    @concurrent static func visibleText(of pid: pid_t) async -> String {
        let app = AXNode(AXUIElementCreateApplication(pid), [kAXFocusedWindowAttribute])
        guard let window = app[kAXFocusedWindowAttribute], CFGetTypeID(window) == AXUIElementGetTypeID() else { return "" }
        var stack = [unsafeDowncast(window, to: AXUIElement.self)]
        var lines: [String] = []
        var visited = 0
        let deadline = ContinuousClock.now + .milliseconds(700)
        while let element = stack.popLast(), visited < 260, lines.count < 40, ContinuousClock.now < deadline {
            visited += 1
            let node = AXNode(element, [kAXRoleAttribute, kAXValueAttribute, kAXChildrenAttribute, "AXHidden"])
            if node.hidden { continue }
            if node.role == kAXStaticTextRole, let text = node.string(kAXValueAttribute) {
                let clean = text.filter { !$0.unicodeScalars.contains { $0.properties.generalCategory == .format } }
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty { lines.append(String(clean.prefix(160))) }
            }
            stack.append(contentsOf: node.children.reversed())
        }
        return String(lines.joined(separator: "\n").prefix(800))
    }
}
