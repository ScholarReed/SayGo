import CoreGraphics
import Foundation

struct TaskStep: Sendable, Equatable, Identifiable {
    enum Kind: String, Sendable {
        case open, click, rightClick, drag, scroll, type, key
    }

    let id: Int
    var revision: Int
    var ms: Int
    var kind: Kind
    var app: String
    var target = ""
    var text = ""
    var count = 1
    var hidden = false
    var frame: Int?

    var icon: String {
        switch kind {
        case .open: "app-window"
        case .click, .rightClick: "mouse-pointer-click"
        case .drag: "move"
        case .scroll: "mouse"
        case .type: hidden ? "lock-keyhole" : "keyboard"
        case .key: "command"
        }
    }

    /// 列表里连续在同一个应用操作时，只写动作，省下的宽度留给控件名称。
    func brief(_ t: Words, after previous: TaskStep?) -> String {
        guard kind != .open, previous?.app == app, !app.isEmpty else { return summary(t) }
        let full = summary(t)
        return t.english
            ? full.replacingOccurrences(of: " in \(app)", with: "", options: [.backwards, .anchored])
            : String(full.dropFirst("\(app) · ".count))
    }

    func summary(_ t: Words) -> String {
        func quoted(_ value: String) -> String { t.english ? "“\(value)”" : "「\(value)」" }
        let place = app.isEmpty ? "" : t.english ? " in \(app)" : "\(app) · "
        let times = count > 1 ? " × \(count)" : ""
        let action: String
        switch kind {
        case .open: return t("切换到") + (t.english ? " " : "") + app
        case .click: action = t("点击") + (target.isEmpty ? "" : (t.english ? " " : "") + quoted(target)) + times
        case .rightClick: action = t("右键点击") + (target.isEmpty ? "" : (t.english ? " " : "") + quoted(target)) + times
        case .drag: action = t("拖动") + (target.isEmpty ? "" : (t.english ? " " : "") + quoted(target))
        case .scroll: action = t("滚动页面")
        case .type:
            action = hidden ? t("输入了受保护的内容") : t("输入") + (t.english ? " " : "") + quoted(text)
        case .key: action = t("按下") + " " + text + times
        }
        return t.english ? action + place : place + action
    }
}

struct InputSample: Sendable {
    enum Action: Sendable, Equatable {
        case down, right, drag, scroll
        case text(String)
        case key(String)
    }
    var action: Action
    var app: String
    var target = ""
    var secure = false
    var ms: Int
}

/// 把零散的输入事件合并成一步步可读的操作。
struct StepRecorder {
    static let limit = 400
    private(set) var steps: [TaskStep] = []
    private(set) var revision = 0
    private var nextID = 1

    mutating func bump() -> Int {
        revision += 1
        return revision
    }

    private mutating func append(_ step: (Int, Int) -> TaskStep) -> Int {
        steps.append(step(nextID, bump()))
        nextID += 1
        if steps.count > Self.limit { steps.removeFirst(steps.count - Self.limit) }
        return nextID - 1
    }

    private mutating func revise(_ change: (inout TaskStep) -> Void) -> Int {
        let mark = bump()
        let index = steps.count - 1
        change(&steps[index])
        steps[index].revision = mark
        return steps[index].id
    }

    mutating func opened(_ app: String, ms: Int) -> Int? {
        guard !app.isEmpty, steps.last(where: { $0.kind == .open })?.app != app else { return nil }
        return append { .init(id: $0, revision: $1, ms: ms, kind: .open, app: app) }
    }

    mutating func record(_ input: InputSample) -> Int {
        let last = steps.last
        let near = last.map { $0.app == input.app && input.ms - $0.ms < 4000 } ?? false
        switch input.action {
        case .text(let text):
            if near, last?.kind == .type, last?.hidden == input.secure {
                return revise {
                    $0.count += 1
                    $0.ms = input.ms
                    if !input.secure { $0.text = String(($0.text + text).prefix(500)) }
                }
            }
            return append {
                .init(
                    id: $0, revision: $1, ms: input.ms, kind: .type, app: input.app,
                    text: input.secure ? "" : String(text.prefix(500)), hidden: input.secure)
            }
        case .key(let name):
            if near, last?.kind == .key, last?.text == name {
                return revise {
                    $0.count += 1
                    $0.ms = input.ms
                }
            }
            return append { .init(id: $0, revision: $1, ms: input.ms, kind: .key, app: input.app, text: name) }
        case .scroll:
            if near, last?.kind == .scroll { return revise { $0.ms = input.ms } }
            return append { .init(id: $0, revision: $1, ms: input.ms, kind: .scroll, app: input.app) }
        case .drag:
            // 拖动前一定先有按下事件，我把刚记下的点击改成拖动。
            if near, last?.kind == .drag { return revise { $0.ms = input.ms } }
            if near, last?.kind == .click, last?.count == 1 { return revise { $0.kind = .drag } }
            return append { .init(id: $0, revision: $1, ms: input.ms, kind: .drag, app: input.app, target: input.target) }
        case .down, .right:
            let kind: TaskStep.Kind = input.action == .right ? .rightClick : .click
            if near, last?.kind == kind, last?.target == input.target, let last, input.ms - last.ms < 450 {
                return revise {
                    $0.count += 1
                    $0.ms = input.ms
                }
            }
            return append {
                .init(id: $0, revision: $1, ms: input.ms, kind: kind, app: input.app, target: input.target)
            }
        }
    }

    mutating func attach(frame: Int, to id: Int) {
        guard let index = steps.lastIndex(where: { $0.id == id }) else { return }
        steps[index].frame = frame
    }
}

enum KeyName {
    private static let special: [Int64: String] = [
        36: "Return", 76: "Enter", 48: "Tab", 49: "Space", 51: "Delete", 53: "Esc", 117: "Forward Delete",
        115: "Home", 119: "End", 116: "Page Up", 121: "Page Down", 123: "←", 124: "→", 125: "↓", 126: "↑",
    ]

    /// 返回按键动作。普通文字归为输入，组合键和功能键保留名称。
    static func parse(code: Int64, flags: CGEventFlags, characters: String) -> InputSample.Action? {
        let shortcut = !flags.intersection([.maskCommand, .maskControl]).isEmpty
        let name = special[code]
        if !shortcut {
            if code == 49 { return .text(characters.isEmpty ? " " : characters) }
            if let name { return .key(name) }
            let text = characters.filter { !$0.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) } }
            return text.isEmpty ? nil : .text(text)
        }
        var label = ""
        if flags.contains(.maskControl) { label += "⌃" }
        if flags.contains(.maskAlternate) { label += "⌥" }
        if flags.contains(.maskShift) { label += "⇧" }
        if flags.contains(.maskCommand) { label += "⌘" }
        let key = name ?? letters[code] ?? characters.uppercased()
        return key.isEmpty ? nil : .key(label + key)
    }

    private static let letters: [Int64: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V", 11: "B", 12: "Q", 13: "W",
        14: "E", 15: "R", 16: "Y", 17: "T", 31: "O", 32: "U", 34: "I", 35: "P", 37: "L", 38: "J", 40: "K", 45: "N",
        46: "M", 43: ",", 47: ".", 44: "/",
    ]
}
