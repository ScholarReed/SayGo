import AppKit
import SwiftUI

@MainActor
enum ArtworkStore {
    private static let cache = NSCache<NSString, NSImage>()
    static func image(_ name: String, ext: String) -> NSImage? {
        let key = (name + "." + ext) as NSString
        if let ready = cache.object(forKey: key) { return ready }
        guard let url = PackageBundle.resources.url(forResource: name, withExtension: ext, subdirectory: "Brand"),
            let image = NSImage(contentsOf: url)
        else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }
}

struct Artwork: View {
    @Environment(\.displayScale) private var scale
    let name: String

    var body: some View {
        let suffix = scale > 2 ? "@3x" : scale > 1 ? "@2x" : ""
        if let img = ArtworkStore.image(name + suffix, ext: "webp") {
            Image(nsImage: img).resizable().interpolation(.high).scaledToFit().accessibilityHidden(true)
        }
    }
}

struct Glyph: View {
    let name: String
    let size: CGFloat
    init(_ name: String, size: CGFloat = 18) {
        self.name = name
        self.size = size
    }

    var body: some View {
        Group {
            if let original = ArtworkStore.image(name + "-color", ext: "svg") {
                Image(nsImage: ArtworkStore.image(name + "-color", ext: "pdf") ?? original).renderingMode(.original)
                    .resizable()
            } else if let mark = ArtworkStore.image(name, ext: "svg") {
                Image(nsImage: mark).renderingMode(.template).resizable()
            } else {
                Image(systemName: "cube").resizable()
            }
        }.scaledToFit().frame(width: size, height: size).accessibilityHidden(true)
    }
}

struct Surface: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    let shape: RoundedRectangle
    var body: some View {
        let c = Palette(scheme)
        shape.fill(opaque ? c.raised : c.raised.opacity(c.dark ? 0.79 : 0.76))
            .overlay(
                shape.strokeBorder(LinearGradient(colors: [c.highlight, c.hairline], startPoint: .top, endPoint: .bottom))
            )
            .overlay(shape.strokeBorder(c.ink.opacity(contrast == .increased ? 0.55 : 0.055)))
    }
}

struct GlassInset<S: InsettableShape>: View {
    let shape: S
    var selected = false
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let c = Palette(scheme)
        let tint = selected ? c.amber.opacity(c.dark ? 0.24 : 0.37) : c.glass
        Group {
            if opaque || contrast == .increased {
                shape.fill(selected ? c.active : c.raised)
            } else {
                shape.fill(tint).glassEffect(.clear, in: shape)
            }
        }
        .overlay(
            shape.strokeBorder(
                LinearGradient(
                    colors: [c.ivory.opacity(c.dark ? 0.34 : 0.94), c.highlight, c.hairline.opacity(0.6)],
                    startPoint: .top, endPoint: .bottom),
                lineWidth: contrast == .increased ? 1.5 : 1)
        )
        .allowsHitTesting(false)
    }
}

struct MorningLight: View {
    let home: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        let c = Palette(scheme)
        GeometryReader { proxy in
            let width = proxy.size.width
            let name = c.dark ? "dusk@3x" : "morning@3x"
            ZStack {
                LinearGradient(colors: c.sky, startPoint: .topTrailing, endPoint: .bottomLeading)
                if !opaque {
                    if let texture = ArtworkStore.image(name, ext: "webp") {
                        Image(nsImage: texture).resizable().interpolation(.high).opacity(c.dark ? 0.84 : 0.8)
                    }
                    RadialGradient(
                        colors: [c.sun.opacity(c.dark ? 0.32 : 0.22), .clear],
                        center: UnitPoint(x: 0.37, y: 0.44), startRadius: 0, endRadius: width * 0.32)
                    if home && c.dark {
                        RadialGradient(
                            colors: [c.amber.opacity(0.14), c.sun.opacity(0.075), .clear],
                            center: UnitPoint(x: 0.77, y: 0.41), startRadius: 0, endRadius: width * 0.44)
                    }
                }
            }
            .overlay(c.page.opacity(home ? 0 : c.dark ? 0.8 : 0.84))
            .clipped()
        }.ignoresSafeArea().accessibilityHidden(true).allowsHitTesting(false)
    }
}
