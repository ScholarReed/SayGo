import AppKit
import SayGoCore
import SayGoLink
import XCTest

@testable import SayGo

final class AccessTests: XCTestCase {
    @MainActor func testGuideStaysOnScreenAndClearsTheListWhenSwitching() {
        let screen = NSRect(x: 0, y: 0, width: 1440, height: 860)
        let size = AccessGuide.size
        let window = NSRect(x: 300, y: 200, width: 720, height: 600)
        let (inside, dragSide) = AccessGuide.placement(window: window, visible: screen, listed: false)
        XCTAssertEqual(dragSide, .inside)
        XCTAssertTrue(window.contains(NSRect(origin: inside, size: size)))
        let (below, switchSide) = AccessGuide.placement(window: window, visible: screen, listed: true)
        XCTAssertEqual(switchSide, .below)
        XCTAssertFalse(window.intersects(NSRect(origin: below, size: size)))
        let tall = NSRect(x: 0, y: 0, width: 720, height: 860)
        XCTAssertEqual(AccessGuide.placement(window: tall, visible: screen, listed: true).1, .right)
        let full = NSRect(x: 0, y: 0, width: 1440, height: 860)
        let (fallback, side) = AccessGuide.placement(window: full, visible: screen, listed: true)
        XCTAssertEqual(side, .inside)
        XCTAssertTrue(screen.contains(NSRect(origin: fallback, size: size)))
    }

    @MainActor func testOnlyNeededAccessIsRequested() {
        let studio = Studio()
        studio.preferences.delivery = .preview
        XCTAssertEqual(studio.missingAccess, [.microphone])
        studio.preferences.delivery = .send
        XCTAssertEqual(studio.missingAccess, [.microphone, .accessibility])
        studio.microphone = true
        studio.accessibility = true
        XCTAssertTrue(studio.missingAccess.isEmpty)
        XCTAssertFalse(AccessKind.microphone.draggable)
        XCTAssertNil(AccessGuide([], t: studio.t, changed: {}, closed: {}))
    }

    @MainActor func testSpeechAndItsTaskShareOneRow() throws {
        let studio = Studio()
        let base = Date(timeIntervalSince1970: 1000)
        func ticket(_ client: String, _ offset: TimeInterval) throws -> Ticket {
            Ticket(
                try TaskInput(.init(name: "x", arguments: ["instruction": "打开计算器"], client: client)),
                created: base.addingTimeInterval(offset))
        }
        let spoken = try ticket("voice", 10)
        let external = try ticket("codex", 20)
        studio.tasks.fixture(id: "", tickets: [external, spoken])
        XCTAssertEqual(studio.activity.map(\.id), [external.id, spoken.id])
        studio.records = [
            Entry(time: base.addingTimeInterval(9), text: "打开计算器。", outcome: .sent, ticket: spoken.id),
            Entry(time: base, text: "今天吃什么", outcome: .skip),
        ]
        XCTAssertEqual(studio.activity.map(\.client), ["codex", "voice", "voice"])
        XCTAssertEqual(studio.activity[1].id, spoken.id)
        XCTAssertEqual(studio.operations.map(\.id), [external.id, spoken.id])
        studio.filter = .skip
        XCTAssertEqual(studio.visibleRecords.map(\.text), ["今天吃什么"])
        studio.open(studio.activity[2])
        XCTAssertEqual(studio.page, .history)
        XCTAssertEqual(studio.visibleRecords.count, 2)
        studio.open(studio.activity[1])
        XCTAssertEqual(studio.page, .tasks)
        XCTAssertEqual(studio.tasks.selected, spoken.id)
        external.finish(.init(.unverified, "", "observation_timeout"))
        spoken.finish(.init(.completed, "", "skydive_completed"))
        studio.taskFilter = .attention
        XCTAssertEqual(studio.visibleOperations.map(\.id), [external.id])
        studio.taskFilter = .done
        XCTAssertEqual(studio.visibleOperations.map(\.id), [spoken.id])
        studio.taskSearch = "没有"
        XCTAssertTrue(studio.visibleOperations.isEmpty)
    }

    func testEveryLabelHasAnEnglishTranslation() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Sources/SayGo")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        let pattern = try NSRegularExpression(pattern: #"\bt\(\s*"([^"\\]*\p{Han}[^"\\]*)"\s*\)"#)
        var missing = Set<String>()
        for case let file as URL in files where file.pathExtension == "swift" {
            let source = try String(contentsOf: file, encoding: .utf8)
            for match in pattern.matches(in: source, range: NSRange(source.startIndex..., in: source)) {
                let key = String(source[Range(match.range(at: 1), in: source)!])
                if Words.table[key] == nil { missing.insert(key) }
            }
        }
        XCTAssertEqual(missing, [])
    }
}
