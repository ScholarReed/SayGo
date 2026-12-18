import SayGoCore
import SwiftUI

/// 听到的每一句话，包括被忽略的闲聊，以及为什么这样判断。
struct HistoryView: View {
    @Bindable var studio: Studio
    @Environment(\.colorScheme) private var scheme
    @Environment(\.typography) private var type
    private var t: Words { studio.t }
    private var c: Palette { Palette(scheme) }

    var body: some View {
        let rows = studio.visibleRecords
        let current = rows.first { $0.id == studio.chosenRecord } ?? rows.first
        PageFrame(title: t("最近记录"), scrolls: false) {
            ListeningPill(studio: studio)
            Button(t("清空记录")) { studio.confirmClear = true }
                .buttonStyle(BrandButton()).disabled(studio.records.isEmpty)
                .confirmationDialog(t("清空本次会话的语音记录？"), isPresented: $studio.confirmClear) {
                    Button(t("清空记录"), role: .destructive) { studio.clearRecords() }
                    Button(t("取消"), role: .cancel) {}
                } message: {
                    Text(t("清空后无法恢复。"))
                }
        } content: {
            VStack(spacing: Grid.row) {
                summary
                HStack(alignment: .top, spacing: Grid.row) {
                    VStack(spacing: Grid.compact) {
                        HStack(spacing: Grid.gap) {
                            SearchBox(placeholder: t("搜索转写内容"), value: $studio.historySearch)
                            ChoiceField(
                                t: t, title: "结果", value: t(studio.filter?.title ?? "全部结果"),
                                icon: studio.filter?.icon ?? "list-filter", fit: true,
                                options: { .history(studio.filter, t: t) },
                                select: { studio.filter = Outcome(rawValue: $0) }
                            ).frame(width: 138 * type.factor)
                        }
                        list(rows, current: current?.id)
                        Text(t("只保留本次会话最近 100 条，退出自动清空。")).font(type.caption).foregroundStyle(c.hint)
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }.frame(width: 330 * min(type.factor, 1.08))
                    Panel {
                        if let current {
                            RecordDetail(studio: studio, entry: current).id(current.id)
                        } else {
                            empty
                        }
                    }
                }
            }
        }.onDisappear { studio.copied = nil }
    }

    private var summary: some View {
        let records = studio.records
        let sent = records.filter { [.sent, .draft, .command].contains($0.outcome) }.count
        let check = records.filter { [.unsent, .uncertain, .error].contains($0.outcome) }.count
        let times = records.compactMap(\.timing?.total)
        let average = times.isEmpty ? "—" : String(format: "%.1f s", Double(times.reduce(0, +)) / Double(times.count) / 1000)
        return HStack(spacing: Grid.compact) {
            figure("听到的话", "\(records.count)", c.ink)
            figure("当作指令", "\(sent)", sent > 0 ? c.success : c.ink)
            figure("已忽略", "\(records.filter { $0.outcome == .skip }.count)", c.ink)
            figure("需要核对", "\(check)", check > 0 ? c.warning : c.ink)
            figure("说完后平均用时", average, c.ink)
        }
    }

    private func figure(_ title: String, _ value: String, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(type.font(24, .medium)).monospacedDigit().foregroundStyle(tint).lineLimit(1)
            Text(t(title)).font(type.caption).foregroundStyle(c.hint).lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 16).frame(maxWidth: .infinity, alignment: .leading).frame(height: 66 * type.factor)
        .background { Surface(shape: RoundedRectangle(cornerRadius: 16, style: .continuous)) }
    }

    private func list(_ rows: [Entry], current: UUID?) -> some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                ForEach(rows) { entry in
                    let shape = RoundedRectangle(cornerRadius: Grid.controlRadius, style: .continuous)
                    Button {
                        studio.chosenRecord = entry.id
                        studio.copied = nil
                    } label: {
                        HStack(spacing: 11) {
                            Glyph(entry.outcome.icon, size: 18).foregroundStyle(entry.outcome.tint(c))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(entry.text).font(type.label).lineLimit(1)
                                HStack(spacing: 6) {
                                    Text(t(entry.outcome.title)).foregroundStyle(entry.outcome.tint(c))
                                    if let score = entry.score {
                                        Text(score.formatted(.percent.precision(.fractionLength(0))))
                                    }
                                    Spacer(minLength: 4)
                                    Text(entry.time, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
                                }.font(type.caption).monospacedDigit().foregroundStyle(c.hint)
                            }
                        }
                        .padding(.horizontal, 11).padding(.vertical, 8).contentShape(shape)
                        .background { if entry.id == current { shape.fill(c.active.opacity(c.dark ? 0.6 : 0.72)) } }
                    }.buttonStyle(BrandButton(.row)).accessibilityAddTraits(entry.id == current ? .isSelected : [])
                }
            }
        }.frame(maxHeight: .infinity)
    }

    private var empty: some View {
        let nothing = studio.records.isEmpty
        return VStack(spacing: Grid.compact) {
            if nothing {
                Artwork(name: "courier").frame(height: 132)
                Text(t(studio.preferences.keepRecents ? "还没有听到什么" : "会话记录已关闭")).font(type.section)
                Text(t(studio.preferences.keepRecents ? "开始监听后，每句话的判断结果都会记在这里。" : "打开后才会保留识别结果，音频始终不落盘。"))
                    .font(type.detail).foregroundStyle(c.hint)
                Button(t(studio.preferences.keepRecents ? "前往监听" : "打开设置")) {
                    studio.pane = .general
                    studio.go(studio.preferences.keepRecents ? .home : .preferences)
                }.buttonStyle(BrandButton())
            } else {
                Glyph("search", size: 28).foregroundStyle(c.hint)
                Text(t("没有匹配的记录")).font(type.section)
                Button(t("清除筛选")) {
                    studio.historySearch = ""
                    studio.filter = nil
                }.buttonStyle(BrandButton())
            }
        }.padding(Grid.group).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct RecordDetail: View {
    let studio: Studio
    let entry: Entry
    @Environment(\.colorScheme) private var scheme
    @Environment(\.typography) private var type
    private var t: Words { studio.t }
    private var c: Palette { Palette(scheme) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Grid.gap) {
                Glyph(entry.outcome.icon, size: 20)
                Text(t(entry.outcome.title)).font(type.button)
                Spacer()
                Text(entry.time, format: .dateTime.month().day().hour().minute().second()).font(type.detail)
                    .monospacedDigit()
                    .foregroundStyle(c.hint)
            }.foregroundStyle(entry.outcome.tint(c)).padding(.horizontal, 20).frame(height: 56 * type.factor)
            Line()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(entry.text).font(type.font(20, .medium)).lineSpacing(5).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(t(entry.detail)).font(type.detail).foregroundStyle(c.hint)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let score = entry.score {
                        section("指令判断", trailing: entry.model) {
                            ConfidenceBar(
                                score: score, threshold: studio.preferences.sensitivity, command: entry.outcome != .skip,
                                t: t)
                        }
                    }
                    if let timing = entry.timing {
                        section("说完后用时", trailing: String(format: "%.1f s", Double(timing.total) / 1000)) {
                            TimingBar(timing: timing, t: t)
                        }
                    }
                    if let ticket = studio.ticket(for: entry) {
                        section("电脑操作", trailing: t(ticket.statusTitle)) {
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(ticket.recorder.steps.suffix(4)) { step in
                                    HStack(spacing: 9) {
                                        Glyph(step.icon, size: 15).foregroundStyle(c.hint)
                                        Text(step.summary(t)).lineLimit(1)
                                        Spacer()
                                        Text(LivePanel.clock(step.ms)).monospacedDigit().foregroundStyle(c.hint)
                                    }.font(type.detail)
                                }
                                if ticket.recorder.steps.isEmpty {
                                    Text(t("没有观察到鼠标或键盘操作。")).font(type.detail).foregroundStyle(c.hint)
                                }
                            }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
            }
            Line()
            HStack(spacing: Grid.compact) {
                Button(t(studio.copied == entry.id ? "已复制" : "复制文字")) {
                    NSPasteboard.general.clearContents()
                    if NSPasteboard.general.setString(entry.text, forType: .string) { studio.copied = entry.id }
                }.buttonStyle(BrandButton())
                Button(t("带入测试")) {
                    studio.lab.edit(entry.text)
                    studio.go(.lab)
                }.buttonStyle(BrandButton()).disabled(studio.lab.busy)
                Spacer()
                if let command = entry.retryCommand, let mode = entry.retryMode {
                    Button(t("编辑后重试")) {
                        if !studio.stageDraft(command, mode: mode) { studio.banner = "新建任务里还有草稿，请先处理草稿。" }
                    }.buttonStyle(BrandButton(.primary))
                } else if let ticket = studio.ticket(for: entry) {
                    Button(t("查看操作过程")) { studio.open(Activity(entry: entry, ticket: ticket)) }
                        .buttonStyle(BrandButton(.primary))
                }
            }.padding(.horizontal, 20).frame(height: 58 * type.factor)
        }
    }

    private func section<V: View>(_ title: String, trailing: String, @ViewBuilder content: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(t(title)).font(type.button)
                Spacer()
                Text(trailing).font(type.detail).monospacedDigit().foregroundStyle(c.hint).lineLimit(1)
            }
            content()
        }
    }
}

/// 置信度条，竖线是当前阈值。
struct ConfidenceBar: View {
    let score: Double
    let threshold: Double
    let command: Bool
    let t: Words
    @Environment(\.colorScheme) private var scheme
    @Environment(\.typography) private var type
    var body: some View {
        let c = Palette(scheme)
        let passed = command && score >= threshold
        VStack(alignment: .leading, spacing: 7) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(c.ink.opacity(0.09)).frame(height: 8)
                    Capsule().fill(passed ? c.success : c.hint.opacity(0.6)).frame(
                        width: proxy.size.width * min(1, max(0, score)), height: 8)
                    Rectangle().fill(c.ink).frame(width: 2, height: 16).offset(x: proxy.size.width * threshold - 1)
                }
            }.frame(height: 16)
            HStack {
                Text(t(command ? "像指令" : "像闲聊") + " " + score.formatted(.percent.precision(.fractionLength(0))))
                    .foregroundStyle(passed ? c.success : c.ink)
                Spacer()
                Text(t("执行阈值") + " " + threshold.formatted(.percent.precision(.fractionLength(0)))).foregroundStyle(c.hint)
            }.font(type.caption).monospacedDigit()
        }.accessibilityElement(children: .combine)
    }
}

/// 说完后每一段各用了多久。
struct TimingBar: View {
    let timing: VoiceTiming
    let t: Words
    @Environment(\.colorScheme) private var scheme
    @Environment(\.typography) private var type
    var body: some View {
        let c = Palette(scheme)
        let parts: [(String, Int, Color)] = [
            ("停顿", timing.pause, c.hint.opacity(0.45)), ("识别", timing.speech, c.honey), ("判断", timing.intent, c.sun),
            ("交接", timing.handoff ?? 0, c.bronze),
        ].filter { $0.1 > 0 }
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { proxy in
                let space = proxy.size.width - CGFloat(parts.count - 1) * 2
                HStack(spacing: 2) {
                    ForEach(parts, id: \.0) { part in
                        RoundedRectangle(cornerRadius: 3).fill(part.2)
                            .frame(width: max(4, space * CGFloat(part.1) / CGFloat(max(1, timing.total))))
                    }
                }
            }.frame(height: 10).clipped()
            HStack(spacing: Grid.row) {
                ForEach(parts, id: \.0) { part in
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 2).fill(part.2).frame(width: 8, height: 8)
                        Text(t(part.0) + " " + String(format: "%.1f s", Double(part.1) / 1000))
                    }
                }
            }.font(type.caption).monospacedDigit().foregroundStyle(c.hint)
        }.accessibilityElement(children: .combine)
    }
}
