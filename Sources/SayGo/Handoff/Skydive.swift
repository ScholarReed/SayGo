import AppKit
import ApplicationServices
import SayGoCore
import Security

enum HandoffFault: String, Error, Equatable {
    case permission = "请先在系统设置中允许 SayGo 使用辅助功能。"
    case missing = "请从 ChatGPT 打开并登录 Skydive。"
    case identity = "无法确认 Skydive 身份，请检查应用来源。"
    case busy = "Skydive 有任务正在执行。完成后可重试。"
    case voice = "Skydive 正在语音通话。切到文字输入后可重试。"
    case queue = "本机交接排队超时或队列已满，请在电脑任务中查看。"
    case suspended = "桌面会话已暂停，请解锁后重试。"
    case launch = "无法打开 Skydive，请检查登录状态后重试。"
    case draft = "Skydive 已有草稿。请先处理原稿，再交接新指令。"
    case editor = "找不到唯一的文字输入框，请在 Skydive 切到文字输入。"
    case changed = "输入框已改变，请打开 Skydive 核对。"
    case uncertain = "提交结果待核对，请先查看 Skydive。"
    case text = "请先将 Skydive 切换到文字输入。"
    case mode = "已完成交接，请在 Skydive 核对输入模式。"

    var continuesListening: Bool { [.busy, .queue, .voice, .editor, .draft].contains(self) }
    var canRetry: Bool { outcome == .error && self != .identity && self != .suspended }

    var outcome: Outcome {
        switch self {
        case .uncertain, .changed, .mode: .uncertain
        default: .error
        }
    }
}

enum HandoffRule {
    static func verifyInput(_ value: String?, editorCount: Int, busy: Bool) throws {
        guard !busy else { throw HandoffFault.busy }
        guard editorCount == 1, let value else { throw HandoffFault.editor }
        guard value.isEmpty else { throw HandoffFault.draft }
    }

}

enum Skydive {
    static let bundleID = "com.openai.sky.dive"
    private static let signature =
        #"anchor apple generic and identifier "com.openai.sky.dive" and certificate leaf[subject.OU] = "2DC432GLL2""#
    private static var inputKey: CFString { "skydive.launcherInput" as CFString }

    static func installed() -> URL? {
        let files = [
            FileManager.default.homeDirectoryForCurrentUser.appending(path: ".codex/skydive/Skydive.app"),
            URL(fileURLWithPath: "/Applications/ChatGPT.app/Contents/Resources/Skydive.app"),
        ]
        return files.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    @MainActor static func reveal() throws {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).filter { !$0.isTerminated }
        guard apps.count == 1, let app = apps.first else { throw HandoffFault.missing }
        try trusted(app.processIdentifier)
        guard app.activate() else { throw HandoffFault.editor }
    }

    private static func requirement() throws -> SecRequirement {
        var rule: SecRequirement?
        guard SecRequirementCreateWithString(signature as CFString, [], &rule) == errSecSuccess, let rule else {
            throw HandoffFault.identity
        }
        return rule
    }

    static func verifyBundle(_ url: URL) throws {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
            SecStaticCodeCheckValidity(code, [], try requirement()) == errSecSuccess
        else { throw HandoffFault.identity }
    }

    private static func trusted(_ pid: pid_t) throws {
        var code: SecCode?
        let query = [kSecGuestAttributePid as String: NSNumber(value: pid)]
        guard SecCodeCopyGuestWithAttributes(nil, query as CFDictionary, [], &code) == errSecSuccess, let code,
            SecCodeCheckValidity(code, [], try requirement()) == errSecSuccess
        else { throw HandoffFault.identity }
    }

    @concurrent static func checkHandoff(textOnWake: Bool) async -> HandoffInspection {
        guard AXIsProcessTrusted() else { return .init(.permission) }
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).filter { !$0.isTerminated }
        guard apps.count <= 1 else { return .init(.identity) }
        let idle: HandoffInspection.State = !textOnWake && InputHint().voice ? .text : .onDemand
        guard let app = apps.first else {
            guard let url = installed() else { return .init(.missing) }
            do { try verifyBundle(url) } catch { return .init(.identity) }
            return .init(idle)
        }
        let pid = app.processIdentifier
        let start = ContinuousClock.now
        do { try trusted(pid) } catch { return .init(.identity) }
        do {
            let info = try Composer.scan(pid)
            var report = info.metrics
            report["scanMs"] = ServiceProbe.elapsed(start)
            if info.block == .voice { return .init(.voice, report) }
            if info.block == .busy { return .init(.busy, report) }
            if info.editors.isEmpty && !info.hasWindow { return .init(idle, report) }
            guard info.recognizedLauncher, info.editors.count == 1, let input = info.editors.first,
                let window = info.editWindow,
                let contents = Composer.attribute(input, kAXValueAttribute) as? String
            else { return .init(.editor, report) }
            let gate = SubmitGuard(pid: pid, editor: input, window: window)
            let focus = gate.focus(&report) == .held
            report["textLauncher"] = info.restingEditor ? 1 : 0
            report["sendButtons"] = info.sends.count
            if !contents.isEmpty {
                // 我只探测已有草稿对应的提交条件，检查路径没有写入和发送能力。
                if contents.utf8.count <= 12000 {
                    do {
                        let candidate = try await Composer.candidate(
                            for: contents, gate: gate, send: true, report: &report)
                        report["wouldReturn"] = candidate.route == .focusedReturn ? 1 : 0
                        report["wouldPress"] = candidate.route == .button ? 1 : 0
                    } catch { report["probeInterrupted"] = 1 }
                }
                return .init(.draft, report)
            }
            return .init(focus ? .ready : .focus, report)
        } catch { return .init(.editor) }
    }

    static func deliver(_ command: String, mode: Delivery, textOnWake: Bool) async throws -> Outcome {
        guard mode != .preview else { return .command }
        var report = [String: Int]()
        return try await transfer(command, mode: mode, textOnWake: textOnWake, report: &report).0
    }

    @concurrent
    private static func transfer(
        _ command: String, mode: Delivery, textOnWake: Bool,
        report: inout [String: Int]
    ) async throws -> (Outcome, pid_t) {
        let activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep, reason: "SayGo handoff")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        let began = ContinuousClock.now
        guard AXIsProcessTrusted() else { throw HandoffFault.permission }
        guard !command.isEmpty, command.count <= 2000 else { throw HandoffFault.editor }
        try Task.checkCancellation()
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).filter { !$0.isTerminated }
        guard apps.count <= 1 else { throw HandoffFault.identity }
        guard let url = apps.first?.bundleURL ?? installed() else { throw HandoffFault.missing }
        var process = apps.first?.processIdentifier
        if process == nil { try verifyBundle(url) }
        var needsWake = true
        if let pid = process {
            try trusted(pid)
            let existing = try Composer.scan(pid)
            needsWake = !existing.hasWindow && existing.block == nil && existing.editors.isEmpty
        }
        report["preflightMs"] = ServiceProbe.elapsed(began)
        report["wakeRequested"] = needsWake ? 1 : 0
        var preference = InputHint()
        defer { preference.restore() }
        if needsWake {
            if textOnWake { try preference.preferText() } else if preference.voice { throw HandoffFault.text }
            try Task.checkCancellation()
            let launch = NSWorkspace.OpenConfiguration()
            launch.activates = false
            launch.promptsUserIfNeeded = false
            let app = try await NSWorkspace.shared.openApplication(at: url, configuration: launch)
            guard app.bundleIdentifier == bundleID, process == nil || process == app.processIdentifier else {
                throw HandoffFault.identity
            }
            process = app.processIdentifier
        }
        guard let pid = process else { throw HandoffFault.missing }
        try trusted(pid)
        report["readyToScanMs"] = ServiceProbe.elapsed(began)
        let start = ContinuousClock.now
        var wait = LauncherWait()
        var interval = 38
        while true {
            try Task.checkCancellation()
            let scanAt = ContinuousClock.now
            let info = try Composer.scan(pid)
            report.merge(info.metrics) { _, latest in latest }
            report["scans", default: 0] += 1
            report["scanMs"] = ServiceProbe.elapsed(scanAt)
            if try wait.ready(block: info.block, editors: info.editors.count, elapsed: start.duration(to: .now)) {
                try info.checkEmpty()
                try trusted(pid)
                report["beforeWriteMs"] = ServiceProbe.elapsed(began)
                let result: Outcome
                do {
                    result = try await info.write(command, to: pid, send: mode == .send, report: &report)
                } catch let fault as HandoffFault
                    where [.busy, .editor].contains(fault) && start.duration(to: .now) < .seconds(3)
                {
                    // 这两种错误只在写入前抛出，界面还在切换时可以安全地重新核对。
                    report["prewriteRetries", default: 0] += 1
                    try await Task.sleep(for: .milliseconds(interval))
                    continue
                }
                report["afterWriteMs"] = ServiceProbe.elapsed(began)
                if !preference.restore() { throw HandoffFault.mode }
                return (result, pid)
            }
            try await Task.sleep(for: .milliseconds(interval))
            interval = min(160, interval + 24)
        }
    }

    private struct InputHint {
        private let domain = Skydive.bundleID as CFString
        private var original: String?
        private var changed = false
        var voice: Bool {
            let value = CFPreferencesCopyAppValue(inputKey, domain) as? String
            return value == "voice" || value == "voiceWithEditor"
        }
        mutating func preferText() throws {
            guard voice else { return }
            guard !CFPreferencesAppValueIsForced(inputKey, domain) else { throw HandoffFault.text }
            original = CFPreferencesCopyValue(inputKey, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? String
            CFPreferencesSetValue(inputKey, "text" as CFString, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            changed = true
            guard CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost),
                CFPreferencesCopyAppValue(inputKey, domain) as? String == "text"
            else { throw HandoffFault.text }
        }
        @discardableResult mutating func restore() -> Bool {
            guard changed else { return true }
            changed = false
            // 我只还原自己写入的值，保留用户在交接期间的新选择。
            guard
                CFPreferencesCopyValue(inputKey, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? String
                    == "text"
            else { return true }
            CFPreferencesSetValue(inputKey, original as CFString?, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
            return CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        }
    }

    private struct Composer {
        var editors: [AXUIElement] = []
        var sends: [AXUIElement] = []
        var sendWindow: AXUIElement?
        var editWindow: AXUIElement?
        var block: HandoffFault?
        var hasWindow = false
        var restingEditor = false
        var recognizedLauncher = false
        var metrics: [String: Int] = [:]

        static func scan(_ pid: pid_t) throws -> Composer {
            let root = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(root, 0.25)
            var snapshot = Composer()
            var visited = 0
            let windows = visibleWindows(root, pid: pid)
            snapshot.metrics = ["windows": windows.count, "editors": 0, "stops": 0, "launchers": 0]
            for window in windows {
                var state = LauncherState(launcher: isLauncher(window))
                var stack = [window]
                var localSends = [AXUIElement]()
                var enabledButtons = 0
                while let element = stack.popLast() {
                    try Task.checkCancellation()
                    visited += 1
                    guard visited <= 320 else { throw HandoffFault.editor }
                    let node = AXNode(element, AXNode.tree)
                    if node.hidden { continue }
                    if node.role == kAXTextAreaRole || node.role == kAXTextFieldRole {
                        snapshot.metrics["inputFields", default: 0] += 1
                        let field = AXNode(element, AXNode.geometry + ["AXEditable"])
                        if node.enabled, field.editable,
                            let size = field.frame?.size, size.width > 45, size.height > 8
                        {
                            snapshot.editors.append(element)
                            snapshot.editWindow = window
                            state.editorCount += 1
                        }
                    } else if node.role == kAXStaticTextRole && !state.launcher {
                        let prompt = attribute(element, kAXValueAttribute) as? String
                        if let prompt, ["Control computer", "控制电脑", "操控电脑", "控制计算机"].contains(prompt) {
                            state.launcher = true
                        }
                    } else if node.role == kAXButtonRole {
                        snapshot.metrics["buttons", default: 0] += 1
                        if node.enabled { enabledButtons += 1 }
                        let data = AXNode(element, AXNode.button)
                        if let control = data.action(enabled: node.enabled) {
                            state.buttons.append(control)
                            snapshot.metrics["controls_" + String(describing: control.action), default: 0] += 1
                            if control.frame == nil { snapshot.metrics["unknownFrame", default: 0] += 1 }
                            if control.action == .send && attribute(element, kAXEnabledAttribute) as? Bool == true {
                                localSends.append(element)
                            }
                            if control.action == .expand { snapshot.hasWindow = true }
                        }
                    }
                    stack.append(contentsOf: node.children)
                }
                snapshot.metrics["launchers", default: 0] += state.launcher ? 1 : 0
                snapshot.metrics["editors", default: 0] += state.editorCount
                snapshot.metrics["stops", default: 0] += state.taskStops.count
                if state.block != nil {
                    snapshot.metrics["blockedEditors"] = state.editorCount
                    snapshot.metrics["blockedLauncher"] = state.launcher ? 1 : 0
                }
                if state.editorCount > 0 {
                    snapshot.restingEditor = state.acceptsReturn(enabledButtons: enabledButtons)
                    snapshot.metrics["editorButtons"] = enabledButtons
                    snapshot.recognizedLauncher = state.launcher || state.buttons.contains { $0.action == .send }
                    snapshot.sends = localSends
                    snapshot.sendWindow = window
                }
                snapshot.hasWindow = snapshot.hasWindow || state.launcher
                if let block = state.block { snapshot.block = block }
            }
            return snapshot
        }

        static func isLauncher(_ window: AXUIElement) -> Bool {
            let title = (attribute(window, kAXTitleAttribute) as? String ?? "").lowercased()
            return ["skydive launcher", "skydive 启动器", "skydive启动器"].contains(title)
        }

        static func visibleWindows(_ root: AXUIElement, pid: pid_t) -> [AXUIElement] {
            let windows = attribute(root, kAXWindowsAttribute) as? [AXUIElement] ?? []
            guard !windows.isEmpty else { return [] }
            // 我只取窗口所属进程和边界，隐藏后的启动窗仍可能出现在辅助功能树里。
            let info =
                CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]]
            let visible: [CGRect]? = info?.compactMap { row in
                guard row[kCGWindowOwnerPID as String] as? pid_t == pid,
                    (row[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                    let box = row[kCGWindowBounds as String] as? NSDictionary
                else { return nil }
                return CGRect(dictionaryRepresentation: box as CFDictionary)
            }
            return windows.filter {
                let node = AXNode($0, AXNode.geometry + [kAXMinimizedAttribute, "AXHidden"])
                return !node.minimized && !node.hidden && LauncherState.visible(node.frame, among: visible)
            }
        }

        static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
        }

        func checkEmpty() throws {
            let string = editors.first.flatMap { Self.attribute($0, kAXValueAttribute) as? String }
            if let block { throw block }
            try HandoffRule.verifyInput(string, editorCount: editors.count, busy: false)
        }

        func write(_ text: String, to pid: pid_t, send: Bool, report: inout [String: Int]) async throws -> Outcome {
            guard let input = editors.first, let owner = editWindow, recognizedLauncher else { throw HandoffFault.editor }
            let current = try Self.scan(pid)
            try current.checkEmpty()
            guard let focused = current.editors.first, CFEqual(input, focused) else { throw HandoffFault.editor }
            guard let checked = current.editWindow, CFEqual(owner, checked), current.recognizedLauncher else {
                throw HandoffFault.editor
            }
            let gate = SubmitGuard(pid: pid, editor: input, window: owner)
            report["beforeTextLauncher"] = current.restingEditor ? 1 : 0
            report["beforeEditorButtons"] = current.metrics["editorButtons"] ?? 0
            if current.sends.isEmpty {
                try gate.prepareIfNeeded(&report)
                if report["focusRequested"] == 1 {
                    let limit = ContinuousClock.now + .milliseconds(420)
                    repeat {
                        try await Task.sleep(for: .milliseconds(32))
                    } while gate.focus(&report) != .held && ContinuousClock.now < limit
                    let ready = try Self.scan(pid)
                    try ready.checkEmpty()
                    guard ready.recognizedLauncher, let active = ready.editors.first, CFEqual(active, input),
                        let target = ready.editWindow, CFEqual(target, owner)
                    else { throw HandoffFault.editor }
                }
            }
            let value = kAXValueAttribute as CFString
            var writable = DarwinBoolean(false)
            var attribute = kAXSelectedTextAttribute as CFString
            if AXUIElementIsAttributeSettable(input, attribute, &writable) != .success || !writable.boolValue {
                attribute = value
                guard AXUIElementIsAttributeSettable(input, value, &writable) == .success, writable.boolValue else {
                    throw HandoffFault.editor
                }
            }
            try Task.checkCancellation()
            guard Self.attribute(input, kAXValueAttribute) as? String == "" else { throw HandoffFault.draft }
            guard AXUIElementSetAttributeValue(input, attribute, text as CFString) == .success else {
                throw HandoffFault.changed
            }
            let selection = try await Self.candidate(for: text, gate: gate, send: send, report: &report)
            if selection.route == .keepDraft { return .draft }
            do { try trusted(pid) } catch { throw HandoffFault.changed }
            guard !Task.isCancelled, let final = Self.attribute(input, kAXValueAttribute) as? String,
                final.utf8.elementsEqual(text.utf8)
            else { throw HandoffFault.changed }
            switch selection.route {
            case .button:
                guard let button = selection.button,
                    AXNode(button, AXNode.button).action(
                        enabled: Self.attribute(button, kAXEnabledAttribute) as? Bool == true)?.action == .send,
                    !Task.isCancelled
                else { throw HandoffFault.changed }
                report["pressedSend"] = 1
                guard AXUIElementPerformAction(button, kAXPressAction as CFString) == .success else {
                    throw HandoffFault.uncertain
                }
            case .focusedReturn:
                try gate.sendReturn(ifUnchanged: text, report: &report)
                report["targetedReturn"] = 1
            default: throw HandoffFault.changed
            }
            return try await Self.verifySubmission(field: input, pid: pid, expected: text)
        }

        static func candidate(
            for text: String, gate: SubmitGuard, send: Bool, report: inout [String: Int]
        ) async throws -> (route: SubmitRoute, button: AXUIElement?) {
            var readiness = SubmissionReadiness()
            let start = ContinuousClock.now
            let deadline = start + .milliseconds(2600)
            var readback = DraftReadback()
            var attempt = 0
            while ContinuousClock.now < deadline {
                do { try await Task.sleep(for: .milliseconds(attempt < 3 ? 20 : 60)) } catch { throw HandoffFault.changed }
                attempt += 1
                report["readbacks", default: 0] += 1
                guard let latest = try? Self.scan(gate.pid) else {
                    if Task.isCancelled { throw HandoffFault.changed }
                    report["failedScans", default: 0] += 1
                    _ = readiness.next(
                        send: send, buttons: 0, exact: false, resting: false, focus: .unavailable, cancelled: false)
                    continue
                }
                report["sendButtons"] = latest.sends.count
                report["readbackBlocked"] = latest.block == nil ? 0 : 1
                report["textLauncher"] = latest.restingEditor ? 1 : 0
                report["afterEditorButtons"] = latest.metrics["editorButtons"] ?? 0
                let field = latest.editors.first
                let step = readback.next(
                    editors: latest.editors.count,
                    sameTarget: field.map { CFEqual($0, gate.editor) } == true
                        && latest.editWindow.map { CFEqual($0, gate.window) } == true,
                    blocked: latest.block != nil,
                    value: field.flatMap { Self.attribute($0, kAXValueAttribute) as? String }, expected: text)
                if step == .changed { throw HandoffFault.changed }
                if step == .blocked { report["blockedReadbacks", default: 0] += 1 }
                let exact = step == .exact || (step == .blocked && !send)
                let focus = gate.focus(&report)
                if focus == .unavailable { report["incompleteFocus", default: 0] += 1 }
                if !latest.restingEditor { report["unstableControls", default: 0] += 1 }
                let route = readiness.next(
                    send: send, buttons: latest.sends.count, exact: exact, resting: latest.restingEditor,
                    focus: focus, cancelled: Task.isCancelled)
                report["focusMoved"] = readiness.lostFocus ? 1 : 0
                report["stableMs"] = Int(readiness.stable / .milliseconds(1))
                report["selectionMs"] = ServiceProbe.elapsed(start)
                if exact && route != .wait {
                    if route == .button {
                        guard let sendWindow = latest.sendWindow, CFEqual(sendWindow, gate.window) else {
                            throw HandoffFault.changed
                        }
                    }
                    return (route, latest.sends.first)
                }
            }
            if let value = Self.attribute(gate.editor, kAXValueAttribute) as? String,
                value.utf8.elementsEqual(text.utf8)
            {
                report["selectionTimedOut"] = 1
                return (.keepDraft, nil)
            }
            throw HandoffFault.changed
        }

        private static func verifySubmission(field: AXUIElement, pid: pid_t, expected: String) async throws -> Outcome {
            for interval in [25, 45, 80, 130, 180, 235, 310, 365, 400, 400, 400, 400] {
                do { try await Task.sleep(for: .milliseconds(interval)) } catch { throw HandoffFault.uncertain }
                let value = attribute(field, kAXValueAttribute) as? String
                let update = try? scan(pid)
                let proof = SubmissionProof.judge(
                    value: value, expected: expected, busy: update?.block == .busy, editors: update?.editors.count ?? -1,
                    replacement: update?.editors.first.flatMap { attribute($0, kAXValueAttribute) as? String })
                switch proof {
                case .sent: return .sent
                case .changed: throw HandoffFault.uncertain
                case .wait: continue
                }
            }
            throw HandoffFault.uncertain
        }
    }
}

extension Skydive {
    static func execute(_ order: DesktopOrder, progress: TaskCenter.Progress) async throws -> TaskResult {
        if order.input.mode == .preview { return .init(.preview, "格式校验通过，指令留在 SayGo。", "validation_only") }
        let expected = order.input.expectedApp
        let wasFront = expected != nil && NSWorkspace.shared.frontmostApplication?.bundleIdentifier == expected
        var report = [String: Int]()
        let state: Outcome
        let pid: pid_t
        do {
            (state, pid) = try await transfer(
                order.command, mode: order.input.mode, textOnWake: order.textOnWake, report: &report)
        } catch let fault as HandoffFault {
            var result = TaskResult(
                fault.outcome == .uncertain ? .unverified : .failed, fault.rawValue, "handoff_" + String(describing: fault))
            result.handoff = report
            return result
        }
        var result = await observe(order, state: state, pid: pid, wasFront: wasFront, progress: progress)
        result.handoff = report
        return result
    }

    private static func observe(
        _ order: DesktopOrder, state: Outcome, pid: pid_t, wasFront: Bool,
        progress: TaskCenter.Progress
    ) async -> TaskResult {
        let expected = order.input.expectedApp
        if state == .draft {
            if order.input.mode == .send { return .init(.draft, Outcome.unsentDetail, "draft_without_submit") }
            return .init(.draft, "已核对输入框原文，请在 Skydive 中确认并发送。", "exact_draft_readback")
        }
        if order.input.client == "voice" {
            return .init(.delivered, "指令已提交，请到 Skydive 查看结果。", "submission_observed")
        }
        await progress(.submitted, "Skydive 已接收文字，等待执行结果。")
        let deadline = order.deadline ?? ContinuousClock.now + .seconds(order.input.timeout)
        let ledger = TaskLedger()
        let submitted = Date()
        var observedActivity = false
        var opened = false
        var tracked = false
        var interval = 115
        var idleCount = 0
        while ContinuousClock.now < deadline {
            if Task.isCancelled { return await stop(order, pid: pid, since: submitted) }
            if let expected, !wasFront, !opened,
                NSWorkspace.shared.frontmostApplication?.bundleIdentifier == expected
            {
                opened = true
                await progress(.running, "目标应用已到前台，等待 Skydive 结束。")
            }
            var busy = false
            if let row = ledger.find(order.command, since: submitted) {
                tracked = true
                if row.ended { return ended(row, opened: opened) }
                busy = true
            } else if !tracked {
                // 读不到任务状态时退回界面观察，只能判断是否还在活动。
                do { busy = try inspect(pid: pid, stop: false).busy } catch {
                    return .init(.unverified, "Skydive 进程或权限已变化，请手动核对。", "identity_lost")
                }
                idleCount = observedActivity && !busy ? idleCount + 1 : 0
                if idleCount >= 6 {
                    return opened
                        ? .init(.verified, "已核验目标应用切换到前台。", "foreground_transition")
                        : .init(.unverified, "Skydive 已停止活动，没有读到任务状态。", "idle_without_state")
                }
            }
            if busy && !observedActivity {
                await progress(.running, "已观察到 Skydive 正在处理任务。")
                observedActivity = true
            }
            do { try await Task.sleep(for: .milliseconds(interval)) } catch {
                return await stop(order, pid: pid, since: submitted)
            }
            interval = min(tracked ? 400 : 850, interval + 70)
        }
        return .init(.unverified, "等待结果超时，请先核对 Skydive 的执行状态。", "observation_timeout")
    }

    static func ended(_ row: TaskLedger.Row, opened: Bool) -> TaskResult {
        if row.state == "failed" { return .init(.failed, "Skydive 报告任务未完成。", "skydive_failed") }
        if row.state == "cancelled" || row.reason == "paused" {
            return .init(.cancelled, "Skydive 已停止这个任务，先前的操作可能已生效。", "skydive_stopped")
        }
        if opened {
            return .init(.verified, "已核验目标应用切换到前台，Skydive 已结束任务。", "foreground_transition")
        }
        // Skydive 正常做完时多半只标记结束，不写原因，我不把它说成已经成功。
        guard row.reason == "success" else {
            return .init(.completed, "Skydive 已结束任务，请按步骤和画面核对结果。", "skydive_ended")
        }
        return .init(.completed, "Skydive 报告任务已完成。", "skydive_completed")
    }

    @MainActor static func halt(_ ticket: Ticket) async -> TaskResult {
        let order = DesktopOrder(id: ticket.id, input: ticket.input, textOnWake: true)
        guard
            let pid = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .first(where: { !$0.isTerminated })?.processIdentifier
        else { return .init(.unverified, HandoffFault.missing.rawValue, "manual_stop_required") }
        return await stop(order, pid: pid, since: ticket.created)
    }

    private static func stop(_ order: DesktopOrder, pid: pid_t, since: Date) async -> TaskResult {
        // 我只在任务状态确认正在执行的就是这一条时按停止，对不上时交给人处理。
        await Task.detached {
            let ledger = TaskLedger()
            guard let row = ledger.find(order.command, since: since) else {
                return .init(.unverified, "无法确认正在执行的是这个任务，请在 Skydive 中停止。", "manual_stop_required")
            }
            if row.ended { return ended(row, opened: false) }
            do {
                guard try inspect(pid: pid, stop: true).pressed else {
                    return .init(.unverified, "无法关联停止按钮，请在 Skydive 中停止任务。", "manual_stop_required")
                }
                for _ in 0..<12 {
                    try await Task.sleep(for: .milliseconds(180))
                    if ledger.find(order.command, since: since)?.ended == true {
                        return .init(.cancelled, "Skydive 已停止这个任务，先前的操作可能已生效。", "skydive_stopped")
                    }
                }
                return .init(.unverified, "已请求停止，请核对 Skydive 是否已停止。", "stop_requested")
            } catch {
                return .init(.unverified, "停止请求未获确认，请在 Skydive 中核对。", "stop_unconfirmed")
            }
        }.value
    }

    private static func inspect(pid: pid_t, stop: Bool) throws -> (busy: Bool, pressed: Bool) {
        guard AXIsProcessTrusted() else { throw HandoffFault.permission }
        try trusted(pid)
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        var stops = [AXUIElement]()
        var remaining = 320
        var busy = false
        for window in Composer.visibleWindows(app, pid: pid) {
            var state = LauncherState(launcher: Composer.isLauncher(window))
            var candidates = [AXUIElement]()
            var stack = [window]
            while let element = stack.popLast() {
                remaining -= 1
                guard remaining >= 0 else { throw HandoffFault.uncertain }
                let node = AXNode(element, AXNode.tree + ["AXEditable"])
                if node.hidden { continue }
                if node.role == kAXButtonRole, let button = AXNode(element, AXNode.button).action(enabled: node.enabled) {
                    state.buttons.append(button)
                    candidates.append(element)
                } else if node.role == kAXTextAreaRole || node.role == kAXTextFieldRole, node.editable, node.enabled {
                    state.editorCount += 1
                }
                stack.append(contentsOf: node.children.reversed())
            }
            if state.block == .busy { busy = true }
            stops.append(contentsOf: state.taskStops.map { candidates[$0] })
        }
        guard stop, busy, stops.count == 1, let button = stops.first else { return (busy, false) }
        try trusted(pid)
        return (busy, AXUIElementPerformAction(button, kAXPressAction as CFString) == .success)
    }
}
