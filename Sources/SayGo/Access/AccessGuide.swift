import AVFoundation
import AppKit

/// 打开系统设置对应页面，在它的窗口上贴一张浮窗，把 SayGo 拖进列表即可授权。
/// 授好一项后自动接着下一项，全部完成后回到 SayGo。
@MainActor
final class AccessGuide: NSObject {
    enum Side { case inside, below, right, left }
    static let size = NSSize(width: 530, height: 110)

    private let t: Words
    private var queue: [AccessKind]
    private var kind: AccessKind
    private let changed: () -> Void
    private let closed: () -> Void
    private let panel: NSPanel
    private let arrow = GuideArrow()
    private let title = NSTextField(wrappingLabelWithString: "")
    private let chip: DragChip
    private var timer: Timer?
    private var observer: NSObjectProtocol?
    private var side = Side.inside
    private var listed: Bool
    private var finished = false
    private var dragging = false
    private var checking = false
    private var sawSettings = false
    private var lastFrame: NSRect?
    private var lastWindow: CGRect?
    private var started = Date()
    private var stillSince = Date()
    private var lastCheck = Date.distantPast
    private var ticks = 0

    init?(
        _ kinds: [AccessKind], t: Words, app: URL = Bundle.main.bundleURL, changed: @escaping () -> Void,
        closed: @escaping () -> Void
    ) {
        guard let first = kinds.first else { return nil }
        self.t = t
        self.changed = changed
        self.closed = closed
        queue = Array(kinds.dropFirst())
        kind = first
        listed = !first.draggable
        chip = DragChip(url: app, name: "SayGo", draggable: first.draggable, t: t)
        panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered, defer: false)
        super.init()
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.alphaValue = 0
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        buildContent()
        render()
    }

    var contentView: NSView? { panel.contentView }

    private func buildContent() {
        let size = Self.size
        let background = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        background.material = .popover
        background.state = .active
        background.maskImage = Self.roundedMask(radius: 22)
        panel.contentView = background
        let back = GuideBackButton(label: t("回到 SayGo"))
        back.frame = NSRect(x: 18, y: 27, width: 28, height: 28)
        back.target = self
        back.action = #selector(leave)
        background.addSubview(back)
        chip.frame = NSRect(x: 62, y: 20, width: size.width - 74, height: 42)
        chip.onDrag = { [weak self] in self?.setDragging($0) }
        chip.onDropped = { [weak self] in self?.dropped() }
        background.addSubview(chip)
        arrow.frame = NSRect(x: 62, y: 66, width: 38, height: 36)
        arrow.wantsLayer = true
        background.addSubview(arrow)
        title.maximumNumberOfLines = 2
        title.isSelectable = false
        background.addSubview(title)
    }

    // 圆角用遮罩图实现，直接裁图层时窗口阴影仍是方的。
    private static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }

    func start() {
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.updateVisibility() } }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        open()
    }

    private func open() {
        started = Date()
        // 首次使用麦克风时系统会直接询问，同意后不必再去设置里找开关。
        if kind == .microphone, AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            Task {
                let allowed = await AVCaptureDevice.requestAccess(for: .audio)
                if allowed { finish() } else { showSettings() }
            }
            return
        }
        showSettings()
    }

    private func showSettings() {
        guard !finished, let pane = kind.pane else { return }
        NSWorkspace.shared.open(pane)
        nod()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observer = nil
        panel.orderOut(nil)
    }

    @objc private func leave() {
        stop()
        closed()
    }

    private func setTitle(_ text: String) {
        let output = NSMutableAttributedString()
        for (index, part) in text.components(separatedBy: "**").enumerated() {
            let strong = index % 2 == 1
            output.append(
                NSAttributedString(
                    string: part,
                    attributes: [
                        .font: NSFont.systemFont(ofSize: 13, weight: strong ? .medium : .regular),
                        .foregroundColor: strong ? NSColor.labelColor : NSColor.secondaryLabelColor,
                    ]))
        }
        title.attributedStringValue = output
        let width = Self.size.width - 124
        let height = min(36, title.sizeThatFits(NSSize(width: width, height: 100)).height)
        title.frame = NSRect(x: 108, y: 84 - height / 2, width: width, height: height)
    }

    private func render() {
        guard !finished else { return }
        let place: String
        switch side {
        case .inside, .below: (place, arrow.turn) = (t("上面的列表"), 0)
        case .right: (place, arrow.turn) = (t("左边的列表"), 90)
        case .left: (place, arrow.turn) = (t("右边的列表"), -90)
        }
        chip.showsSwitch = listed
        let name = t(kind.title)
        if t.english {
            setTitle(
                listed
                    ? "Turn on **SayGo** in \(place) to allow **\(name)**"
                    : "Drag **SayGo** into \(place) to allow **\(name)**")
        } else {
            setTitle(listed ? "在\(place)里打开 **SayGo** 的开关，允许**\(name)**" : "把 **SayGo** 拖进\(place)，允许**\(name)**")
        }
    }

    private func nod() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let layer = arrow.layer else { return }
        layer.removeAnimation(forKey: "nod")
        let sideways = side == .right || side == .left
        let move = CABasicAnimation(keyPath: sideways ? "transform.translation.x" : "transform.translation.y")
        move.fromValue = 0
        move.toValue = side == .right ? -3 : 3
        move.duration = 0.6
        move.autoreverses = true
        move.repeatCount = .infinity
        move.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(move, forKey: "nod")
    }

    private func setDragging(_ active: Bool) {
        dragging = active
        // 浮窗压着列表一角，拖动时让出鼠标，松手位置在它下面也能放进去。
        panel.ignoresMouseEvents = active
        fade(to: active ? 0.35 : 1)
    }

    private func fade(to alpha: CGFloat) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            panel.animator().alphaValue = alpha
        }
    }

    private func dropped() {
        guard !finished, !listed else { return }
        listed = true
        stillSince = Date()
        lastCheck = .distantPast
        render()
        if let lastWindow { place(near: lastWindow) }
    }

    private func tick() {
        if Date().timeIntervalSince(started) > 900 { return leave() }
        ticks += 1
        // 设置窗口静止后降低查询频率，移动时立即恢复。
        if lastWindow == nil || Date().timeIntervalSince(stillSince) < 1 || ticks % 6 == 0 {
            let window = SettingsWindow.find()
            if window != lastWindow {
                lastWindow = window
                stillSince = Date()
            }
            if let window {
                sawSettings = true
                place(near: window)
            } else if sawSettings, !finished,
                NSRunningApplication.runningApplications(withBundleIdentifier: SettingsWindow.bundleID).isEmpty
            {
                return leave()
            }
            updateVisibility()
        }
        if !finished, !checking, Date().timeIntervalSince(lastCheck) > 1.2 { check() }
    }

    private func check() {
        checking = true
        lastCheck = Date()
        let kind = kind
        Task {
            let granted = await kind.grantedNow()
            checking = false
            if granted && kind == self.kind { finish() }
        }
    }

    /// 要拖动时压在窗口右下角，离列表最近。只剩开关时移到窗口外，避免盖住刚加进去的那一行。
    static func placement(window: NSRect, visible: NSRect, listed: Bool) -> (NSPoint, Side) {
        var origin = NSPoint(x: window.maxX - size.width - 10, y: window.minY + 10)
        var side = Side.inside
        if listed {
            if window.minY - 10 - size.height >= visible.minY + 6 {
                (origin, side) = (NSPoint(x: window.maxX - size.width, y: window.minY - 10 - size.height), .below)
            } else if window.maxX + 10 + size.width <= visible.maxX {
                (origin, side) = (NSPoint(x: window.maxX + 10, y: window.minY + 72), .right)
            } else if window.minX - 10 - size.width >= visible.minX {
                (origin, side) = (NSPoint(x: window.minX - 10 - size.width, y: window.minY + 72), .left)
            }
        }
        origin.x = min(max(origin.x, visible.minX + 6), visible.maxX - size.width - 6)
        origin.y = min(max(origin.y, visible.minY + 6), visible.maxY - size.height - 6)
        return (origin, side)
    }

    private func place(near window: CGRect) {
        let top = NSScreen.screens.first?.frame.height ?? 0
        let rect = NSRect(x: window.minX, y: top - window.maxY, width: window.width, height: window.height)
        guard
            let screen = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: rect.midX, y: rect.midY)) })
                ?? NSScreen.main
        else { return }
        let (origin, next) = Self.placement(window: rect, visible: screen.visibleFrame, listed: listed)
        let moved = next != side
        if moved {
            side = next
            render()
            nod()
        }
        let frame = NSRect(origin: origin, size: Self.size)
        if let lastFrame, abs(lastFrame.minX - frame.minX) < 0.5, abs(lastFrame.minY - frame.minY) < 0.5 { return }
        let first = lastFrame == nil
        lastFrame = frame
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if first {
            panel.setFrame(frame.offsetBy(dx: 0, dy: still ? 0 : -14), display: false)
            panel.orderFrontRegardless()
        }
        guard first || (moved && !still) else {
            if !dragging { panel.setFrameOrigin(origin) }
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = still ? 0 : 0.32
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
            panel.animator().setFrame(frame, display: true)
            panel.animator().alphaValue = 1
        }
    }

    private func updateVisibility() {
        guard lastFrame != nil, !dragging else { return }
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let target: CGFloat = finished || (lastWindow != nil && front == SettingsWindow.bundleID) ? 1 : 0
        guard abs(panel.alphaValue - target) > 0.01 else { return }
        if target == 1 { panel.orderFrontRegardless() }
        panel.ignoresMouseEvents = target == 0
        fade(to: target)
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        changed()
        arrow.layer?.removeAllAnimations()
        arrow.granted = true
        chip.draggable = false
        chip.showsSwitch = true
        let name = t(kind.title)
        let next = queue.first { !$0.granted }
        setTitle(
            t.english
                ? "**\(name) is allowed**" + (next.map { ", next: \(t($0.title))" } ?? "")
                : "**\(name)已经授权好了**" + (next.map { "，接着授权\(t($0.title))" } ?? ""))
        Task {
            try? await Task.sleep(for: .milliseconds(1300))
            guard timer != nil || observer != nil else { return }
            if let next { advance(to: next) } else { leave() }
        }
    }

    private func advance(to next: AccessKind) {
        queue.removeAll { $0 == next || $0.granted }
        kind = next
        finished = false
        listed = !next.draggable
        arrow.granted = false
        chip.draggable = next.draggable
        render()
        open()
    }
}
