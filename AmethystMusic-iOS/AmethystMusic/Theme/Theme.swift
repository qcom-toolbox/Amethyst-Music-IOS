import SwiftUI
import UIKit

/// RGB color with the HSL helpers the Android theme code (ThemeUtils.kt / ColorUtils) relies on.
struct RGB: Equatable {
    var r: Double, g: Double, b: Double

    init(r: Double, g: Double, b: Double) { self.r = r; self.g = g; self.b = b }

    init(argb: UInt32) {
        r = Double((argb >> 16) & 0xFF) / 255
        g = Double((argb >> 8) & 0xFF) / 255
        b = Double(argb & 0xFF) / 255
    }

    var argb: UInt32 {
        func c(_ v: Double) -> UInt32 { UInt32((min(max(v, 0), 1) * 255).rounded()) }
        return 0xFF00_0000 | (c(r) << 16) | (c(g) << 8) | c(b)
    }

    var color: Color { Color(red: r, green: g, blue: b) }

    /// WCAG relative luminance (what Compose's Color.luminance() returns).
    var luminance: Double {
        func lin(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }

    var hsl: (h: Double, s: Double, l: Double) {
        let mx = max(r, g, b), mn = min(r, g, b)
        let l = (mx + mn) / 2
        let d = mx - mn
        if d == 0 { return (0, 0, l) }
        let s = d / (1 - abs(2 * l - 1))
        var h: Double
        if mx == r { h = ((g - b) / d).truncatingRemainder(dividingBy: 6) }
        else if mx == g { h = (b - r) / d + 2 }
        else { h = (r - g) / d + 4 }
        h *= 60
        if h < 0 { h += 360 }
        return (h, min(max(s, 0), 1), l)
    }

    static func fromHSL(_ h: Double, _ s: Double, _ l: Double) -> RGB {
        let c = (1 - abs(2 * l - 1)) * s
        let x = c * (1 - abs((h / 60).truncatingRemainder(dividingBy: 2) - 1))
        let m = l - c / 2
        let (r, g, b): (Double, Double, Double)
        switch Int(h / 60) % 6 {
        case 0: (r, g, b) = (c, x, 0)
        case 1: (r, g, b) = (x, c, 0)
        case 2: (r, g, b) = (0, c, x)
        case 3: (r, g, b) = (0, x, c)
        case 4: (r, g, b) = (x, 0, c)
        default: (r, g, b) = (c, 0, x)
        }
        return RGB(r: r + m, g: g + m, b: b + m)
    }

    func lerp(_ o: RGB, _ t: Double) -> RGB {
        RGB(r: r + (o.r - r) * t, g: g + (o.g - g) * t, b: b + (o.b - b) * t)
    }

    static func contrast(_ a: RGB, _ b: RGB) -> Double {
        let la = a.luminance + 0.05, lb = b.luminance + 0.05
        return max(la, lb) / min(la, lb)
    }
}

enum Palette {
    static let background = RGB(argb: 0xFF0F0C1D)
    static let panel = RGB(argb: 0xFF1B1429)
    static let primary = RGB(argb: 0xFF8E44AD)
    static let accent = RGB(argb: 0xFFBB86FC)
    static let text = RGB(argb: 0xFFE0E0E0)
    static let textMuted = RGB(argb: 0xFFA196B4)
    static let border = RGB(argb: 0xFF3D2B56)
    static let danger = RGB(argb: 0xFFFF4757)
    static let textDark = RGB(argb: 0xFF1A1A1B)
    static let textMutedDark = RGB(argb: 0xFF666666)
    static let panelLight = RGB(argb: 0xFFF5F5F7)
    static let borderLight = RGB(argb: 0xFFE0E0E0)
    static let white = RGB(r: 1, g: 1, b: 1)
}

/// Port of `ThemeUtils.kt`.
enum ThemeUtils {
    static func isLight(_ c: RGB) -> Bool { c.luminance > 0.5 }

    private static func isAchromatic(_ c: RGB, threshold: Double = 0.08) -> Bool {
        max(c.r, c.g, c.b) - min(c.r, c.g, c.b) < threshold
    }

    static func deriveAccent(_ base: RGB) -> RGB {
        if base.argb == 0xFF000000 { return Palette.white }
        if base.argb == 0xFFFFFFFF { return Palette.primary }
        let light = isLight(base)
        var (h, s, l) = base.hsl
        let wasAchromatic = isAchromatic(base)
        if light {
            s = min(max(s + 0.5, 0.6), 1.0)
            l = min(max(l - 0.4, 0.3), 0.5)
        } else {
            s = min(max(s + 0.4, 0.5), 0.9)
            l = min(max(l + 0.5, 0.6), 0.85)
        }
        if wasAchromatic { return light ? Palette.primary : Palette.white }
        return RGB.fromHSL(h, s, l)
    }

    static func readableOn(_ bg: RGB) -> RGB {
        RGB.contrast(Palette.white, bg) >= 3.0 ? Palette.white : Palette.textDark
    }

    static func withLightness(_ c: RGB, _ l: Double) -> RGB {
        let (h, s, _) = c.hsl
        return RGB.fromHSL(h, s, l)
    }

    static func deriveGradientTop(_ base: RGB) -> RGB {
        let (h, s, l) = base.hsl
        return RGB.fromHSL(h, min(max(s * 1.1, 0), 1), min(max(l + 0.15, 0), 0.55))
    }

    static func derivePanel(_ base: RGB) -> RGB {
        if base.argb == 0xFFFFFFFF { return Palette.panelLight }
        let (h, s, l) = base.hsl
        return RGB.fromHSL(h, s, min(max(isLight(base) ? l - 0.05 : l + 0.05, 0), 1))
    }

    static func deriveBorder(_ base: RGB) -> RGB {
        if base.argb == 0xFFFFFFFF { return Palette.borderLight }
        let (h, s, l) = base.hsl
        return RGB.fromHSL(h, s, min(max(isLight(base) ? l - 0.15 : l + 0.15, 0), 1))
    }

    static func deriveTextMuted(_ base: RGB) -> RGB {
        let (h, s, _) = base.hsl
        return RGB.fromHSL(h, min(max(s * 0.5, 0), 1), isLight(base) ? 0.4 : 0.7)
    }
}

/// The resolved color scheme — port of `AmethystMusicTheme` in Theme.kt.
struct AppTheme: Equatable {
    var background: Color
    var panel: Color
    var border: Color
    var accent: Color
    var onAccent: Color
    var text: Color
    var textMuted: Color
    var isLight: Bool
    var gradientTop: Color
    var backgroundRGB: RGB
    var accentRGB: RGB

    static func make(background bg: RGB, useHarmony: Bool) -> AppTheme {
        let light = ThemeUtils.isLight(bg)
        let accent = useHarmony ? ThemeUtils.deriveAccent(bg) : Palette.primary
        let panel = useHarmony ? ThemeUtils.derivePanel(bg) : (light ? Palette.panelLight : Palette.panel)
        let border = useHarmony ? ThemeUtils.deriveBorder(bg) : (light ? Palette.borderLight : Palette.border)
        let muted = useHarmony ? ThemeUtils.deriveTextMuted(bg) : (light ? Palette.textMutedDark : Palette.textMuted)
        return AppTheme(
            background: bg.color, panel: panel.color, border: border.color,
            accent: accent.color, onAccent: ThemeUtils.readableOn(accent).color,
            text: (light ? Palette.textDark : Palette.text).color, textMuted: muted.color,
            isLight: light, gradientTop: ThemeUtils.deriveGradientTop(bg).color,
            backgroundRGB: bg, accentRGB: accent)
    }

    static let `default` = AppTheme.make(background: Palette.background, useHarmony: false)
}

private struct ThemeKey: EnvironmentKey {
    static let defaultValue = AppTheme.default
}

extension EnvironmentValues {
    var theme: AppTheme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }
}

struct ThemePreset: Identifiable, Hashable {
    var name: String
    var background: UInt32
    var useHarmony: Bool
    var isDynamic: Bool = false
    var id: String { name }

    static let all: [ThemePreset] = [
        ThemePreset(name: "Amethyst", background: 0xFF0F0C1D, useHarmony: false),
        ThemePreset(name: "Dynamic", background: 0xFF0F0C1D, useHarmony: true, isDynamic: true),
        ThemePreset(name: "White Mode", background: 0xFFFFFFFF, useHarmony: true),
        ThemePreset(name: "AMOLED", background: 0xFF000000, useHarmony: true),
        ThemePreset(name: "Vibrant Purple", background: 0xFF4A148C, useHarmony: true),
        ThemePreset(name: "Electric Blue", background: 0xFF0D47A1, useHarmony: true),
        ThemePreset(name: "Deep Teal", background: 0xFF004D40, useHarmony: true),
        ThemePreset(name: "Cherry", background: 0xFF880E4F, useHarmony: true),
        ThemePreset(name: "Midnight", background: 0xFF0A0E1A, useHarmony: true),
        ThemePreset(name: "Forest", background: 0xFF0D140D, useHarmony: true),
        ThemePreset(name: "Crimson", background: 0xFF140D0D, useHarmony: true),
        ThemePreset(name: "Slate", background: 0xFF1A1A1B, useHarmony: true),
        ThemePreset(name: "Jet Black", background: 0xFF0A0A0A, useHarmony: true),
        ThemePreset(name: "Material", background: 0xFF121212, useHarmony: true),
    ]
}

/// Port of `AlbumArtColorExtractor.kt` (Palette-based): a darkened dominant color for the
/// background and a vivid accent, from a downscaled copy of the album art.
enum AlbumArtColorExtractor {
    static func extract(from image: UIImage) -> (background: RGB, accent: RGB)? {
        guard let cg = image.cgImage else { return nil }
        return extract(cgImage: cg)
    }

    /// Picks colours that actually appear on the cover and only moves their lightness, just
    /// enough to keep text readable. (The old version forced the background to 12 % lightness,
    /// took the hue of whatever bucket was most common even for black/white art, and boosted the
    /// accent into neon, so the palette often didn't look like the cover.)
    static func extract(cgImage cg: CGImage) -> (background: RGB, accent: RGB)? {
        let size = 40
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        guard let ctx = CGContext(data: &pixels, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: size, height: size))

        // Chromatic pixels go into 12 hue families (mean RGB kept, so averages stay true to the
        // art); greys/near-black/near-white are pooled separately.
        struct Bin { var n = 0.0, r = 0.0, g = 0.0, b = 0.0, sat = 0.0
            var mean: RGB { RGB(r: r / n, g: g / n, b: b / n) } }
        var hues = [Bin](repeating: Bin(), count: 12)
        var grey = Bin()
        var total = 0.0
        for i in stride(from: 0, to: pixels.count, by: 4) where pixels[i + 3] > 128 {
            let a = Double(pixels[i + 3]) / 255
            let c = RGB(r: Double(pixels[i]) / 255 / a, g: Double(pixels[i + 1]) / 255 / a, b: Double(pixels[i + 2]) / 255 / a)
            let (h, sat, l) = c.hsl
            total += 1
            if sat < 0.18 || l < 0.08 || l > 0.93 {
                grey.n += 1; grey.r += c.r; grey.g += c.g; grey.b += c.b
            } else {
                let k = Int(h / 30) % 12
                hues[k].n += 1; hues[k].r += c.r; hues[k].g += c.g; hues[k].b += c.b; hues[k].sat += sat
            }
        }
        guard total > 0 else { return nil }
        let chromaticTotal = hues.reduce(0) { $0 + $1.n }
        let ranked = hues.indices.filter { hues[$0].n > 0 }.sorted { hues[$0].n > hues[$1].n }
        // For the background, vivid families count a bit more than dull ones of the same size
        // (pink hair over beige skin), so the colour people notice wins.
        let bgWeight = { (k: Int) -> Double in hues[k].n * (0.6 + hues[k].sat / hues[k].n) }

        // Background: the main colour family if colour covers a real part of the cover,
        // otherwise the cover's grey/black/white tone (kept neutral instead of an invented hue).
        let bgBin: Int? = (chromaticTotal / total >= 0.2) ? ranked.max { bgWeight($0) < bgWeight($1) } : nil
        var bg = bgBin.map { hues[$0].mean } ?? (grey.n > 0 ? grey.mean : RGB(r: 0.1, g: 0.1, b: 0.1))
        var (bh, bs, bl) = bg.hsl
        bs = bgBin == nil ? min(bs, 0.12) : min(bs, 0.7)
        // Darkened yellows/skin tones turn olive-brown, so keep them close to neutral.
        if bgBin != nil, bh >= 35, bh <= 75 { bs = min(bs, 0.22) }
        bl = min(bl, 0.18)
        bg = RGB.fromHSL(bh, bs, bl)
        // White text must stay easy to read on it, with room left for a vivid accent.
        while RGB.contrast(Palette.white, bg) < 11, bl > 0.04 {
            bl -= 0.01
            bg = RGB.fromHSL(bh, bs, bl)
        }

        // Accent: the most vivid colour family (share × saturation), preferring one that differs
        // from the background's; lightened only as far as needed to read on the background.
        let candidates = ranked.filter { hues[$0].n / total >= 0.03 }
        let score = { (k: Int) -> Double in (hues[k].n / total) * (hues[k].sat / hues[k].n) }
        let others = candidates.filter { $0 != bgBin }
        let pick = (others.max { score($0) < score($1) }).flatMap { k -> Int? in
            guard let b = bgBin else { return k }
            return score(k) >= score(b) * 0.35 ? k : b
        } ?? candidates.max { score($0) < score($1) }
        var accent: RGB
        if let k = pick {
            var (ah, asat, al) = hues[k].mean.hsl
            asat = min(max(asat, 0.5), 0.9)
            al = min(max(al, 0.5), 0.7)
            accent = RGB.fromHSL(ah, asat, al)
            while RGB.contrast(accent, bg) < 4.5, al < 0.92 {
                al += 0.02
                accent = RGB.fromHSL(ah, asat, al)
            }
        } else {
            accent = RGB.fromHSL(bh, min(bs, 0.2), 0.86) // monochrome art: soft near-white
        }
        return (bg, accent)
    }
}
