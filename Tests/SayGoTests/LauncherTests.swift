import Foundation
import SayGoCore
import SayGoLink
import XCTest

@testable import SayGo

private actor AttemptCounter {
    var count = 0
    func hit() -> Int {
        count += 1
        return count
    }
}

final class LauncherTests: XCTestCase {
    private let button = CGRect(x: 955, y: 51, width: 24, height: 24)

    private func control(_ title: String, x: CGFloat = 0) throws -> LauncherState.Button {
        try XCTUnwrap(.init([title], frame: button.offsetBy(dx: x, dy: 0), enabled: true))
    }

    func testSharedLauncherSlotDuringInput() throws {
        let stop = try control("Stop Skydive")
        for title in ["Speak to Skydive", "Send this request to Skydive", "向 Skydive 发送此请求"] {
            var window = LauncherState(buttons: [stop, try control(title)], editorCount: 1, launcher: true)
            XCTAssertNil(window.block)
            XCTAssertTrue(window.taskStops.isEmpty)
            window.buttons.append(try control("Stop generating"))
            XCTAssertEqual(window.block, .busy)
            XCTAssertEqual(window.taskStops, [2])
        }
    }

    func testVisibleStopAndVoiceVeto() throws {
        let stop = try control("Stop Skydive")
        let speak = try control("Speak to Skydive")
        XCTAssertEqual(LauncherState(buttons: [stop], editorCount: 1, launcher: true).block, .busy)
        XCTAssertEqual(LauncherState(buttons: [stop, speak], editorCount: 1).block, .busy)
        for count in [0, 2] {
            XCTAssertEqual(LauncherState(buttons: [stop, speak], editorCount: count, launcher: true).block, .busy)
        }
        let distinct = try control("Speak to Skydive", x: 30)
        XCTAssertEqual(LauncherState(buttons: [stop, distinct], editorCount: 1, launcher: true).block, .busy)
        for label in ["Cancel voice", "Mute microphone", "取消语音连接", "麦克风静音"] {
            let voice = try control(label)
            XCTAssertEqual(LauncherState(buttons: [stop, speak, voice], editorCount: 1, launcher: true).block, .voice)
        }
        XCTAssertNil(LauncherState.Button(["Stop Skydive"], frame: .zero, enabled: true))
        XCTAssertNil(LauncherState.Button(["Stop Skydive"], frame: button, enabled: false))
        XCTAssertNil(LauncherState.Action.parse("Stop Skydive keyboard shortcut"))
        XCTAssertEqual(LauncherState.Action.parse(" STOP TASK\n"), .stop)
    }

    func testWindowPresenceAndShortTransitions() throws {
        XCTAssertTrue(LauncherState.visible(button, among: [button.insetBy(dx: -10, dy: -10)]))
        XCTAssertFalse(LauncherState.visible(button, among: []))
        XCTAssertFalse(LauncherState.visible(button, among: [button.offsetBy(dx: 15, dy: 24)]))
        var wait = LauncherWait()
        XCTAssertFalse(try wait.ready(block: .busy, editors: 0, elapsed: .zero))
        XCTAssertFalse(try wait.ready(block: .busy, editors: 0, elapsed: .milliseconds(80)))
        XCTAssertTrue(try wait.ready(block: nil, editors: 1, elapsed: .milliseconds(160)))
        XCTAssertFalse(try wait.ready(block: .voice, editors: 0, elapsed: .milliseconds(700)))
        XCTAssertFalse(try wait.ready(block: .voice, editors: 0, elapsed: .milliseconds(900)))
        XCTAssertThrowsError(try wait.ready(block: .voice, editors: 0, elapsed: .seconds(1))) {
            XCTAssertEqual($0 as? HandoffFault, .voice)
        }
        XCTAssertThrowsError(try wait.ready(block: nil, editors: 2, elapsed: .seconds(3))) {
            XCTAssertEqual($0 as? HandoffFault, .editor)
        }
    }

    @MainActor func testApprovalsDoNotBlockVoiceAndSuccessfulCommandsStayDeduplicated() async throws {
        let hits = AttemptCounter()
        let center = TaskCenter { _, _ in
            _ = await hits.hit()
            return .init(.delivered, "", "submission_observed")
        }
        let waiting = try center.submit(
            TaskInput(.init(name: "skydive_submit", arguments: ["instruction": "other"], client: "codex")), approve: false
        ).get()
        for _ in 0..<2 {
            let result = try await center.deliverVoice("open Finder", mode: .send, retain: true)
            XCTAssertEqual(result, .sent)
        }
        XCTAssertEqual(waiting.stage, .approval)
        let count = await hits.count
        XCTAssertEqual(count, 1)
        XCTAssertEqual(center.pending, 1)
        center.cancel(waiting)
    }

    @MainActor func testVoiceFollowsInFlightRequestAndCancellationIsLocal() async throws {
        let hits = AttemptCounter()
        let center = TaskCenter { order, _ in
            _ = await hits.hit()
            if order.input.client != "voice" { try await Task.sleep(for: .milliseconds(120)) }
            return .init(.draft, "", "exact_draft_readback")
        }
        let competing = try center.submit(
            TaskInput(.init(name: "skydive_submit", arguments: ["instruction": "other"], client: "codex")), approve: true
        ).get()
        let waiting = Task { try await center.deliverVoice("second", mode: .draft, retain: false) }
        await Task.yield()
        waiting.cancel()
        do {
            _ = try await waiting.value
            XCTFail("Unexpected delivery")
        } catch {
            XCTAssertTrue(error is CancellationError || error as? HandoffFault == .queue)
        }
        let outcome = try await center.deliverVoice("third", mode: .draft, retain: false)
        XCTAssertEqual(outcome, .draft)
        XCTAssertEqual(competing.stage, .draft)
        let count = await hits.count
        XCTAssertEqual(count, 2)
        XCTAssertEqual(center.tickets.count, 1)
        XCTAssertEqual(center.pending, 0)
    }

    @MainActor func testRetryOnlyWhenNothingWasWritten() async throws {
        for failure in [HandoffFault.busy, .draft, .editor, .voice, .uncertain, .changed, .mode] {
            let hits = AttemptCounter()
            let center = TaskCenter { _, _ in
                if await hits.hit() == 1 { throw failure }
                return .init(.delivered, "", "submission_observed")
            }
            do {
                _ = try await center.deliverVoice("open Finder", mode: .send, retain: true)
                XCTFail("Expected failure")
            } catch {
                XCTAssertEqual(error as? HandoffFault, failure.outcome == .uncertain ? .uncertain : failure)
            }
            let first = try XCTUnwrap(center.tickets.first)
            XCTAssertEqual(first.payload["safeToRetry"], .bool(failure.canRetry))
            do {
                let result = try await center.deliverVoice("open Finder", mode: .send, retain: true)
                XCTAssertTrue(failure.canRetry)
                XCTAssertEqual(result, .sent)
            } catch {
                XCTAssertFalse(failure.canRetry)
                XCTAssertEqual(error as? HandoffFault, .uncertain)
            }
            let count = await hits.count
            XCTAssertEqual(count, failure.canRetry ? 2 : 1)
        }
    }

    func testAutomaticSubmissionUsesOnlyOneVerifiedRoute() throws {
        let paired = LauncherState(
            buttons: [try control("Stop Skydive"), try control("Speak to Skydive")], editorCount: 1, launcher: true)
        XCTAssertTrue(paired.restingEditor)
        var task = paired
        task.buttons.append(try control("Stop task"))
        XCTAssertFalse(task.restingEditor)
        func route(
            _ send: Bool = true, _ count: Int = 0, exact: Bool = true, delay: Int = 145, focus: Bool = true,
            known: Bool = true, cancelled: Bool = false
        ) -> SubmitRoute {
            SubmitRoute.choose(
                send: send, buttons: count, exact: exact, stable: .milliseconds(delay),
                recognized: known, focused: focus, cancelled: cancelled)
        }
        XCTAssertEqual(route(false), .keepDraft)
        XCTAssertEqual(route(false, 1), .keepDraft)
        XCTAssertEqual(route(true, 1), .button)
        XCTAssertEqual(route(true, 2), .wait)
        XCTAssertEqual(route(true, 1, exact: false), .wait)
        XCTAssertEqual(route(exact: false), .wait)
        XCTAssertEqual(route(focus: false), .wait)
        XCTAssertEqual(route(known: false), .wait)
        XCTAssertEqual(route(delay: 129), .wait)
        XCTAssertEqual(route(delay: 130), .focusedReturn)
        XCTAssertEqual(route(cancelled: true), .keepDraft)
        XCTAssertEqual(route(true, 1, cancelled: true), .keepDraft)
    }

    func testReturnFollowsStablePostWriteControls() throws {
        let text = LauncherState(
            buttons: [try control("Speak to Skydive"), try control("Stop Skydive")], editorCount: 1, launcher: true)
        XCTAssertFalse(text.acceptsReturn(enabledButtons: 3))
        let start = ContinuousClock.now
        var readiness = SubmissionReadiness()
        func sample(_ milliseconds: Int, _ buttons: Int, focus: EditorFocus = .held) -> SubmitRoute {
            readiness.next(
                send: true, buttons: 0, exact: true, resting: text.acceptsReturn(enabledButtons: buttons),
                focus: focus, cancelled: false, now: start + .milliseconds(milliseconds))
        }
        XCTAssertEqual(sample(0, 3), .wait)
        XCTAssertEqual(sample(80, 2), .wait)
        XCTAssertEqual(sample(209, 2), .wait)
        XCTAssertEqual(sample(210, 2), .focusedReturn)
        XCTAssertEqual(sample(211, 3), .wait)
        XCTAssertEqual(sample(340, 2), .wait)
        XCTAssertEqual(sample(469, 2, focus: .unavailable), .wait)
        XCTAssertEqual(sample(500, 2), .wait)
        XCTAssertEqual(sample(630, 2), .focusedReturn)
        XCTAssertFalse(readiness.lostFocus)
        XCTAssertEqual(sample(631, 2, focus: .moved), .wait)
        XCTAssertTrue(readiness.lostFocus)
        XCTAssertEqual(sample(700, 2), .wait)
        XCTAssertEqual(sample(1100, 2), .wait)
    }

    func testKnownDismissControlAndUnknownButtons() throws {
        var bar = LauncherState(
            buttons: [
                try control("Speak to Skydive"), try control("Stop Skydive"),
                try control("Stop and hide composer", x: -180),
            ], editorCount: 1, launcher: true)
        XCTAssertTrue(bar.acceptsReturn(enabledButtons: 3))
        XCTAssertNil(bar.block)
        XCTAssertFalse(bar.acceptsReturn(enabledButtons: 4))
        bar.buttons.append(try control("Stop and hide composer", x: -150))
        XCTAssertFalse(bar.acceptsReturn(enabledButtons: 4))
        bar.buttons.removeLast()
        bar.buttons.append(try control("Stop task"))
        XCTAssertEqual(bar.block, .busy)
        XCTAssertFalse(bar.acceptsReturn(enabledButtons: 4))
        XCTAssertNil(LauncherState.Action.parse("Stop and hide composer while running"))
    }

    func testUnstableTextAndCancellationPreventReturn() {
        var readiness = SubmissionReadiness()
        let start = ContinuousClock.now
        func sample(_ elapsed: Int, exact: Bool = true, buttons: Int = 0, cancel: Bool = false, send: Bool = true)
            -> SubmitRoute
        {
            readiness.next(
                send: send, buttons: buttons, exact: exact, resting: buttons == 0,
                focus: .held, cancelled: cancel, now: start + .milliseconds(elapsed))
        }
        XCTAssertEqual(sample(0), .wait)
        XCTAssertEqual(sample(120, exact: false), .wait)
        XCTAssertEqual(sample(200), .wait)
        XCTAssertEqual(sample(320, buttons: 2), .wait)
        XCTAssertEqual(sample(450), .wait)
        XCTAssertEqual(sample(570, buttons: 1), .button)
        XCTAssertEqual(sample(580, buttons: 1, cancel: true), .keepDraft)
        XCTAssertEqual(sample(600), .wait)
        XCTAssertEqual(sample(740, cancel: true), .keepDraft)
        XCTAssertEqual(sample(900, send: false), .keepDraft)
    }

    func testTransientControlsAfterWritingDoNotAbandonSending() {
        var gate = DraftReadback()
        func read(_ value: String?, editors: Int = 1, same: Bool = true, blocked: Bool = false) -> DraftReadback.Step {
            gate.next(editors: editors, sameTarget: same, blocked: blocked, value: value, expected: "open Finder")
        }
        XCTAssertEqual(read(""), .wait)
        XCTAssertEqual(read(nil, editors: 0), .wait)
        XCTAssertEqual(read("open Finder", blocked: true), .blocked)
        XCTAssertEqual(read(nil), .wait)
        XCTAssertEqual(read("open Finder"), .exact)
        XCTAssertEqual(read("open Finder!"), .changed)
        XCTAssertEqual(read(""), .changed)
        XCTAssertEqual(read("open Finder", same: false), .changed)
    }

    func testLateFocusCanStillSubmit() {
        var readiness = SubmissionReadiness()
        let start = ContinuousClock.now
        func sample(_ elapsed: Int, _ focus: EditorFocus) -> SubmitRoute {
            readiness.next(
                send: true, buttons: 0, exact: true, resting: true, focus: focus, cancelled: false,
                now: start + .milliseconds(elapsed))
        }
        XCTAssertEqual(sample(0, .moved), .wait)
        XCTAssertFalse(readiness.lostFocus)
        XCTAssertEqual(sample(60, .held), .wait)
        XCTAssertEqual(sample(190, .held), .focusedReturn)
        XCTAssertEqual(sample(250, .moved), .wait)
        XCTAssertTrue(readiness.lostFocus)
        XCTAssertEqual(sample(310, .held), .wait)
        XCTAssertEqual(sample(600, .held), .wait)
    }

    func testSubmissionProofNeedsClearedOrReplacedEditor() {
        func judge(_ value: String?, busy: Bool = false, editors: Int = 1, replacement: String? = nil) -> SubmissionProof {
            .judge(value: value, expected: "one", busy: busy, editors: editors, replacement: replacement)
        }
        XCTAssertEqual(judge(""), .sent)
        XCTAssertEqual(judge("one"), .wait)
        XCTAssertEqual(judge("one", busy: true), .wait)
        XCTAssertEqual(judge("one\n"), .changed)
        XCTAssertEqual(judge(nil, busy: true, editors: 0), .sent)
        XCTAssertEqual(judge(nil, busy: true, replacement: ""), .sent)
        XCTAssertEqual(judge(nil, busy: true, replacement: "one"), .wait)
        XCTAssertEqual(judge(nil, replacement: ""), .wait)
        XCTAssertEqual(judge(nil, editors: 0), .wait)
        XCTAssertEqual(judge(nil, busy: true, editors: -1), .wait)
    }

    @MainActor func testSlowLaunchOutlivesQueueLimit() async throws {
        let center = TaskCenter { _, _ in
            try await Task.sleep(for: .milliseconds(7400))
            return .init(.delivered, "", "submission_observed")
        }
        let result = try await center.deliverVoice("open Finder", mode: .send, retain: true)
        XCTAssertEqual(result, .sent)
    }

    @MainActor func testFailedAutomaticSendIsDifferentFromRequestedDraft() async throws {
        let center = TaskCenter { _, _ in .init(.draft, Outcome.unsentDetail, "draft_without_submit") }
        let sent = try await center.deliverVoice("one", mode: .send, retain: true)
        XCTAssertEqual(sent, .unsent)
        let ticket = try XCTUnwrap(center.tickets.first)
        XCTAssertEqual(ticket.payload["submitted"], false)
        XCTAssertEqual(ticket.statusTitle, Outcome.unsent.title)
        XCTAssertFalse(ticket.safeToRetry)
        let draft = try await center.deliverVoice("two", mode: .draft, retain: true)
        XCTAssertEqual(draft, .draft)
        XCTAssertEqual(center.tickets.first?.statusTitle, Outcome.draft.title)
    }

    func testReservationReleasePreservesOtherCommands() {
        var policy = Policy()
        XCTAssertTrue(policy.reserve("打开访达"))
        XCTAssertTrue(policy.reserve("打开计算器"))
        policy.release("打开 计算器！")
        XCTAssertFalse(policy.reserve("打开访达"))
        XCTAssertTrue(policy.reserve("打开计算器"))
        XCTAssertTrue(HandoffFault.busy.continuesListening)
        XCTAssertFalse(HandoffFault.uncertain.continuesListening)
    }
}
