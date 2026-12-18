import SayGoCore
import SwiftUI

struct WaveForm: View {
    var meter: Meter
    var active: Bool
    var c: Palette
    var body: some View {
        let levels = active ? meter.levels : []
        Canvas { context, size in
            guard levels.count > 1 else {
                let track = CGRect(x: 0, y: size.height * 0.5 - 1, width: size.width, height: 2)
                context.fill(Path(roundedRect: track, cornerRadius: 1), with: .color(c.hint.opacity(0.38)))
                return
            }
            let count = levels.count
            let gap = size.width / Double(count)
            let w = max(2, gap * 0.53)
            for i in 0..<count {
                let x = Double(i) / Double(count - 1)
                let height = max(w, size.height * levels[i])
                let bar = CGRect(x: gap * (Double(i) + 0.5) - w / 2, y: (size.height - height) / 2, width: w, height: height)
                let fill = (c.dark ? c.lemon : c.bronze).mix(with: c.dark ? c.amber : c.sun, by: x * 0.85)
                context.fill(Path(roundedRect: bar, cornerRadius: w / 2), with: .color(fill))
            }
        }.accessibilityHidden(true)
    }
}

/// 首页。标题、波形、转写和按钮都有固定位置，状态变化只换内容不挪位置。
struct Dashboard: View {
    @Bindable var studio: Studio
    @Environment(\.typography) private var type
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var overButton = false
    private var c: Palette { Palette(scheme) }
    private var t: Words { studio.t }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let compact = size.width < 730 || size.height < 660 || type.factor > 1.2
            let edge: CGFloat = compact ? 28 : 48
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .leading) {
                    bird.frame(width: size.width * (compact ? 0.47 : 0.54))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                        .offset(x: compact ? 12 : 10)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(title).font(type.font(compact ? 40 : 54, .light)).lineLimit(1).minimumScaleFactor(0.6)
                            .accessibilityAddTraits(.isHeader)
                            .frame(height: (compact ? 52 : 68) * type.factor, alignment: .leading)
                        WaveForm(meter: studio.meter, active: hearing, c: c)
                            .frame(width: compact ? 180 : 220, height: 30).padding(.vertical, compact ? 6 : 12)
                        Text(subtitle).font(type.font(compact ? 14 : 16)).lineSpacing(4).lineLimit(3)
                            .truncationMode(.head).foregroundStyle(c.hint)
                            .frame(width: size.width * (compact ? 0.45 : 0.4), alignment: .leading)
                            .frame(height: (compact ? 66 : 78) * type.factor, alignment: .topLeading)
                        start(diameter: compact ? 84 : 104).padding(.top, compact ? 8 : 18)
                    }
                    .frame(width: size.width * (compact ? 0.53 : 0.46), alignment: .leading)
                }
                .frame(maxHeight: .infinity)
                VStack(spacing: Grid.compact) {
                    ActivityStrip(studio: studio)
                    options
                }
            }
            .padding(.horizontal, edge).padding(.top, 44).padding(.bottom, compact ? 20 : 28)
            .frame(width: size.width, height: size.height)
        }
    }

    private var hearing: Bool { studio.listening && studio.phase != .paused && studio.phase != .starting }

    private var bird: some View {
        Artwork(name: "courier")
            .rotationEffect(.degrees(studio.listening && !still ? -4 : 0))
            .offset(y: studio.listening && !still ? -10 : 0)
            .animation(still ? nil : .smooth(duration: 0.5), value: studio.listening)
            .shadow(color: c.sun.opacity(c.dark ? 0.3 : 0.18), radius: 26, x: -9, y: 18)
            .allowsHitTesting(false)
    }

    private enum Action { case stop, setup, authorize, retry, begin }

    private var action: Action {
        if studio.listening { return .stop }
        if !studio.canListen { return .setup }
        if !studio.missingAccess.isEmpty { return .authorize }
        return connectionFailed ? .retry : .begin
    }

    private var connectionFailed: Bool {
        [ConnectionError.offline, .service, .limit, .timeout].contains { $0.rawValue == studio.banner }
    }

    private var actionTitle: String {
        switch action {
        case .stop: t("停止监听")
        case .setup: t("选择模型")
        case .authorize: t("开始授权")
        case .retry: t("重试连接")
        case .begin: t("开始监听")
        }
    }

    private func start(diameter: CGFloat) -> some View {
        Button {
            switch action {
            case .setup: studio.go(.services)
            case .authorize: studio.openAccess(studio.missingAccess)
            default: studio.toggleListen()
            }
        } label: {
            ZStack {
                switch action {
                case .stop: RoundedRectangle(cornerRadius: 5).frame(width: diameter * 0.25, height: diameter * 0.25)
                case .setup: Glyph("layers", size: diameter * 0.34)
                case .authorize: Glyph("shield-check", size: diameter * 0.34)
                case .retry: Glyph("refresh-cw", size: diameter * 0.32)
                case .begin: Glyph("mic", size: diameter * 0.35)
                }
            }.foregroundStyle(c.baseInk).transaction { $0.animation = nil }
        }
        .buttonStyle(SunButton(c: c, diameter: diameter, active: studio.listening, hover: overButton))
        .keyboardShortcut("l", modifiers: .command)
        .onHover { overButton = $0 }
        .accessibilityLabel(actionTitle)
        .padding(.leading, 6)
        .overlay(alignment: .trailing) {
            VStack(alignment: .leading, spacing: 2) {
                Text(actionTitle).font(type.font(18, .semibold))
                Text(verbatim: "⌘L").font(type.detail).foregroundStyle(c.hint)
            }.fixedSize().frame(width: 0, alignment: .leading).offset(x: 20).accessibilityHidden(true)
                .allowsHitTesting(false)
        }
    }

    /// 没有人在说话时，正在执行的任务优先显示在标题里。
    private var operating: Activity? {
        guard [.off, .waiting].contains(studio.phase), let item = studio.activity.first, item.running else { return nil }
        return item
    }

    private var title: String {
        if operating != nil { return t("正在操作电脑") }
        if studio.listening { return t(studio.phase.label) }
        if connectionFailed { return t("连接失败") }
        switch action {
        case .setup: return t("先选好模型")
        case .authorize: return t("先完成授权")
        default: return t("随时可以说")
        }
    }

    private var subtitle: String {
        if let operating { return operating.ticket?.recorder.steps.last?.summary(t) ?? t("等待 Skydive 操作…") }
        if !studio.canListen { return t("语音识别和指令判断各需要一个可用的模型，内置模型可以离线使用。") }
        switch studio.phase {
        case .off: return studio.missingAccess.isEmpty ? studio.processingSummary : accessSummary
        case .paused: return t("其他应用结束录音后自动恢复。")
        default: return studio.transcript.isEmpty ? t("等待语音输入…") : studio.transcript
        }
    }

    private var accessSummary: String {
        studio.missingAccess.map { t($0.title) + (t.english ? ": " : "：") + t($0.reason) }.joined(separator: "\n")
    }

    private var options: some View {
        HStack(spacing: Grid.compact) {
            option("语音识别") { ModelPicker(studio: studio, speech: true, hero: true) }
            option("指令判断") { ModelPicker(studio: studio, hero: true) }
            option("听到指令后") {
                DeliveryPicker(t: t, value: $studio.preferences.delivery, hero: true)
                    .disabled(studio.listening || studio.anyCheck || studio.lab.busy)
            }
        }
        .padding(Grid.compact)
        .background { GlassInset(shape: RoundedRectangle(cornerRadius: 26, style: .continuous)) }
        .background(c.page.opacity(c.dark ? 0.62 : 0.4), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    private func option<Field: View>(_ title: String, @ViewBuilder field: () -> Field) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(t(title)).font(type.caption).foregroundStyle(c.hint).lineLimit(1).padding(.leading, Grid.row)
            field()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SunButton: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.isEnabled) private var enabled
    let c: Palette
    let diameter: CGFloat
    let active: Bool
    let hover: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.frame(width: diameter, height: diameter)
            .background {
                Circle().fill(
                    RadialGradient(
                        colors: [c.ivory, c.lemon, c.honey, c.sun, c.amber],
                        center: UnitPoint(x: 0.29, y: 0.11),
                        startRadius: 0, endRadius: diameter * 0.99)
                )
                .overlay(
                    Circle().strokeBorder(
                        LinearGradient(
                            colors: [c.ivory, c.amber, c.lemon, c.ivory],
                            startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 2)
                )
                .overlay(Circle().strokeBorder(c.ivory.opacity(0.48), lineWidth: 1).padding(5))
                .shadow(color: c.bronze.opacity(c.dark ? 0.25 : 0.36), radius: 6, y: 8)
                .shadow(color: c.sun.opacity(0.42), radius: 19, y: 10)
                .glassEffect(opaque ? .identity : .clear.interactive(), in: Circle())
                if active { Circle().strokeBorder(c.ivory.opacity(0.72), lineWidth: 2).padding(-6) }
            }
            .contentShape(Circle())
            .opacity(enabled ? 1 : 0.5)
            .scaleEffect(still ? 1 : configuration.isPressed ? 0.97 : 1)
            .animation(still ? nil : .smooth(duration: 0.18), value: configuration.isPressed)
            .overlay(Circle().strokeBorder(c.ivory.opacity(hover ? 0.75 : 0), lineWidth: 2).allowsHitTesting(false))
            .animation(still ? nil : Grid.hover, value: hover)
    }
}
