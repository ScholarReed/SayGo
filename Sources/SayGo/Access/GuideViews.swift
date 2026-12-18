import AppKit

/// 可以直接拖进系统设置列表的应用条，外观接近列表里的一行。
final class DragChip: NSView, NSDraggingSource {
    private let url: URL
    private let name: String
    private let t: Words
    private let icon: NSImage
    private var pressed: NSEvent?
    private var hovering = false { didSet { needsDisplay = true } }
    private var lifted = false { didSet { needsDisplay = true } }
    var draggable: Bool { didSet { refresh() } }
    /// 画一个打开的开关，提示接下来要拨哪里。
    var showsSwitch = false { didSet { needsDisplay = true } }
    var onDrag: ((Bool) -> Void)?
    var onDropped: (() -> Void)?

    init(url: URL, name: String, draggable: Bool, t: Words) {
        self.url = url
        self.name = name
        self.draggable = draggable
        self.t = t
        icon = NSWorkspace.shared.icon(forFile: url.path)
        icon.size = NSSize(width: 64, height: 64)
        super.init(frame: .zero)
        addTrackingArea(
            NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityRole(.button)
        refresh()
    }

    required init?(coder: NSCoder) { nil }

    private func refresh() {
        toolTip = t(draggable ? "拖到列表里。单击在访达中显示。" : "单击在访达中显示。")
        setAccessibilityLabel(name + " · " + (toolTip ?? ""))
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: draggable ? .openHand : .arrow) }
    override func accessibilityPerformPress() -> Bool {
        reveal()
        return true
    }

    private var iconFrame: NSRect { NSRect(x: 8, y: (bounds.height - 28) / 2, width: 28, height: 28) }

    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let box = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 9, yRadius: 9)
        if lifted {
            box.setLineDash([4, 3], count: 2, phase: 0)
            NSColor.labelColor.withAlphaComponent(0.35).setStroke()
            box.stroke()
            return
        }
        NSColor(white: 1, alpha: dark ? (hovering && draggable ? 0.16 : 0.1) : 0.92).setFill()
        box.fill()
        (hovering && draggable ? NSColor.controlAccentColor : NSColor.labelColor.withAlphaComponent(0.12)).setStroke()
        box.stroke()
        icon.draw(in: iconFrame)
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        name.draw(
            in: NSRect(x: 44, y: bounds.midY - 9, width: bounds.width - 100, height: 18),
            withAttributes: [
                .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.labelColor, .paragraphStyle: style,
            ])
        guard showsSwitch else { return }
        let track = NSRect(x: bounds.maxX - 48, y: bounds.midY - 8, width: 36, height: 16)
        NSColor.controlAccentColor.setFill()
        NSBezierPath(roundedRect: track, xRadius: 8, yRadius: 8).fill()
        NSColor.white.setFill()
        let knob = NSRect(x: track.maxX - 22, y: track.minY + 1.5, width: 20.5, height: 13)
        NSBezierPath(roundedRect: knob, xRadius: 6.5, yRadius: 6.5).fill()
    }

    override func mouseDown(with event: NSEvent) { pressed = event }

    override func mouseDragged(with event: NSEvent) {
        guard draggable, let down = pressed else { return }
        let from = down.locationInWindow
        let to = event.locationInWindow
        guard hypot(to.x - from.x, to.y - from.y) > 3 else { return }
        pressed = nil
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        item.setDraggingFrame(iconFrame.insetBy(dx: -6, dy: -6), contents: icon)
        beginDraggingSession(with: [item], event: down, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        if pressed != nil { reveal() }
        pressed = nil
    }

    private func reveal() { NSWorkspace.shared.activateFileViewerSelecting([url]) }

    func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
        lifted = true
        onDrag?(true)
    }

    func draggingSession(_ session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation) {
        lifted = false
        onDrag?(false)
        if !operation.isEmpty, SettingsWindow.isFrontmost(at: point) { onDropped?() }
    }

    // 系统设置按链接或通用方式接收。我不允许移动，避免误拖到访达时把应用挪走。
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext)
        -> NSDragOperation
    {
        context == .outsideApplication ? [.copy, .link, .generic] : []
    }
}

/// 指向列表的箭头，授权完成后换成对勾。
final class GuideArrow: NSView {
    var turn: CGFloat = 0 { didSet { needsDisplay = true } }
    var granted = false { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        if granted {
            let look = NSImage.SymbolConfiguration(pointSize: 24, weight: .semibold)
                .applying(.init(paletteColors: [.white, .systemGreen]))
            guard
                let mark = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)?
                    .withSymbolConfiguration(look)
            else { return }
            let size = mark.size
            mark.draw(
                in: NSRect(
                    x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2, width: size.width, height: size.height
                ))
            return
        }
        let path = NSBezierPath()
        let points: [(CGFloat, CGFloat)] = [(0, 13), (12, 1), (5.5, 1), (5.5, -12), (-5.5, -12), (-5.5, 1), (-12, 1)]
        for (index, point) in points.enumerated() {
            let spot = NSPoint(x: point.0, y: point.1)
            if index == 0 { path.move(to: spot) } else { path.line(to: spot) }
        }
        path.close()
        path.lineJoinStyle = .round
        var transform = AffineTransform(translationByX: bounds.midX, byY: bounds.midY)
        transform.rotate(byDegrees: turn)
        path.transform(using: transform)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.22)
        shadow.shadowBlurRadius = 3
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.set()
        NSColor.white.setStroke()
        path.lineWidth = 5
        path.stroke()
        NSGraphicsContext.restoreGraphicsState()
        NSColor.controlAccentColor.setFill()
        path.fill()
    }
}

final class GuideBackButton: NSButton {
    private var hovering = false { didSet { needsDisplay = true } }

    init(label: String) {
        super.init(frame: .zero)
        isBordered = false
        title = ""
        toolTip = label
        setAccessibilityLabel(label)
        addTrackingArea(
            NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.labelColor.withAlphaComponent(isHighlighted ? 0.2 : hovering ? 0.14 : 0.08).setFill()
        NSBezierPath(ovalIn: bounds).fill()
        let mark = NSBezierPath()
        mark.move(to: NSPoint(x: bounds.midX + 2, y: bounds.midY + 5))
        mark.line(to: NSPoint(x: bounds.midX - 3, y: bounds.midY))
        mark.line(to: NSPoint(x: bounds.midX + 2, y: bounds.midY - 5))
        mark.lineWidth = 1.8
        mark.lineCapStyle = .round
        mark.lineJoinStyle = .round
        NSColor.labelColor.setStroke()
        mark.stroke()
    }
}

enum SettingsWindow {
    static let bundleID = "com.apple.systempreferences"

    private static func list() -> [[String: Any]] {
        CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    }

    private static func frame(_ row: [String: Any]) -> CGRect? {
        guard row[kCGWindowLayer as String] as? Int == 0, let box = row[kCGWindowBounds as String] as? NSDictionary else {
            return nil
        }
        return CGRect(dictionaryRepresentation: box as CFDictionary)
    }

    /// 系统设置主窗口的位置，坐标原点在屏幕左上角。
    static func find() -> CGRect? {
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.processIdentifier
        else { return nil }
        return list().filter { $0[kCGWindowOwnerPID as String] as? pid_t == pid }.compactMap(frame)
            .filter { $0.width > 300 && $0.height > 200 }
            .max { $0.width * $0.height < $1.width * $1.height }
    }

    /// 松手位置最上层的窗口是不是系统设置。
    @MainActor static func isFrontmost(at point: NSPoint) -> Bool {
        let top = NSScreen.screens.first?.frame.height ?? 0
        let spot = CGPoint(x: point.x, y: top - point.y)
        guard let row = list().first(where: { frame($0)?.contains(spot) == true }),
            let pid = row[kCGWindowOwnerPID as String] as? pid_t
        else { return false }
        return NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == bundleID
    }
}
