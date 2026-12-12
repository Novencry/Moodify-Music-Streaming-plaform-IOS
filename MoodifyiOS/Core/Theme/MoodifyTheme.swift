// Moodify iOS — theme (mirrors Android ui/theme/Theme.kt)
// GPL-3.0 — see LICENSE / NOTICE.md
//
// Android: MaterialKolor HCT scheme from a seed (default #FA2D48), dynamic
// artwork seed by default, dark-first, glass bars.
// iOS: SwiftUI tint + derived surface accents; dominant artwork color is
// extracted (CoreImage sampling, Android Palette equivalent) and animated
// via @State in the root shell.

import SwiftUI
import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins

public let MoodifyDefaultAccentHex = "#FA2D48"

public struct ThemePalettePreset: Identifiable, Sendable {
    public var id: String { name }
    public var name: String
    public var hex: String
    public init(_ name: String, _ hex: String) { self.name = name; self.hex = hex }
}

/// Subset of Android's ~40 presets (PalettePickerScreen ThemePalettes).
public let MoodifyPalettePresets: [ThemePalettePreset] = [
    .init("Moodify Red", "#FA2D48"),
    .init("Ocean Blue", "#4A90D9"),
    .init("Arctic Blue", "#00BFFF"),
    .init("Midnight Navy", "#2C3E50"),
    .init("Emerald", "#2ECC71"),
    .init("Spotify Green", "#1DB954"),
    .init("Sunset Orange", "#E67E22"),
    .init("Royal Purple", "#7C3AED"),
    .init("Bubblegum", "#EC4899"),
    .init("Gold", "#F5B544"),
    .init("Teal Lagoon", "#14B8A6"),
    .init("Mono Gray", "#8E8E93"),
]

@MainActor
public final class MoodifyThemeState: ObservableObject {
    /// Current seed color (user accent or artwork-derived when dynamic).
    @Published public var seedColor: Color = Color(hex: MoodifyDefaultAccentHex)
    /// Artwork-derived seed for the playing track (nil when unavailable).
    @Published public var artworkSeed: Color?

    public var accent: Color { artworkSeed ?? seedColor }

    public func update(settings: AppSettings, artwork: UIImage?) {
        if settings.dynamicTheme, let artwork {
            artworkSeed = Self.extractThemeColor(from: artwork)
        } else {
            artworkSeed = nil
        }
        seedColor = Color(hex: settings.customThemeColorHex.isEmpty ? MoodifyDefaultAccentHex : settings.customThemeColorHex)
    }

    public func updateArtwork(_ image: UIImage?) {
        guard let image else { artworkSeed = nil; return }
        artworkSeed = Self.extractThemeColor(from: image)
    }

    /// Android Palette: vibrant → dominant-chromatic → dominant.
    /// Port: downscale to 48×48, score pixels by saturation × population.
    public static func extractThemeColor(from image: UIImage) -> Color {
        guard let cg = resizedCGImage(image, maxDim: 48), let data = cg.dataProvider?.data,
              let bytes = CFDataGetBytePtr(data) else { return Color(hex: MoodifyDefaultAccentHex) }
        let w = cg.width, h = cg.height, bpp = cg.bitsPerPixel / 8, bpr = cg.bytesPerRow
        var best: (score: Double, color: Color)?
        var fallback: UIColor?
        var count = 0
        // Bucket by hue sector to approximate "population share"
        var buckets: [Int: (r: Double, g: Double, b: Double, n: Int)] = [:]
        for y in 0..<h {
            for x in 0..<w {
                let off = y * bpr + x * bpp
                guard off + 2 < (CFDataGetLength(data)) else { continue }
                let r = Double(bytes[off]) / 255.0
                let g = Double(bytes[off + 1]) / 255.0
                let b = Double(bytes[off + 2]) / 255.0
                let ui = UIColor(red: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: 1)
                var hue: CGFloat = 0, sat: CGFloat = 0, bright: CGFloat = 0
                ui.getHue(&hue, saturation: &sat, brightness: &bright, alpha: nil)
                if fallback == nil { fallback = ui }
                count += 1
                guard sat >= 0.20, bright >= 0.12, bright <= 0.88 else { continue }
                let sector = Int(hue * 12.0) % 12
                var bucket = buckets[sector] ?? (0, 0, 0, 0)
                bucket.r += r; bucket.g += g; bucket.b += b; bucket.n += 1
                buckets[sector] = bucket
            }
        }
        guard count > 0 else { return Color(hex: MoodifyDefaultAccentHex) }
        for (_, bucket) in buckets where bucket.n >= max(1, count / 20) { // ≥5% share
            let r = bucket.r / Double(bucket.n), g = bucket.g / Double(bucket.n), b = bucket.b / Double(bucket.n)
            let ui = UIColor(red: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: 1)
            var hue: CGFloat = 0, sat: CGFloat = 0, bright: CGFloat = 0
            ui.getHue(&hue, saturation: &sat, brightness: &bright, alpha: nil)
            let score = Double(sat) * Double(bucket.n)
            if best == nil || score > best!.score {
                best = (score, Color(ui))
            }
        }
        if let best { return best.color }
        if let fb = fallback { return Color(fb) }
        return Color(hex: MoodifyDefaultAccentHex)
    }

    /// Two-color gradient seed (Android `extractGradientColors`): dominant +
    /// most hue-distant secondary, sorted light→dark.
    public static func extractGradientColors(from image: UIImage) -> [Color] {
        guard let cg = resizedCGImage(image, maxDim: 64), let data = cg.dataProvider?.data,
              let bytes = CFDataGetBytePtr(data) else {
            return [Color(hex: "#595959"), Color(hex: "#0D0D0D")]
        }
        let w = cg.width, h = cg.height, bpp = cg.bitsPerPixel / 8, bpr = cg.bytesPerRow
        var freq: [Int: (r: Int, g: Int, b: Int, n: Int)] = [:]
        for y in 0..<h {
            for x in 0..<w {
                let off = y * bpr + x * bpp
                guard off + 2 < CFDataGetLength(data) else { continue }
                let r = Int(bytes[off]), g = Int(bytes[off + 1]), b = Int(bytes[off + 2])
                let key = (r >> 5) << 6 | (g >> 5) << 3 | (b >> 5)
                var e = freq[key] ?? (0, 0, 0, 0)
                e.r += r; e.g += g; e.b += b; e.n += 1
                freq[key] = e
            }
        }
        let sorted = freq.values.sorted { $0.n > $1.n }
        guard let first = sorted.first else { return [Color(hex: "#595959"), Color(hex: "#0D0D0D")] }
        func ui(_ e: (r: Int, g: Int, b: Int, n: Int)) -> UIColor {
            UIColor(red: CGFloat(e.r / max(e.n, 1)) / 255, green: CGFloat(e.g / max(e.n, 1)) / 255, blue: CGFloat(e.b / max(e.n, 1)) / 255, alpha: 1)
        }
        let firstUI = ui(first)
        var hue1: CGFloat = 0, s1: CGFloat = 0, b1: CGFloat = 0
        firstUI.getHue(&hue1, saturation: &s1, brightness: &b1, alpha: nil)
        var second: UIColor?
        var bestScore = -1.0
        for e in sorted.dropFirst() {
            let u = ui(e)
            var hue: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0
            u.getHue(&hue, saturation: &s, brightness: &b, alpha: nil)
            let diff = abs(hue - hue1) * 360
            let hueDist = min(diff, 360 - diff) / 180.0
            let score = Double(hueDist) * 0.65 + Double(s) * 0.2 + Double(b) * 0.15
            if score > bestScore { bestScore = score; second = u }
        }
        var colors = [Color(firstUI)]
        if let second { colors.append(Color(second)) }
        return colors
    }

    static func resizedCGImage(_ image: UIImage, maxDim: CGFloat) -> CGImage? {
        let size = image.size
        let scale = min(1.0, maxDim / max(size.width, size.height))
        if scale >= 1.0, let cg = image.cgImage { return cg }
        let newSize = CGSize(width: max(1, size.width * scale), height: max(1, size.height * scale))
        let renderer = UIGraphicsImageRenderer(size: newSize)
        let drawn = renderer.image { _ in image.draw(in: CGRect(origin: .zero, size: newSize)) }
        return drawn.cgImage
    }
}

/// Glass material helper — iOS equivalent of Android Haze glass/blur styles.
public struct GlassBackground: ViewModifier {
    public var style: NavigationBarBackgroundStyle
    public var tint: Color = .clear
    @Environment(\.colorScheme) private var scheme

    public func body(content: Content) -> some View {
        content
            .background(alignment: .center) {
                switch style {
                case .theme:
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .fill(Color(uiColor: .secondarySystemBackground))
                case .blur:
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .fill(.ultraThinMaterial)
                case .acrylic:
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .fill(.regularMaterial)
                case .glass:
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay(
                            RoundedRectangle(cornerRadius: 28, style: .continuous)
                                .strokeBorder(Color.white.opacity(scheme == .dark ? 0.18 : 0.35), lineWidth: 0.75)
                        )
                        .shadow(color: .black.opacity(0.25), radius: 18, y: 6)
                }
            }
            .background(tint)
    }
}

public extension View {
    func moodifyGlass(style: NavigationBarBackgroundStyle) -> some View { modifier(GlassBackground(style: style)) }
}

/// Discoverable dominant color of an image data blob (used for player backgrounds).
public enum ArtworkPalette {
    @MainActor
    public static func dominantColor(from data: Data?) -> Color {
        guard let data, let image = UIImage(data: data) else { return Color(hex: MoodifyDefaultAccentHex) }
        return MoodifyThemeState.extractThemeColor(from: image)
    }
    @MainActor
    public static func gradientColors(from data: Data?) -> [Color] {
        guard let data, let image = UIImage(data: data) else { return [Color(hex: "#595959"), Color(hex: "#0D0D0D")] }
        return MoodifyThemeState.extractGradientColors(from: image)
    }
}
