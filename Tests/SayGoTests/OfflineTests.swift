import Foundation
import XCTest

@testable import SayGoCore

final class OfflineTests: XCTestCase, @unchecked Sendable {
    override func tearDown() async throws {
        await OfflineSpeech.shared.release()
        try await super.tearDown()
    }

    func testIntentClassifier() throws {
        let commands = [
            "请打开桌面上的工作文档。", "请打开计算器", "帮我打开下载文件夹", "打开备忘录", "请整理下载目录里的发票",
            "帮我把桌面文件按日期分类", "搜索明天的天气", "请截取当前屏幕", "把当前页面保存为 PDF",
            "幫我打開瀏覽器", "打开 Safari 搜索 Swift 语言", "打开系统设置", "新建一个日程",
            "Please open the calculator on my computer.", "Find the most recent PDF in Downloads", "Open TextEdit",
            "Show my downloads", "Launch Firefox", "Abre el navegador", "Öffne den Browser", "ファイルを開いて",
        ]
        let chats = [
            "今天午饭吃什么呀", "今天中午的面条挺好吃的。", "刚刚那个电影特别好看", "你好", "明天会下雨吗",
            "这份材料非常有意思", "不要打开终端", "我刚才说的是打开计算器", "如果我打开浏览器会怎么样",
            "你打开这个东西了吗？", "我刚刚打开了网页", "How do I open Finder?", "We can talk about it later",
            "Don't open the calculator", "Good morning, what is new?", "How is the weather today?",
            "I already opened that file",
        ]
        for (expected, lines) in [(true, commands), (false, chats)] {
            for example in lines {
                let result = try LocalIntent.classify(example)
                XCTAssertEqual(result.accepts(0.80), expected, "\(example) → \(result)")
            }
        }
    }

    func testBundledSpeech() async throws {
        let runtimeStart = ContinuousClock.now
        await OfflineSpeech.shared.prepareRuntime()
        print("Offline runtime prepared in \(runtimeStart.duration(to: .now))")
        XCTAssertTrue(SpeechPack.bundled.present)
        XCTAssertTrue(OfflineSpeech.languages.contains("zh"))
        XCTAssertTrue(OfflineSpeech.languages.contains("en"))
        XCTAssertGreaterThanOrEqual(OfflineSpeech.languages.count, 99)
        try await OfflineSpeech.shared.load(SpeechPack.bundled.id)
        do {
            _ = try await OfflineSpeech.shared.recognize(Data(count: 32000), model: SpeechPack.bundled.id, language: nil)
            XCTFail("Silent input")
        } catch ConnectionError.noSpeech {}
        print("Embedded ASR language codes: \(OfflineSpeech.languages.count)")
    }

    func testSyntheticPhrases() async throws {
        guard let path = ProcessInfo.processInfo.environment["SAYGO_SYNTHETIC"] else { return }
        for (name, lang, expected) in [
            ("synthetic", "zh", "文"), ("synthetic-en", "en", "calculator"),
            ("synthetic", "auto", "文"), ("synthetic-en", "auto", "calculator"),
        ] {
            let data = try AudioFile.decode(URL(fileURLWithPath: path).appending(path: name + ".wav"))
            let now = ContinuousClock.now
            let result = try await OfflineSpeech.shared.recognize(data, model: SpeechPack.bundled.id, language: lang)
            print("Offline \(lang): \(now.duration(to:.now)), \(result.count) chars")
            XCTAssertTrue(result.lowercased().contains(expected))
            XCTAssertTrue(try LocalIntent.classify(result).accepts(0.80))
        }
    }
}
