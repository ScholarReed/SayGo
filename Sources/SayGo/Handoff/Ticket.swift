import Foundation
import SayGoCore
import SayGoLink

enum LocalPolicy: String, CaseIterable {
    case confirm, direct, disabled
    var title: String {
        switch self {
        case .confirm: "每次确认"
        case .direct: "允许本机直接提交"
        case .disabled: "关闭本机服务"
        }
    }
}

struct TaskInput: Sendable, Equatable {
    var instruction: String
    var mode: Delivery
    var requestKey: String?
    var expectedApp: String?
    var timeout: Int
    var client: String

    init(_ request: ToolRequest) throws {
        let args = request.arguments
        guard let input = args["instruction"]?.string, Self.valid(input, maximum: request.client == "voice" ? 2000 : 1800),
            let mode = Delivery(rawValue: (args["mode"] ?? "send").string ?? ""),
            let timeout = (args["timeoutSeconds"] ?? 120).integer, (5...600).contains(timeout)
        else { throw LinkError.malformed }
        if let key = args["requestKey"] {
            guard let name = key.string, !name.isEmpty, name.utf8.count <= 80,
                name.utf8.allSatisfy(Self.allowed)
            else { throw LinkError.malformed }
        }
        if let app = args["expectedApp"] {
            guard let id = app.string, id.utf8.count <= 180, id.contains("."),
                id.utf8.allSatisfy(Self.allowed), !id.split(separator: ".", omittingEmptySubsequences: false).contains(""),
                mode == .send
            else { throw LinkError.malformed }
        }
        self.instruction = input.trimmingCharacters(in: .whitespacesAndNewlines)
        self.mode = mode
        self.client = request.client
        self.timeout = timeout
        expectedApp = args["expectedApp"]?.string
        requestKey = args["requestKey"]?.string
    }

    private static func allowed(_ c: UInt8) -> Bool {
        (48...57).contains(c) || (65...90).contains(c) || (97...122).contains(c) || [45, 46, 95].contains(c)
    }

    static func valid(_ input: String, maximum: Int = 1800) -> Bool {
        guard input.utf8.count <= 12000, input.count <= maximum,
            !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return false }
        return !input.unicodeScalars.contains { c in
            (CharacterSet.controlCharacters.contains(c) && c != "\n" && c != "\t" && c != "\r")
                || (0x202A...0x202E).contains(c.value) || (0x2066...0x2069).contains(c.value)
        }
    }
}

enum TaskStage: String, Sendable, CaseIterable {
    case approval, queued, preparing, submitted, running, stopping
    case preview, draft, delivered, completed, verified, failed, cancelled, unverified
    var terminal: Bool {
        switch self {
        case .approval, .queued, .preparing, .submitted, .running, .stopping: false
        default: true
        }
    }
    var title: String {
        switch self {
        case .approval: "等待确认"
        case .queued: "排队中"
        case .preparing: "正在交接"
        case .submitted: "已提交"
        case .running: "正在执行"
        case .stopping: "正在请求停止"
        case .preview: "仅预览"
        case .draft: "已填入"
        case .delivered: "已提交"
        case .completed: "已完成"
        case .verified: "已核验"
        case .failed: "未完成"
        case .cancelled: "已取消"
        case .unverified: "请核对"
        }
    }
}

struct TaskEvent: Sendable, Equatable {
    let stage: TaskStage
    let message: String
    let ms: Int
    var json: JSON {
        ["status": .string(stage.rawValue), "atMs": .number(Int64(ms)), "detail": .string(message)]
    }
}

extension TaskStep {
    var json: JSON {
        var fields: [String: JSON] = [
            "id": .number(Int64(id)), "atMs": .number(Int64(ms)), "kind": .string(kind.rawValue), "app": .string(app),
            "detail": .string(summary(Words(english: false))),
        ]
        if !target.isEmpty { fields["target"] = .string(target) }
        if !text.isEmpty { fields["text"] = .string(text) }
        if count > 1 && kind != .type { fields["count"] = .number(Int64(count)) }
        if hidden { fields["redacted"] = true }
        return .object(fields)
    }
}

struct TaskResult: Sendable {
    let stage: TaskStage
    let detail: String
    let evidence: String
    var handoff: [String: Int] = [:]
    init(_ stage: TaskStage, _ detail: String, _ evidence: String) {
        self.stage = stage
        self.detail = detail
        self.evidence = evidence
    }
}

struct DesktopOrder: Sendable {
    let id: UUID
    let input: TaskInput
    let textOnWake: Bool
    var deadline: ContinuousClock.Instant? = nil
    var command: String { input.instruction }
}

@MainActor @Observable
final class Ticket: Identifiable {
    let id: UUID
    let created: Date
    let input: TaskInput
    let start = ContinuousClock.now
    var deadline: ContinuousClock.Instant { start + .seconds(input.timeout) }
    private(set) var events: [TaskEvent] = []
    private(set) var result: TaskResult?
    var recorder = StepRecorder()
    private(set) var frames: [ScreenFrame] = []
    private var nextFrame = 1
    var live = false
    var halting = false
    var stepsUnavailable = false
    var screenText: String?
    /// Skydive 画在屏幕上的答复。
    var reply: String?
    /// 语音回执在提交后已经结束，这里补记 Skydive 的实际结局。
    var ending: TaskResult? { didSet { if ending != nil { endedMs = ServiceProbe.elapsed(start) } } }
    private var endedMs: Int?
    /// 从提交到 Skydive 结束的用时，语音任务以后台跟踪的结束时间为准。
    var duration: Int { endedMs ?? elapsed }
    /// 后台跟踪得到结局后优先显示它。
    var outcome: TaskResult? { ending ?? result }
    var submitted: Bool { events.contains { [.submitted, .running, .stopping, .delivered].contains($0.stage) } }
    static let frameLimit = 24
    var stage: TaskStage { events.last?.stage ?? .queued }
    var elapsed: Int { stage.terminal ? (events.last?.ms ?? 0) : ServiceProbe.elapsed(start) }
    @ObservationIgnored private var waiters = [UUID: (CheckedContinuation<Void, Never>, Task<Void, Never>)]()
    @ObservationIgnored var pendingTimeout: Task<Void, Never>?
    @ObservationIgnored var worker: Task<Void, Never>?

    init(_ input: TaskInput, id: UUID = UUID(), created: Date = Date()) {
        self.id = id
        self.created = created
        self.input = input
    }

    func add(_ image: (Data, Int, Int)) -> Int {
        if let last = frames.last, last.data == image.0 { return last.id }
        let frame = ScreenFrame(
            id: nextFrame, revision: recorder.bump(), ms: ServiceProbe.elapsed(start), data: image.0, width: image.1,
            height: image.2)
        nextFrame += 1
        frames.append(frame)
        if frames.count > Self.frameLimit {
            // 我优先丢弃没有对应操作的画面，再从最早的开始清理。
            let linked = Set(recorder.steps.compactMap(\.frame))
            let index = frames.dropLast().firstIndex { !linked.contains($0.id) } ?? 0
            frames.remove(at: index)
        }
        return frame.id
    }

    func dropFrames() { frames.removeAll() }

    func watchPayload(after cursor: Int, screen: String, includeImage: Bool) -> JSON {
        let fresh = recorder.steps.filter { $0.revision > cursor }
        var output: [String: JSON] = [
            "taskId": .string(id.uuidString), "status": .string(stage.rawValue), "terminal": .bool(stage.terminal),
            "detail": .string(events.last?.message ?? ""), "elapsedMs": .number(Int64(elapsed)),
            "evidence": .string(result?.evidence ?? "pending"), "cursor": .number(Int64(recorder.revision)),
            "steps": .list(fresh.suffix(60).map(\.json)),
        ]
        var view: [String: JSON] = ["state": .string(screen)]
        if let frame = frames.last {
            view["atMs"] = .number(Int64(frame.ms))
            view["width"] = .number(Int64(frame.width))
            view["height"] = .number(Int64(frame.height))
            let isNew = frame.revision > cursor
            view["new"] = .bool(isNew)
            if isNew && includeImage {
                output[MCP.imageKey] = ["data": .string(frame.data.base64EncodedString()), "mimeType": "image/jpeg"]
            }
        }
        output["screen"] = .object(view)
        if stepsUnavailable { output["stepsUnavailable"] = true }
        if stage.terminal {
            if let screenText { output["screenText"] = .string(screenText) }
            if let reply { output["skydiveReply"] = .string(reply) }
        } else {
            output["nextAction"] = "Call skydive_watch again with after set to cursor."
        }
        return .object(output)
    }

    func waitChange(after cursor: Int, ms: Int) async {
        let deadline = ContinuousClock.now + .milliseconds(ms)
        while recorder.revision <= cursor, !stage.terminal, ContinuousClock.now < deadline {
            do { try await Task.sleep(for: .milliseconds(60)) } catch { return }
        }
        // 连续按键会在同一瞬间到达，稍等片刻一起返回。
        if !stage.terminal { try? await Task.sleep(for: .milliseconds(60)) }
    }

    func note(_ stage: TaskStage, _ detail: String) {
        guard !self.stage.terminal, self.stage != .stopping || stage.terminal else { return }
        events.append(TaskEvent(stage: stage, message: detail, ms: ServiceProbe.elapsed(start)))
    }

    func finish(_ value: TaskResult) {
        guard !stage.terminal, value.stage.terminal else { return }
        result = value
        note(value.stage, value.detail)
        pendingTimeout?.cancel()
        pendingTimeout = nil
        for pair in waiters.values {
            pair.1.cancel()
            pair.0.resume()
        }
        waiters.removeAll()
    }

    func wait(ms: Int) async {
        guard ms > 0, !stage.terminal else { return }
        let key = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let timeout = Task { [weak self] in
                    do { try await Task.sleep(for: .milliseconds(ms)) } catch { return }
                    self?.resume(key)
                }
                waiters[key] = (continuation, timeout)
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.resume(key) }
        }
    }

    private func resume(_ key: UUID) {
        if let waiter = waiters.removeValue(forKey: key) {
            waiter.1.cancel()
            waiter.0.resume()
        }
    }

    var statusTitle: String {
        if stage == .draft && input.mode == .send { return Outcome.unsent.title }
        if outcome?.evidence == "skydive_ended" { return "已结束" }
        return (ending?.stage ?? stage).title
    }

    var safeToRetry: Bool {
        guard let result else { return false }
        if ["launch_failed", "queue_expired", "withdrawn", "approval_expired"].contains(result.evidence) { return true }
        return result.stage == .failed && result.evidence.hasPrefix("handoff_")
            && HandoffFault(rawValue: result.detail)?.canRetry == true
    }

    var payload: JSON {
        var output: [String: JSON] = [
            "taskId": .string(id.uuidString), "status": .string(stage.rawValue),
            "source": .string(input.client), "mode": .string(input.mode.rawValue),
            "terminal": .bool(stage.terminal), "verified": .bool(stage == .verified),
            "createdAt": .string(created.ISO8601Format()), "elapsedMs": .number(Int64(elapsed)),
            "timeline": .list(events.map(\.json)), "evidence": .string(result?.evidence ?? "pending"),
            "detail": .string(events.last?.message ?? ""),
        ]
        if stage.terminal { output["safeToRetry"] = .bool(safeToRetry) }
        if let metrics = result?.handoff, !metrics.isEmpty {
            output["handoff"] = .object(metrics.mapValues { .number(Int64($0)) })
        }
        if let reply { output["skydiveReply"] = .string(reply) }
        if !recorder.steps.isEmpty {
            output["steps"] = .list(recorder.steps.suffix(60).map(\.json))
            output["stepCount"] = .number(Int64(recorder.steps.count))
        }
        if let screenText { output["screenText"] = .string(screenText) }
        if let expected = input.expectedApp { output["expectedApp"] = .string(expected) }
        if stage == .draft {
            output["submitted"] = false
            output["nextAction"] = "Review the existing text in Skydive. Submit manually if appropriate."
        }
        if stage == .approval { output["nextAction"] = "Review the request in SayGo > Tasks." }
        if stage == .unverified { output["nextAction"] = "Check the result in Skydive. Do not resend automatically." }
        return .object(output)
    }
}
