import Foundation
import SayGoCore
import SwiftUI

/// 任务页的一行。语音记录和它触发的电脑操作合并成同一项。
@MainActor
struct Activity: @MainActor Identifiable {
    let id: UUID
    let entry: Entry?
    let ticket: Ticket?

    init(entry: Entry, ticket: Ticket?) {
        id = ticket?.id ?? entry.id
        self.entry = entry
        self.ticket = ticket
    }

    init(ticket: Ticket) {
        id = ticket.id
        entry = nil
        self.ticket = ticket
    }

    var time: Date { ticket?.created ?? entry?.time ?? .distantPast }
    var client: String { ticket?.input.client ?? "voice" }
    var text: String { entry?.text ?? ticket?.input.instruction ?? "" }
    var ignored: Bool { entry?.outcome == .skip }
    var running: Bool { ticket.map { $0.live || (!$0.stage.terminal && $0.stage != .approval) } ?? false }

    var title: String {
        if let ticket {
            if ticket.live && ticket.stage.terminal && ticket.ending == nil { return TaskStage.running.title }
            return ticket.statusTitle
        }
        return entry?.outcome.title ?? ""
    }

    var detail: String {
        if running, let ticket { return ticket.events.last?.message ?? "" }
        return ticket?.outcome?.detail ?? entry?.detail ?? ticket?.events.last?.message ?? ""
    }

    /// 需要使用者处理或核对的任务。
    var attention: Bool {
        if let ticket { return [.approval, .unverified].contains(ticket.outcome?.stage ?? ticket.stage) && !running }
        return entry.map { [.uncertain, .unsent].contains($0.outcome) } ?? false
    }

    func tint(_ c: Palette) -> Color {
        guard let ticket else { return entry?.outcome.tint(c) ?? c.hint }
        if running { return c.accent }
        switch ticket.outcome?.stage ?? ticket.stage {
        case .failed: return c.danger
        case .verified, .completed, .delivered: return c.success
        case .unverified, .approval: return c.warning
        case .cancelled, .preview, .draft: return c.hint
        default: return c.accent
        }
    }

    var icon: String {
        guard let ticket else { return entry?.outcome.icon ?? "mail-open" }
        switch ticket.outcome?.stage ?? ticket.stage {
        case .failed: return "triangle-alert"
        case .verified, .completed: return "circle-check"
        case .unverified: return "circle-help"
        case .approval: return "shield-check"
        case .draft: return "pen-line"
        case .preview: return "clipboard-check"
        case .cancelled: return "x"
        default: return "monitor-play"
        }
    }

    /// 可以带回新建任务重新编辑的指令。
    var retry: (String, Delivery)? {
        if let command = entry?.retryCommand, let mode = entry?.retryMode { return (command, mode) }
        guard let ticket, ticket.stage.terminal, ticket.safeToRetry else { return nil }
        return (ticket.input.instruction, ticket.input.mode)
    }
}

enum TaskFilter: String, CaseIterable {
    case all, running, attention, done
    var title: String {
        switch self {
        case .all: "全部任务"
        case .running: "进行中"
        case .attention: "需要处理"
        case .done: "已完成"
        }
    }
    @MainActor func matches(_ item: Activity) -> Bool {
        switch self {
        case .all: true
        case .running: item.running
        case .attention: item.attention
        case .done: item.ticket.map { [.completed, .verified].contains($0.outcome?.stage ?? $0.stage) } ?? false
        }
    }
}

extension Studio {
    /// 语音记录和工具任务按时间合并，首页用它显示最近一次。
    var activity: [Activity] {
        let linked = Set(records.compactMap(\.ticket))
        let known = Dictionary(tasks.tickets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let spoken = records.map { entry in Activity(entry: entry, ticket: entry.ticket.flatMap { known[$0] }) }
        let others = tasks.tickets.filter { !linked.contains($0.id) }.map { Activity(ticket: $0) }
        return (spoken + others).sorted { $0.time > $1.time }
    }

    /// 电脑任务页只列真正交接过的任务，闲聊留在最近记录。
    var operations: [Activity] { activity.filter { $0.ticket != nil } }

    var visibleOperations: [Activity] {
        let words = taskSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        return operations.filter {
            taskFilter.matches($0) && (words.isEmpty || $0.text.localizedCaseInsensitiveContains(words))
        }
    }

    var visibleRecords: [Entry] {
        let words = historySearch.trimmingCharacters(in: .whitespacesAndNewlines)
        return records.filter {
            (filter == nil || filter == $0.outcome) && (words.isEmpty || $0.text.localizedCaseInsensitiveContains(words))
        }
    }

    func open(_ item: Activity) {
        if let ticket = item.ticket {
            taskFilter = .all
            taskSearch = ""
            tasks.selected = ticket.id
            go(.tasks)
        } else if let entry = item.entry {
            filter = nil
            historySearch = ""
            chosenRecord = entry.id
            go(.history)
        }
    }

    func ticket(for entry: Entry) -> Ticket? { entry.ticket.flatMap { id in tasks.tickets.first { $0.id == id } } }
}

struct ClientIcon: View {
    let client: String
    var size: CGFloat = 18
    var body: some View {
        switch client {
        case "codex": Glyph("vendor-codex", size: size)
        case "claude-code": Glyph("vendor-claudecode", size: size)
        case "workbench": Glyph("monitor-play", size: size)
        case "cli": Glyph("terminal", size: size)
        case "voice": Glyph("audio-lines", size: size)
        case "app": Glyph("pen-line", size: size)
        default: Glyph("plug", size: size)
        }
    }

    static func name(_ value: String, t: Words) -> String {
        switch value {
        case "codex": "Codex"
        case "claude-code": "Claude Code"
        case "workbench": "Workbench"
        case "cli": t("命令行")
        case "voice": t("语音")
        case "app": t("手动")
        default: t("其他客户端")
        }
    }
}
