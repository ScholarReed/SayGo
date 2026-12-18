import AppKit
import Foundation
import SayGoCore
import XCTest

@testable import SayGo

private actor CallLog {
    private var texts: [String] = []
    var count: Int { texts.count }
    func add(_ text: String) { texts.append(text) }
    func take() -> [String] {
        defer { texts = [] }
        return texts
    }
}

final class WorkflowTests: XCTestCase {
    func testQuietLeadTailAndSplitFrames() throws {
        var gate = Segmenter(threshold: 0.01, silence: 0.50)
        let silence = Data(count: 640)
        let sound = Data(repeating: 22, count: 640)
        let before = gate.consume(Data(count: 640 * 120))
        XCTAssertTrue(before.allSatisfy { if case .level = $0 { true } else { false } })
        let start = gate.consume(sound + sound + sound + sound.prefix(50))
        XCTAssertFalse(start.contains { if case .begin = $0 { true } else { false } })
        let output = gate.consume(sound.dropFirst(50) + sound + sound + sound + sound)
        let lead = try XCTUnwrap(output.compactMap { if case .begin(let data) = $0 { data } else { nil } }.first)
        XCTAssertTrue(lead.starts(with: silence))
        XCTAssertTrue(lead.suffix(640 * 4) == sound + sound + sound + sound)
        XCTAssertFalse(gate.consume(Data(count: 24 * 640)).contains(.end))
        XCTAssertTrue(gate.consume(silence).contains(.end))
        XCTAssertFalse(gate.consume(silence).contains(.end))
    }

    func testLongOrShortNoiseIsNeverCommitted() {
        var gate = Segmenter(threshold: 0.01, silence: 0.5)
        let transient = Data(repeating: 32, count: 640 * 4) + Data(count: 640 * 25)
        XCTAssertTrue(gate.consume(transient).contains(.discard))
        let output = gate.consume(Data(repeating: 32, count: 640 * 1400) + Data(count: 640 * 28))
        XCTAssertEqual(output.filter { $0 == .discard }.count, 1)
        XCTAssertFalse(output.contains(.end))
    }

    func testPauseAndResumeSurroundShortSilence() {
        var gate = Segmenter(threshold: 0.01, silence: 0.8)
        let sound = Data(repeating: 22, count: 640 * 12)
        func marks(_ data: Data) -> [Segmenter.Output] {
            gate.consume(data).filter { [.pause, .resume, .end].contains($0) }
        }
        XCTAssertEqual(marks(sound + Data(count: 640 * 14)), [])
        XCTAssertEqual(marks(Data(count: 640 * 4)), [.pause])
        XCTAssertEqual(marks(sound), [.resume])
        XCTAssertEqual(marks(Data(count: 640 * 40)), [.pause, .end])
        XCTAssertEqual(marks(Data(repeating: 32, count: 640 * 4) + Data(count: 640 * 30)), [])
    }

    @MainActor func testEarlyVerdictIsReusedOnlyForSameWords() async throws {
        let log = CallLog()
        func make(_ word: String = "") -> EarlyJudge {
            EarlyJudge(wakeWord: word) { text in
                await log.add(text)
                return Verdict(command: true, confidence: 0.9)
            }
        }
        let same = make()
        same.update("打开访达")
        XCTAssertEqual(same.attempts, 0)
        same.setPaused(true)
        _ = try await same.verdict(for: "打开访达。")
        XCTAssertTrue(same.reused)
        var calls = await log.take()
        XCTAssertEqual(calls, ["打开访达"])

        for final in ["打开访达？", "不要打开访达", "打开访达和计算器"] {
            let changed = make()
            changed.setPaused(true)
            changed.update("打开访达")
            _ = try await changed.verdict(for: final)
            XCTAssertFalse(changed.reused)
            calls = await log.take()
            XCTAssertEqual(calls.last, final)
        }

        let wake = make("小鸽")
        wake.setPaused(true)
        wake.update("今天吃什么")
        XCTAssertEqual(wake.attempts, 0)
        wake.update("小鸽，打开访达")
        wake.update("小鸽，打开访达和")
        wake.update("小鸽，打开访达和计算器")
        XCTAssertEqual(wake.attempts, 2)
        wake.cancel()
    }

    @MainActor func testFailedEarlyVerdictFallsBackToFreshRequest() async throws {
        let log = CallLog()
        let early = EarlyJudge(wakeWord: "") { text in
            await log.add(text)
            if await log.count == 1 { throw ConnectionError.timeout }
            return Verdict(command: false, confidence: 0.7)
        }
        early.setPaused(true)
        early.update("打开访达")
        let verdict = try await early.verdict(for: "打开访达")
        XCTAssertFalse(verdict.command)
        XCTAssertFalse(early.reused)
        let count = await log.count
        XCTAssertEqual(count, 2)
    }

    func testWakePhraseAndDebounce() {
        XCTAssertEqual(Policy.candidate("小鸽，打开访达。", wakeWord: "小鸽"), "打开访达。")
        XCTAssertNil(Policy.candidate("嘿小鸽，打开访达", wakeWord: "小鸽"))
        XCTAssertNil(Policy.candidate("小鸽！", wakeWord: "小鸽"))
        XCTAssertEqual(Policy.candidate("hey MAC, open Finder", wakeWord: "Hey Mac"), "open Finder")
        XCTAssertNil(Policy.candidate(String(repeating: "A", count: 2001), wakeWord: ""))
        var policy = Policy()
        let now = Date()
        XCTAssertTrue(policy.reserve("打开访达", now: now))
        XCTAssertFalse(policy.reserve("打开 访达！", now: now.addingTimeInterval(10)))
        XCTAssertTrue(policy.reserve("打开访达", now: now.addingTimeInterval(12)))
    }

    func testHandoffVetoAndExistingEditor() throws {
        for value: String? in [nil, " ", "草稿"] {
            XCTAssertThrowsError(try HandoffRule.verifyInput(value, editorCount: 1, busy: false))
        }
        XCTAssertThrowsError(try HandoffRule.verifyInput("", editorCount: 1, busy: true))
        XCTAssertThrowsError(try HandoffRule.verifyInput("", editorCount: 2, busy: false))
        XCTAssertThrowsError(try HandoffRule.verifyInput("", editorCount: 0, busy: false))
        XCTAssertNoThrow(try HandoffRule.verifyInput("", editorCount: 1, busy: false))
        XCTAssertEqual(LauncherState.Action.parse("stop skydive"), .stopLauncher)
        XCTAssertEqual(LauncherState.Action.parse("取消语音连接"), .voice)
        XCTAssertEqual(LauncherState.Action.parse("send this request to skydive"), .send)
    }

    @MainActor func testSettingsAndModelSelection() throws {
        let name = "test.saygo." + UUID().uuidString
        let isolated = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { isolated.removePersistentDomain(forName: name) }
        let app = Studio(storage: isolated)
        app.linked = Set(Service.allCases)
        app.preferences.speech.model = "volc.bigasr.sauc.duration"
        app.preferences.gpt.models = ["gpt-6", "gpt-5.6"]
        app.preferences.gpt.base = "https://example.org/v1"
        app.preferences.largeText = true
        app.preferences.wakeWord = "小鸽"
        app.selectModel(.gpt, "gpt-5.6")
        XCTAssertEqual(app.selectedModel.model, "gpt-5.6")
        app.phase = .speech
        app.selectModel(.deepSeek, "deepseek-flash")
        XCTAssertEqual(app.selectedModel.service, .gpt)
        app.records.append(.init(text: "只能在内存中保存", outcome: .draft))
        let restored = Studio(storage: isolated)
        XCTAssertEqual(restored.preferences, app.preferences)
        XCTAssertTrue(restored.records.isEmpty)
        XCTAssertFalse(restored.listening)
        XCTAssertTrue(restored.linked.isEmpty)
        app.clearRecords()
        XCTAssertTrue(app.records.isEmpty)
        app.stop()
        XCTAssertEqual(app.phase, .off)
        XCTAssertTrue(app.meter.levels.allSatisfy { $0 == 0 })
    }

    @MainActor func testTrayMenuShowsStateTasksAndModels() throws {
        let suite = "test.tray." + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let studio = Studio(storage: prefs)
        studio.linked = [.speech, .gpt, .offlineSpeech, .localIntent]
        var opened = [Page]()
        let menu = NSMenu()
        TrayMenu.fill(menu, studio: studio, actions: .init(open: { opened.append($0) }, updates: {}, quit: {}))
        let titles = menu.items.filter { !$0.isSeparatorItem }.map(\.title)
        XCTAssertEqual(
            titles, ["监听已关闭", TrayMenu.listenTitle(studio), "电脑任务", "语音识别", "指令判断", "打开主窗口", "偏好设置", "检查更新…", "退出 SayGo"])
        XCTAssertFalse(menu.items[0].isEnabled)
        let voices = try XCTUnwrap(menu.items.first { $0.title == "语音识别" }?.submenu)
        XCTAssertEqual(voices.items.filter { $0.state == .on }.count, 1)
        let tasks = try XCTUnwrap(menu.items.first { $0.title == "电脑任务" })
        _ = tasks.target?.perform(tasks.action)
        XCTAssertEqual(opened, [.tasks])
        studio.banner = "很长的一段提示文字，用来确认菜单里的副标题会被截短，不会把整个菜单撑得很宽。"
        XCTAssertLessThanOrEqual(TrayMenu.summary(studio).count, 42)
    }

    @MainActor func testDockAndSharedOfflineSelection() throws {
        let suite = "test.preferences." + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let studio = Studio(storage: prefs)
        XCTAssertTrue(studio.showInDock)
        var applied = true
        studio.updateDock = { applied = $0 }
        studio.showInDock = false
        XCTAssertFalse(applied)
        XCTAssertFalse(Studio(storage: prefs).showInDock)
        studio.linked = [.speech, .gpt, .offlineSpeech, .localIntent]
        studio.selectModel(.speech, Service.speech.defaultModel)
        studio.selectModel(.gpt, Service.gpt.defaultModel)
        XCTAssertEqual(studio.preferences.voice, .speech)
        XCTAssertEqual(studio.preferences.judge, .gpt)
        studio.useOffline()
        XCTAssertTrue(studio.canListen)
        let saved = Studio(storage: prefs)
        XCTAssertEqual(saved.preferences.voice, .offlineSpeech)
        XCTAssertEqual(saved.preferences.judge, .localIntent)
    }

    @MainActor func testOfflineRecoveryAndCatalogRefresh() throws {
        let studio = Studio()
        studio.preferences.delivery = .send
        studio.preferences.voice = .speech
        studio.preferences.judge = .gpt
        studio.linked = [.speech, .gpt, .localIntent, .offlineSpeech]
        studio.recoverUnavailableSelection()
        XCTAssertEqual(studio.preferences.delivery, .send)
        let current = studio.preferences.gpt
        let editor = ServiceEditor(current, hasKey: true)
        try editor.refreshCatalog(["another-model"], studio: studio)
        XCTAssertFalse(editor.dirty)
        XCTAssertEqual(studio.preferences.gpt.model, current.model)
        XCTAssertEqual(studio.preferences.gpt.models, [current.model, "another-model"])
        editor.profile.model = "another-model"
        XCTAssertTrue(editor.dirty)
        studio.linked.remove(.gpt)
        studio.recoverUnavailableSelection()
        XCTAssertEqual(studio.preferences.judge, .localIntent)
        XCTAssertEqual(studio.preferences.voice, .offlineSpeech)
        XCTAssertEqual(studio.preferences.delivery, .preview)
        XCTAssertEqual(studio.preferences.gpt.model, current.model)
        XCTAssertTrue(studio.canListen)
        XCTAssertNotNil(studio.banner)
    }

    @MainActor func testLabInvalidAndCancellation() async {
        let app = Studio()
        app.lab.run(app)
        XCTAssertNotNil(app.lab.error)
        app.linked = Set(Service.allCases)
        app.lab.edit("   ")
        app.lab.run(app)
        await Task.yield()
        app.lab.cancel()
        XCTAssertFalse(app.lab.busy)
        XCTAssertTrue(app.lab.trials.isEmpty)
    }

    func testSyntheticAudioSegmentation() throws {
        guard let source = ProcessInfo.processInfo.environment["SAYGO_AUDIO"] else { return }
        let pcm = try AudioFile.decode(URL(fileURLWithPath: source))
        var gate = Segmenter(threshold: 0.012, silence: 0.8)
        let outputs = gate.consume(pcm + Data(count: 32000))
        let starts = outputs.filter { if case .begin = $0 { true } else { false } }
        XCTAssertEqual(starts.count, 1)
        XCTAssertEqual(outputs.filter { $0 == .end }.count, 1)
        XCTAssertFalse(outputs.contains(.discard))
    }

    func testDesktopPreflight() throws {
        guard ProcessInfo.processInfo.environment["SAYGO_DESKTOP_CHECKS"] == "1" else { return }
        let target = try XCTUnwrap(Skydive.installed())
        XCTAssertNoThrow(try Skydive.verifyBundle(target))
        XCTAssertThrowsError(try Skydive.verifyBundle(Bundle.main.bundleURL))
        XCTAssertNoThrow(try MicWatch.anotherUser())
    }

    func testProcessingBudget() {
        let now = ContinuousClock.now
        let tenSeconds = Data(count: 320000)
        var gate = Segmenter(threshold: 0.015, silence: 0.8)
        var meterUpdates = 0
        for _ in 0..<6 { meterUpdates += gate.consume(tenSeconds).count }
        let ms = ServiceProbe.elapsed(now)
        XCTAssertEqual(meterUpdates, 750)
        XCTAssertLessThan(ms, 3000)
        print("60 seconds quiet PCM took \(ms) ms")
    }
}
