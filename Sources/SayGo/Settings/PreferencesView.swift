import SayGoCore
import SayGoLink
import ServiceManagement
import SwiftUI

enum SettingsPane: String, CaseIterable {
    case general = "通用"
    case audio = "声音与识别"
    case access = "系统权限"
    case link = "AI 工具接入"
    case updates = "关于与更新"

    var icon: String {
        switch self {
        case .general: "sliders-horizontal"
        case .audio: "mic"
        case .access: "shield-check"
        case .link: "plug"
        case .updates: "info"
        }
    }
}

struct PreferencesView: View {
    @Environment(\.typography) private var type
    @Bindable var studio: Studio
    @Environment(\.colorScheme) var scheme
    var c: Palette { Palette(scheme) }
    var t: Words { studio.t }

    var body: some View {
        PageFrame(title: t("偏好设置"), scrolls: false) {
            ListeningPill(studio: studio)
        } content: {
            HStack(alignment: .top, spacing: Grid.group) {
                VStack(spacing: 4) {
                    ForEach(SettingsPane.allCases, id: \.self) { tab($0) }
                }.frame(width: 206 * min(type.factor, 1.15))
                ScrollView {
                    VStack(alignment: .leading, spacing: Grid.group) { sections }
                        .frame(maxWidth: .infinity, alignment: .topLeading).padding(.top, 1).padding(.bottom, Grid.group)
                }.id(studio.pane)
            }
        }
    }

    // 每一项下面写当前状态，不用点进去就知道现在怎么设的。
    private func tab(_ pane: SettingsPane) -> some View {
        let active = studio.pane == pane
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return Button {
            studio.pane = pane
        } label: {
            HStack(spacing: Grid.compact) {
                Glyph(pane.icon, size: 20).foregroundStyle(active ? c.accent : c.hint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t(pane.rawValue)).font(type.label)
                    Text(state(pane)).font(type.caption).foregroundStyle(c.hint).lineLimit(1)
                }
                Spacer(minLength: 0)
            }.padding(.horizontal, 14).frame(height: 58 * type.factor).contentShape(shape)
                .background { if active { Surface(shape: shape) } }
        }.buttonStyle(BrandButton(.row)).accessibilityAddTraits(active ? .isSelected : [])
    }

    private func state(_ pane: SettingsPane) -> String {
        switch pane {
        case .general: return t(studio.preferences.theme.title) + " · " + (t.english ? "English" : "简体中文")
        case .audio:
            let name = studio.devices.first { $0.id == studio.preferences.deviceID }?.name ?? t("系统默认设备")
            return String(format: "%.1f s · ", studio.preferences.silence) + name
        case .access:
            let granted = AccessKind.allCases.filter(studio.granted).count
            return t.english ? "\(granted) of 3 allowed" : "已授权 \(granted) / 3"
        case .link: return t(studio.tasks.online ? studio.tasks.policy.title : "已关闭")
        case .updates: return "v" + MCP.version
        }
    }

    @ViewBuilder private var sections: some View {
        switch studio.pane {
        case .access: AccessPane(studio: studio)
        case .link: LinkPane(studio: studio, center: studio.tasks)
        case .audio:
            RouteBar(studio: studio)
            group("声音与识别", note: studio.listening ? "监听时不能更改" : nil) {
                option("输入设备") {
                    let selected = studio.preferences.deviceID
                    let device = studio.devices.first { $0.id == selected }
                    ChoiceField(
                        t: t, title: "输入设备", value: device?.name ?? t(selected.isEmpty ? "使用系统默认设备" : "设备已断开"),
                        icon: "mic", options: { .devices(studio.devices, selected: selected, t: t) }
                    ) { id in
                        if id.isEmpty || studio.devices.contains(where: { $0.id == id }) {
                            studio.preferences.deviceID = id
                        }
                    }.frame(maxWidth: 355)
                    Button {
                        Task { await studio.refreshDevices() }
                    } label: {
                        Glyph("refresh-cw", size: 16).frame(width: 32)
                    }.buttonStyle(BrandButton(.row)).accessibilityLabel(t("刷新设备"))
                }
                separator
                switchRow("其他应用录音时暂停", $studio.preferences.pauseIfBusy)
                separator
                option("开始识别的音量") {
                    Slider(value: $studio.preferences.voiceThreshold, in: 0.004...0.06, step: 0.002)
                        .frame(maxWidth: 170).accessibilityLabel(t("开始识别的音量"))
                    Text(String(format: "%.0f dB", 20 * log10(studio.preferences.voiceThreshold)))
                        .monospacedDigit().frame(minWidth: 60, alignment: .trailing)
                }
                separator
                option("停顿多久算一句") {
                    Picker(t("停顿多久算一句"), selection: $studio.preferences.silence) {
                        ForEach([0.5, 0.8, 1.2, 1.6], id: \.self) { duration in
                            Text(String(format: "%.1f s", duration)).tag(duration)
                        }
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                }
            }.disabled(studio.listening)
            group("判断与交接") {
                option("唤醒词", hint: "填写后，仅判断以此词开头的语音。") {
                    TextField(
                        t("可选"),
                        text: Binding(
                            get: { studio.preferences.wakeWord },
                            set: {
                                studio.preferences.wakeWord = String($0.prefix(32))
                            })
                    ).controlSize(.large).frame(maxWidth: 180).accessibilityLabel(t("唤醒词"))
                }
                separator
                option("指令阈值", hint: "阈值越高，越少触发。") {
                    Slider(value: $studio.preferences.sensitivity, in: 0.55...0.95, step: 0.05)
                        .frame(maxWidth: 170).accessibilityLabel(t("指令阈值"))
                    Text(studio.preferences.sensitivity, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit().frame(width: 44, alignment: .trailing)
                }
                separator
                option("交给 Skydive", hint: "自动发送会直接提交识别出的指令。") {
                    DeliveryPicker(t: t, value: $studio.preferences.delivery).frame(width: 220)
                }
                separator
                switchRow("唤醒时临时使用文字栏", $studio.preferences.textOnWake, hint: "交接结束后恢复 Skydive 原来的输入偏好。")
            }.disabled(studio.listening)
        case .general:
            ThemePicker(studio: studio)
            group("通用") {
                switchRow("在 Dock 中显示 SayGo", $studio.showInDock, hint: "关闭窗口后仍在后台运行。")
                separator
                option("登录时启动") {
                    if studio.loginReview {
                        Button(t("打开设置")) { SMAppService.openSystemSettingsLoginItems() }
                            .buttonStyle(BrandButton(.text))
                    }
                    Toggle(t("登录时启动"), isOn: Binding(get: { studio.loginEnabled }, set: { studio.changeLogin($0) }))
                        .toggleStyle(.switch).labelsHidden()
                }
                separator
                switchRow("启动时自动监听", $studio.preferences.startOnLaunch, hint: "开启后，启动应用会自动采音和调用服务。")
                separator
                switchRow("保留本次会话记录", $studio.preferences.keepRecents, hint: "关闭时立即清空记录，音频始终不落盘。")
                    .onChange(of: studio.preferences.keepRecents) { _, keep in if !keep { studio.clearRecords() } }
                separator
                switchRow("加大文字", $studio.preferences.largeText)
                separator
                option("语言") {
                    Picker(t("语言"), selection: $studio.preferences.english) {
                        Text("简体中文").tag(false)
                        Text("English").tag(true)
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                }
            }
        case .updates:
            UpdatePanel(updates: studio.updates, t: t)
        }
    }

    private var separator: some View { Line().padding(.horizontal, Grid.row) }

    private func switchRow(_ label: String, _ value: Binding<Bool>, hint: String? = nil) -> some View {
        option(label, hint: hint) {
            Toggle(t(label), isOn: value).labelsHidden().toggleStyle(.switch)
        }
    }

    private func group<V: View>(_ label: String, note: String? = nil, @ViewBuilder content: @escaping () -> V) -> some View {
        SettingsGroup(title: t(label), note: note.map { t($0) } ?? "", content: content)
    }

    private func option<V: View>(_ label: String, hint: String? = nil, @ViewBuilder content: @escaping () -> V) -> some View
    {
        SettingsRow(title: t(label), hint: hint.map { t($0) }, content: content)
    }
}

struct SettingsGroup<Content: View>: View {
    let title: String
    var note = ""
    @ViewBuilder let content: () -> Content
    @Environment(\.typography) private var type
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(type.section)
                Spacer()
                Text(note).font(type.detail).foregroundStyle(Palette(scheme).hint)
            }
            GroupSurface(content: content)
        }
    }
}

struct SettingsRow<Content: View>: View {
    let title: String
    var hint: String?
    @ViewBuilder let content: () -> Content
    @Environment(\.typography) private var type
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        HStack(spacing: Grid.compact) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(type.label)
                if let hint {
                    Text(hint).font(type.caption).foregroundStyle(Palette(scheme).hint)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }.layoutPriority(1)
            Spacer(minLength: 0)
            content()
        }.padding(.vertical, 10).padding(.horizontal, Grid.row).frame(minHeight: 54)
    }
}

/// 声音从麦克风到执行依次经过哪里，跟随当前选择变化。
struct RouteBar: View {
    let studio: Studio
    @Environment(\.colorScheme) private var scheme
    @Environment(\.typography) private var type
    var body: some View {
        let c = Palette(scheme)
        let t = studio.t
        let voice = studio.preferences.voice
        let judge = studio.preferences.judge
        let send = studio.preferences.delivery != .preview
        SettingsGroup(title: t("声音会经过这里")) {
            HStack(spacing: 0) {
                stop("mic", t("麦克风"), t("本机"), c)
                arrow(c)
                stop(voice.icon, voice.display(t), t(voice.local ? "本机" : "云端"), c)
                arrow(c)
                stop(judge.icon, judge.display(t), t(judge.local ? "本机" : "云端"), c)
                arrow(c)
                stop(
                    send ? "command" : "clipboard-check", send ? "Skydive" : t("仅记录"), t(studio.preferences.delivery.title),
                    c)
            }.padding(.vertical, Grid.row).padding(.horizontal, 6)
        }
    }

    private func stop(_ icon: String, _ title: String, _ place: String, _ c: Palette) -> some View {
        VStack(spacing: 6) {
            Glyph(icon, size: 24).foregroundStyle(c.accent)
            Text(title).font(type.label).lineLimit(1).minimumScaleFactor(0.75)
            Text(place).font(type.caption).foregroundStyle(c.hint).lineLimit(1)
        }.frame(maxWidth: .infinity)
    }

    private func arrow(_ c: Palette) -> some View {
        Glyph("chevron-right", size: 16).foregroundStyle(c.hint.opacity(0.7)).flipsForRightToLeftLayoutDirection(true)
    }
}

/// 外观用缩略图选择，看得到选完是什么样。
struct ThemePicker: View {
    @Bindable var studio: Studio
    @Environment(\.colorScheme) private var scheme
    @Environment(\.typography) private var type
    var body: some View {
        let c = Palette(scheme)
        let t = studio.t
        VStack(alignment: .leading, spacing: 10) {
            Text(t("外观")).font(type.section)
            HStack(spacing: Grid.compact) {
                ForEach(ThemeChoice.allCases, id: \.rawValue) { choice in
                    let active = studio.preferences.theme == choice
                    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
                    Button {
                        studio.preferences.theme = choice
                    } label: {
                        VStack(spacing: 8) {
                            preview(choice).frame(height: 78 * type.factor).clipShape(shape)
                                .overlay { shape.strokeBorder(active ? c.accent : c.edge, lineWidth: active ? 2 : 1) }
                            Text(t(choice.title)).font(active ? type.button : type.label).foregroundStyle(
                                active ? c.accent : c.ink)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).frame(maxWidth: .infinity).accessibilityAddTraits(active ? .isSelected : [])
                }
            }
        }
    }

    private func preview(_ choice: ThemeChoice) -> some View {
        HStack(spacing: 0) {
            if choice != .dark { sample(Palette(.light), bird: choice != .system) }
            if choice != .light { sample(Palette(.dark), bird: choice != .system) }
        }
    }

    private func sample(_ p: Palette, bird: Bool) -> some View {
        ZStack {
            LinearGradient(colors: p.sky, startPoint: .topTrailing, endPoint: .bottomLeading)
            HStack(spacing: 10) {
                if bird { Artwork(name: "courier").frame(maxHeight: 46) }
                VStack(alignment: .leading, spacing: 5) {
                    Capsule().fill(p.ink).frame(width: 34, height: 5)
                    Capsule().fill(p.hint.opacity(0.5)).frame(width: 24, height: 4)
                    Capsule().fill(p.honey).frame(width: 28, height: 9)
                }
            }.padding(6)
        }
    }
}
