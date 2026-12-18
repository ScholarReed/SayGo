import Foundation
import XCTest

@testable import SayGo
@testable import SayGoCore

final class ProviderTests: XCTestCase, @unchecked Sendable {
    func testMigrationAndLocalDefaults() throws {
        var prefs = Preferences()
        XCTAssertEqual(prefs.voice, .offlineSpeech)
        XCTAssertEqual(prefs.judge, .localIntent)
        prefs.judge = .gpt
        prefs.gpt.base = "https://edge.example.com/v1"
        prefs.gpt.model = "gpt-6"
        prefs.delivery = .draft
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(prefs)) as? [String: Any])
        old.removeValue(forKey: "profiles")
        old.removeValue(forKey: "recognizer")
        let bytes = try JSONSerialization.data(withJSONObject: old)
        var restored = try JSONDecoder().decode(Preferences.self, from: bytes)
        XCTAssertEqual(restored.voice, .speech)
        XCTAssertEqual(restored.judge, .gpt)
        XCTAssertEqual(restored.gpt.account, prefs.gpt.account)
        restored.voice = .offlineSpeech
        restored[.ollama].model = "qwen3:0.6b"
        restored.judge = .ollama
        let copy = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(restored))
        XCTAssertEqual(restored, copy)
        XCTAssertEqual(copy.gpt, prefs.gpt)
        XCTAssertTrue(copy.savedServices.contains(.ollama))
        restored.reset(.ollama)
        XCTAssertEqual(restored.judge, .localIntent)
    }

    func testProviderContracts() throws {
        XCTAssertTrue(Set(Service.voices).isDisjoint(with: Service.judges))
        XCTAssertEqual(Service.voices.count + Service.judges.count, Service.allCases.count)
        for vendor in Service.allCases {
            let profile = Profile(vendor)
            let secret = vendor.local ? "" : UUID().uuidString
            let key = try KeyMaterial(profile, key: secret)
            XCTAssertEqual(key.profile.base, profile.base, vendor.rawValue)
            if vendor.builtIn {
                XCTAssertThrowsError(try ServiceHTTP.make(key))
                continue
            }
            let req: URLRequest
            if vendor.api == .openaiLive || vendor.api == .qwenLive {
                req = try RealtimeSocket.connection(key)
                XCTAssertEqual(req.url?.scheme, "wss")
            } else if vendor.api == .volcStream {
                req = try ServiceHTTP.make(key)
                XCTAssertEqual(req.value(forHTTPHeaderField: "X-Api-Resource-Id"), key.profile.model)
            } else if vendor.isSpeech {
                req = try Transcription.request(Data(count: 300), using: key)
                XCTAssertNotNil(req.httpBody)
            } else {
                req = try Judge.request("Please open Notes.", key)
                XCTAssertNotNil(req.httpBody)
            }
            XCTAssertEqual(req.url?.host, URL(string: profile.base)?.host, vendor.rawValue)
            if !vendor.local {
                XCTAssertTrue(req.allHTTPHeaderFields?.values.contains { $0.contains(secret) } == true, vendor.rawValue)
                XCTAssertFalse(req.url?.absoluteString.contains(secret) == true)
            }
        }
        print("Provider matrix: \(Service.voices.count) speech, \(Service.judges.count) intent")
    }

    func testLocalAddressRestrictionsAndImport() throws {
        var p = Profile(.ollama)
        for bad in [
            "https://example.org", "http://127.0.0.1.test", "http://192.168.1.4", "http://user@127.0.0.1",
            "http://127.0.0.1?key=1",
        ] {
            p.base = bad
            XCTAssertThrowsError(try p.validated())
        }
        for value in ["a/../x", "abc\n", "sk-private-token", "a?token=x", "model\r\nAuthorization: example"] {
            XCTAssertFalse(Profile.admissible(value))
        }
        let example = UUID().uuidString
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let json = [
            "api_key": example, "baseURL": "https://edge.example.org/v1/chat/completions", "model": "edge/mini",
            "dialect": "chat",
        ]
        try JSONSerialization.data(withJSONObject: json).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let parsed = try KeyMaterial.read(from: file, for: .custom)
        XCTAssertEqual(parsed.profile.base, "https://edge.example.org/v1")
        XCTAssertEqual(parsed.profile.model, "edge/mini")
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(parsed.profile), as: UTF8.self).contains(example))
        try ("OPENAI_API_KEY=" + example).write(to: file, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try KeyMaterial.read(from: file, for: .claude))
    }

    func testCatalogShapes() throws {
        let list = Data(#"{"data":[{"id":"alpha/chat"},{"id":"whisper-1"},{"id":"image-embedding"},{"id":"a/../x"}]}"#.utf8)
        XCTAssertEqual(try ModelDirectory.parse(list, service: .custom).models, ["alpha/chat"])
        XCTAssertEqual(try ModelDirectory.parse(list, service: .openaiVoice).models, ["whisper-1"])
        let models = Data(
            #"{"models":[{"name":"models/gemini-live","supportedGenerationMethods":["stream"]},{"name":"models/gemini-fast","supportedGenerationMethods":["generateContent"]}],"nextPageToken":"p2"}"#
                .utf8)
        let page = try ModelDirectory.parse(models, service: .gemini)
        XCTAssertEqual(page.models, ["gemini-fast"])
        XCTAssertEqual(page.next, "p2")
        let tags = Data(#"{"models":[{"name":"active","model":"qwen3:0.6b"}]}"#.utf8)
        XCTAssertEqual(try ModelDirectory.parse(tags, service: .ollama).models, ["qwen3:0.6b"])
        XCTAssertThrowsError(try ModelDirectory.parse(Data("{}".utf8), service: .deepSeek))
    }

    func testNativeResultShapesAndAudio() throws {
        let verdict = #"{"command":true,"confidence":0.91}"#
        let examples: [[String: Any]] = [
            ["content": [["type": "text", "text": verdict]], "stop_reason": "end_turn"],
            ["message": ["content": verdict], "done": true],
            ["candidates": [["content": ["parts": [["text": verdict]]], "finishReason": "STOP"]]],
        ]
        for body in examples { XCTAssertTrue(try Judge.decode(JSONSerialization.data(withJSONObject: body)).accepts(0.9)) }
        let sound = Data([0, 0, 3, 0, 6, 0, 9, 0])
        let wave = Transcription.wav(sound)
        XCTAssertEqual(wave.count, 52)
        XCTAssertEqual(String(decoding: wave.prefix(4), as: UTF8.self), "RIFF")
        XCTAssertEqual(RealtimeSocket.pcm24(sound), Data([0, 0, 2, 0, 4, 0, 6, 0, 8, 0, 9, 0]))
        for body in [
            #"{"text":"结果"}"#, #"{"result":{"text":"结果"}}"#,
            #"{"choices":[{"message":{"content":"结果"}}]}"#,
            #"{"candidates":[{"content":{"parts":[{"text":"结果"}]}}]}"#,
            #"{"results":{"channels":[{"alternatives":[{"transcript":"结果"}]}]}}"#,
        ] {
            XCTAssertEqual(try Transcription.interpret(Data(body.utf8)), "结果")
        }
    }
}
