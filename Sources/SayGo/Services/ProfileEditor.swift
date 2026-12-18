import SayGoCore
import SwiftUI
import UniformTypeIdentifiers

struct ProfileEditor: View {
    @Environment(\.typography) private var type
    @Environment(\.colorScheme) private var scheme
    @Environment(\.locale) private var locale
    @Bindable var studio: Studio
    @Bindable var panel: ServiceEditor
    @FocusState private var focus: Field?
    private enum Field { case address, key, model }
    private var c: Palette { Palette(scheme) }
    private var t: Words { studio.t }
    private var service: Service { panel.service }
    private var manager: ModelManager { studio.models }
    private var locked: Bool { panel.processing || manager.busy }
    private var fileTypes: [UTType] { manager.picking == nil ? [.plainText, .json, .data] : [.data] }
    private var sources: [Service] {
        guard !service.local, let dest = URL(string: panel.profile.base), let host = dest.host else { return [] }
        return Service.allCases.filter { other in
            guard other != service, !other.local, studio.linked.contains(other),
                other.environmentPrefix == service.environmentPrefix,
                let from = URL(string: studio.preferences[other].base)
            else { return false }
            return from.host == host && from.port == dest.port
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 13) {
                Glyph(service.icon, size: 30).foregroundStyle(c.accent)
                VStack(alignment: .leading, spacing: 3) {
                    Text(service.display(t)).font(type.section)
                    Text(t(service.isSpeech ? "语音识别" : "指令判断")).font(type.detail).foregroundStyle(c.hint)
                }
                Spacer()
                if !panel.askRemoval && !panel.confirmDiscard && !locked {
                    Button(action: close) { Glyph("x", size: 17).frame(width: 32, height: 32) }
                        .buttonStyle(BrandButton(.row)).accessibilityLabel(t("关闭"))
                }
            }
            Line()
            if panel.askRemoval || panel.confirmDiscard {
                confirm
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 15) {
                        if !service.builtIn { connection }
                        if service == .offlineSpeech { packs } else if service != .appleSpeech { model }
                        if service.isSpeech { language }
                        if service == .appleSpeech {
                            Text(t("使用系统已下载的语音语言包")).font(type.detail).foregroundStyle(c.hint)
                        }
                        Toggle(t("保存后使用此服务"), isOn: $panel.activate).toggleStyle(.checkbox)
                            .disabled(active || locked)
                    }.padding(.horizontal, 2).padding(.vertical, 3)
                }
                .frame(height: service == .appleSpeech ? 174 : (type.factor > 1 ? 348 : 324))
                if locked {
                    progress
                } else if let error = panel.error {
                    Text(t(error)).foregroundStyle(c.danger).font(type.detail).fixedSize(horizontal: false, vertical: true)
                } else if let ms = panel.measured {
                    Text(t("连接成功") + " · \(ms) ms").monospacedDigit().font(type.detail).foregroundStyle(c.success)
                } else if let message = panel.success ?? (service == .offlineSpeech ? manager.status : nil) {
                    Text(t(message)).font(type.detail).foregroundStyle(c.hint).fixedSize(horizontal: false, vertical: true)
                }
                Line()
                footer
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 20).frame(width: type.factor > 1 ? 649 : 592)
        .background { MorningLight(home: false) }.foregroundStyle(c.ink).tint(c.accent).font(type.body)
        .interactiveDismissDisabled(locked || panel.dirty)
        .onChange(of: panel.error) { _, value in
            if value == ConnectionError.key.rawValue { focus = .key }
            if value == ConnectionError.address.rawValue || value == ConnectionError.localAddress.rawValue {
                focus = .address
            }
            if value == ConnectionError.model.rawValue { focus = .model }
        }
        .onChange(of: panel.typed) { _, _ in if !locked && panel.fromFile == nil { panel.resetMessage() } }
        .onChange(of: panel.profile) { old, current in
            if old.base != current.base && panel.fromFile?.profile.base != current.base {
                panel.typed = ""
                panel.fromFile = nil
                panel.profile.models = service.defaults
                panel.profile.listedAt = nil
                panel.resetMessage()
            }
            if old.model != current.model || old.language != current.language || old.dialect != current.dialect {
                panel.measured = nil
            }
        }
        .onAppear {
            if service == .offlineSpeech && studio.storage != nil {
                manager.status = nil
                manager.removing = nil
            }
            if studio.storage != nil, !locked, service.canList, panel.hasKey || service.loopback,
                panel.profile.listedAt?.timeIntervalSinceNow ?? -.infinity < -86_400
            {
                panel.perform(.loading, studio: studio)
            }
        }
        .fileImporter(isPresented: $panel.showImport, allowedContentTypes: fileTypes) { selection in
            defer { manager.picking = nil }
            switch selection {
            case .success(let url):
                if let pack = manager.picking {
                    manager.install(pack, source: url, studio: studio)
                } else {
                    panel.perform(.importing, studio: studio, url: url)
                }
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError { panel.error = ConnectionError.file.rawValue }
            }
        }
    }

    private var active: Bool { studio.preferences.voice == service || studio.preferences.judge == service }

    private func close() {
        if panel.dirty { panel.confirmDiscard = true } else { studio.editor = nil }
    }

    private var confirm: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text(t(panel.askRemoval ? "这会移除本机保存的密钥，并恢复此服务的默认配置。" : "放弃尚未保存的模型和密钥更改？"))
                .font(type.body).fixedSize(horizontal: false, vertical: true)
            if let error = panel.error { Text(t(error)).foregroundStyle(c.danger) }
            HStack {
                Spacer()
                if locked { ProgressView().controlSize(.small) }
                Button(t("返回")) {
                    panel.askRemoval = false
                    panel.confirmDiscard = false
                }
                .buttonStyle(BrandButton()).keyboardShortcut(.cancelAction)
                Button(t(panel.askRemoval ? "确认移除" : "放弃更改")) {
                    if panel.askRemoval { panel.perform(.forgetting, studio: studio) } else { studio.editor = nil }
                }.buttonStyle(BrandButton(.destructive))
            }.disabled(locked)
        }
    }

    @ViewBuilder private var connection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if service.configurableAddress {
                field("服务地址") {
                    TextField(service.base, text: $panel.profile.base).textFieldStyle(.roundedBorder)
                        .focused($focus, equals: .address).accessibilityLabel(t("服务地址"))
                }
            }
            field(service.loopback ? "密钥（可选）" : "服务密钥") {
                SecureField(
                    t(
                        panel.fromFile != nil
                            ? "已从文件读取" : panel.hasKey && panel.initial.base == panel.profile.base ? "已保存到钥匙串" : "输入密钥"),
                    text: $panel.typed
                ).textFieldStyle(.roundedBorder).focused($focus, equals: .key)
                    .accessibilityLabel(t("服务密钥"))
                Button(t("从文件导入")) { panel.showImport = true }.buttonStyle(BrandButton())
            }
            if !sources.isEmpty {
                field("复用密钥") {
                    ChoiceField(
                        t: t, title: "复用密钥", value: t("选择已配置的服务"), icon: "key-round",
                        fit: true, options: { .services(sources, studio: studio) }
                    ) { id in
                        guard let source = sources.first(where: { $0.rawValue == id }) else { return }
                        panel.useKey(from: studio.preferences[source])
                    }.fixedSize()
                }
            }
            if service.api == .openAI && service != .deepSeek {
                field("接口协议") {
                    Picker(t("接口协议"), selection: $panel.profile.dialect) {
                        ForEach(Dialect.allCases, id: \.rawValue) { Text($0.name).tag($0) }
                    }.labelsHidden().pickerStyle(.segmented)
                }
            }
        }.controlSize(.large).disabled(locked)
    }

    private func field<Content: View>(_ name: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text(t(name)).font(type.label).frame(width: t.english ? 113 : 96, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            content()
        }
    }

    private var model: some View {
        VStack(alignment: .leading, spacing: 9) {
            field("模型") {
                if service.configurableAddress {
                    TextField(t("选择或输入模型名称"), text: $panel.profile.model)
                        .textFieldStyle(.roundedBorder).focused($focus, equals: .model)
                        .accessibilityLabel(t("模型")).controlSize(.large)
                    modelField(pickOnly: true).fixedSize()
                } else {
                    modelField(pickOnly: false)
                }
            }
            HStack {
                Text(t(panel.profile.listedAt == nil ? "预设模型" : "服务返回") + " · \(panel.profile.models.count)")
                    .foregroundStyle(c.hint).font(type.caption)
                Spacer()
                if service.canList {
                    Button(t("刷新列表")) { panel.perform(.loading, studio: studio) }.buttonStyle(BrandButton(.text))
                } else if service == .speech || service == .volcFast {
                    Text(t("按控制台已开通的资源选择")).font(type.caption).foregroundStyle(c.hint)
                }
            }
        }.disabled(locked)
    }

    private func modelField(pickOnly: Bool) -> some View {
        ChoiceField(
            t: t, title: pickOnly ? "选择模型" : "实时识别资源",
            value: pickOnly ? t("选择模型") : panel.profile.display(t),
            icon: pickOnly ? "layers" : service.icon, fit: pickOnly,
            options: { .models(panel.profile, t: t) },
            select: { id in
                guard panel.profile.models.contains(id), !locked else { return }
                panel.profile.model = id
            })
    }

    @ViewBuilder private var language: some View {
        if service != .speech && service != .volcFast {
            LanguageOptions(panel: panel, t: t).disabled(locked)
        }
    }

    private var packs: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(SpeechPack.catalog) { pack in
                let ready = pack.present || manager.removing == pack
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(pack.title).font(type.label)
                        Text(
                            (pack.included ? t("内置") + " · " : "")
                                + ByteCountFormatter.string(fromByteCount: Int64(pack.size), countStyle: .file)
                        )
                        .font(type.caption).foregroundStyle(c.hint)
                    }
                    Spacer()
                    if ready {
                        if !pack.included {
                            Button(t("移除")) { manager.removing = pack }.buttonStyle(BrandButton(.text))
                        }
                        if panel.profile.model == pack.id {
                            Text(t("已选择")).font(type.button).foregroundStyle(c.accent)
                        } else {
                            Button(t("选择")) { panel.profile.model = pack.id }.buttonStyle(BrandButton())
                        }
                    } else {
                        Button(t("导入文件")) {
                            manager.picking = pack
                            panel.showImport = true
                        }.buttonStyle(BrandButton(.text))
                        Button(t("下载")) { manager.install(pack, studio: studio) }.buttonStyle(BrandButton())
                    }
                }.frame(minHeight: 42).disabled(locked)
                if manager.removing == pack {
                    HStack {
                        Text(t("移除后可重新下载，使用中的模型将切回 Base。")).font(type.caption)
                        Spacer()
                        Button(t("取消")) { manager.removing = nil }.buttonStyle(BrandButton())
                        Button(t("确认移除")) {
                            manager.remove(pack, studio: studio)
                            if panel.profile.model == pack.id && !pack.present {
                                panel.profile.model = SpeechPack.bundled.id
                            }
                        }.buttonStyle(BrandButton(.destructive))
                    }.disabled(locked)
                }
            }
        }
    }

    private var progress: some View {
        HStack {
            ProgressView().controlSize(.small)
            Text(t(manager.busy ? "正在安装" : operation)).font(type.detail)
            Spacer()
            if panel.work != .saving && panel.work != .forgetting {
                Button(t("取消")) {
                    panel.task?.cancel()
                    manager.cancel()
                }.buttonStyle(BrandButton(.text))
            }
        }
    }

    private var operation: String {
        switch panel.work {
        case .saving: "正在保存"
        case .importing: "正在读取文件"
        case .forgetting: "正在移除"
        case .testing: "正在检测"
        case .loading: "正在加载模型"
        case .none: ""
        }
    }

    private var footer: some View {
        HStack(spacing: 11) {
            if panel.hasKey && !service.builtIn {
                Button(t("移除配置")) {
                    panel.resetMessage()
                    panel.askRemoval = true
                }.buttonStyle(BrandButton(.text))
            }
            Spacer()
            Button(t("测试连接")) { panel.perform(.testing, studio: studio) }.buttonStyle(BrandButton())
            Button(t("取消"), action: close).buttonStyle(BrandButton()).keyboardShortcut(.cancelAction)
            Button(t("保存")) { panel.perform(.saving, studio: studio) }
                .buttonStyle(BrandButton(.primary)).keyboardShortcut(.defaultAction)
        }.disabled(locked)
    }
}

struct LanguageOptions: View {
    @Bindable var panel: ServiceEditor
    let t: Words
    @Environment(\.typography) private var type
    var body: some View {
        HStack(spacing: 12) {
            Text(t("语音语言")).font(type.label)
            Spacer()
            ChoiceField(
                t: t, title: "语音语言",
                value: ChoiceList.languageName(panel.profile.language, system: panel.service == .appleSpeech, t: t),
                icon: "globe", options: { .languages(panel.profile, t: t) }
            ) { code in
                panel.profile.language = code.isEmpty ? nil : code
            }.frame(maxWidth: 258)
        }
    }
}
