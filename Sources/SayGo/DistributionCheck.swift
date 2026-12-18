import Foundation
import SayGoCore
import SayGoLink
import Sparkle

enum DistributionCheck {
    private static func isChild(_ file: URL, of directory: URL) -> Bool {
        let parent = file.resolvingSymlinksInPath().deletingLastPathComponent().standardizedFileURL
        let expected = directory.resolvingSymlinksInPath().standardizedFileURL
        do {
            let id = try parent.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
            let target = try expected.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
            guard let id, let target else { return false }
            return id.isEqual(target)
        } catch { return false }
    }

    @MainActor static func run(file: String?) async -> Int32 {
        do {
            let bundle = Bundle.main
            guard bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == MCP.version,
                let key = bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
                Data(base64Encoded: key)?.count == 32
            else {
                print("Invalid version or update key")
                return 1
            }
            // 我按目录身份核对包归属，兼容系统临时目录的符号链接。
            guard let frameworks = bundle.privateFrameworksURL, let resources = bundle.resourceURL,
                isChild(Bundle(for: SPUUpdater.self).bundleURL, of: frameworks),
                isChild(PackageBundle.resources.bundleURL, of: resources)
            else {
                print("The package must load its own frameworks and resources")
                return 1
            }
            let art = ["goldwing", "courier", "morning", "dusk"]
            guard
                art.allSatisfy({ name in
                    ["", "@2x", "@3x"].allSatisfy { suffix in
                        PackageBundle.resources.url(forResource: name + suffix, withExtension: "webp", subdirectory: "Brand")
                            != nil
                    }
                }),
                PackageBundle.resources.url(forResource: "NOTICES", withExtension: "txt", subdirectory: "Licenses") != nil
            else {
                print("Artwork or license missing")
                return 1
            }
            guard SpeechPack.bundled.present else { throw ConnectionError.pack }
            try await OfflineSpeech.shared.load(SpeechPack.bundled.id)
            let text: String
            if let file {
                let frames = try AudioFile.decode(URL(fileURLWithPath: file))
                text = try await RealTimeASR.transcribe(frames, using: KeyMaterial(Profile(.offlineSpeech), key: ""))
            } else {
                text = "打开计算器"
            }
            let local = try KeyMaterial(Profile(.localIntent), key: "")
            let requested = try await Judge.decide(text, using: local)
            let talk = try await Judge.decide("今天一起吃什么", using: local)
            guard requested.accepts(0.8), !talk.accepts(0.8) else { throw ConnectionError.model }
            print(
                "SayGo \(MCP.version) · resources ready · offline command and chat passed · \(OfflineSpeech.languages.count) language codes"
            )
            return 0
        } catch {
            print("Distribution check failed: \(ConnectionError.from(error).rawValue)")
            return 1
        }
    }
}
