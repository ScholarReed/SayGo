import SayGoCore
import SwiftUI
import XCTest

@testable import SayGo

final class ChoiceTests: XCTestCase {
    func testCursorSkipsDisabledOptionsAndWraps() {
        let rows = [
            Choice(id: "a", label: "A"),
            Choice(id: "b", label: "B", enabled: false),
            Choice(id: "c", label: "C"),
        ]
        XCTAssertEqual(ChoiceList.move(1, cursor: "a", in: rows), "c")
        XCTAssertEqual(ChoiceList.move(-1, cursor: "a", in: rows), "c")
        XCTAssertEqual(ChoiceList.move(1, cursor: "c", in: rows), "a")
        XCTAssertNil(ChoiceList.move(1, cursor: nil, in: []))
        XCTAssertNil(ChoiceList.move(-1, cursor: "b", in: [rows[1]]))
    }

    @MainActor func testModelsAcrossProvidersAndTruncatedCatalog() throws {
        let studio = Studio()
        studio.linked = [.custom, .deepSeek, .gpt]
        studio.preferences.judge = .deepSeek
        studio.preferences[.custom].models = (0...140).map { "vendor/chat-\($0)" }
        studio.preferences[.custom].model = "vendor/chat-8"
        let options = ChoiceList.engines(studio: studio, speech: false)
        XCTAssertEqual(options.selected, options.rows.first?.id)
        XCTAssertEqual(options.matching("  vEnDor  140 ").map(\.id), ["custom/vendor/chat-140"])
        XCTAssertEqual(options.matching("DeepSeek Flash").count, 1)
        XCTAssertTrue(options.matching("unknown provider").isEmpty)
        XCTAssertEqual(options.matching("  "), options.rows)
        let chosen = try XCTUnwrap(options.matching("vendor/chat-140").first)
        studio.selectModel(.custom, String(chosen.id.dropFirst("custom/".count)))
        XCTAssertEqual(studio.preferences.judge, .custom)
        XCTAssertEqual(studio.selectedModel.model, "vendor/chat-140")
    }

    @MainActor func testBillingLanguageAndHardware() {
        let studio = Studio()
        let t = Words(english: true)
        let options = ChoiceList.models(Profile(.speech), t: t)
        XCTAssertEqual(Set(options.rows.map(\.label)).count, options.rows.count)
        let languages = ChoiceList.languages(Profile(.offlineSpeech), t: t)
        XCTAssertEqual(languages.rows.count, Set(languages.rows.map(\.id)).count)
        XCTAssertEqual(languages.rows.count, OfflineSpeech.languages.count + 1)
        XCTAssertTrue(languages.matching("日本").contains { $0.id == "ja" })
        let devices = ChoiceList.devices([.init(id: "in", name: "Mic")], selected: "gone", t: t)
        XCTAssertEqual(devices.rows.first(where: { $0.id == "gone" })?.enabled, false)
        XCTAssertEqual(ChoiceList.move(1, cursor: "", in: devices.rows), "in")
        studio.preferences.english = true
        studio.linked = [.localIntent]
        XCTAssertTrue(ChoiceList.engines(studio: studio, speech: false).rows.allSatisfy { !$0.detail.contains("本机") })
    }

    @MainActor func testRetryReturnsToReviewAndPreservesManualDraft() {
        let studio = Studio()
        studio.taskDraft = "existing"
        XCTAssertFalse(studio.stageDraft("other", mode: .send))
        XCTAssertEqual(studio.taskDraft, "existing")
        studio.taskDraft = ""
        XCTAssertTrue(studio.stageDraft("other", mode: .send))
        XCTAssertTrue(studio.composingTask)
        XCTAssertTrue(studio.tasks.tickets.isEmpty)
        XCTAssertEqual(studio.taskDraft, "other")
        XCTAssertEqual(studio.draftDelivery, .send)
        XCTAssertEqual(studio.page, .tasks)
    }
}
