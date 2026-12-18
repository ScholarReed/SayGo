import Foundation
import XCTest

@testable import SayGoCore

final class LocalServiceTests: XCTestCase, @unchecked Sendable {
    func testLocalServiceDiscoveryAudioAndIntent() async throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appending(path: "Scripts/test-support/local_service.py")
        let server = Process()
        server.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        server.arguments = ["python3", "-I", fixture.path]
        let pipe = Pipe()
        server.standardOutput = pipe
        try server.run()
        defer {
            if server.isRunning { server.terminate() }
            server.waitUntilExit()
        }
        let portText = String(decoding: pipe.fileHandleForReading.availableData, as: UTF8.self)
        let port = try XCTUnwrap(UInt16(portText.trimmingCharacters(in: .whitespacesAndNewlines)))
        let root = "http://127.0.0.1:\(port)"
        var speech = Profile(.localASR)
        speech.base = root + "/audio"
        speech.language = "zh"
        let catalog = try await ModelDirectory.load(KeyMaterial(speech, key: ""))
        XCTAssertEqual(catalog, ["voice-test"])
        speech.model = try XCTUnwrap(catalog.first)
        let phrase = try await RealTimeASR.transcribe(Data(repeating: 8, count: 32000), using: KeyMaterial(speech, key: ""))
        XCTAssertEqual(phrase, "打开计算器")
        for (service, dialect) in [(Service.ollama, Dialect.chat), (.lmStudio, .chat), (.localChat, .responses)] {
            var profile = Profile(service)
            profile.base = root + (service == .ollama ? "/api" : "/v1")
            profile.dialect = dialect
            let ids = try await ModelDirectory.load(KeyMaterial(profile, key: ""))
            XCTAssertEqual(ids, [service == .ollama ? "qwen3:0.6b" : "local-chat"])
            profile.model = try XCTUnwrap(ids.first)
            let key = try KeyMaterial(profile, key: "")
            let action = try await Judge.decide(phrase, using: key)
            let chat = try await Judge.decide("今天天气很好", using: key)
            XCTAssertTrue(action.accepts(0.8))
            XCTAssertFalse(chat.command)
        }

        for (path, expected) in [("limited", ConnectionError.limit), ("redirect", .request)] {
            var profile = Profile(.localChat)
            profile.base = root + "/" + path
            do {
                _ = try await ModelDirectory.load(KeyMaterial(profile, key: ""))
                XCTFail("Expected \(expected) at \(path)")
            } catch {
                XCTAssertEqual(ConnectionError.from(error), expected)
            }
        }
    }
}
