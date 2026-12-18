import Foundation
import XCTest

@testable import SayGo
@testable import SayGoCore

final class ServiceTests: XCTestCase, @unchecked Sendable {
    func testSecretsBoundToHostAndRole() throws {
        var p = Profile(.gpt)
        p.base = "https://EXAMPLE.org/"
        let verified = try p.validated()
        XCTAssertEqual(verified.base, "https://example.org/v1")
        p.base = "https://other.example.org"
        XCTAssertNotEqual(try p.validated().account, verified.account)
        for url in [
            "file:///etc", "http://example.org", "https://user:pass@host", "https://host?key=value",
            "https://example.org/path#x", "https://host/api/../v1", "https://host/%2e", "https://host/v1/responses",
        ] {
            p.base = url
            XCTAssertThrowsError(try p.validated(), url)
        }
        p = Profile(.speech)
        p.base = "wss://another.example"
        XCTAssertThrowsError(try p.validated())
        XCTAssertThrowsError(try KeyMaterial(Profile(.gpt), key: "key value\nheader: illegal"))
    }

    func testVerdicts() throws {
        func answer(_ text: String, chat: Bool) throws -> Verdict {
            let body: [String: Any] =
                chat
                ? ["choices": [["message": ["content": text]]]]
                : [
                    "output": [
                        ["type": "message", "role": "assistant", "content": [["type": "output_text", "text": text]]]
                    ]
                ]
            return try Judge.decode(JSONSerialization.data(withJSONObject: body))
        }
        for chat in [true, false] {
            let result = try answer(#"{"command":true,"confidence":0.80}"#, chat: chat)
            XCTAssertTrue(result.accepts(0.80))
            XCTAssertFalse(result.accepts(0.81))
            for text in [
                "", "true", "false", #"{"command":"true","confidence":1}"#,
                #"{"command":true,"confidence":1.01}"#, #"{"command":true}"#,
            ] {
                XCTAssertThrowsError(try answer(text, chat: chat))
            }
        }
    }

    func testWireSafety() throws {
        XCTAssertEqual(Array(SpeechWire.request(Data([0x03, 0x02]), end: true)), [17, 34, 0, 0, 0, 0, 0, 2, 3, 2])
        let json = Data(#"{"result":{"text":"测试"}}"#.utf8)
        let valid = Data([17, 0x93, 16, 0, 255, 255, 255, 255, 0, 0, 0, UInt8(json.count)]) + json
        for i in 0..<valid.count { XCTAssertThrowsError(try SpeechWire(valid.prefix(i))) }
        XCTAssertEqual(try SpeechWire(valid).text, "测试")
        XCTAssertTrue(try SpeechWire(valid).final)
        XCTAssertThrowsError(try SpeechWire(Data([17, 0x93, 17, 0, 1, 1, 1, 1, 0, 0, 0, 2, 99, 99])))
        XCTAssertThrowsError(try SpeechWire(Data([17, 0xf0, 0, 0, 0, 0, 0, 1])))
    }

    func testCompressedFinalAndMalformedLength() throws {
        let gzip = try XCTUnwrap(
            Data(base64Encoded: "H4sIAAAAAAACE6tWKkotLs0pUbJSiK5WKkmtALGUYkpN0swMYkpNLc1TlGpjawHHbVfbJgAAAA=="))
        var body = Data([17, 0x92, 0x11, 0, 0, 0, 0, UInt8(gzip.count)])
        body.append(gzip)
        let decoded = try SpeechWire(body)
        XCTAssertEqual(decoded.text, "你好")
        XCTAssertTrue(decoded.final)
        body[7] = 0
        XCTAssertThrowsError(try SpeechWire(body))
    }

    func testFailureMapping() {
        XCTAssertEqual(ConnectionError.status(403), .denied)
        XCTAssertEqual(ConnectionError.status(402), .quota)
        XCTAssertEqual(ConnectionError.status(429), .limit)
        XCTAssertEqual(ConnectionError.status(500), .service)
        XCTAssertEqual(ConnectionError.from(URLError(.timedOut)), .timeout)
        XCTAssertEqual(ConnectionError.from(URLError(.notConnectedToInternet)), .offline)
    }

    func testImportedKeyCannotFollowAddressChange() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let example = UUID().uuidString
        try example.write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        var template = Profile(.gpt)
        template.base = "https://models.example.com/v1"
        let source = try KeyMaterial.read(from: file, for: .gpt, template: template)
        XCTAssertEqual(source.profile.base, template.base)
        XCTAssertThrowsError(try source.forProfile(Profile(.gpt)))
        XCTAssertThrowsError(try source.forProfile(Profile(.deepSeek)))
        template.model = "gpt-5.6"
        XCTAssertNoThrow(try source.forProfile(template))
    }

    func testLiveFlow() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let files = env["SAYGO_FLOW_INPUTS"]?.components(separatedBy: "|"), files.count == 4 else { return }
        let voice = try KeyMaterial.read(from: URL(fileURLWithPath: files[0]), for: .speech)
        let pcm = try AudioFile.decode(URL(fileURLWithPath: files[3]))
        let clock = ContinuousClock.now
        let (stream, pipe) = RealTimeASR.Audio.makeStream()
        let packer = Task {
            var gate = Segmenter(threshold: 0.012, silence: 0.8)
            for output in gate.consume(pcm + Data(count: 32000)) {
                switch output {
                case .audio(let data):
                    pipe.yield(data)
                    try await Task.sleep(for: .milliseconds(20))
                case .begin(let seed): pipe.yield(seed)
                case .end: pipe.finish()
                case .discard: pipe.finish(throwing: ConnectionError.noSpeech)
                case .level, .pause, .resume: break
                }
            }
            pipe.finish()
        }
        defer { packer.cancel() }
        let stats = PartialResults()
        let phrase = try await RealTimeASR.listen(stream, using: voice) { text in await stats.collect(text) }
        let count = await stats.count
        XCTAssertGreaterThan(count, 0)
        XCTAssertTrue(phrase.contains("文档"))
        let ms = ServiceProbe.elapsed(clock)
        print("flow: real-time recognition, updates \(count), elapsed \(ms) ms")
        for (i, service) in [Service.deepSeek, .gpt].enumerated() {
            let key = try KeyMaterial.read(from: URL(fileURLWithPath: files[i + 1]), for: service)
            let verdict = try await Judge.decide(phrase, using: key)
            XCTAssertTrue(verdict.accepts(0.80))
            let preview = try await Skydive.deliver(phrase, mode: .preview, textOnWake: true)
            XCTAssertEqual(preview, .command)
            print("flow: \(service.rawValue) accepted, preview only")
        }
        let silence = try await ServiceProbe.check(voice)
        print("flow: silent check \(silence) ms")
    }

    func testLiveServices() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let files = env["SAYGO_TEST_INPUTS"]?.components(separatedBy: "|"), files.count == 4 else { return }
        for (i, service) in Service.initialImports.enumerated()
        where env["SAYGO_SERVICE"] == nil || env["SAYGO_SERVICE"] == service.rawValue {
            do {
                let material = try KeyMaterial.read(from: URL(fileURLWithPath: files[i]), for: service)
                if service == .speech {
                    let pcm = try AudioFile.decode(URL(fileURLWithPath: files[3]))
                    let sentence = try await RealTimeASR.transcribe(pcm, using: material)
                    XCTAssertTrue(sentence.contains("打开") && sentence.contains("文档"))
                    print("probe: speech, transcript length", sentence.count)
                } else {
                    let items = try await Judge.models(material)
                    XCTAssertTrue(items.contains(material.profile.model))
                    let action = try await Judge.decide("请打开桌面上的工作文档。", using: material)
                    let chat = try await Judge.decide("今天中午的面条挺好吃的。", using: material)
                    print("probe:", service.rawValue, items.count, "models; directive", action.command, "chat", chat.command)
                    XCTAssertTrue(action.accepts(0.80))
                    XCTAssertFalse(chat.accepts(0.80))
                }
            } catch {
                XCTFail(
                    "probe \(service.rawValue) failed: \(ConnectionError.from(error).rawValue), code \((error as NSError).code)"
                )
            }
        }
    }
}

private actor PartialResults {
    private(set) var count = 0
    func collect(_ text: String) { if !text.isEmpty { count += 1 } }
}
