import AppKit
import SayGoCore
import SwiftUI

@main
struct SayGoApp {
    @MainActor static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        if args.first == "--self-check" {
            Task {
                let code = await DistributionCheck.run(file: args.dropFirst().first)
                await OfflineSpeech.shared.release()
                exit(code)
            }
            RunLoop.main.run()
            return
        }
        if args.first == "--access", let kind = args.dropFirst().first.flatMap(AccessKind.init(rawValue:)) {
            exit(kind.granted ? 0 : 1)
        }
        if args.first == "--access-guide" {
            // 单独查看授权浮窗，供开发时核对位置和文案。
            let kinds = args.dropFirst().compactMap(AccessKind.init(rawValue:))
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            let guide = AccessGuide(kinds, t: Words(english: false), changed: {}, closed: { exit(0) })
            guide?.start()
            withExtendedLifetime(guide) { app.run() }
            return
        }
        if args.first == "--speed-check", let file = args.dropFirst().first {
            Task {
                let code = await SpeedCheck.run(file: file)
                await OfflineSpeech.shared.release()
                exit(code)
            }
            RunLoop.main.run()
            return
        }
        if args.first == "--import-profiles" {
            guard
                NSRunningApplication.runningApplications(withBundleIdentifier: "com.saygo.mac")
                    .allSatisfy({ $0.processIdentifier == ProcessInfo.processInfo.processIdentifier })
            else {
                print("SayGo is already open.")
                exit(4)
            }
            Task { exit(await SetupCommand.configure(files: Array(args.dropFirst()))) }
            RunLoop.main.run()
            return
        }
        // 始终使用浮动滚动条，内容长短变化时页面宽度不变。
        UserDefaults.standard.set("WhenScrolling", forKey: "AppleShowScrollBars")
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(delegate.dockVisible ? .regular : .accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private let studio = Studio(storage: .standard)
    private let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var window: NSWindow?
    private let trayMenu = NSMenu()
    private var wakeResume = false
    var dockVisible: Bool { studio.showInDock }

    func applicationDidFinishLaunching(_ notification: Notification) {
        trayMenu.delegate = self
        status.menu = trayMenu
        studio.updateDock = { [weak self] visible in
            guard NSApp.setActivationPolicy(visible ? .regular : .accessory) else {
                self?.studio.banner = "Dock 显示方式切换失败，请重新打开 SayGo。"
                return
            }
            if self?.window?.isVisible == true { NSApp.activate() }
        }
        studio.updateMenu = { [weak self] in
            self?.setupMenu()
            self?.updateTray()
        }
        studio.updateStatus = { [weak self] in self?.updateTray() }
        updateTray()
        setupMenu()
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(sleeping), name: NSWorkspace.willSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(waking), name: NSWorkspace.didWakeNotification, object: nil)
        center.addObserver(
            self, selector: #selector(sleeping), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        center.addObserver(
            self, selector: #selector(waking), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        studio.tasks.wakeInText = { [weak self] in self?.studio.preferences.textOnWake ?? true }
        studio.tasks.observer = { [weak self] ticket, order in
            LiveObserver(ticket, order: order) {
                guard let tasks = self?.studio.tasks else { return false }
                return tasks.liveScreen && tasks.screenAllowed
            }
        }
        studio.tasks.statusChanged = { [weak self] in self?.updateTray() }
        studio.tasks.review = { [weak self] ticket in
            guard let self, studio.editor == nil, window?.attachedSheet == nil else { return }
            studio.tasks.selected = ticket.id
            show(.tasks)
        }
        studio.returnToApp = { [weak self] in
            guard let self else { return }
            show(studio.page)
        }
        studio.tasks.configure(studio.tasks.policy)
        studio.updates.busy = { [weak self] in
            guard let studio = self?.studio else { return true }
            return studio.listening || studio.tasks.pending > 0 || studio.models.busy || studio.editor != nil
                || studio.lab.busy
        }
        studio.updates.start(.standard)
        studio.permissions()
        let login =
            NSAppleEventManager.shared().currentAppleEvent?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue
            == keyAELaunchedAsLogInItem
        if !login { show(.home) }
        Task {
            await studio.setup()
            studio.initComplete = true
            if !login && studio.preferences.voice == .offlineSpeech {
                Task(priority: .utility) { await OfflineSpeech.shared.prepareRuntime() }
            }
            if studio.preferences.startOnLaunch && studio.canListen && studio.microphone
                && (studio.preferences.delivery == .preview || studio.accessibility)
            {
                studio.toggleListen()
            }
            await studio.refreshDevices()
        }
    }

    private func setupMenu() {
        let t = studio.t
        let menu = NSMenu()
        let root = NSMenuItem()
        menu.addItem(root)
        let system = NSMenu()
        root.submenu = system
        system.addItem(withTitle: t("打开主窗口"), action: #selector(openMain), keyEquivalent: "0").target = self
        system.addItem(withTitle: t("电脑任务"), action: #selector(openTasks), keyEquivalent: "").target = self
        system.addItem(withTitle: t("检查更新…"), action: #selector(checkUpdates), keyEquivalent: "").target = self
        system.addItem(withTitle: t("偏好设置"), action: #selector(openSettings), keyEquivalent: ",").target = self
        system.addItem(withTitle: t("关闭窗口"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        system.addItem(.separator())
        system.addItem(withTitle: t("退出"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let editRoot = NSMenuItem()
        menu.addItem(editRoot)
        let edit = NSMenu(title: t("编辑"))
        editRoot.submenu = edit
        for (title, action, shortcut) in [
            ("撤销", "undo:", "z"), ("重做", "redo:", "Z"), ("剪切", "cut:", "x"),
            ("复制", "copy:", "c"), ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a"),
        ] {
            edit.addItem(withTitle: t(title), action: Selector(action), keyEquivalent: shortcut)
        }
        NSApp.mainMenu = menu
    }

    @objc private func sleeping() {
        studio.tasks.setSuspended(true)
        if studio.listening {
            wakeResume = true
            studio.stop()
        }
    }

    @objc private func waking() {
        studio.tasks.setSuspended(false)
        guard wakeResume else { return }
        wakeResume = false
        if !studio.listening { studio.toggleListen() }
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        menu.addItem(withTitle: studio.t("打开主窗口"), action: #selector(openMain), keyEquivalent: "").target = self
        menu.addItem(withTitle: studio.t(studio.listening ? "停止监听" : "开始监听"), action: #selector(listen), keyEquivalent: "")
            .target = self
        menu.addItem(withTitle: studio.t("电脑任务"), action: #selector(openTasks), keyEquivalent: "").target = self
        return menu
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    @objc private func openMain() { show(.home) }
    @objc private func openTasks() { show(.tasks) }
    @objc private func listen() {
        studio.toggleListen()
        if studio.banner != nil { show(studio.page) }
    }
    @objc private func checkUpdates() {
        show(.preferences)
        studio.pane = .updates
        studio.updates.check()
    }
    @objc private func openSettings() { show(.preferences) }

    private func show(_ page: Page) {
        if window == nil {
            let frame = NSRect(x: 0, y: 0, width: Grid.width, height: Grid.height)
            let created = NSWindow(
                contentRect: frame, styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered, defer: false)
            created.title = "SayGo"
            created.titleVisibility = .hidden
            created.titlebarAppearsTransparent = true
            created.titlebarSeparatorStyle = .none
            created.isMovableByWindowBackground = true
            created.isReleasedWhenClosed = false
            created.delegate = self
            let host = NSHostingView(rootView: Workspace(studio: studio))
            host.sizingOptions = []
            created.contentView = host
            created.setContentSize(frame.size)
            created.contentMinSize = NSSize(width: Grid.minWidth, height: Grid.minHeight)
            created.contentMaxSize = NSSize(width: 1350, height: 1250)
            created.center()
            created.setFrameAutosaveName("SayGo.Primary.v2")
            window = created
        }
        studio.go(page)
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    private func updateTray() {
        let name =
            studio.tasks.approvals > 0
            ? "monitor-play" : studio.phase == .paused ? "pause" : studio.listening ? "audio-lines" : "feather"
        let image = ArtworkStore.image(name, ext: "svg")?.copy() as? NSImage
        image?.size = NSSize(width: 18, height: 18)
        image?.isTemplate = true
        image?.accessibilityDescription = studio.t("SayGo")
        status.button?.image = image
        status.button?.toolTip = "SayGo · " + studio.t(studio.phase.label)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === trayMenu else { return }
        studio.permissions()
        TrayMenu.fill(
            menu, studio: studio,
            actions: .init(
                open: { [weak self] page in self?.show(page) },
                updates: { [weak self] in self?.checkUpdates() },
                quit: { NSApp.terminate(nil) }))
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        studio.permissions()
        studio.tasks.refreshScreenAccess()
        if studio.initComplete { Task { await studio.refreshDevices() } }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show(studio.page)
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        studio.stop()
        studio.lab.cancel()
        studio.models.cancel()
        studio.editor?.task?.cancel()
        studio.tasks.shutdown()
        studio.cancelChecks()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        Task {
            await OfflineSpeech.shared.release()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
