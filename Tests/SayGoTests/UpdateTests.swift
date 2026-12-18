import Foundation
import SayGoLink
import Sparkle
import XCTest

@testable import SayGo

final class UpdateTests: XCTestCase {
    func testGitHubAndSecureFeed() throws {
        let expected = "https://github.com/example/SayGo/releases/latest/download/appcast.xml"
        for source in [
            "example/SayGo", "https://github.com/example/SayGo.git", "https://github.com/example/SayGo/", expected,
        ] {
            XCTAssertEqual(ReleaseChannel.address(source)?.absoluteString, expected)
        }
        XCTAssertEqual(
            ReleaseChannel.address("https://updates.example.org/desktop/appcast.xml")?.host, "updates.example.org")
        for value in [
            "", "example", "file:///tmp/update.xml", "https://user@host/feed.xml", "http://example.org/feed.xml",
            "https://host/feed.xml?secret=x", "https://host/../feed.xml", "https://host/feed.xml#test", "https://host/apps",
        ] {
            XCTAssertNil(ReleaseChannel.address(value), value)
        }
    }

    @MainActor func testSparkleCallbacksRegistered() {
        let updates = Updates()
        for selector in [
            "feedURLStringForUpdater:", "updater:mayPerformUpdateCheck:error:",
            "updater:shouldProceedWithUpdate:updateCheck:error:",
            "updater:didFindValidUpdate:", "updaterDidNotFindUpdate:error:",
            "updater:didFinishUpdateCycleForUpdateCheck:error:",
        ] {
            XCTAssertTrue(updates.responds(to: NSSelectorFromString(selector)), selector)
        }
    }

    func testVersionAndPackageGuards() throws {
        let package = URL(string: "https://example.org/SayGo.zip")
        XCTAssertTrue(ReleaseChannel.accepts(package, next: "4", installed: "3"))
        XCTAssertFalse(ReleaseChannel.accepts(package, next: "3", installed: "3"))
        XCTAssertFalse(ReleaseChannel.accepts(package, next: "2", installed: "3"))
        XCTAssertFalse(ReleaseChannel.accepts(URL(string: "http://example.org/App.zip"), next: "4", installed: "3"))
        XCTAssertFalse(ReleaseChannel.accepts(URL(string: "https://example.org/App.pkg"), next: "4", installed: "3"))
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let meta = try XCTUnwrap(
            try PropertyListSerialization.propertyList(
                from: Data(contentsOf: root.appending(path: "Resources/Info.plist")), format: nil) as? [String: Any])
        for name in ["SURequireFeedBundleIdentifier", "SUVerifyUpdateBeforeExtraction", "SURequireSignedFeed"] {
            XCTAssertEqual(meta[name] as? Bool, true, name)
        }
        XCTAssertEqual(meta["CFBundleShortVersionString"] as? String, MCP.version)
        XCTAssertEqual(Data(base64Encoded: meta["SUPublicEDKey"] as? String ?? "")?.count, 32)
    }
}
