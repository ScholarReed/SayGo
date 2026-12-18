import SayGoCore
import SwiftUI

struct Shell<Content: View>: View {
    @Environment(\.typography) private var type
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.accessibilityReduceMotion) private var still
    @Namespace private var tabAnimation
    let studio: Studio
    @ViewBuilder var content: Content
    private var c: Palette { Palette(scheme) }
    private var t: Words { studio.t }

    var body: some View {
        GeometryReader { geometry in
            let narrow = geometry.size.width < 960
            let sidebar = (narrow ? 178 : 212) + (type.factor - 1) * 80
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 10) {
                        Logo(size: 34)
                        Text(verbatim: "SayGo").font(type.font(19, .semibold))
                    }.padding(.leading, Grid.compact).padding(.bottom, Grid.group)
                    ForEach(Page.allCases.filter { $0 != .preferences }) { nav($0) }
                    Spacer(minLength: Grid.compact)
                    if geometry.size.height > 640 * type.factor { SystemStatus(studio: studio).padding(.bottom, Grid.gap) }
                    nav(.preferences)
                }
                .padding(.horizontal, Grid.compact).padding(.top, 56).padding(.bottom, Grid.row)
                .frame(width: sidebar)
                .background {
                    if opaque { c.sidebar } else { c.sidebar.opacity(c.dark ? 0.42 : 0.5) }
                }
                .overlay(alignment: .trailing) { Rectangle().fill(c.hairline).frame(width: 1) }
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .overlay(alignment: .bottom) { notice }
            }
            .background { MorningLight(home: studio.page == .home) }
            .foregroundStyle(c.ink).font(type.body).tint(c.accent)
        }.ignoresSafeArea()
    }

    // 首页在固定的状态栏里显示提示，其他页面用浮层，都不推动正文。
    @ViewBuilder private var notice: some View {
        ZStack {
            if studio.page != .home, let message = studio.banner {
                Notice(message: t(message)) { studio.banner = nil }
                    .background(c.raised, in: RoundedRectangle(cornerRadius: Grid.controlRadius))
                    .shadow(color: c.shadow, radius: 16, y: 6)
                    .frame(maxWidth: 560).padding(Grid.row)
                    .transition(.opacity.combined(with: .offset(y: still ? 0 : 8)))
            }
        }.animation(Grid.fade, value: studio.banner)
    }

    private func nav(_ page: Page) -> some View {
        let current = studio.page == page
        let shape = RoundedRectangle(cornerRadius: Grid.controlRadius, style: .continuous)
        return Button {
            studio.go(page)
        } label: {
            HStack(spacing: Grid.compact) {
                SideSymbol(name: page.symbol, size: 15).foregroundStyle(current ? c.accent : c.ink.opacity(0.62))
                Text(t(page.title)).font(type.label).lineLimit(1).minimumScaleFactor(0.8)
                    .foregroundStyle(current ? c.ink : c.ink.opacity(0.82))
                Spacer(minLength: 0)
                // 只有电脑任务需要角标，其余菜单不为它留位置。
                if page == .tasks {
                    Text(String(studio.tasks.approvals)).font(type.caption).monospacedDigit().foregroundStyle(c.onButton)
                        .padding(.horizontal, 7).frame(minHeight: 20).background(c.honey, in: Capsule())
                        .opacity(studio.tasks.approvals > 0 ? 1 : 0).accessibilityHidden(studio.tasks.approvals == 0)
                }
            }
            .padding(.horizontal, Grid.compact).frame(minHeight: 40)
            .background {
                if current {
                    GlassInset(shape: shape, selected: true).matchedGeometryEffect(id: "selection", in: tabAnimation)
                }
            }.contentShape(shape)
        }
        .buttonStyle(BrandButton(.row))
        .animation(still ? nil : .smooth(duration: 0.2), value: studio.page)
        .accessibilityAddTraits(current ? .isSelected : [])
        .keyboardShortcut(page.shortcut, modifiers: .command)
    }
}

/// 除首页外的统一页面骨架。标题行高度固定，正文各自滚动。
struct PageFrame<Trailing: View, Content: View>: View {
    @Environment(\.typography) private var type
    let title: String
    var scrolls = true
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Grid.compact) {
                Text(title).font(type.title).lineLimit(1).accessibilityAddTraits(.isHeader).layoutPriority(1)
                Spacer(minLength: Grid.gap)
                trailing
            }
            .frame(height: 44 * type.factor).padding(.horizontal, Grid.inset)
            .padding(.top, 34).padding(.bottom, Grid.row)
            if scrolls {
                ScrollView {
                    content.frame(maxWidth: .infinity, alignment: .topLeading)
                        .padding(.horizontal, Grid.inset).padding(.top, 1).padding(.bottom, Grid.inset)
                }
            } else {
                content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.horizontal, Grid.inset).padding(.bottom, Grid.group)
            }
        }
    }
}

/// 忙碌时原位显示转圈，按钮宽度保持不变。
struct BusyLabel: View {
    let title: String
    let busy: Bool
    var body: some View {
        Text(title).opacity(busy ? 0 : 1)
            .overlay { if busy { ProgressView().controlSize(.small) } }
            .accessibilityLabel(title)
    }
}

/// 侧栏底部的运行状态。三行常驻，点一下去到对应位置。
struct SystemStatus: View {
    let studio: Studio
    @Environment(\.colorScheme) private var scheme
    @Environment(\.typography) private var type
    private var c: Palette { Palette(scheme) }
    private var t: Words { studio.t }

    var body: some View {
        VStack(spacing: 0) {
            row("mic", t("麦克风"), studio.listening ? t("监听中") : t(studio.microphone ? "已关闭" : "未授权"), on: studio.listening) {
                studio.microphone ? studio.go(.home) : studio.openAccess([.microphone])
            }
            row("link", "MCP", t(studio.tasks.online ? "已就绪" : "已关闭"), on: studio.tasks.online) {
                studio.pane = .link
                studio.go(.preferences)
            }
            row(
                "command", "Skydive", t(!studio.hasSkydive ? "未安装" : studio.accessibility ? "可交接" : "未授权"),
                on: studio.hasSkydive && studio.accessibility
            ) {
                studio.pane = .access
                studio.go(.preferences)
            }
        }
        .padding(.vertical, 6)
        .background { GlassInset(shape: RoundedRectangle(cornerRadius: 14, style: .continuous)) }
    }

    private func row(_ icon: String, _ title: String, _ value: String, on: Bool, open: @escaping () -> Void) -> some View {
        Button(action: open) {
            HStack(spacing: 7) {
                SideSymbol(name: icon, size: 11.5).foregroundStyle(c.hint)
                Text(title).foregroundStyle(c.ink.opacity(0.86))
                Spacer(minLength: 2)
                Circle().fill(on ? c.success : c.hint.opacity(0.45)).frame(width: 6, height: 6)
                Text(value).foregroundStyle(c.hint)
            }.font(type.caption).lineLimit(1).minimumScaleFactor(0.8).padding(.horizontal, 11)
                .frame(height: 27 * type.factor).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(title + " " + value)
    }
}

/// 页面标题旁的监听状态，点一下回到监听台。
struct ListeningPill: View {
    let studio: Studio
    @Environment(\.typography) private var type
    var body: some View {
        Button {
            studio.go(.home)
        } label: {
            HStack(spacing: 7) {
                SideSymbol(name: "waveform", size: 13)
                Text(studio.t(studio.phase.label)).font(type.label).lineLimit(1)
            }.padding(.horizontal, Grid.compact).frame(height: 34)
                .background { GlassInset(shape: Capsule(), selected: studio.listening) }
        }.buttonStyle(.plain)
    }
}

/// 一组数字，同时也是筛选按钮。
struct CountTile: View {
    let title: String
    let count: Int
    let active: Bool
    var tint: Color?
    let select: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.typography) private var type
    var body: some View {
        let c = Palette(scheme)
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        Button(action: select) {
            VStack(alignment: .leading, spacing: 1) {
                Text("\(count)").font(type.font(24, .medium)).monospacedDigit()
                    .foregroundStyle(count > 0 ? tint ?? c.ink : c.hint.opacity(0.7))
                Text(title).font(type.caption).foregroundStyle(c.hint).lineLimit(1)
            }
            .padding(.horizontal, 14).frame(maxWidth: .infinity, alignment: .leading).frame(height: 62 * type.factor)
            .background {
                Surface(shape: shape)
                if active { shape.fill(c.active.opacity(c.dark ? 0.5 : 0.62)) }
            }
            .overlay { if active { shape.strokeBorder(c.accent.opacity(0.4)) } }.contentShape(shape)
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
    }
}

struct Panel<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Grid.cardRadius, style: .continuous)
        content().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background { Surface(shape: shape) }.clipShape(shape)
    }
}

/// 系统符号，固定占位宽度，换图标时文字不移位。
struct SideSymbol: View {
    let name: String
    let size: CGFloat
    @Environment(\.typography) private var type
    var body: some View {
        Image(systemName: name).font(.system(size: size * type.factor, weight: .medium))
            .symbolRenderingMode(.monochrome).imageScale(.medium)
            .frame(width: (size + 9) * type.factor).accessibilityHidden(true)
    }
}
