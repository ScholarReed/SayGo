import SayGoCore
import SwiftUI

struct ModelBoard: View {
    @Environment(\.typography) private var type
    @Environment(\.colorScheme) private var scheme
    @Bindable var studio: Studio
    private var t: Words { studio.t }
    private var c: Palette { Palette(scheme) }
    private var voice: Bool { studio.board == .speech }
    private var active: Service { voice ? studio.preferences.voice : studio.preferences.judge }
    private var manager: ModelManager { studio.models }
    private var locked: Bool { studio.listening || studio.initializing || studio.lab.busy || studio.anyCheck }

    private func matching(_ services: [Service]) -> [Service] {
        let words = studio.searchModels.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return services }
        return services.filter { item in
            item.display(t).localizedCaseInsensitiveContains(words) || item.rawValue.localizedCaseInsensitiveContains(words)
                || studio.preferences[item].models.contains { $0.localizedCaseInsensitiveContains(words) }
        }
    }

    var body: some View {
        PageFrame(title: t("模型与服务"), scrolls: false) {
            ListeningPill(studio: studio)
            Button(t("全部用内置")) { studio.useOffline() }
                .buttonStyle(BrandButton(.text)).disabled(locked).help(t("使用内置的语音和指令模型"))
            ChoiceField(
                t: t, title: "发现与检测", value: t("发现与检测"), icon: "refresh-cw", fit: true,
                options: { .discovery(locked: locked, testing: !studio.checking.isEmpty, t: t) }, select: discover
            ).fixedSize().disabled(locked && studio.checking.isEmpty)
        } content: {
            VStack(alignment: .leading, spacing: Grid.compact) {
                HStack(spacing: Grid.row) {
                    Picker(t("模型用途"), selection: $studio.board) {
                        Text(t("语音识别")).tag(Board.speech)
                        Text(t("指令判断")).tag(Board.intent)
                    }.pickerStyle(.segmented).labelsHidden().controlSize(.large)
                        .fixedSize()
                        .onChange(of: studio.board) { _, _ in studio.searchModels = "" }
                    Spacer(minLength: 0)
                    SearchBox(placeholder: t("搜索服务或模型"), value: $studio.searchModels)
                        .frame(maxWidth: 260)
                }
                status
                ScrollView {
                    catalog.padding(.bottom, Grid.group).padding(.top, 1)
                }
            }
        }
    }

    // 进度、锁定原因和说明共用一行，切换时下方列表不移动。
    private var status: some View {
        HStack(spacing: Grid.gap) {
            if manager.busy {
                ProgressView().controlSize(.small)
                Text(
                    manager.pack.map { t("正在安装") + " " + $0.title }
                        ?? t("正在加载模型") + "  \(manager.completed) / \(manager.total)"
                ).monospacedDigit()
                Button(t("取消")) { manager.cancel() }.buttonStyle(BrandButton(.text))
            } else if studio.listening {
                Text(t("监听时不能更改模型。"))
                Button(t("停止监听")) { studio.stop() }.buttonStyle(BrandButton(.text))
            } else if let message = manager.status {
                Text(t(message)).help(t(message))
                Button(t("知道了")) { manager.status = nil }.buttonStyle(BrandButton(.text))
            } else {
                Text(
                    t(
                        voice ? "把你说的话转成文字。点一行就换用它。" : "判断一句话是不是要执行的指令。点一行就换用它。"))
            }
            Spacer(minLength: 0)
        }.font(type.detail).foregroundStyle(c.hint).lineLimit(1).frame(height: 32 * type.factor)
    }

    private func discover(_ id: String) {
        switch id {
        case "local": manager.fetch(studio, local: true)
        case "fetch": manager.fetch(studio, local: false)
        case "test":
            studio.testService(studio.preferences.voice)
            studio.testService(studio.preferences.judge)
        case "cancel": studio.cancelChecks()
        default: break
        }
    }

    @ViewBuilder private var catalog: some View {
        let all = matching(voice ? Service.voices : Service.judges)
        let ready = all.filter { $0.builtIn || studio.linked.contains($0) }
        let others = all.filter { !$0.builtIn && !studio.linked.contains($0) }
        if all.isEmpty {
            VStack(spacing: Grid.row) {
                Glyph("search", size: 28).foregroundStyle(c.hint)
                Text(t("没有匹配的服务")).font(type.section)
                Button(t("清除筛选")) { studio.searchModels = "" }.buttonStyle(BrandButton())
            }.frame(maxWidth: .infinity, minHeight: 260)
        } else {
            VStack(alignment: .leading, spacing: Grid.group) {
                if !ready.isEmpty {
                    section("可以使用") {
                        GroupSurface {
                            // 顺序不随选择变化，换用后这一行仍在原处。
                            ForEach(ready) { service in
                                if service != ready.first { Line().padding(.leading, 92).padding(.trailing, Grid.row) }
                                row(service)
                            }
                        }
                    }
                }
                if !others.isEmpty {
                    section("添加服务") {
                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 190 * type.factor), spacing: 10)], alignment: .leading,
                            spacing: 10
                        ) {
                            ForEach(others) { add($0) }
                        }
                    }
                }
            }
        }
    }

    private func section<V: View>(_ title: String, @ViewBuilder content: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(t(title)).font(type.section)
            content()
        }
    }

    private func row(_ service: Service) -> some View {
        let profile = studio.preferences[service]
        let check = studio.checks[service] ?? .idle
        let missing = service == .appleIntelligence && !LocalIntent.appleAvailable
        let usable = studio.linked.contains(service) && !missing
        let chosen = service == active
        return HStack(spacing: 0) {
            Button {
                studio.selectModel(service, profile.model)
            } label: {
                HStack(spacing: 14) {
                    ZStack {
                        Circle().strokeBorder(chosen ? c.accent : c.edge, lineWidth: 1.5)
                        Circle().fill(c.accent).padding(5).opacity(chosen ? 1 : 0)
                    }.frame(width: 20, height: 20)
                    Glyph(service.icon, size: 28).foregroundStyle(c.accent)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(service.display(t)).font(type.button)
                        Text(note(profile, check: check, usable: usable)).font(type.detail)
                            .foregroundStyle(failure(service, check) == nil ? c.hint : c.danger)
                            .lineLimit(1).truncationMode(.middle).help(note(profile, check: check, usable: usable))
                    }
                    Spacer(minLength: Grid.gap)
                }.padding(.leading, Grid.row).frame(height: 64 * type.factor).contentShape(Rectangle())
            }
            .buttonStyle(BrandButton(.row)).disabled(locked && !chosen || !usable)
            .accessibilityAddTraits(chosen ? .isSelected : [])
            HStack(spacing: Grid.compact) {
                if usable {
                    Button {
                        if check.busy { studio.checking[service]?.cancel() } else { studio.testService(service) }
                    } label: {
                        ZStack {
                            switch check {
                            case .running: ProgressView().controlSize(.small)
                            case .ok(let ms): Text("\(ms) ms").monospacedDigit().foregroundStyle(c.success)
                            case .failed: Text(t("再检测"))
                            case .idle: Text(t("检测"))
                            }
                        }.frame(width: 68 * type.factor, alignment: .trailing)
                    }.buttonStyle(BrandButton(.text)).disabled(!check.busy && locked)
                        .help(t(check.busy ? "取消检测" : "测一次响应时间"))
                }
                Button(t("设置")) { studio.openEditor(service) }.buttonStyle(BrandButton()).disabled(locked)
                    .opacity(editable(service) ? 1 : 0).disabled(!editable(service)).accessibilityHidden(!editable(service))
            }.padding(.trailing, Grid.row)
        }
    }

    private func editable(_ service: Service) -> Bool { service != .localIntent && service != .appleIntelligence }

    private func failure(_ service: Service, _ check: Check) -> String? {
        if case .failed(let message) = check { return message }
        return manager.failures.contains(service) ? "刷新失败，已保留之前的模型。" : nil
    }

    private func note(_ profile: Profile, check: Check, usable: Bool) -> String {
        if usable, let message = failure(profile.service, check) { return t(message) }
        return subtitle(profile, configured: studio.linked.contains(profile.service))
    }

    private func add(_ service: Service) -> some View {
        let shape = RoundedRectangle(cornerRadius: Grid.controlRadius, style: .continuous)
        return Button {
            studio.openEditor(service)
        } label: {
            HStack(spacing: 10) {
                Glyph(service.icon, size: 22).foregroundStyle(c.accent)
                Text(service.display(t)).font(type.label).lineLimit(1).minimumScaleFactor(0.85)
                Spacer(minLength: 0)
                Glyph("plus", size: 14).foregroundStyle(c.hint)
            }.padding(.horizontal, Grid.compact).frame(height: 46 * type.factor)
                .background { Surface(shape: shape) }.contentShape(shape)
        }.buttonStyle(BrandButton(.row)).disabled(locked)
            .help(subtitle(studio.preferences[service], configured: false))
    }

    private func subtitle(_ p: Profile, configured: Bool) -> String {
        let service = p.service
        if service == .appleIntelligence {
            return t(LocalIntent.appleAvailable ? "跟随系统的本机模型" : ConnectionError.systemModel.rawValue)
        }
        if service == .appleSpeech { return t("使用系统已下载的语音语言包") }
        if service == .localIntent { return t("内置 · 离线判断") }
        if service == .offlineSpeech { return p.title + " · " + t("离线转写") }
        if !configured { return t(service.loopback ? "扫描本机已启动的服务" : service.streamed ? "实时转写" : "待配置") }
        let remote = URL(string: p.base)?.host ?? ""
        let source = service.configurableAddress && remote != URL(string: service.base)?.host ? " · " + remote : ""
        return p.display(t) + source
    }
}

struct SearchBox: View {
    let placeholder: String
    @Binding var value: String
    @Environment(\.colorScheme) var scheme
    var body: some View {
        HStack(spacing: 9) {
            Glyph("search", size: 16).foregroundStyle(Palette(scheme).hint)
            TextField(placeholder, text: $value).textFieldStyle(.plain).accessibilityLabel(placeholder)
            Button {
                value = ""
            } label: {
                Glyph("x", size: 14)
            }
            .buttonStyle(.plain).accessibilityLabel(Text("Clear")).opacity(value.isEmpty ? 0 : 1).disabled(value.isEmpty)
        }.padding(.horizontal, Grid.compact).frame(height: Grid.control)
            .background { GlassInset(shape: RoundedRectangle(cornerRadius: Grid.controlRadius)) }
    }
}
