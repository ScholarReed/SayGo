import SayGoCore
import SayGoLink
import SwiftUI

struct TasksView: View {
    @Bindable var studio: Studio
    @Bindable var center: TaskCenter
    @Environment(\.colorScheme) private var scheme
    @Environment(\.typography) private var type
    @State private var checking = false
    private var t: Words { studio.t }
    private var c: Palette { Palette(scheme) }

    var body: some View {
        let rows = studio.visibleOperations
        let current = rows.first { $0.id == center.selected } ?? rows.first
        PageFrame(title: t("电脑任务"), scrolls: false) {
            ListeningPill(studio: studio)
            Button {
                studio.composingTask = true
            } label: {
                HStack(spacing: 6) {
                    Glyph("plus", size: 16)
                    Text(t("新建任务"))
                }
            }.buttonStyle(BrandButton(current?.ticket?.stage == .approval ? .subtle : .primary))
                .keyboardShortcut("n", modifiers: .command)
        } content: {
            VStack(spacing: Grid.row) {
                service
                HStack(alignment: .top, spacing: Grid.row) {
                    sidebar(rows, current: current?.id).frame(width: 256 * min(type.factor, 1.1))
                    Panel {
                        if let current {
                            TaskDetail(studio: studio, center: center, item: current).id(current.id)
                        } else {
                            empty
                        }
                    }
                }
            }
        }.onDisappear { studio.copied = nil }
    }

    // 服务、访问方式和实时画面是每个任务的前提，放在列表上方随手可改。
    private var service: some View {
        // 窄窗口先收起次要入口，文字不折行。
        ViewThatFits(in: .horizontal) {
            serviceRow(links: true)
            serviceRow(links: false)
        }
        .padding(.horizontal, Grid.row).frame(height: 54 * type.factor)
        .background { Surface(shape: RoundedRectangle(cornerRadius: 16, style: .continuous)) }
    }

    private func serviceRow(links: Bool) -> some View {
        HStack(spacing: Grid.compact) {
            Circle().fill(center.online ? c.success : c.danger).frame(width: 8, height: 8)
            Text(t(center.online ? "本机 MCP 已就绪" : "本机 MCP 已关闭")).font(type.button).fixedSize()
            Button {
                checking = true
                Task {
                    studio.banner = await center.inspectHandoff().state.message
                    checking = false
                }
            } label: {
                BusyLabel(title: t("检查交接"), busy: checking)
            }.buttonStyle(BrandButton(.text)).fixedSize().disabled(checking)
                .help(t("查看 Skydive 现在能不能接收新指令，不会改动它的内容。"))
            if links {
                Button(t("接入工具")) {
                    studio.pane = .link
                    studio.go(.preferences)
                }.buttonStyle(BrandButton(.text)).fixedSize()
            }
            Spacer(minLength: 0)
            PolicyPicker(center: center, t: t).frame(width: 204 * type.factor)
            Toggle(t("实时画面"), isOn: LiveToggle.binding(studio)).toggleStyle(.switch).font(type.label).fixedSize()
                .help(t("执行时截取整个屏幕，给你和发起任务的工具看，只留在内存中。"))
        }
    }

    private func sidebar(_ rows: [Activity], current: UUID?) -> some View {
        let all = studio.operations
        return VStack(spacing: Grid.compact) {
            Grid2(spacing: Grid.gap) {
                ForEach(TaskFilter.allCases, id: \.self) { filter in
                    CountTile(
                        title: t(filter.title), count: all.filter(filter.matches).count, active: studio.taskFilter == filter,
                        tint: filter == .attention ? c.warning : filter == .done ? c.success : nil
                    ) { studio.taskFilter = filter }
                }
            }
            HStack(spacing: Grid.gap) {
                SearchBox(placeholder: t("搜索任务"), value: $studio.taskSearch)
                Button {
                    studio.confirmClear = true
                } label: {
                    Text(t("清空"))
                }.buttonStyle(BrandButton(.text)).disabled(!all.contains { $0.ticket?.stage.terminal == true })
                    .confirmationDialog(t("清空已结束的任务？"), isPresented: $studio.confirmClear) {
                        Button(t("清空"), role: .destructive) { center.clear() }
                        Button(t("取消"), role: .cancel) {}
                    } message: {
                        Text(t("清空后无法恢复，客户端也不能再查询这些结果。进行中的任务会保留。"))
                    }
            }
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(rows) { item in
                        Button {
                            center.selected = item.id
                            studio.copied = nil
                        } label: {
                            row(item, active: item.id == current)
                        }.buttonStyle(BrandButton(.row)).accessibilityAddTraits(item.id == current ? .isSelected : [])
                    }
                }
            }.frame(maxHeight: .infinity)
        }
    }

    private func row(_ item: Activity, active: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: Grid.controlRadius, style: .continuous)
        return HStack(alignment: .top, spacing: 10) {
            ClientIcon(client: item.client, size: 18).foregroundStyle(c.hint).padding(.top, 1)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.text).font(type.label).lineLimit(1)
                HStack(spacing: 6) {
                    if item.running {
                        ProgressView().controlSize(.mini).frame(width: 8, height: 8)
                    } else {
                        Circle().fill(item.tint(c)).frame(width: 6, height: 6)
                    }
                    Text(t(item.title)).foregroundStyle(item.tint(c)).lineLimit(1)
                    Spacer(minLength: 4)
                    if let steps = item.ticket?.recorder.steps.count, steps > 0 {
                        Text(t.english ? "\(steps) steps" : "\(steps) 步")
                    }
                    Text(item.time, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
                }.font(type.caption).monospacedDigit().foregroundStyle(c.hint)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 9).contentShape(shape)
        .background { if active { shape.fill(c.active.opacity(c.dark ? 0.6 : 0.72)) } }
    }

    private var empty: some View {
        let nothing = studio.operations.isEmpty
        return VStack(spacing: Grid.compact) {
            if nothing {
                Artwork(name: "courier").frame(height: 132)
                Text(t("还没有电脑任务")).font(type.section)
                Text(t("说一句指令、从 AI 工具发起，或先试试下面这些。")).font(type.detail).foregroundStyle(c.hint)
                HStack(spacing: Grid.gap) {
                    ForEach(["打开计算器，算一下 25 乘以 4", "看看这台 Mac 还剩多少存储空间", "打开备忘录，新建一条空白笔记"], id: \.self) { sample in
                        Button {
                            studio.stageDraft(t(sample), mode: .send)
                        } label: {
                            Text(t(sample)).lineLimit(2).multilineTextAlignment(.leading)
                                .frame(width: 132 * type.factor, height: 44 * type.factor, alignment: .leading)
                        }.buttonStyle(BrandButton())
                    }
                }.padding(.top, Grid.gap)
            } else {
                Glyph("search", size: 28).foregroundStyle(c.hint)
                Text(t("没有匹配的任务")).font(type.section)
                Button(t("清除筛选")) {
                    studio.taskSearch = ""
                    studio.taskFilter = .all
                }.buttonStyle(BrandButton())
            }
        }.padding(Grid.group).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 两列等宽网格。
struct Grid2<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder let content: () -> Content
    var body: some View {
        LazyVGrid(
            columns: [GridItem(.flexible(), spacing: spacing), GridItem(.flexible(), spacing: spacing)], spacing: spacing,
            content: content)
    }
}

struct PolicyPicker: View {
    let center: TaskCenter
    let t: Words
    @State private var askDirect = false
    var body: some View {
        ChoiceField(
            t: t, title: "本机访问", value: t(center.policy.title), icon: "shield-check",
            options: { .policy(center.policy, t: t) },
            select: { id in
                guard let policy = LocalPolicy(rawValue: id) else { return }
                if policy == .direct && center.policy != .direct { askDirect = true } else { center.configure(policy) }
            }
        ).confirmationDialog(t("允许本机程序直接操作电脑？"), isPresented: $askDirect) {
            Button(t("允许直接执行")) { center.configure(.direct) }
            Button(t("取消"), role: .cancel) {}
        } message: {
            Text(t("当前账户下的任何程序都能让 Skydive 执行操作，不再逐次确认。"))
        }
    }
}

@MainActor
enum LiveToggle {
    static func binding(_ studio: Studio) -> Binding<Bool> {
        Binding(
            get: { studio.tasks.liveScreen },
            set: { $0 ? studio.openAccess(.screen) : studio.tasks.setLiveScreen(false) })
    }
}

/// 任务详情。画面和步骤并排，操作栏固定在底部。
struct TaskDetail: View {
    let studio: Studio
    let center: TaskCenter
    let item: Activity
    @Environment(\.colorScheme) private var scheme
    @Environment(\.typography) private var type
    @State private var showLog = false
    private var t: Words { studio.t }
    private var c: Palette { Palette(scheme) }

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, 20).frame(height: 56 * type.factor)
            Line()
            ScrollView {
                VStack(alignment: .leading, spacing: Grid.row) {
                    Text(item.text).font(type.section).textSelection(.enabled).lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                    if let ticket = item.ticket {
                        if ticket.stage == .approval {
                            caution
                        } else {
                            facts(ticket)
                        }
                        answer(ticket)
                        if ticket.input.mode == .send, ticket.stage != .approval {
                            LivePanel(ticket: ticket, t: t, screen: center.screenState) { studio.openAccess(.screen) }
                        }
                        log(ticket)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
            }
            Line()
            actions.padding(.horizontal, 20).frame(height: 58 * type.factor)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            ClientIcon(client: item.client, size: 20)
            Text(ClientIcon.name(item.client, t: t)).font(type.button)
            Text(item.time, format: .dateTime.hour().minute().second()).font(type.detail).monospacedDigit()
                .foregroundStyle(c.hint)
            Spacer(minLength: Grid.gap)
            HStack(spacing: 7) {
                ZStack {
                    ProgressView().controlSize(.small).opacity(item.running ? 1 : 0)
                    Glyph(item.icon, size: 17).opacity(item.running ? 0 : 1)
                }
                Text(t(item.title)).font(type.button).lineLimit(1)
            }.foregroundStyle(item.tint(c))
        }
    }

    private var caution: some View {
        HStack(alignment: .top, spacing: 10) {
            Glyph("shield-check", size: 18)
            Text(
                t.english
                    ? "This task says it comes from \(ClientIcon.name(item.client, t: t)). Decline it if you did not start it."
                    : "这条任务自称来自 \(ClientIcon.name(item.client, t: t))。如果不是你刚发起的，请拒绝。"
            ).font(type.detail).fixedSize(horizontal: false, vertical: true)
        }.foregroundStyle(c.warning).padding(Grid.compact).frame(maxWidth: .infinity, alignment: .leading)
            .background(c.warning.opacity(0.09), in: RoundedRectangle(cornerRadius: Grid.controlRadius))
    }

    private func facts(_ ticket: Ticket) -> some View {
        let apps = Set(ticket.recorder.steps.map(\.app).filter { !$0.isEmpty }).count
        let running = item.running
        let time =
            running
            ? LivePanel.clock(ticket.recorder.steps.last?.ms ?? 0)
            : String(format: "%.1f s", Double(ticket.duration) / 1000)
        let count = ticket.recorder.steps.count
        return ViewThatFits(in: .horizontal) {
            ForEach([true, false], id: \.self) { full in
                HStack(spacing: full ? 18 : 14) {
                    fact("timer", time, "用时")
                    fact("mouse-pointer-click", t.english ? "\(count) steps" : "\(count) 步", "操作")
                    fact("app-window", t.english ? "\(apps) apps" : "\(apps) 个应用", "涉及应用")
                    if full { fact("send", t(ticket.input.mode.title), "方式") }
                }
            }
        }
    }

    private func fact(_ icon: String, _ value: String, _ name: String) -> some View {
        HStack(spacing: 6) {
            Glyph(icon, size: 15).foregroundStyle(c.hint)
            Text(value).font(type.label).monospacedDigit().fixedSize()
        }.help(t(name)).accessibilityElement(children: .ignore).accessibilityLabel(t(name) + " " + value)
    }

    // 答复在任务结束时才有，执行中先占好位置，画面不会被推下去。
    @ViewBuilder private func answer(_ ticket: Ticket) -> some View {
        if ticket.stage != .approval, ticket.reply != nil || (ticket.input.mode == .send && center.screenState == "on") {
            VStack(alignment: .leading, spacing: 4) {
                Text(t("Skydive 的答复")).font(type.caption).foregroundStyle(c.hint)
                Text(ticket.reply ?? t(item.running ? "完成后显示在这里" : "没有读到答复，请看画面")).font(type.font(16, .medium))
                    .foregroundStyle(ticket.reply == nil ? c.hint : c.ink).lineSpacing(4).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.vertical, 10)
                .background(
                    c.active.opacity(ticket.reply == nil ? 0.18 : c.dark ? 0.42 : 0.5),
                    in: RoundedRectangle(cornerRadius: Grid.controlRadius))
        }
    }

    private func log(_ ticket: Ticket) -> some View {
        let open = showLog || ticket.input.mode != .send || (ticket.recorder.steps.isEmpty && !item.running)
        return VStack(alignment: .leading, spacing: Grid.gap) {
            if !item.running, ticket.stage != .approval, !item.detail.isEmpty {
                Text(t(item.detail)).foregroundStyle(item.attention ? c.warning : c.hint).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                showLog.toggle()
            } label: {
                HStack(spacing: 6) {
                    Glyph("chevron-right", size: 14).rotationEffect(.degrees(open ? 90 : 0))
                    Text(t("交接记录"))
                }
            }.buttonStyle(BrandButton(.text))
            if open {
                ForEach(ticket.events.indices, id: \.self) { index in
                    let event = ticket.events[index]
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("\(event.ms) ms").monospacedDigit().frame(width: 72 * type.factor, alignment: .trailing)
                        Circle().fill(index == ticket.events.count - 1 ? item.tint(c) : c.edge).frame(width: 7, height: 7)
                        Text(t(event.message)).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }.font(type.detail).foregroundStyle(c.hint)
    }

    private var actions: some View {
        HStack(spacing: Grid.compact) {
            Button(t(studio.copied == item.id ? "已复制" : "复制回执")) { copy() }.buttonStyle(BrandButton(.text))
            if let entry = item.entry {
                Button(t("查看语音记录")) {
                    studio.open(Activity(entry: entry, ticket: nil))
                }.buttonStyle(BrandButton(.text))
            }
            Spacer(minLength: Grid.gap)
            if let ticket = item.ticket, ticket.stage == .approval {
                Button(t("拒绝")) { center.cancel(ticket) }.buttonStyle(BrandButton())
                Button(t(ticket.input.mode == .send ? "同意并执行" : "同意填入")) { center.approve(ticket) }
                    .buttonStyle(BrandButton(.primary))
            } else if let ticket = item.ticket, item.running {
                Button {
                    center.cancel(ticket)
                } label: {
                    BusyLabel(title: t("停止操作"), busy: ticket.stage == .stopping || ticket.halting)
                }.buttonStyle(BrandButton(.destructive)).disabled(ticket.stage == .stopping || ticket.halting)
            } else {
                if needsReview {
                    Button(t("查看 Skydive")) {
                        do { try Skydive.reveal() } catch {
                            studio.banner = (error as? HandoffFault ?? .missing).rawValue
                        }
                    }.buttonStyle(BrandButton())
                }
                if let (command, mode) = item.retry {
                    Button(t("编辑后重试")) {
                        if !studio.stageDraft(command, mode: mode) { studio.banner = "新建任务里还有草稿，请先处理草稿。" }
                    }.buttonStyle(BrandButton(.primary))
                }
            }
        }
    }

    private var needsReview: Bool {
        if let ticket = item.ticket {
            return [.draft, .unverified, .failed].contains(ticket.outcome?.stage ?? ticket.stage)
        }
        return item.entry.map { [.draft, .unsent, .uncertain].contains($0.outcome) } ?? false
    }

    private func copy() {
        let value = item.ticket.map { String(decoding: $0.payload.bytes, as: UTF8.self) } ?? item.text
        NSPasteboard.general.clearContents()
        if NSPasteboard.general.setString(value, forType: .string) {
            studio.copied = item.id
        } else {
            studio.banner = "复制失败，请重试。"
        }
    }
}

/// 新建任务用独立面板，打开和关闭都不推动任务列表。
struct TaskComposer: View {
    @Bindable var studio: Studio
    @Environment(\.colorScheme) private var scheme
    @Environment(\.typography) private var type
    @FocusState private var editing: Bool
    @State private var problem = ""
    private var t: Words { studio.t }

    init(studio: Studio, problem: String = "") {
        self.studio = studio
        _problem = State(initialValue: problem)
    }

    var body: some View {
        let c = Palette(scheme)
        VStack(alignment: .leading, spacing: Grid.row) {
            Text(t("新建任务")).font(type.section)
            TextField(t("想让 Skydive 做什么？"), text: $studio.taskDraft, axis: .vertical)
                .lineLimit(5...9).textFieldStyle(.plain).font(type.font(16)).focused($editing)
                .padding(Grid.compact).background(c.raised, in: RoundedRectangle(cornerRadius: Grid.controlRadius))
                .overlay {
                    RoundedRectangle(cornerRadius: Grid.controlRadius).strokeBorder(editing ? c.accent.opacity(0.6) : c.edge)
                }
                .accessibilityLabel(t("任务内容"))
            HStack {
                Text(t(problem)).foregroundStyle(c.danger).lineLimit(2)
                Spacer()
                Text("\(studio.taskDraft.count) / 1800").monospacedDigit()
                    .foregroundStyle(studio.taskDraft.count > 1800 ? c.danger : c.hint)
            }.font(type.detail).frame(height: 34 * type.factor, alignment: .top)
            HStack(spacing: Grid.compact) {
                Text(t("提交方式")).font(type.label)
                DeliveryPicker(t: t, value: $studio.draftDelivery).frame(width: 190 * type.factor)
                Spacer()
                Button(t("取消")) { studio.composingTask = false }.buttonStyle(BrandButton()).keyboardShortcut(.cancelAction)
                Button(
                    t(studio.draftDelivery == .send ? "开始执行" : studio.draftDelivery == .preview ? "仅预览" : "填入草稿"),
                    action: submit
                )
                .buttonStyle(BrandButton(.primary)).keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(Grid.group).frame(width: type.factor > 1 ? 620 : 540)
        .background(c.page).foregroundStyle(c.ink).tint(c.accent).font(type.body)
        .onAppear { editing = true }
        .onChange(of: studio.taskDraft) { _, _ in problem = "" }
    }

    private func submit() {
        let arguments: [String: JSON] = [
            "instruction": .string(studio.taskDraft), "mode": .string(studio.draftDelivery.rawValue),
        ]
        do {
            let input = try TaskInput(.init(name: "manual", arguments: arguments, client: "app"))
            let ticket = try studio.tasks.submit(input, approve: true).get()
            studio.tasks.selected = ticket.id
            studio.taskFilter = .all
            studio.taskSearch = ""
            studio.taskDraft = ""
            studio.composingTask = false
        } catch TaskCenter.Rejection.suspended {
            problem = "桌面会话已暂停，请解锁后重试。"
        } catch is TaskCenter.Rejection {
            problem = "任务队列已满，请稍后再试。"
        } catch {
            problem = "请填写 1 到 1800 字的任务，去掉控制字符。"
        }
    }
}
