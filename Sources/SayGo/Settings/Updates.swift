import AppKit
import Foundation
import SayGoLink
import Sparkle
import SwiftUI

enum ReleaseChannel {
    static func address(_ value: String) -> URL? {
        var text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.utf8.count <= 512 else { return nil }
        if !text.contains("://") && text.split(separator: "/").count == 2 {
            text = "https://github.com/" + text
        }
        guard var parts = URLComponents(string: text), parts.scheme == "https",
            let host = parts.host?.lowercased(), !host.isEmpty, parts.user == nil, parts.password == nil,
            parts.fragment == nil, parts.query == nil, !parts.path.contains(".."),
            parts.port == nil || parts.port == 443, parts.percentEncodedPath == parts.path,
            parts.path.range(of: #"\A/[a-zA-Z0-9_./+-]+\z"#, options: .regularExpression) != nil
        else { return nil }
        let segments = parts.path.split(separator: "/")
        if host == "github.com", segments.count == 2 {
            var repo = String(segments[1])
            if repo.hasSuffix(".git") { repo.removeLast(4) }
            guard !repo.isEmpty else { return nil }
            parts.path = "/\(segments[0])/\(repo)/releases/latest/download/appcast.xml"
        }
        guard parts.path.lowercased().hasSuffix(".xml") else { return nil }
        return parts.url
    }

    static func accepts(_ url: URL?, next: String, installed: String) -> Bool {
        guard let url, url.scheme == "https", url.user == nil, url.password == nil, url.host != nil,
            url.pathExtension.lowercased() == "zip", let a = UInt64(next), let b = UInt64(installed)
        else { return false }
        return a > b
    }
}

@MainActor @Observable
final class Updates: NSObject, SPUUpdaterDelegate {
    @ObservationIgnored private var driver: SPUStandardUpdaterController?
    @ObservationIgnored private var preferences: UserDefaults?
    @ObservationIgnored var busy: () -> Bool = { false }
    var source: URL?
    var automatic = true
    var download = false
    var checking = false
    var feedback: String?
    var lastCheck: Date?
    var available: String?
    var installedBuild: String {
        guard Bundle.main.bundleIdentifier == "com.saygo.mac" else { return "" }
        return Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
    }
    var publisher: URL? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String else { return nil }
        return ReleaseChannel.address(value)
    }

    func start(_ storage: UserDefaults) {
        preferences = storage
        // 更新地址随应用内嵌，不接受安装后改写，旧版留下的自定义地址一并清掉。
        storage.removeObject(forKey: "SayGo.updateSource")
        source = publisher
        automatic = storage.object(forKey: "SUEnableAutomaticChecks") as? Bool ?? true
        download = storage.bool(forKey: "SUAutomaticallyUpdate")
        if source != nil { activate() }
    }

    /// 页面上显示的来源，GitHub 发布页显示成「用户名/仓库名」。
    var sourceName: String? {
        guard let source else { return nil }
        let parts = source.path.split(separator: "/")
        if source.host == "github.com", parts.count >= 2 { return "GitHub · \(parts[0])/\(parts[1])" }
        return source.host
    }

    func setAutomatic(_ value: Bool) {
        automatic = value
        if !value { setDownload(false) }
        preferences?.set(value, forKey: "SUEnableAutomaticChecks")
        if source != nil { driver?.updater.automaticallyChecksForUpdates = value }
    }

    func setDownload(_ value: Bool) {
        download = automatic && value
        preferences?.set(download, forKey: "SUAutomaticallyUpdate")
        driver?.updater.automaticallyDownloadsUpdates = download
    }

    private func activate() {
        if driver == nil {
            guard Bundle.main.bundleIdentifier == "com.saygo.mac",
                let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
                Data(base64Encoded: key)?.count == 32
            else {
                feedback = "此构建缺少更新公钥。"
                return
            }
            let controller = SPUStandardUpdaterController(
                startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
            do {
                try controller.updater.start()
                driver = controller
            } catch {
                feedback = "更新组件启动失败，请检查更新源和签名配置。"
                return
            }
        }
        guard let updater = driver?.updater else { return }
        updater.sendsSystemProfile = false
        updater.automaticallyChecksForUpdates = automatic
        updater.automaticallyDownloadsUpdates = automatic && download
        lastCheck = updater.lastUpdateCheckDate
        updater.resetUpdateCycle()
    }

    func check() {
        guard source != nil else {
            feedback = "此构建没有内嵌更新地址。"
            return
        }
        if driver == nil { activate() }
        guard let updater = driver?.updater else { return }
        guard !busy() else {
            feedback = "请先结束监听或正在运行的任务。"
            return
        }
        guard updater.canCheckForUpdates else {
            feedback = "请先完成当前更新。"
            return
        }
        feedback = nil
        available = nil
        checking = true
        updater.checkForUpdates()
    }

    func feedURLString(for updater: SPUUpdater) -> String? { source?.absoluteString }

    func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        guard source != nil, !busy() else { throw CocoaError(.userCancelled) }
    }

    func updater(_ updater: SPUUpdater, shouldProceedWithUpdate item: SUAppcastItem, updateCheck: SPUUpdateCheck) throws {
        guard !busy(), ReleaseChannel.accepts(item.fileURL, next: item.versionString, installed: installedBuild) else {
            throw CocoaError(.fileReadCorruptFile)
        }
    }

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        available = item.displayVersionString
        lastCheck = Date()
        checking = false
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: Error) {
        feedback = "已是最新版本。"
        checking = false
        lastCheck = Date()
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        checking = false
        // 后台检查失败（比如还没发布过版本）不打扰，只有手动检查才提示。
        if updateCheck != .updatesInBackground, let error, (error as NSError).code != SUError.noUpdateError.rawValue {
            feedback = (error as NSError).code == NSUserCancelledError ? "已取消" : "更新未完成，请检查网络、发布源和签名。"
        }
        lastCheck = updater.lastUpdateCheckDate ?? lastCheck
    }
}
