import AppKit
import SayGoCore

/// 菜单栏用系统菜单，材质、深浅色和键盘操作都交给系统。
@MainActor
enum TrayMenu {
    struct Actions {
        var open: (Page) -> Void
        var updates: () -> Void
        var quit: () -> Void
    }

    static func fill(_ menu: NSMenu, studio: Studio, actions: Actions) {
        let t = studio.t
        menu.removeAllItems()
        menu.autoenablesItems = false

        let state = NSMenuItem(title: t(studio.phase.label), action: nil, keyEquivalent: "")
        state.image = symbol(studio.listening ? "waveform" : "waveform.slash")
        state.subtitle = summary(studio)
        state.isEnabled = false
        menu.addItem(state)

        let listen = Item(t(listenTitle(studio)), symbol: studio.listening ? "stop.circle" : "mic") {
            if !studio.canListen && !studio.listening { return actions.open(.services) }
            if !studio.listening, !studio.missingAccess.isEmpty { return studio.openAccess(studio.missingAccess) }
            studio.toggleListen()
            if studio.banner != nil { actions.open(studio.page) }
        }
        listen.keyEquivalent = "l"
        menu.addItem(listen)
        menu.addItem(.separator())

        let tasks = Item(t("电脑任务"), symbol: "display") { actions.open(.tasks) }
        tasks.subtitle = t(studio.tasks.online ? "本机 MCP 已就绪" : "本机 MCP 已关闭")
        if studio.tasks.approvals > 0 { tasks.badge = NSMenuItemBadge(count: studio.tasks.approvals) }
        menu.addItem(tasks)
        menu.addItem(models(studio, speech: true, actions: actions))
        menu.addItem(models(studio, speech: false, actions: actions))
        menu.addItem(.separator())

        let window = Item(t("打开主窗口"), symbol: "macwindow") { actions.open(.home) }
        window.keyEquivalent = "0"
        menu.addItem(window)
        let settings = Item(t("偏好设置"), symbol: "gearshape") { actions.open(.preferences) }
        settings.keyEquivalent = ","
        menu.addItem(settings)
        menu.addItem(Item(t("检查更新…"), symbol: "arrow.triangle.2.circlepath", run: actions.updates))
        menu.addItem(.separator())
        let quit = Item(t("退出 SayGo"), symbol: "power", run: actions.quit)
        quit.keyEquivalent = "q"
        menu.addItem(quit)
    }

    static func listenTitle(_ studio: Studio) -> String {
        studio.listening
            ? "停止监听" : !studio.canListen ? "选择模型" : studio.missingAccess.isEmpty ? "开始监听" : "开始授权"
    }

    /// 横幅优先，其次是刚听到的话，最后才是声音会发到哪里。
    static func summary(_ studio: Studio) -> String {
        let t = studio.t
        let text =
            if let banner = studio.banner { t(banner) } else if !studio.transcript.isEmpty { studio.transcript } else {
                studio.activity.first.map { t($0.title) + " · " + $0.text } ?? studio.processingSummary
            }
        let line = text.replacingOccurrences(of: "\n", with: " · ")
        return line.count > 42 ? String(line.prefix(41)) + "…" : line
    }

    private static func models(_ studio: Studio, speech: Bool, actions: Actions) -> NSMenuItem {
        let t = studio.t
        let profile = speech ? studio.preferences.voiceProfile : studio.selectedModel
        let item = NSMenuItem(title: t(speech ? "语音识别" : "指令判断"), action: nil, keyEquivalent: "")
        item.image = symbol(speech ? "waveform.badge.mic" : "text.bubble")
        item.subtitle = studio.linked.contains(profile.service) ? profile.display(t) : t("待配置")
        let list = ChoiceList.engines(studio: studio, speech: speech)
        let sub = NSMenu()
        sub.autoenablesItems = false
        // 监听时换模型会打断当前会话，所以只看不改。
        let locked = studio.listening || studio.anyCheck || studio.lab.busy
        for row in list.rows {
            let choice = Item(row.label, symbol: nil) {
                let fields = row.id.split(separator: "/", maxSplits: 1)
                guard fields.count == 2, let service = Service(rawValue: String(fields[0])) else { return }
                studio.selectModel(service, String(fields[1]))
            }
            choice.subtitle = row.detail
            choice.state = row.id == list.selected ? .on : .off
            choice.isEnabled = !locked && row.enabled
            sub.addItem(choice)
        }
        if !list.rows.isEmpty { sub.addItem(.separator()) }
        sub.addItem(Item(t("服务设置"), symbol: nil) { actions.open(.services) })
        item.submenu = sub
        return item
    }

    nonisolated private static func symbol(_ name: String) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)
    }

    @MainActor final class Item: NSMenuItem {
        private let run: () -> Void
        init(_ title: String, symbol name: String?, run: @escaping () -> Void) {
            self.run = run
            super.init(title: title, action: #selector(fire), keyEquivalent: "")
            target = self
            if let name { image = TrayMenu.symbol(name) }
        }
        @available(*, unavailable) required init(coder: NSCoder) { fatalError() }
        @objc private func fire() { run() }
    }
}
