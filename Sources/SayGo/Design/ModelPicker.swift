import SayGoCore
import SwiftUI

extension ChoiceList {
    @MainActor static func engines(studio: Studio, speech: Bool) -> Self {
        let t = studio.t
        let active = speech ? studio.preferences.voice : studio.preferences.judge
        let available = (speech ? Service.voices : Service.judges).filter(studio.linked.contains)
        var preferred = [Choice]()
        var remaining = [Choice]()
        var current: String?
        for service in available {
            var profile = studio.preferences[service]
            let saved = profile.model
            let detail = service == .localIntent ? t("离线判断") : service.display(t) + (service.local ? " · " + t("本机") : "")
            for name in studio.choices(service) {
                profile.model = name
                let row = Choice(
                    id: service.rawValue + "/" + name, label: profile.display(t),
                    icon: service.icon, detail: detail, keywords: name + " " + service.rawValue)
                if service == active && name == saved {
                    current = row.id
                    preferred.insert(row, at: 0)
                } else if name == saved {
                    preferred.append(row)
                } else {
                    remaining.append(row)
                }
            }
        }
        return Self(rows: preferred + remaining, selected: current, search: "搜索服务或模型", footer: "服务设置")
    }

    static func delivery(_ value: Delivery, t: Words) -> Self {
        Self(
            rows: Delivery.allCases.map { mode in
                let item: (String, String) =
                    switch mode {
                    case .preview: ("clipboard-check", "仅在本机保留识别结果")
                    case .draft: ("pen-line", "填入后由你确认发送")
                    case .send: ("send", "交给 Skydive 直接执行")
                    }
                return Choice(id: mode.rawValue, label: t(mode.title), icon: item.0, detail: t(item.1))
            }, selected: value.rawValue)
    }

    static func models(_ profile: Profile, t: Words) -> Self {
        let items = profile.models.map { name in
            var option = profile
            option.model = name
            return Choice(
                id: name, label: option.display(t), icon: profile.service.icon,
                detail: profile.service == .speech || name == option.title ? "" : name, keywords: name)
        }
        return Self(rows: items, selected: profile.model, search: profile.service.configurableAddress ? "搜索全部模型" : nil)
    }
}

struct ModelPicker: View {
    let studio: Studio
    var speech = false
    var hero = false
    var body: some View {
        let t = studio.t
        let profile = speech ? studio.preferences.voiceProfile : studio.selectedModel
        let linked = studio.linked.contains(profile.service)
        ChoiceField(
            t: t, title: speech ? "语音识别" : "指令判断", value: linked ? profile.display(t) : t("待配置"),
            icon: profile.service.icon, hero: hero,
            footerAction: { studio.go(.services, service: profile.service) },
            options: { .engines(studio: studio, speech: speech) }
        ) { id in
            let fields = id.split(separator: "/", maxSplits: 1)
            guard fields.count == 2, let service = Service(rawValue: String(fields[0])) else { return }
            studio.selectModel(service, String(fields[1]))
        }
        .disabled(studio.listening || studio.anyCheck || studio.lab.busy)
    }
}

struct DeliveryPicker: View {
    let t: Words
    @Binding var value: Delivery
    var hero = false
    var body: some View {
        let icon =
            switch value {
            case .preview: "clipboard-check"
            case .draft: "pen-line"
            case .send: "send"
            }
        ChoiceField(
            t: t, title: "交接方式", value: t(value.title), icon: icon, hero: hero,
            options: { .delivery(value, t: t) },
            select: { if let next = Delivery(rawValue: $0) { value = next } })
    }
}

extension Outcome {
    var icon: String {
        switch self {
        case .skip: "mail-open"
        case .command: "message-square-text"
        case .draft: "pen-line"
        case .sent: "mail-check"
        case .unsent: "mail-warning"
        case .uncertain: "circle-help"
        case .error: "mail-warning"
        }
    }
    func tint(_ c: Palette) -> Color {
        switch self {
        case .skip, .command, .draft: c.hint
        case .sent: c.success
        case .uncertain, .unsent: c.warning
        case .error: c.danger
        }
    }
}
