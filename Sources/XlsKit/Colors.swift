import Foundation

extension XlsColor {
    /// Excel's palette for indexed colours (64 is the system's text colour, 65 its background).
    static let palette: [UInt32] = [
        0x000000, 0xFFFFFF, 0xFF0000, 0x00FF00, 0x0000FF, 0xFFFF00, 0xFF00FF, 0x00FFFF,
        0x000000, 0xFFFFFF, 0xFF0000, 0x00FF00, 0x0000FF, 0xFFFF00, 0xFF00FF, 0x00FFFF,
        0x800000, 0x008000, 0x000080, 0x808000, 0x800080, 0x008080, 0xC0C0C0, 0x808080,
        0x9999FF, 0x993366, 0xFFFFCC, 0xCCFFFF, 0x660066, 0xFF8080, 0x0066CC, 0xCCCCFF,
        0x000080, 0xFF00FF, 0xFFFF00, 0x00FFFF, 0x800080, 0x800000, 0x008080, 0x0000FF,
        0x00CCFF, 0xCCFFFF, 0xCCFFCC, 0xFFFF99, 0x99CCFF, 0xFF99CC, 0xCC99FF, 0xFFCC99,
        0x3366FF, 0x33CCCC, 0x99CC00, 0xFFCC00, 0xFF9900, 0xFF6600, 0x666699, 0x969696,
        0x003366, 0x339966, 0x003300, 0x333300, 0x993300, 0x993366, 0x333399, 0x333333,
        0x000000, 0xFFFFFF,
    ]

    static func resolve(_ color: XlsColor, theme: [UInt32]) -> UInt32? {
        var rgb: UInt32?
        if let argb = color.argb {
            rgb = argb & 0xFF_FFFF
        } else if let index = color.theme {
            // Excel numbers the theme's first four the other way round from the theme itself (light before dark).
            let swapped = [1, 0, 3, 2]
            let at = index < 4 ? swapped[max(0, index)] : index
            rgb = theme.indices.contains(at) ? theme[at] : nil
        } else if let index = color.indexed {
            rgb = palette.indices.contains(index) ? palette[index] : nil
        }
        guard let base = rgb else { return nil }
        return color.tint == 0 ? base : tinted(base, color.tint)
    }

    /// A tint as Excel applies it: the colour's lightness moved towards white (above 0) or black (below 0). Within two units
    /// of each channel of the swatches Excel shows, and greys exactly.
    static func tinted(_ rgb: UInt32, _ tint: Double) -> UInt32 {
        let r = Double(rgb >> 16 & 0xFF) / 255, g = Double(rgb >> 8 & 0xFF) / 255, b = Double(rgb & 0xFF) / 255
        let high = max(r, g, b), low = min(r, g, b)
        var h = 0.0, s = 0.0
        var l = (high + low) / 2
        let delta = high - low
        if delta > 0 {
            s = l < 0.5 ? delta / (high + low) : delta / (2 - high - low)
            if high == r { h = (g - b) / delta + (g < b ? 6 : 0) } else if high == g { h = (b - r) / delta + 2 } else { h = (r - g) / delta + 4 }
            h /= 6
        }
        let t = max(-1, min(1, tint))
        l = t < 0 ? l * (1 + t) : l * (1 - t) + t
        func channel(_ p: Double, _ q: Double, _ t0: Double) -> Double {
            var t = t0
            if t < 0 { t += 1 }
            if t > 1 { t -= 1 }
            if t < 1.0 / 6 { return p + (q - p) * 6 * t }
            if t < 0.5 { return q }
            if t < 2.0 / 3 { return p + (q - p) * (2.0 / 3 - t) * 6 }
            return p
        }
        var nr = l, ng = l, nb = l
        if s > 0 {
            let q = l < 0.5 ? l * (1 + s) : l + s - l * s
            let p = 2 * l - q
            nr = channel(p, q, h + 1.0 / 3); ng = channel(p, q, h); nb = channel(p, q, h - 1.0 / 3)
        }
        func byte(_ v: Double) -> UInt32 { UInt32(max(0, min(255, (v * 255).rounded()))) }
        return byte(nr) << 16 | byte(ng) << 8 | byte(nb)
    }
}
