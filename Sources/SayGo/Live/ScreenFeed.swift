import AppKit
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers
import Vision

struct ScreenFrame: Sendable, Equatable, Identifiable {
    let id: Int
    let revision: Int
    let ms: Int
    let data: Data
    let width: Int
    let height: Int
}

enum ScreenFeed {
    static let maxEdge = 1280.0
    static let maxBytes = 900_000
    private static let excluded: Set = [
        "com.apple.Passwords", "com.apple.keychainaccess", "com.1password.1password", "com.agilebits.onepassword7",
        "com.bitwarden.desktop",
    ]

    static var allowed: Bool { CGPreflightScreenCaptureAccess() }

    /// 截取操作所在的显示器。密码管理应用的窗口不会出现在画面里。
    @concurrent static func capture(around point: CGPoint?) async -> (Data, Int, Int)? {
        guard allowed,
            let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
            let display = content.displays.first(where: { d in point.map { d.frame.contains($0) } ?? false })
                ?? content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first
        else { return nil }
        let hidden = content.applications.filter { excluded.contains($0.bundleIdentifier) }
        let filter = SCContentFilter(display: display, excludingApplications: hidden, exceptingWindows: [])
        let config = SCStreamConfiguration()
        let scale = min(1, maxEdge / Double(max(display.width, display.height)))
        config.width = Int(Double(display.width) * scale)
        config.height = Int(Double(display.height) * scale)
        config.showsCursor = true
        guard !Task.isCancelled,
            let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        else { return nil }
        for quality in [0.6, 0.35] {
            let output = NSMutableData()
            guard let file = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else {
                return nil
            }
            CGImageDestinationAddImage(file, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            guard CGImageDestinationFinalize(file) else { return nil }
            if output.length <= maxBytes { return (output as Data, image.width, image.height) }
        }
        return nil
    }

    struct Line: Sendable, Equatable {
        let text: String
        let y: Double
    }

    /// Skydive 把答复画在一层透明窗口上，辅助功能读不到，我用本机文字识别读取这层窗口。
    @concurrent static func drawnText(by pid: pid_t) async -> [Line] {
        guard allowed,
            let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        else { return [] }
        var lines: [Line] = []
        for window in content.windows where window.owningApplication?.processID == pid {
            guard
                content.displays.contains(where: {
                    window.frame.width >= $0.frame.width * 0.9 && window.frame.height >= $0.frame.height * 0.9
                })
            else { continue }
            let config = SCStreamConfiguration()
            config.width = Int(window.frame.width * 2)
            config.height = Int(window.frame.height * 2)
            config.showsCursor = false
            let filter = SCContentFilter(desktopIndependentWindow: window)
            guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            else { continue }
            lines += recognize(image)
        }
        return lines.sorted { $0.y < $1.y }
    }

    /// 整屏识别容易认错小字，我先找到文字位置，再裁出每一块重新识别。
    static func recognize(_ image: CGImage) -> [Line] {
        let size = CGSize(width: image.width, height: image.height)
        var blocks: [CGRect] = []
        for item in read(image) {
            let box = item.boundingBox
            let rect = CGRect(
                x: box.minX * size.width, y: (1 - box.maxY) * size.height, width: box.width * size.width,
                height: box.height * size.height)
            var block = rect.insetBy(dx: -rect.height, dy: -rect.height * 1.4)
            while let index = blocks.firstIndex(where: { $0.intersects(block) }) {
                block = block.union(blocks.remove(at: index))
            }
            blocks.append(block)
        }
        return blocks.flatMap { block -> [Line] in
            let area = block.intersection(CGRect(origin: .zero, size: size)).integral
            guard let crop = image.cropping(to: area) else { return [] }
            return read(crop).compactMap { item in
                guard let text = item.topCandidates(1).first?.string else { return nil }
                return Line(text: text, y: (area.minY + (1 - item.boundingBox.midY) * area.height) / size.height)
            }
        }.sorted { $0.y < $1.y }
    }

    private static func read(_ image: CGImage) -> [VNRecognizedTextObservation] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = true
        guard (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil else { return [] }
        return request.results ?? []
    }

    static func kept(_ earlier: [Line], in current: [Line]) -> [Line] {
        earlier.filter { old in current.contains { same(old, $0) } }
    }

    static func added(_ lines: [Line], since earlier: [Line]) -> String {
        var old = earlier
        return lines.filter { line in
            // 旧答复留在原处，同一高度的相同文字才算旧的。识别结果偶有差一两个字，按位置放宽。
            guard let index = old.firstIndex(where: { same($0, line) }) else {
                return true
            }
            old.remove(at: index)
            return false
        }.map(\.text).joined(separator: "\n")
    }

    private static func same(_ a: Line, _ b: Line) -> Bool {
        abs(a.y - b.y) < 0.012 && similar(a.text, b.text)
    }

    private static func similar(_ a: String, _ b: String) -> Bool {
        // 数字不同就是新的结果，不能当成识别误差。
        guard a.filter(\.isNumber) == b.filter(\.isNumber) else { return false }
        let left = Array(a)
        let right = Array(b)
        let changes = right.difference(from: left).count
        return changes <= max(2, (left.count + right.count) / 8)
    }
}
