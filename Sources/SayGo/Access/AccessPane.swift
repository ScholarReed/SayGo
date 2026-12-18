import SayGoCore
import SayGoLink
import SwiftUI

struct AccessPane: View {
    let studio: Studio
    @Environment(\.colorScheme) private var scheme
    @Environment(\.typography) private var type
    private var t: Words { studio.t }
    private var c: Palette { Palette(scheme) }
    private var missing: [AccessKind] { AccessKind.allCases.filter { !studio.granted($0) } }

    var body: some View {
        SettingsGroup(title: t("系统权限")) {
            ForEach(AccessKind.allCases) { kind in
                row(kind.icon, kind.title, kind.reason, granted: studio.granted(kind), done: "已授权", action: "去授权") {
                    studio.openAccess([kind])
                }
                if kind != .screen { Line().padding(.leading, 56).padding(.trailing, Grid.row) }
            }
        }
        guideCard
        SettingsGroup(title: t("所需应用")) {
            row(
                "command", "Skydive", studio.hasSkydive ? "执行电脑操作的应用" : "从 ChatGPT 打开并登录后可用",
                granted: studio.hasSkydive, done: "已安装", action: nil
            ) {}
        }
    }

    private var guideCard: some View {
        let shape = RoundedRectangle(cornerRadius: Grid.cardRadius, style: .continuous)
        return HStack(spacing: Grid.group) {
            VStack(alignment: .leading, spacing: 10) {
                Text(t("拖一下就能授权")).font(type.section)
                Text(t("系统设置打开后，旁边会出现右边这样的浮窗，把里面的 SayGo 拖进列表。授好一项自动接着下一项。"))
                    .font(type.detail).foregroundStyle(c.hint).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                Button(t(missing.isEmpty ? "已全部授权" : missing.count > 1 ? "全部授权" : "开始授权")) { studio.openAccess(missing) }
                    .buttonStyle(BrandButton(missing.isEmpty ? .subtle : .primary)).disabled(missing.isEmpty)
            }.frame(maxWidth: .infinity, alignment: .leading)
            demo.frame(width: 252 * min(type.factor, 1.1)).accessibilityHidden(true)
        }.padding(20).background { Surface(shape: shape) }
    }

    private var demo: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 0) {
                ForEach([0, 1], id: \.self) { index in
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 5).fill(c.hint.opacity(0.25)).frame(width: 18, height: 18)
                        Capsule().fill(c.hint.opacity(0.28)).frame(width: index == 0 ? 74 : 52, height: 6)
                        Spacer()
                        Capsule().fill(c.hint.opacity(0.2)).frame(width: 24, height: 13)
                    }.padding(.horizontal, 10).frame(height: 30)
                    if index == 0 { Line() }
                }
            }.background(c.page, in: RoundedRectangle(cornerRadius: 10))
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(c.edge) }
            Image(systemName: "arrow.up").font(.system(size: 17, weight: .bold)).foregroundStyle(.tint)
                .frame(width: 44, height: 26)
            HStack(spacing: 8) {
                Logo(size: 22)
                Text(verbatim: "SayGo").font(type.label)
                Spacer()
            }.padding(.horizontal, 10).frame(height: 36)
                .background(c.raised, in: RoundedRectangle(cornerRadius: 10))
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(c.accent.opacity(0.55)) }
                .shadow(color: c.shadow, radius: 8, y: 3)
        }
    }

    private func row(
        _ icon: String, _ title: String, _ reason: String, granted: Bool, done: String, action: String?,
        run: @escaping () -> Void
    ) -> some View {
        HStack(spacing: Grid.row) {
            Glyph(icon, size: 22).foregroundStyle(c.accent).frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(t(title)).font(type.button)
                Text(t(reason)).font(type.detail).foregroundStyle(c.hint)
            }
            Spacer(minLength: Grid.gap)
            ZStack(alignment: .trailing) {
                StatusMark(text: t(done)).opacity(granted ? 1 : 0)
                if let action {
                    Button(t(action), action: run).buttonStyle(BrandButton()).opacity(granted ? 0 : 1).disabled(granted)
                }
            }
        }.padding(.horizontal, Grid.row).frame(height: 66 * type.factor).accessibilityElement(children: .contain)
    }
}

struct StatusMark: View {
    let text: String
    @Environment(\.colorScheme) private var scheme
    @Environment(\.typography) private var type
    var body: some View {
        HStack(spacing: 6) {
            Glyph("circle-check", size: 17)
            Text(text).font(type.label)
        }.foregroundStyle(Palette(scheme).success).fixedSize()
    }
}

struct LinkPane: View {
    @Bindable var studio: Studio
    @Bindable var center: TaskCenter
    @Environment(\.colorScheme) private var scheme
    @Environment(\.typography) private var type
    @State private var copied = ""
    @State private var inspection: HandoffInspection?
    @State private var checking = false
    private var t: Words { studio.t }
    private var c: Palette { Palette(scheme) }

    init(studio: Studio, center: TaskCenter) {
        self.studio = studio
        self.center = center
        #if DEBUG
            if let state = HandoffInspection.State(rawValue: String(center.initialPanel.dropFirst("inspect_".count))),
                center.initialPanel.hasPrefix("inspect_")
            {
                _inspection = State(initialValue: HandoffInspection(state))
            }
        #endif
    }

    var body: some View {
        SettingsGroup(title: t("本机服务")) {
            SettingsRow(
                title: t("MCP 服务"), hint: center.fault.map { t($0) } ?? t("让 Claude Code、Codex 等工具通过 MCP 使用 SayGo。")
            ) {
                Button(t("重试")) { center.configure(center.policy) }.buttonStyle(BrandButton())
                    .opacity(center.fault == nil ? 0 : 1).disabled(center.fault == nil)
                if center.online {
                    StatusMark(text: t("已就绪"))
                } else {
                    Text(t("已关闭")).font(type.label).foregroundStyle(center.fault == nil ? c.hint : c.danger)
                }
            }
            Line().padding(.horizontal, Grid.row)
            SettingsRow(title: t("收到任务时"), hint: t("直接执行会信任当前账户下的所有本机程序。")) {
                PolicyPicker(center: center, t: t).frame(width: 210 * type.factor)
            }
            Line().padding(.horizontal, Grid.row)
            SettingsRow(title: t("实时画面"), hint: t("执行时截取整个屏幕，给你和发起任务的工具看，只留在内存中。")) {
                Button(t("去授权")) { studio.openAccess(.screen) }.buttonStyle(BrandButton())
                    .opacity(center.liveScreen && !center.screenAllowed ? 1 : 0)
                    .disabled(!center.liveScreen || center.screenAllowed)
                Toggle(
                    t("实时画面"),
                    isOn: LiveToggle.binding(studio)
                ).labelsHidden().toggleStyle(.switch)
            }
            Line().padding(.horizontal, Grid.row)
            SettingsRow(
                title: t("检查交接"), hint: inspection.map { t($0.state.message) } ?? t("查看 Skydive 现在能不能接收新指令，不会改动它的内容。")
            ) {
                if let inspection {
                    Glyph(inspection.state.available ? "circle-check" : "triangle-alert", size: 18)
                        .foregroundStyle(inspection.state.available ? c.success : c.warning)
                }
                Button {
                    checking = true
                    Task {
                        inspection = await center.inspectHandoff()
                        checking = false
                    }
                } label: {
                    BusyLabel(title: t("检查"), busy: checking)
                }.buttonStyle(BrandButton()).disabled(checking)
            }
        }
        SettingsGroup(title: t("连接工具")) {
            ForEach(["claude-code", "codex", "local"], id: \.self) { name in
                HStack(spacing: Grid.row) {
                    ClientIcon(client: name, size: 22).foregroundStyle(c.accent).frame(width: 24)
                    Text(ClientIcon.name(name, t: t)).font(type.button)
                    Spacer()
                    Button {
                        NSPasteboard.general.clearContents()
                        if NSPasteboard.general.setString(configuration(for: name), forType: .string) { copied = name }
                    } label: {
                        Text(t(copied == name ? "已复制" : "复制配置")).frame(minWidth: 64 * type.factor)
                    }.buttonStyle(BrandButton())
                }.padding(.horizontal, Grid.row).frame(height: 56 * type.factor)
                if name != "local" { Line().padding(.leading, 56).padding(.trailing, Grid.row) }
            }
        }
        Text(t("把配置加入工具的 MCP 设置，再重新加载连接。")).font(type.detail).foregroundStyle(c.hint)
        SettingsGroup(title: t("工具能做什么")) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Self.abilities, id: \.0) { item in
                    HStack(spacing: Grid.compact) {
                        Glyph(item.1, size: 17).foregroundStyle(c.hint).frame(width: 24)
                        Text(t(item.2)).font(type.body)
                        Spacer(minLength: Grid.gap)
                        Text(verbatim: item.0).font(.system(size: 12 * type.factor, design: .monospaced)).foregroundStyle(
                            c.hint)
                    }.padding(.horizontal, Grid.row).frame(height: 40 * type.factor)
                }
            }.padding(.vertical, 6)
        }
    }

    private static let abilities = [
        ("skydive_submit", "send", "提交任务，直接执行、填入草稿或仅预览"),
        ("skydive_watch", "monitor-play", "实时接收每一步操作和画面"),
        ("skydive_status", "timer", "查询进度"),
        ("skydive_wait", "timer", "等待任务结束"),
        ("skydive_result", "list-checks", "读取完整结果和答复"),
        ("skydive_cancel", "x", "撤回或停止任务"),
        ("saygo_health", "shield-check", "检查服务、授权和 Skydive 状态"),
    ]

    private func configuration(for client: String) -> String {
        let path = Bundle.main.bundleURL.appending(path: "Contents/Helpers/saygoctl").path
        if client == "codex" {
            let encoded = String(decoding: JSON.string(path).bytes, as: UTF8.self)
            return "[mcp_servers.saygo]\ncommand = \(encoded)\nargs = [\"mcp\", \"--client\", \"codex\"]"
        }
        let config: JSON = [
            "mcpServers": ["saygo": ["command": .string(path), "args": ["mcp", "--client", .string(client)]]]
        ]
        return String(decoding: config.bytes, as: UTF8.self)
    }
}
