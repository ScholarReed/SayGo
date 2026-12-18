import SayGoCore
import SwiftUI
import UniformTypeIdentifiers

/// 试一句话会不会被当成指令。结果只显示，不会执行。
struct LabView: View {
    let studio: Studio
    @Bindable var lab: Lab
    @Environment(\.typography) private var type
    @Environment(\.colorScheme) private var scheme
    @FocusState private var editing: Bool
    private var t: Words { studio.t }
    private var c: Palette { Palette(scheme) }
    private static let samples: [(String, [String])] = [
        ("指令", ["请打开下载文件夹。", "帮我把音量调小一点。"]),
        ("闲聊", ["今天中午的面条挺好吃的。", "他昨天说要打开那个文件。"]),
        ("容易误判", ["先别打开备忘录。", "如果下雨就关掉窗口吧？"]),
    ]

    var body: some View {
        PageFrame(title: t("指令测试"), scrolls: false) {
            ListeningPill(studio: studio)
        } content: {
            GeometryReader { proxy in
                HStack(alignment: .top, spacing: Grid.row) {
                    Panel { input }
                    Panel { output }.frame(width: proxy.size.width * 0.42)
                }
            }
        }
        .onChange(of: studio.preferences) { _, _ in if !lab.busy { lab.trials.removeAll() } }
        .fileImporter(isPresented: $lab.importFile, allowedContentTypes: [.audio]) { result in
            switch result {
            case .success(let url): lab.run(studio, url: url)
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError { lab.error = ConnectionError.audio.rawValue }
            }
        }
    }

    private var input: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(t("输入内容")).font(type.button)
                        // Binding 的 set 要包一层闭包：直接传方法引用会让 Xcode 26.6 的编译器崩溃。
                        TextField(
                            t("输入一句话，或选择一段音频"), text: Binding(get: { lab.text }, set: { lab.edit($0) }), axis: .vertical
                        )
                        .textFieldStyle(.plain).font(type.font(17)).lineLimit(4, reservesSpace: true)
                        .focused($editing).disabled(lab.busy).accessibilityLabel(t("输入内容"))
                        .padding(14).background(
                            c.page.opacity(0.85), in: RoundedRectangle(cornerRadius: Grid.controlRadius)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: Grid.controlRadius)
                                .strokeBorder(editing ? c.accent.opacity(0.6) : c.edge)
                        }
                        HStack(spacing: 8) {
                            Glyph("audio-lines", size: 15).opacity(lab.source == nil ? 0 : 1)
                            Text(lab.source ?? "").lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text("\(lab.text.count) / 2000").monospacedDigit()
                                .foregroundStyle(lab.text.count > 2000 ? c.danger : c.hint)
                        }.font(type.caption).foregroundStyle(c.hint)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Text(t("试试这些")).font(type.button)
                        ForEach(Self.samples, id: \.0) { group in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text(t(group.0)).font(type.detail).foregroundStyle(c.hint)
                                    .frame(width: (t.english ? 74 : 60) * type.factor, alignment: .leading)
                                VStack(alignment: .leading, spacing: 6) {
                                    ForEach(group.1, id: \.self) { phrase in
                                        Button(t(phrase)) { sample(t(phrase)) }.buttonStyle(BrandButton()).disabled(lab.busy)
                                    }
                                }
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Text(t("使用的模型")).font(type.button)
                        picker("语音识别") { ModelPicker(studio: studio, speech: true) }
                        picker("指令判断") { ModelPicker(studio: studio) }
                        HStack {
                            Toggle(t("再比较一个模型"), isOn: $lab.compare).toggleStyle(.checkbox).disabled(lab.busy)
                                .onChange(of: lab.compare) { _, _ in lab.trials.removeAll() }
                            Spacer()
                            comparison.opacity(lab.compare ? 1 : 0).disabled(!lab.compare || lab.busy || studio.listening)
                        }.frame(height: 36 * type.factor)
                    }
                }.padding(20)
            }
            Line()
            HStack(spacing: Grid.compact) {
                Button(t("导入音频")) { lab.importFile = true }.buttonStyle(BrandButton()).fixedSize().help(t("最长 30 秒"))
                    .disabled(studio.listening || lab.busy)
                Text(t("停止监听后可以测试")).font(type.detail).foregroundStyle(c.warning).lineLimit(1)
                    .opacity(studio.listening ? 1 : 0).accessibilityHidden(!studio.listening)
                Spacer(minLength: 0)
                Button {
                    if lab.busy {
                        lab.cancel()
                    } else {
                        lab.run(studio)
                        if lab.text.isEmpty { editing = true }
                    }
                } label: {
                    Text(t(lab.busy ? "取消" : "测试判断")).frame(minWidth: 64)
                }.buttonStyle(BrandButton(lab.busy ? .subtle : .primary))
                    .keyboardShortcut(.return, modifiers: .command).disabled(studio.listening)
            }.padding(.horizontal, 20).frame(height: 58 * type.factor)
        }
    }

    private func picker<V: View>(_ title: String, @ViewBuilder field: () -> V) -> some View {
        HStack {
            Text(t(title)).font(type.body)
            Spacer()
            field().frame(maxWidth: 232 * type.factor)
        }
    }

    private var output: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text(t("判断结果")).font(type.button)
                if lab.trials.isEmpty {
                    waiting.frame(maxWidth: .infinity, minHeight: 190, alignment: .center)
                } else {
                    ForEach(lab.trials) { item in
                        if item.id != lab.trials.first?.id { Line() }
                        result(item)
                    }
                }
                Line()
                VStack(alignment: .leading, spacing: 10) {
                    Text(t("怎样才会执行")).font(type.button)
                    rule("唤醒词", studio.preferences.wakeWord.isEmpty ? t("未设置，每句都会判断") : "“\(studio.preferences.wakeWord)”")
                    rule("执行阈值", studio.preferences.sensitivity.formatted(.percent.precision(.fractionLength(0))))
                    rule("听到指令后", t(studio.preferences.delivery.title))
                    Button(t("调整这些设置")) {
                        studio.pane = .audio
                        studio.go(.preferences)
                    }.buttonStyle(BrandButton(.text))
                }
                Text(t("测试的指令不会执行。云端模型会产生少量用量。")).font(type.caption).foregroundStyle(c.hint)
                    .fixedSize(horizontal: false, vertical: true)
            }.padding(20)
        }
    }

    private func rule(_ title: String, _ value: String) -> some View {
        HStack {
            Text(t(title)).foregroundStyle(c.hint)
            Spacer()
            Text(value).lineLimit(1)
        }.font(type.detail)
    }

    @ViewBuilder private var waiting: some View {
        if let error = lab.error {
            VStack(spacing: 10) {
                Glyph("triangle-alert", size: 26)
                Text(t(error)).font(type.detail).multilineTextAlignment(.center)
            }.foregroundStyle(c.danger)
        } else if lab.busy {
            VStack(spacing: Grid.compact) {
                ProgressView()
                Text(lab.partial.isEmpty ? t(lab.work == .transcribing ? "正在转写" : "正在判断") : lab.partial)
                    .font(type.detail).foregroundStyle(c.hint).lineLimit(3).multilineTextAlignment(.center)
            }
        } else {
            VStack(spacing: 10) {
                Glyph("flask-conical", size: 30).foregroundStyle(c.accent)
                Text(t("选一句试试，或自己输入")).font(type.detail).foregroundStyle(c.hint)
            }
        }
    }

    @ViewBuilder private var comparison: some View {
        if let alternate = lab.comparison(studio) {
            ChoiceField(
                t: t, title: "对比服务", value: studio.preferences[alternate].display(t), icon: alternate.icon, fit: true,
                options: {
                    let available = Service.judges.filter { studio.linked.contains($0) && $0 != studio.preferences.judge }
                    return .services(available, current: alternate, studio: studio)
                }
            ) { id in
                guard let service = Service(rawValue: id), service != studio.preferences.judge,
                    studio.linked.contains(service)
                else { return }
                lab.alternate = service
                lab.trials.removeAll()
            }.fixedSize()
        } else {
            Button(t("先添加另一个模型")) { studio.go(.services, service: studio.preferences.judge) }.buttonStyle(BrandButton(.text))
        }
    }

    private func sample(_ phrase: String) {
        let word = studio.preferences.wakeWord.trimmingCharacters(in: .whitespacesAndNewlines)
        lab.edit(word.isEmpty ? phrase : word + (t.english ? ", " : "，") + phrase)
        editing = true
    }

    private func result(_ item: Trial) -> some View {
        VStack(alignment: .leading, spacing: Grid.compact) {
            HStack(spacing: 8) {
                Glyph(item.service.icon, size: 18)
                Text(item.model).font(type.label).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text("\(item.elapsed) ms").monospacedDigit().font(type.detail).foregroundStyle(c.hint)
            }
            if let verdict = item.verdict {
                HStack(spacing: 10) {
                    Glyph(item.accepted ? "circle-check" : "mail-open", size: 26)
                    Text(t(item.accepted ? "会执行" : verdict.command ? "低于阈值，不执行" : "当作闲聊，忽略"))
                        .font(type.font(20, .medium))
                }.foregroundStyle(item.accepted ? c.success : c.ink)
                ConfidenceBar(
                    score: verdict.confidence, threshold: studio.preferences.sensitivity, command: verdict.command, t: t)
            }
            if let error = item.error {
                HStack(alignment: .top, spacing: 8) {
                    Glyph("triangle-alert", size: 16)
                    Text(t(error)).fixedSize(horizontal: false, vertical: true)
                }.foregroundStyle(c.danger).font(type.detail)
            }
        }
    }
}
