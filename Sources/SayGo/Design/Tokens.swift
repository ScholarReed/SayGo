import AppKit
import SwiftUI

struct Palette {
    let dark: Bool
    init(_ scheme: ColorScheme) { dark = scheme == .dark }
    private func shade(_ value: UInt32) -> Color {
        Color(
            .sRGB, red: Double(value >> 16) / 255, green: Double(value >> 8 & 255) / 255,
            blue: Double(value & 255) / 255, opacity: 1)
    }
    var page: Color { shade(dark ? 0x221B18 : 0xFFFCF3) }
    var sidebar: Color { shade(dark ? 0x251C12 : 0xFFF6D8) }
    var raised: Color { shade(dark ? 0x382F26 : 0xFFFEFA) }
    var active: Color { shade(dark ? 0x685020 : 0xFFEAAC) }
    var edge: Color { shade(dark ? 0x5F5041 : 0xE6D9BE) }
    var ink: Color { shade(dark ? 0xFFFFF5 : 0x291D0D) }
    var hint: Color { shade(dark ? 0xDFCDB3 : 0x675335) }
    var accent: Color { shade(dark ? 0xFFDE73 : 0x854400) }
    var success: Color { shade(dark ? 0xACF0C8 : 0x12603B) }
    var warning: Color { shade(dark ? 0xFFC46B : 0xA65400) }
    var danger: Color { shade(dark ? 0xFFB19D : 0xA7271D) }
    var dusk: Color { shade(0x2F1A0D) }
    var bronze: Color { shade(0x70401A) }
    var ivory: Color { shade(0xFFFCF0) }
    var lemon: Color { shade(0xFFEF92) }
    var amber: Color { shade(0xFFB812) }
    var honey: Color { shade(0xFFD13F) }
    var sun: Color { shade(0xFF9600) }
    var baseInk: Color { shade(0x311E0B) }
    var button: Color { honey }
    var onButton: Color { baseInk }
    var highlight: Color { Color.white.opacity(dark ? 0.17 : 0.72) }
    var shadow: Color { shade(0x3D2000).opacity(dark ? 0.38 : 0.12) }
    var sky: [Color] {
        dark ? [shade(0x140F16), shade(0x332011), shade(0x622900)] : [shade(0xFFFEF6), shade(0xFFF5C6), shade(0xFFDB70)]
    }
    var glass: Color { dark ? ivory.opacity(0.105) : Color.white.opacity(0.53) }
    var hairline: Color { ink.opacity(dark ? 0.14 : 0.12) }
}

enum Grid {
    static let inset: CGFloat = 32, row: CGFloat = 16, gap: CGFloat = 8, small: CGFloat = 4
    static let group: CGFloat = 24, compact: CGFloat = 12, control: CGFloat = 36
    static let controlRadius: CGFloat = 12, cardRadius: CGFloat = 20, heroRadius: CGFloat = 28
    static let minWidth: CGFloat = 810, minHeight: CGFloat = 618
    static let width: CGFloat = 1140, height: CGFloat = 720
    static let hover = Animation.easeOut(duration: 0.14), fade = Animation.easeOut(duration: 0.20)
    static let baseZ = 0.0, floatingZ = 20.0, overlayZ = 30.0, toastZ = 40.0
}

enum ChoiceMetrics {
    static let width: CGFloat = 340
    static let expandedWidth: CGFloat = 402
    static let row: CGFloat = 39
    static let twoLines: CGFloat = 54
    static let gap: CGFloat = 3
    static let listHeight: CGFloat = 342
    static let ring: CGFloat = 1.5
    static let icon: CGFloat = 20
    static let margin: CGFloat = 10
}

struct TypeScale: Sendable {
    var factor: CGFloat = 1
    func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size * factor, weight: weight)
    }
    var display: Font { font(50, .light) }
    var title: Font { font(30, .medium) }
    var section: Font { font(17, .semibold) }
    var body: Font { font(14) }
    var label: Font { font(14, .medium) }
    var button: Font { font(14, .semibold) }
    var caption: Font { font(12) }
    var detail: Font { font(13) }
}

extension EnvironmentValues {
    @Entry var typography = TypeScale()
}
