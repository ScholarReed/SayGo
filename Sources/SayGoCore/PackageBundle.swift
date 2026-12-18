import Foundation

/// 资源包按应用包里的固定位置找。部分 Xcode 生成的 Bundle.module 会退回到编译目录，分发后就读不到自带模型。
public enum CoreBundle {
    public static let resources: Bundle = {
        if Bundle.main.bundleURL.pathExtension == "app",
            let url = Bundle.main.resourceURL?.appending(path: "SayGo_SayGoCore.bundle"), let bundle = Bundle(url: url)
        {
            return bundle
        }
        return .module
    }()
}
