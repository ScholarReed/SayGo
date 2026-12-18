import Foundation
import SQLite3
import SayGoCore
import SayGoLink
import SwiftUI
import XCTest

@testable import SayGo

final class LiveTests: XCTestCase {
    func testInputsBecomeReadableSteps() {
        var recorder = StepRecorder()
        func add(_ action: InputSample.Action, _ ms: Int, app: String = "计算器", target: String = "", secure: Bool = false)
            -> Int
        {
            recorder.record(.init(action: action, app: app, target: target, secure: secure, ms: ms))
        }
        XCTAssertEqual(add(.text("计"), 0, app: "聚焦"), add(.text("算器"), 80, app: "聚焦"))
        _ = add(.key("Return"), 300, app: "聚焦")
        XCTAssertNotNil(recorder.opened("计算器", ms: 500))
        XCTAssertNil(recorder.opened("计算器", ms: 600))
        _ = add(.down, 1000, target: "5")
        _ = add(.down, 1200, target: "5")
        _ = add(.down, 2000, target: "5")
        _ = add(.down, 2100, target: "加")
        _ = add(.drag, 2150)
        let words = Words(english: false)
        XCTAssertEqual(
            recorder.steps.map { $0.summary(words) },
            ["聚焦 · 输入「计算器」", "聚焦 · 按下 Return", "切换到计算器", "计算器 · 点击「5」 × 2", "计算器 · 点击「5」", "计算器 · 拖动「加」"])
        XCTAssertEqual(recorder.steps.last?.summary(Words(english: true)), "Drag “加” in 计算器")
        XCTAssertEqual(recorder.revision, recorder.steps.map(\.revision).max())
        XCTAssertEqual(recorder.steps[3].brief(words, after: recorder.steps[2]), "点击「5」 × 2")
        XCTAssertEqual(recorder.steps[0].brief(words, after: nil), "聚焦 · 输入「计算器」")
        XCTAssertEqual(recorder.steps[3].brief(Words(english: true), after: recorder.steps[2]), "Click “5” × 2")
    }

    func testProtectedTextIsNeverStored() {
        var recorder = StepRecorder()
        for character in "s3cret" {
            _ = recorder.record(.init(action: .text(String(character)), app: "Safari", secure: true, ms: 10))
        }
        XCTAssertEqual(recorder.steps.count, 1)
        XCTAssertEqual(recorder.steps[0].text, "")
        let output = String(decoding: recorder.steps[0].json.bytes, as: UTF8.self)
        XCTAssertFalse(output.contains("s3"))
        XCTAssertEqual(recorder.steps[0].json["redacted"], true)
        _ = recorder.record(.init(action: .text("ok"), app: "Safari", ms: 20))
        XCTAssertEqual(recorder.steps.count, 2)
    }

    func testKeyNames() {
        XCTAssertEqual(KeyName.parse(code: 49, flags: .maskCommand, characters: " "), .key("⌘Space"))
        XCTAssertEqual(KeyName.parse(code: 17, flags: [.maskCommand, .maskShift], characters: "t"), .key("⇧⌘T"))
        XCTAssertEqual(KeyName.parse(code: 0, flags: [], characters: "计算器"), .text("计算器"))
        XCTAssertEqual(KeyName.parse(code: 36, flags: [], characters: "\r"), .key("Return"))
        XCTAssertNil(KeyName.parse(code: 200, flags: [], characters: "\u{1}"))
    }

    func testLedgerMatchesOnlyTheSubmittedTask() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let folder = root.appending(path: "store")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "primary.sqlite3").path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "CREATE TABLE tasks(id INTEGER PRIMARY KEY, record BLOB)", nil, nil, nil), SQLITE_OK)
        let now = Date()
        func insert(_ id: Int, _ request: String, _ state: String, _ reason: String?, at time: Date) throws {
            var record: [String: Any] = ["request": request, "state": state, "created": time.timeIntervalSince1970]
            record["reason"] = reason
            let hex = try JSONSerialization.data(withJSONObject: record).map { String(format: "%02x", $0) }.joined()
            XCTAssertEqual(sqlite3_exec(db, "INSERT INTO tasks VALUES(\(id), x'\(hex)')", nil, nil, nil), SQLITE_OK)
        }
        try insert(1, "打开访达", "done", "success", at: now.addingTimeInterval(-600))
        try insert(2, "打开备忘录", "running", nil, at: now)
        try insert(3, "别的任务", "done", "success", at: now)
        sqlite3_close(db)
        let ledger = TaskLedger(root: root)
        XCTAssertEqual(ledger.find("打开备忘录", since: now)?.ended, false)
        XCTAssertNil(ledger.find("打开访达", since: now))
        XCTAssertNil(ledger.find("打开计算器", since: now))
        XCTAssertEqual(ledger.find("别的任务", since: now)?.reason, "success")
        XCTAssertNil(TaskLedger(root: root.appending(path: "none")).find("VF", since: now))
    }

    func testOnlyNewDrawnTextBecomesReply() {
        let before = [ScreenFeed.Line(text: "结果是 54。", y: 0.8), .init(text: "已打开文本编辑", y: 0.3)]
        let after = [
            ScreenFeed.Line(text: "已打开文木编辑", y: 0.301), .init(text: "结果是 54。", y: 0.5),
            .init(text: "结果是 54。", y: 0.8),
        ]
        XCTAssertEqual(ScreenFeed.added(after, since: before), "结果是 54。")
        XCTAssertEqual(ScreenFeed.added(before, since: before), "")
        let cleared = ScreenFeed.kept(before, in: [])
        XCTAssertEqual(ScreenFeed.added(before, since: cleared), "结果是 54。\n已打开文本编辑")
    }

    @MainActor func testDrawnReplyIsReadLineByLine() throws {
        let note = VStack(alignment: .leading, spacing: 6) {
            Text("分辨率：1728 × 1117（默认缩放）")
            Text("内存：64 GB")
        }.font(.system(size: 18)).foregroundStyle(.white).padding(14)
            .background(.black, in: RoundedRectangle(cornerRadius: 16)).position(x: 1200, y: 400)
            .frame(width: 1728, height: 1117)
        let renderer = ImageRenderer(content: note)
        renderer.scale = 2
        let text = ScreenFeed.recognize(try XCTUnwrap(renderer.cgImage)).map(\.text).joined(separator: "\n")
        // 不同系统版本的识别模型会认错个别汉字，这里只核对数字和分行。
        let lines = text.split(separator: "\n")
        XCTAssertGreaterThanOrEqual(lines.count, 2, text)
        XCTAssertTrue(lines.contains { $0.contains("1728") && $0.contains("1117") }, text)
        XCTAssertTrue(lines.contains { $0.contains("64") && !$0.contains("1117") }, text)
    }

    func testEndingFollowsReportedState() {
        func stage(_ state: String, _ reason: String?, opened: Bool = false) -> TaskStage {
            Skydive.ended(.init(state: state, reason: reason), opened: opened).stage
        }
        XCTAssertEqual(stage("done", "success"), .completed)
        XCTAssertEqual(stage("done", "success", opened: true), .verified)
        XCTAssertEqual(stage("done", "paused", opened: true), .cancelled)
        XCTAssertEqual(stage("done", nil, opened: true), .verified)
        let quiet = Skydive.ended(.init(state: "done", reason: nil), opened: false)
        XCTAssertEqual(quiet.stage, .completed)
        XCTAssertEqual(quiet.evidence, "skydive_ended")
        XCTAssertEqual(stage("failed", nil), .failed)
    }

    @MainActor func testWatchReturnsNewStepsAndPicture() async throws {
        let place = "/tmp/vf-" + UUID().uuidString
        let endpoint = LocalEndpoint(folder: place)
        let center = TaskCenter { _, progress in
            await progress(.submitted, "submitted")
            try await Task.sleep(for: .seconds(1))
            return .init(.completed, "done", "skydive_completed")
        }
        center.configure(.direct, endpoint: endpoint)
        defer {
            center.shutdown()
            try? FileManager.default.removeItem(atPath: place)
        }
        let item = try center.submit(
            TaskInput(.init(name: "skydive_submit", arguments: ["instruction": "打开计算器"], client: "codex")), approve: true
        ).get()
        func request(_ after: Int, client: String = "codex") -> Data {
            MCP.request(
                .init(
                    name: "skydive_watch",
                    arguments: ["taskId": .string(item.id.uuidString), "after": .number(Int64(after)), "waitMs": 3000],
                    client: client)
            ).bytes
        }
        let first = request(0)
        let waiting = Task.detached { try endpoint.call(first, client: "codex") }
        try await Task.sleep(for: .milliseconds(150))
        _ = item.recorder.record(.init(action: .down, app: "计算器", target: "5", ms: 1))
        let picture = Data((0..<700_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        _ = item.add((picture, 1280, 800))
        let data = try await waiting.value
        let result = try XCTUnwrap(JSONDecoder().decode(JSON.self, from: XCTUnwrap(data))["result"])
        let value = try XCTUnwrap(result["structuredContent"])
        guard case .list(let steps) = value["steps"], case .list(let content) = result["content"] else { return XCTFail() }
        XCTAssertEqual(steps.first?["detail"], "计算器 · 点击「5」")
        XCTAssertEqual(value["terminal"], false)
        XCTAssertNil(value[MCP.imageKey])
        XCTAssertEqual(content.count, 2)
        XCTAssertEqual(content[1]["data"]?.string.flatMap { Data(base64Encoded: $0) }, picture)
        let cursor = try XCTUnwrap(value["cursor"]?.integer)

        let next = request(cursor)
        let last = try await Task.detached { try endpoint.call(next, client: "codex") }.value
        let end = try XCTUnwrap(JSONDecoder().decode(JSON.self, from: XCTUnwrap(last))["result"]?["structuredContent"])
        XCTAssertEqual(end["terminal"], true)
        XCTAssertEqual(end["steps"], [])
        let other = request(0, client: "claude-code")
        let denied = try await Task.detached { try endpoint.call(other, client: "claude-code") }.value
        let refusal = try JSONDecoder().decode(JSON.self, from: XCTUnwrap(denied))
        XCTAssertEqual(refusal["result"]?["structuredContent"]?["error"], "not_found")
    }

    @MainActor func testFrameHistoryIsBoundedAndKeepsStepPictures() throws {
        let item = Ticket(try TaskInput(.init(name: "x", arguments: ["instruction": "a"], client: "codex")))
        let step = item.recorder.record(.init(action: .down, app: "A", ms: 0))
        let kept = item.add((Data([0]), 1, 1))
        item.recorder.attach(frame: kept, to: step)
        XCTAssertEqual(item.add((Data([0]), 1, 1)), kept)
        for index in 1...60 { _ = item.add((Data([UInt8(index)]), 1, 1)) }
        XCTAssertEqual(item.frames.count, Ticket.frameLimit)
        XCTAssertTrue(item.frames.contains { $0.id == kept })
        item.dropFrames()
        XCTAssertTrue(item.frames.isEmpty)
    }
}
