import SayGoCore
import SwiftUI

/// 首页底部的状态栏。高度固定，依次显示提示、缺少的授权、正在执行的操作和上次结果。
struct ActivityStrip: View {
    let studio: Studio
    @Environment(\.colorScheme) private var scheme
    @Environment(\.typography) private var type
    private var c: Palette { Palette(scheme) }
    private var t: Words { studio.t }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        ZStack {
            if let message = studio.banner {
                warning(message)
            } else if !studio.listening, !studio.missingAccess.isEmpty {
                access
            } else if let item = studio.activity.first {
                latest(item)
            } else {
                HStack(spacing: Grid.compact) {
                    Glyph("message-square-text", size: 19).foregroundStyle(c.accent)
                    Text(t("开始监听后，试着说“打开计算器”。")).font(type.body).foregroundStyle(c.hint)
                    Spacer(minLength: 0)
                }
            }
        }
        .lineLimit(1).padding(.horizontal, Grid.row).frame(height: 58 * type.factor)
        .background { GlassInset(shape: shape) }
        .background(c.page.opacity(c.dark ? 0.62 : 0.4), in: shape)
    }

    private func warning(_ message: String) -> some View {
        let last = studio.records.first
        let retry = last.flatMap { $0.detail == message ? $0.retryCommand : nil }
        return HStack(spacing: Grid.compact) {
            Glyph("triangle-alert", size: 19).foregroundStyle(c.warning)
            Text(t(message)).font(type.label).lineLimit(2).minimumScaleFactor(0.85).help(t(message))
            Spacer(minLength: Grid.gap)
            if let retry, let mode = last?.retryMode {
                Button(t("编辑后重试")) {
                    if !studio.stageDraft(retry, mode: mode) { studio.banner = "新建任务里还有草稿，请先处理草稿。" }
                }.buttonStyle(BrandButton())
            }
            Button {
                studio.banner = nil
            } label: {
                Glyph("x", size: 15).frame(width: 28)
            }.buttonStyle(BrandButton(.row)).accessibilityLabel(t("关闭"))
        }
    }

    private var access: some View {
        HStack(spacing: Grid.row) {
            ForEach(studio.requiredAccess) { kind in
                let granted = studio.granted(kind)
                HStack(spacing: 7) {
                    Glyph(granted ? "circle-check" : kind.icon, size: 18)
                        .foregroundStyle(granted ? c.success : c.warning)
                    Text(t(kind.title)).font(type.label)
                    Text(t(granted ? "已授权" : "未授权")).font(type.detail).foregroundStyle(granted ? c.success : c.hint)
                }
            }
            Spacer(minLength: 0)
            Text(t("拖一下就能授权")).font(type.detail).foregroundStyle(c.hint)
        }
    }

    private func latest(_ item: Activity) -> some View {
        HStack(spacing: Grid.compact) {
            Glyph(item.icon, size: 19).foregroundStyle(item.tint(c)).opacity(item.running ? 0 : 1)
                .overlay { if item.running { ProgressView().controlSize(.small) } }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.text).font(type.label).truncationMode(.tail)
                Text(progress(item)).font(type.caption).foregroundStyle(item.tint(c)).truncationMode(.middle)
            }
            Spacer(minLength: Grid.gap)
            if item.running, let ticket = item.ticket {
                Button {
                    studio.tasks.cancel(ticket)
                } label: {
                    BusyLabel(title: t("停止操作"), busy: ticket.stage == .stopping || ticket.halting)
                }.buttonStyle(BrandButton(.destructive)).disabled(ticket.stage == .stopping || ticket.halting)
            }
            Button {
                studio.open(item)
            } label: {
                HStack(spacing: 4) {
                    Text(t(item.running ? "看画面" : "查看"))
                    Arrow()
                }
            }.buttonStyle(BrandButton(.text))
        }
    }

    private func progress(_ item: Activity) -> String {
        if item.running, let step = item.ticket?.recorder.steps.last { return step.summary(t) }
        if let reply = item.ticket?.reply, !item.running {
            return t(item.title) + " · " + reply.replacingOccurrences(of: "\n", with: " ")
        }
        return t(item.title)
    }
}
