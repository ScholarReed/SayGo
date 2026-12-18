import SwiftUI

/// 任务的画面与操作过程。画面区比例固定，图片到达前后高度不变。
struct LivePanel: View {
    let ticket: Ticket
    let t: Words
    let screen: String
    let enable: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.typography) private var type
    @State private var chosen: Int?
    @State private var showAll = false
    private static let preview = 8
    private var c: Palette { Palette(scheme) }
    private var steps: [TaskStep] { ticket.recorder.steps }
    private var frame: ScreenFrame? {
        if let chosen, let id = steps.first(where: { $0.id == chosen })?.frame,
            let match = ticket.frames.first(where: { $0.id == id })
        {
            return match
        }
        return ticket.frames.last
    }

    var body: some View {
        // 宽度够时画面和步骤并排，都不用滚动就能看到。
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: Grid.row) {
                if showsPicture { picture.frame(minWidth: 300, idealWidth: 300, maxWidth: .infinity) }
                process.frame(minWidth: 210, idealWidth: 210, maxWidth: showsPicture ? 230 * type.factor : .infinity)
            }
            VStack(alignment: .leading, spacing: Grid.compact) {
                if showsPicture { picture }
                process
            }
        }
    }

    private var showsPicture: Bool { frame != nil || ticket.live }

    private var picture: some View {
        let shape = RoundedRectangle(cornerRadius: Grid.controlRadius, style: .continuous)
        let size = ticket.frames.last.map { CGSize(width: $0.width, height: $0.height) } ?? Self.screenSize
        return VStack(alignment: .leading, spacing: 10) {
            Color.clear.aspectRatio(size.width / max(1, size.height), contentMode: .fit)
                .overlay {
                    if let frame, let image = FrameStore.image(frame, ticket: ticket.id) {
                        Image(nsImage: image).resizable().interpolation(.high).accessibilityLabel(t("电脑画面"))
                    } else {
                        waiting
                    }
                }
                .background(c.dusk.opacity(c.dark ? 0.5 : 0.07)).clipShape(shape)
                .overlay { shape.strokeBorder(c.edge) }
            film.frame(height: 40 * type.factor)
        }
    }

    // 每一步的画面缩略图。高度固定，新画面从右侧加入。
    private var film: some View {
        let shots = steps.filter { step in step.frame.map { id in ticket.frames.contains { $0.id == id } } ?? false }.suffix(
            6)
        return HStack(spacing: 6) {
            ForEach(shots) { step in
                if let shot = ticket.frames.first(where: { $0.id == step.frame }),
                    let image = FrameStore.image(shot, ticket: ticket.id)
                {
                    let active = shot.id == frame?.id
                    Button {
                        chosen = chosen == step.id ? nil : step.id
                    } label: {
                        Color.clear.frame(maxWidth: 58 * type.factor).frame(height: 36 * type.factor)
                            .overlay { Image(nsImage: image).resizable().aspectRatio(contentMode: .fill) }
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay {
                                RoundedRectangle(cornerRadius: 6).strokeBorder(
                                    active ? c.accent : c.edge, lineWidth: active ? 2 : 1)
                            }
                    }.buttonStyle(.plain).help(step.summary(t)).accessibilityLabel(step.summary(t))
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var waiting: some View {
        VStack(spacing: Grid.compact) {
            Text(t(screen == "on" ? "等待第一张画面…" : "打开实时画面后，可以在这里看到电脑屏幕。"))
                .font(type.detail).foregroundStyle(c.hint).multilineTextAlignment(.center)
            if screen != "on" { Button(t("打开实时画面"), action: enable).buttonStyle(BrandButton()) }
        }.padding(Grid.row)
    }

    private static var screenSize: CGSize { NSScreen.main?.frame.size ?? CGSize(width: 16, height: 10) }

    private var process: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(t("操作过程")).font(type.button)
                Button(t("回到最新")) { chosen = nil }.buttonStyle(BrandButton(.text))
                    .opacity(chosen == nil ? 0 : 1).disabled(chosen == nil)
                Spacer()
                Text(t.english ? "\(steps.count) steps" : "\(steps.count) 步").monospacedDigit().font(type.detail)
                    .foregroundStyle(c.hint).opacity(steps.isEmpty ? 0 : 1)
            }.frame(height: 28 * type.factor)
            if steps.isEmpty {
                Text(t(ticket.stepsUnavailable ? "无法读取操作步骤，请检查辅助功能权限。" : ticket.live ? "等待 Skydive 操作…" : "没有观察到鼠标或键盘操作。"))
                    .font(type.detail).foregroundStyle(ticket.stepsUnavailable ? c.warning : c.hint)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // 最新一步排在最上面，新步骤出现时画面和标题都不移动。
            ForEach((showAll ? steps : steps.suffix(Self.preview)).reversed()) { row($0) }
            if steps.count > Self.preview {
                Button(t(showAll ? "收起步骤" : "查看全部步骤")) { showAll.toggle() }.buttonStyle(BrandButton(.text))
            }
        }
    }

    private func row(_ step: TaskStep) -> some View {
        let active = chosen == step.id || (chosen == nil && ticket.live && step.id == steps.last?.id)
        let available = step.frame.map { id in ticket.frames.contains { $0.id == id } } ?? false
        return Button {
            chosen = chosen == step.id ? nil : step.id
        } label: {
            HStack(spacing: Grid.gap) {
                Glyph(step.icon, size: 15).foregroundStyle(active ? c.accent : c.hint)
                Text(step.brief(t, after: steps.last { $0.id < step.id })).foregroundStyle(c.ink).lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                Text(Self.clock(step.ms)).monospacedDigit().font(type.caption).foregroundStyle(c.hint)
            }.font(type.detail).padding(.horizontal, Grid.gap).frame(height: 30 * type.factor).contentShape(Rectangle())
                .background(active ? c.active.opacity(0.64) : .clear, in: RoundedRectangle(cornerRadius: Grid.gap))
        }.buttonStyle(.plain).allowsHitTesting(available)
            .help(step.summary(t)).accessibilityHint(available ? t("查看当时画面") : "")
    }

    static func clock(_ ms: Int) -> String {
        String(format: "%d:%02d", ms / 60000, ms / 1000 % 60)
    }
}

/// 解码后的画面按编号缓存，界面刷新时不重复解码。
@MainActor
enum FrameStore {
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 24
        return cache
    }()

    static func image(_ frame: ScreenFrame, ticket: UUID) -> NSImage? {
        let key = "\(ticket.uuidString)-\(frame.id)" as NSString
        if let ready = cache.object(forKey: key) { return ready }
        guard let image = NSImage(data: frame.data) else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }

    static func clear() { cache.removeAllObjects() }
}
