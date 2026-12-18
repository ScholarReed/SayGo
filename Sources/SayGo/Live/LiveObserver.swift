import AppKit
import SayGoCore

/// 跟踪一个已交接的任务，把 Skydive 的操作和画面写进对应回执。
@MainActor
final class LiveObserver {
    private weak var ticket: Ticket?
    private let order: DesktopOrder
    private let began = Date()
    private let screen: @MainActor () -> Bool
    private var watch: InputWatch?
    private var workers: [Task<Void, Never>] = []
    private var activation: NSObjectProtocol?
    private var lastInput: ContinuousClock.Instant?
    private var lastPoint: CGPoint?
    private var lastTarget: pid_t?
    private var skydive: pid_t?
    private var capturing = false
    private var pendingStep: Int?
    private var closed = false
    private var earlier: Task<[ScreenFeed.Line], Never>?

    init(_ ticket: Ticket, order: DesktopOrder, screen: @escaping @MainActor () -> Bool) {
        self.ticket = ticket
        self.order = order
        self.screen = screen
    }

    func start() {
        ticket?.live = true
        workers.append(
            Task { [weak self] in
                // Skydive 可能还没启动，等它的进程出现再开始记录。
                while let self, !Task.isCancelled, !closed, watch == nil {
                    if let app = NSRunningApplication.runningApplications(withBundleIdentifier: Skydive.bundleID)
                        .first(where: { !$0.isTerminated })
                    {
                        attach(app.processIdentifier)
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(200))
                }
            })
        workers.append(
            Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(1500))
                    guard let self, !Task.isCancelled, !closed else { return }
                    if ticket?.submitted == true { await snapshot() }
                }
            })
        activation = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let name = app?.localizedName ?? ""
            let id = app?.bundleIdentifier
            let pid = app?.processIdentifier
            MainActor.assumeIsolated { self?.activated(name, id: id, pid: pid) }
        }
    }

    private func attach(_ pid: pid_t) {
        // 屏幕上可能还留着以前的答复，先记下来，结束时只取新出现的。
        if screen() {
            earlier = Task { [weak self] in
                let first = await ScreenFeed.drawnText(by: pid)
                guard !first.isEmpty else { return first }
                // 新任务开始时 Skydive 可能清掉旧字条，我再看一次，只把仍在原处的算作旧的。
                while let self, !closed, ticket?.submitted == false {
                    try? await Task.sleep(for: .milliseconds(100))
                }
                try? await Task.sleep(for: .milliseconds(1200))
                return ScreenFeed.kept(first, in: await ScreenFeed.drawnText(by: pid))
            }
        }
        skydive = pid
        guard let input = InputWatch(pid: pid) else {
            ticket?.stepsUnavailable = true
            return
        }
        watch = input
        workers.append(
            Task { [weak self] in
                for await raw in input.events {
                    guard let self, let ticket, !Task.isCancelled else { return }
                    let ms = Int(ticket.start.duration(to: raw.time) / .milliseconds(1))
                    lastInput = raw.time
                    if raw.type != .keyDown { lastPoint = raw.point }
                    if NSRunningApplication(processIdentifier: raw.target)?.activationPolicy == .regular {
                        lastTarget = raw.target
                    }
                    guard let sample = await InputWatch.describe(raw, ms: ms) else { continue }
                    let step = ticket.recorder.record(sample)
                    request(step)
                }
            })
    }

    private func activated(_ name: String, id: String?, pid: pid_t?) {
        guard let ticket, ticket.submitted, id != Skydive.bundleID, id != Bundle.main.bundleIdentifier else { return }
        // 使用者自己切换应用也会触发通知，我只归因于刚发生过的操作或任务指定的应用。
        let recent = lastInput.map { $0.duration(to: .now) < .seconds(3) } ?? false
        guard recent || id == order.input.expectedApp else { return }
        lastTarget = pid
        if let step = ticket.recorder.opened(name, ms: ServiceProbe.elapsed(ticket.start)) { request(step) }
    }

    private func request(_ step: Int) {
        pendingStep = step
        guard !capturing else { return }
        workers.append(
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(220))
                await self?.snapshot()
            })
        if workers.count > 64 { workers.removeSubrange(8..<40) }
    }

    private func snapshot(final: Bool = false) async {
        guard screen(), let ticket, !capturing || final else { return }
        capturing = true
        let step = pendingStep
        pendingStep = nil
        let image = await ScreenFeed.capture(around: lastPoint)
        capturing = false
        guard let image else { return }
        let id = ticket.add(image)
        if let step { ticket.recorder.attach(frame: id, to: step) }
        if pendingStep != nil, !final, !closed { request(pendingStep!) }
    }

    /// 结束前再取一张画面和窗口文字，让回执包含最终结果。
    func finish() async {
        guard !closed else { return }
        if let ticket, ticket.submitted, screen() {
            if let skydive, let earlier {
                // 答复会逐行画出来，连续两次读到同样内容才算写完。
                let old = await earlier.value
                var reply = ScreenFeed.added(await ScreenFeed.drawnText(by: skydive), since: old)
                for _ in 0..<4 {
                    try? await Task.sleep(for: .milliseconds(300))
                    let next = ScreenFeed.added(await ScreenFeed.drawnText(by: skydive), since: old)
                    let settled = next == reply
                    reply = next
                    if settled { break }
                }
                if !reply.isEmpty { ticket.reply = String(reply.prefix(2000)) }
            }
            if let lastTarget {
                let text = await InputWatch.visibleText(of: lastTarget)
                if !text.isEmpty { ticket.screenText = text }
            }
            await snapshot(final: true)
        }
        close()
    }

    /// 语音指令提交后立即返回，后台继续记录到 Skydive 结束。
    func follow() {
        let order = order
        let began = began
        workers.append(
            Task { [weak self] in
                let ledger = TaskLedger()
                let deadline = ContinuousClock.now + .seconds(600)
                var missing = 0
                while !Task.isCancelled, ContinuousClock.now < deadline {
                    let row = await Task.detached { ledger.find(order.command, since: began) }.value
                    if let row, row.ended {
                        self?.ticket?.ending = Skydive.ended(row, opened: false)
                        break
                    }
                    missing = row == nil ? missing + 1 : 0
                    if missing > 40 { break }
                    try? await Task.sleep(for: .milliseconds(500))
                }
                await self?.finish()
            })
    }

    func close() {
        guard !closed else { return }
        closed = true
        watch?.stop()
        watch = nil
        if let activation { NSWorkspace.shared.notificationCenter.removeObserver(activation) }
        activation = nil
        for worker in workers { worker.cancel() }
        workers.removeAll()
        ticket?.live = false
    }
}
