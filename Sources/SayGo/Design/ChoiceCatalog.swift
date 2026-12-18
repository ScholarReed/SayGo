import SayGoCore
import SwiftUI

extension ChoiceList {
    static func policy(_ value: LocalPolicy, t: Words) -> Self {
        Self(
            rows: LocalPolicy.allCases.map { mode in
                let item: (String, String) =
                    switch mode {
                    case .confirm: ("shield-check", "核对每一项外部请求")
                    case .direct: ("monitor-play", "本机程序可直接提交任务")
                    case .disabled: ("shield-off", "暂停客户端接入")
                    }
                return Choice(id: mode.rawValue, label: t(mode.title), icon: item.0, detail: t(item.1))
            }, selected: value.rawValue)
    }

    static func discovery(locked: Bool, testing: Bool, t: Words) -> Self {
        Self(rows: [
            Choice(id: "local", label: t("发现本机模型"), icon: "cpu", enabled: !locked),
            Choice(id: "fetch", label: t("刷新已配置的模型列表"), icon: "refresh-cw", enabled: !locked),
            testing
                ? Choice(id: "cancel", label: t("取消全部检测"), icon: "x")
                : Choice(id: "test", label: t("检测当前两项服务"), icon: "plug", enabled: !locked),
        ])
    }

    static func history(_ value: Outcome?, t: Words) -> Self {
        Self(
            rows: [Choice(id: "all", label: t("全部结果"), icon: "list-filter")]
                + Outcome.allCases.map { Choice(id: $0.rawValue, label: t($0.title), icon: $0.icon) },
            selected: value?.rawValue ?? "all")
    }

    static func devices(_ devices: [InputDevice], selected: String, t: Words) -> Self {
        var rows = [Choice(id: "", label: t("使用系统默认设备"), icon: "audio-lines")]
        if !selected.isEmpty && !devices.contains(where: { $0.id == selected }) {
            rows.append(Choice(id: selected, label: t("设备已断开"), icon: "triangle-alert", enabled: false))
        }
        rows += devices.map { Choice(id: $0.id, label: $0.name, icon: "mic") }
        return Self(rows: rows, selected: selected)
    }

    @MainActor static func services(_ values: [Service], current: Service? = nil, studio: Studio) -> Self {
        let rows = values.map { service in
            Choice(
                id: service.rawValue, label: service.display(studio.t), icon: service.icon,
                detail: service == .localIntent ? studio.t("离线判断") : studio.preferences[service].display(studio.t),
                keywords: service.rawValue)
        }
        return Self(rows: rows, selected: current?.rawValue)
    }

    static func languageName(_ code: String?, system: Bool, t: Words) -> String {
        guard let code, !code.isEmpty else { return t(system ? "跟随系统" : "自动识别") }
        let locale = Locale(identifier: t.english ? "en" : "zh-Hans")
        return (system ? locale.localizedString(forIdentifier: code) : locale.localizedString(forLanguageCode: code)) ?? code
    }

    static func languages(_ profile: Profile, t: Words) -> Self {
        let system = profile.service == .appleSpeech
        let common = ["zh", "en", "ja", "de", "ko", "yue", "fr", "es", "it", "ru", "pt", "ar"]
        let codes = system ? Array(SystemSpeech.supported) : common + OfflineSpeech.languages.filter { !common.contains($0) }
        let initial = Choice(id: "", label: languageName(nil, system: system, t: t), icon: "globe")
        var other = codes.map { code in
            let local = Locale(identifier: code)
            let native = system ? local.localizedString(forIdentifier: code) : local.localizedString(forLanguageCode: code)
            let label = languageName(code, system: system, t: t)
            let detail = native.map { $0 == label ? code : $0 + " · " + code } ?? code
            return Choice(id: code, label: label, detail: detail, keywords: code)
        }
        if system { other.sort { $0.label.localizedStandardCompare($1.label) == .orderedAscending } }
        return Self(rows: [initial] + other, selected: profile.language ?? "", search: "搜索语言或代码")
    }
}
