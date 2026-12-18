import SayGoCore
import SwiftUI

struct BrandButton: ButtonStyle {
    @Environment(\.typography) private var type
    enum Kind { case primary, hero, subtle, text, row, destructive }
    let kind: Kind
    init(_ kind: Kind = .subtle) { self.kind = kind }
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let c = Palette(scheme)
        let row = kind == .row
        let clear = row || kind == .text
        let surface: Color =
            switch kind {
            case .hero: c.honey
            case .primary: c.button
            case .destructive: c.danger
            case .subtle: c.raised
            case .text, .row: .clear
            }
        let fg: Color =
            switch kind {
            case .hero: c.baseInk
            case .text: c.accent
            case .primary: c.onButton
            case .destructive: c.dark ? c.baseInk : c.ivory
            default: c.ink
            }
        let shape = RoundedRectangle(cornerRadius: Grid.controlRadius, style: .continuous)
        configuration.label
            .font(kind == .text ? type.detail : type.button)
            .foregroundStyle(fg)
            .padding(.horizontal, clear ? 0 : (kind == .hero ? 20 : 13))
            .frame(minHeight: kind == .hero ? 42 : (clear ? 32 : Grid.control))
            .background {
                shape.fill(
                    LinearGradient(
                        colors: [surface, surface.mix(with: c.baseInk, by: clear || kind == .subtle ? 0 : 0.05)],
                        startPoint: .top, endPoint: .bottom))
                if !clear {
                    shape.strokeBorder(kind == .subtle ? c.edge : c.baseInk.opacity(0.14))
                }
                if (hovered || configuration.isPressed) && enabled {
                    shape.fill(
                        configuration.isPressed
                            ? c.baseInk.opacity(0.14)
                            : (clear || kind == .subtle ? c.accent.opacity(0.085) : c.ivory.opacity(0.11)))
                }
            }
            .contentShape(shape)
            .opacity(enabled ? 1 : 0.5)
            .scaleEffect(!reduceMotion && !row && configuration.isPressed ? 0.975 : 1)
            .animation(reduceMotion ? nil : Grid.hover, value: configuration.isPressed)
            .onHover { hovered = $0 }
            .animation(reduceMotion ? nil : Grid.hover, value: hovered)
    }
}

struct Logo: View {
    var size: CGFloat = 40
    var body: some View {
        Artwork(name: "goldwing").frame(width: size, height: size)
    }
}

struct GroupSurface<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Grid.cardRadius, style: .continuous)
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { Surface(shape: shape) }
    }
}

struct TitleRow<Trailing: View>: View {
    @Environment(\.typography) private var type
    let title: String
    @ViewBuilder var trailing: Trailing
    var body: some View {
        HStack(spacing: Grid.compact) {
            Text(title).font(type.section)
            Spacer(minLength: Grid.small)
            trailing
        }.frame(minHeight: 32)
    }
}

struct Line: View {
    @Environment(\.colorScheme) var scheme
    var body: some View { Rectangle().fill(Palette(scheme).edge).frame(height: 1) }
}

struct Arrow: View {
    @Environment(\.typography) private var type
    @Environment(\.layoutDirection) var direction
    var body: some View {
        Glyph("chevron-right", size: 15).flipsForRightToLeftLayoutDirection(true).accessibilityHidden(true)
    }
}

struct Notice: View {
    @Environment(\.typography) private var type
    @Environment(\.colorScheme) var scheme
    var message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    var close: () -> Void
    var body: some View {
        let c = Palette(scheme)
        HStack(spacing: 10) {
            Glyph("triangle-alert")
            Text(message).font(type.detail).fixedSize(horizontal: false, vertical: true)
            Spacer()
            if let actionTitle, let action {
                Button(actionTitle, action: action).buttonStyle(BrandButton(.text)).fixedSize()
            }
            Button(action: close) { Glyph("x", size: 16).frame(width: 32) }
                .buttonStyle(BrandButton(.row)).accessibilityLabel(Text("Close"))
        }.foregroundStyle(c.warning).padding(.horizontal, Grid.compact).padding(.vertical, Grid.gap)
            .background(c.warning.opacity(0.09), in: RoundedRectangle(cornerRadius: Grid.controlRadius))
    }
}
