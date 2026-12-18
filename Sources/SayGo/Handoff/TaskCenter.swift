import AppKit
import Observation
import SayGoCore
import SayGoLink

@MainActor @Observable
final class TaskCenter {
    typealias Progress = @Sendable (TaskStage, String) async -> Void
    typealias Executor = @Sendable (DesktopOrder, Progress) async throws -> TaskResult

    @ObservationIgnored private var socket: ControlSocket?
    @ObservationIgnored private let storage: UserDefaults?
    @ObservationIgnored private let executor: Executor
    @ObservationIgnored var review: ((Ticket) -> Void)?
    @ObservationIgnored var statusChanged: (() -> Void)?
    @ObservationIgnored var wakeInText: () -> Bool = { true }
    @ObservationIgnored var observer: ((Ticket, DesktopOrder) -> LiveObserver?)?
    @ObservationIgnored private var observing: LiveObserver?
    private(set) var liveScreen: Bool
    private(set) var screenAllowed = true
    var screenState: String { !liveScreen ? "off" : screenAllowed ? "on" : "permission_required" }
    private static let screenKey = "SayGo.bridge.screen"
    private(set) var policy: LocalPolicy
    private(set) var online = false
    private(set) var suspended = false
    private(set) var fault: String?
    private(set) var tickets: [Ticket] = []
    private(set) var active: UUID?
    /// 最近一次语音指令对应的任务，供语音记录关联。
    private(set) var lastVoice: UUID?
    var selected: UUID?
    var approvals: Int { tickets.filter { $0.stage == .approval }.count }
    var pending: Int { tickets.filter { !$0.stage.terminal }.count }
    var current: Ticket? { tickets.first { $0.id == selected } ?? tickets.first }
    private static let policyKey = "SayGo.bridge.policy"

    init(storage: UserDefaults? = nil, executor: @escaping Executor = Skydive.execute) {
        self.storage = storage
        self.executor = executor
        policy = LocalPolicy(rawValue: storage?.string(forKey: Self.policyKey) ?? "") ?? .confirm
        liveScreen = storage?.bool(forKey: Self.screenKey) ?? false
        if storage != nil { screenAllowed = ScreenFeed.allowed }
    }

    func setLiveScreen(_ enabled: Bool) {
        liveScreen = enabled
        storage?.set(enabled, forKey: Self.screenKey)
        refreshScreenAccess()
        guard !enabled else { return }
        for ticket in tickets { ticket.dropFrames() }
        FrameStore.clear()
    }

    func refreshScreenAccess() {
        if storage != nil { screenAllowed = ScreenFeed.allowed }
    }

    #if DEBUG
        var initialPanel = ""
        func fixture(id: String, tickets: [Ticket] = []) {
            self.tickets = tickets
            self.online = id != "socketConflict" && id != "disabled"
            if id == "socketConflict" { fault = "本机服务已由另一个 SayGo 实例占用。" }
            if id == "disabled" { policy = .disabled }
            liveScreen = ["watching", "watched", "screenDenied"].contains(id)
            screenAllowed = id != "screenDenied"
            initialPanel = id
        }
    #endif

    func configure(_ next: LocalPolicy, endpoint: LocalEndpoint = LocalEndpoint()) {
        let previous = policy
        policy = next
        storage?.set(next.rawValue, forKey: Self.policyKey)
        fault = nil
        if previous != next {
            for ticket in tickets where [.approval, .queued].contains(ticket.stage) && ticket.input.client != "voice" {
                ticket.finish(.init(.cancelled, "权限设置已更改，任务已撤回。", "withdrawn"))
            }
        }
        guard next != .disabled else {
            online = false
            socket = nil
            statusChanged?()
            return
        }
        if socket == nil {
            do {
                socket = try ControlSocket(at: endpoint) { [weak self] request in
                    guard let self else { return ["error": "offline"] }
                    return await self.call(request)
                }
                online = true
            } catch LinkError.alreadyRunning {
                fault = "本机服务已由另一个 SayGo 实例占用。"
            } catch {
                fault = "本机服务启动失败，请检查个人目录权限后重试。"
            }
        }
        statusChanged?()
    }

    func setSuspended(_ value: Bool) {
        suspended = value
        if value {
            observing?.close()
            observing = nil
            for ticket in tickets where [.queued, .approval].contains(ticket.stage) {
                ticket.finish(.init(.cancelled, "桌面会话已暂停，任务已撤回。", "session_suspended"))
            }
            if let active, let ticket = tickets.first(where: { $0.id == active && $0.stage == .preparing }) {
                cancel(ticket)
            }
        }
        statusChanged?()
    }

    func shutdown() {
        online = false
        socket = nil
        observing?.close()
        observing = nil
        for ticket in tickets where !ticket.stage.terminal {
            ticket.worker?.cancel()
            ticket.finish(.init(.unverified, "SayGo 已退出，请到 Skydive 核对。", "closing"))
        }
    }

    func clearVoice() {
        tickets.removeAll { $0.input.client == "voice" && $0.stage.terminal }
    }

    func clear() {
        tickets.removeAll { $0.stage.terminal }
        if !tickets.contains(where: { $0.id == selected }) { selected = nil }
    }

    @ObservationIgnored private var inspection: Task<HandoffInspection, Never>?

    func inspectHandoff() async -> HandoffInspection {
        guard !suspended else { return .init(.suspended) }
        guard active == nil else { return .init(.occupied) }
        if let inspection { return await inspection.value }
        let preference = wakeInText()
        let query = Task { await Skydive.checkHandoff(textOnWake: preference) }
        inspection = query
        defer { inspection = nil }
        let result = await query.value
        if suspended { return .init(.suspended) }
        return active == nil ? result : .init(.occupied)
    }

    func call(_ op: ToolRequest) async -> JSON {
        guard online, policy != .disabled else { return ["error": "disabled"] }
        if op.name == "saygo_health" {
            let installed = Skydive.installed() != nil
            guard case .bool(let inspect) = op.arguments["inspectHandoff"] ?? .bool(false) else {
                return ["error": "invalid_arguments"]
            }
            var result: [String: JSON] = [
                "ready": true, "sessionActive": .bool(!suspended), "version": .string(MCP.version),
                "policy": .string(policy.rawValue),
                "accessibility": .bool(AXIsProcessTrusted()), "skydiveInstalled": .bool(installed),
                "pending": .number(Int64(pending)), "approvalCount": .number(Int64(approvals)),
                "transport": "unix", "verification": ["skydive_state", "foreground_transition"],
                "liveSteps": true, "liveScreen": .string(screenState),
            ]
            if inspect { result["handoff"] = await inspectHandoff().payload }
            return .object(result)
        }
        let invalid: JSON = ["error": "invalid_arguments", "detail": "Check the tool input schema."]
        let args = op.arguments
        guard let wait = (args["waitMs"] ?? (["skydive_wait", "skydive_watch"].contains(op.name) ? 15000 : 0)).integer,
            (0...MCP.maxWait).contains(wait)
        else { return invalid }
        let ticket: Ticket
        if op.name == "skydive_submit" {
            guard let input = try? TaskInput(op) else { return invalid }
            switch submit(input, approve: policy == .direct) {
            case .success(let item): ticket = item
            case .failure(let error): return ["error": .string(error.rawValue)]
            }
        } else {
            guard
                ["skydive_cancel", "skydive_status", "skydive_wait", "skydive_result", "skydive_watch"].contains(op.name),
                let id = args["taskId"]?.string.flatMap(UUID.init(uuidString:))
            else { return invalid }
            guard let found = tickets.first(where: { $0.id == id && $0.input.client == op.client }) else {
                return ["error": "not_found", "detail": "Use the same client and task ID in the current SayGo session."]
            }
            ticket = found
            if op.name == "skydive_cancel" { cancel(ticket) }
            if op.name == "skydive_watch" {
                guard let cursor = (args["after"] ?? 0).integer, cursor >= 0,
                    case .bool(let image) = args["includeScreen"] ?? .bool(true)
                else { return invalid }
                await ticket.waitChange(after: cursor, ms: wait)
                return ticket.watchPayload(after: cursor, screen: screenState, includeImage: image)
            }
        }
        if ticket.stage != .approval || op.name != "skydive_submit" {
            await ticket.wait(ms: wait)
        }
        return ticket.payload
    }

    enum Rejection: String, Error {
        case busy
        case conflict = "request_key_conflict"
        case suspended = "session_suspended"
    }

    func submit(_ input: TaskInput, approve: Bool) -> Result<Ticket, Rejection> {
        if let key = input.requestKey,
            let seen = tickets.first(where: {
                $0.input.requestKey == key && $0.input.client == input.client
            })
        {
            return seen.input == input ? .success(seen) : .failure(.conflict)
        }
        if input.mode != .preview,
            let recent = tickets.first(where: {
                !$0.safeToRetry && $0.input == input && $0.start.duration(to: .now) < .seconds(12)
            })
        {
            return .success(recent)
        }
        if suspended && input.mode != .preview { return .failure(.suspended) }
        guard pending < 8 else { return .failure(.busy) }
        let ticket = Ticket(input)
        while tickets.count >= 100, let old = tickets.lastIndex(where: { $0.stage.terminal }) { tickets.remove(at: old) }
        tickets.insert(ticket, at: 0)
        if input.mode != .preview {
            let deadline = ticket.deadline
            ticket.pendingTimeout = Task { [weak self, weak ticket] in
                do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
                guard let self, let ticket else { return }
                switch ticket.stage {
                case .approval: ticket.finish(.init(.cancelled, "确认已超时，任务已撤回。", "approval_expired"))
                case .queued: ticket.finish(.init(.cancelled, "排队已超时，任务已撤回。", "queue_expired"))
                default: return
                }
                self.statusChanged?()
            }
        }
        if input.mode == .preview {
            ticket.finish(.init(.preview, "格式校验通过，指令留在 SayGo。", "validation_only"))
        } else if approve {
            enqueue(ticket)
        } else {
            ticket.note(.approval, "请在 SayGo 的电脑任务中确认。")
            if approvals == 1 { review?(ticket) }
        }
        statusChanged?()
        return .success(ticket)
    }

    func approve(_ ticket: Ticket) {
        guard tickets.contains(where: { $0 === ticket }), ticket.stage == .approval else { return }
        enqueue(ticket)
        statusChanged?()
    }

    func cancel(_ ticket: Ticket) {
        if ticket.stage.terminal && ticket.live {
            halt(ticket)
            return
        }
        guard !ticket.stage.terminal, ticket.stage != .stopping else { return }
        if let worker = ticket.worker {
            ticket.note(.stopping, "正在核对可停止的任务。")
            worker.cancel()
        } else {
            ticket.finish(.init(.cancelled, "已在交接前撤回。", "withdrawn"))
        }
        statusChanged?()
    }

    /// 语音指令提交后回执已经结束，这里直接请 Skydive 停下。
    private func halt(_ ticket: Ticket) {
        guard !ticket.halting else { return }
        ticket.halting = true
        Task {
            ticket.ending = await Skydive.halt(ticket)
            ticket.halting = false
            if ticket.ending?.stage == .cancelled { observing?.close() }
        }
    }

    private func enqueue(_ ticket: Ticket) {
        ticket.note(.queued, "等待交接。")
        processNext()
    }

    private func processNext() {
        guard active == nil, !suspended else { return }
        while let index = tickets.lastIndex(where: { $0.stage == .queued }) {
            let ticket = tickets[index]
            guard ticket.start.duration(to: .now) < .seconds(ticket.input.timeout) else {
                ticket.finish(.init(.cancelled, "排队已超时，任务已撤回。", "queue_expired"))
                continue
            }
            ticket.pendingTimeout?.cancel()
            ticket.pendingTimeout = nil
            active = ticket.id
            ticket.note(.preparing, "正在核对 Skydive 身份和输入框。")
            let order = DesktopOrder(id: ticket.id, input: ticket.input, textOnWake: wakeInText(), deadline: ticket.deadline)
            let execute = executor
            observing?.close()
            observing = ticket.input.mode == .send ? observer?(ticket, order) : nil
            let live = observing
            live?.start()
            // 画面只为最近几个任务保留，避免长时间占用内存。
            for old in tickets.dropFirst(5) { old.dropFrames() }
            ticket.worker = Task { [weak self, weak ticket] in
                guard let ticket else { return }
                let result: TaskResult
                do {
                    try Task.checkCancellation()
                    result = try await execute(order) { [weak ticket] stage, detail in
                        await ticket?.note(stage, detail)
                    }
                } catch is CancellationError {
                    result = .init(.cancelled, "已在交接前撤回。", "withdrawn")
                } catch let fault as HandoffFault {
                    result = .init(
                        fault.outcome == .uncertain ? .unverified : .failed, fault.rawValue,
                        "handoff_" + String(describing: fault))
                } catch {
                    result = .init(.failed, HandoffFault.launch.rawValue, "launch_failed")
                }
                let following = result.stage == .delivered
                if !following { await live?.finish() }
                ticket.finish(result)
                if following { live?.follow() }
                ticket.worker = nil
                self?.active = nil
                self?.processNext()
                self?.statusChanged?()
            }
            return
        }
    }

    func deliverVoice(_ command: String, mode: Delivery, retain: Bool) async throws -> Outcome {
        let input = try TaskInput(
            .init(
                name: "voice",
                arguments: ["instruction": .string(command), "mode": .string(mode.rawValue), "timeoutSeconds": 7],
                client: "voice")
        )
        lastVoice = nil
        let ticket: Ticket
        switch submit(input, approve: true) {
        case .success(let created): ticket = created
        case .failure(.suspended): throw HandoffFault.suspended
        case .failure: throw HandoffFault.queue
        }
        lastVoice = ticket.id
        defer { if !retain { tickets.removeAll { $0 === ticket } } }
        await ticket.wait(ms: 7000)
        if !ticket.stage.terminal && ticket.stage != .queued && !Task.isCancelled {
            // 7 秒只约束排队，冷启动的 Skydive 已经开始交接时要留够写入和核对的时间。
            await ticket.wait(ms: 8000)
        }
        if !ticket.stage.terminal {
            let stillQueued = ticket.stage == .queued
            cancel(ticket)
            if stillQueued { throw HandoffFault.queue }
            // 撤回后等执行器给出真实结果，尚未写入的任务才能放心重试。
            await ticket.wait(ms: 1500)
            guard ticket.stage.terminal else { throw HandoffFault.uncertain }
        }
        if ticket.stage == .cancelled {
            if ticket.result?.evidence == "session_suspended" { throw HandoffFault.suspended }
            if ticket.safeToRetry { throw HandoffFault.queue }
        }
        switch ticket.stage {
        case .draft: return mode == .send ? .unsent : .draft
        case .completed, .verified, .delivered: return .sent
        case .preview: return .command
        case .failed:
            throw HandoffFault(rawValue: ticket.result?.detail ?? "") ?? HandoffFault.editor
        default: throw HandoffFault.uncertain
        }
    }
}
