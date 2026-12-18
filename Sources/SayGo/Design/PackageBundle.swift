import Foundation

/// 资源包按应用包里的固定位置找。部分 Xcode 生成的 Bundle.module 会退回到编译目录，分发后就读不到自带资源。
enum PackageBundle {
    static let resources: Bundle = locate("SayGo_SayGo") ?? .module

    static func locate(_ name: String) -> Bundle? {
        guard Bundle.main.bundleURL.pathExtension == "app",
            let url = Bundle.main.resourceURL?.appending(path: name + ".bundle")
        else { return nil }
        return Bundle(url: url)
    }
}
