import SwiftUI
import AppKit

/// 自选主色。用户挑的是一个颜色，界面上要用五个：浅色、深色里的实底各一个，浅色、深色里压在淡底上的字各一个，上面要压白字的实底一对。
/// 挑得太浅、太深时按亮度（WCAG 的相对亮度）往回收，色相不变：压白字的地方、当字用的地方对比度都不低于 4.5。
/// 设置里存的是用户原来挑的那个（"#rrggbb"），收过的只在这里算，改了规则不用动存下来的东西
enum AccentTone {
    struct Tones: Equatable { let main, mainDark, ink, inkDark, solid, solidDark: UInt32 }
    /// 当圆点、开关、图标底的颜色：太亮了和白底分不开，太暗了和深色的卡片分不开
    static let light = 0.03...0.30, dark = 0.16...0.30
    /// 压白字的实底：再亮白字就不到 4.6 了；深色里另有下限，不然选中的那一行和底分不开
    static let solid = 0.02...(1.05 / 4.6 - 0.05), solidDark = 0.075...(1.05 / 4.6 - 0.05)
    private static let enough = 4.6
    static let starter: UInt32 = 0x8b5cf6

    /// "#3a7bff" → 0x3a7bff。也认不带 # 的、三位的；别的回 nil
    static func parse(_ s: String) -> UInt32? {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if t.hasPrefix("#") { t.removeFirst() }
        if t.count == 3 { t = t.map { "\($0)\($0)" }.joined() }
        guard t.count == 6, t.unicodeScalars.allSatisfy({ ("0"..."9").contains($0) || ("a"..."f").contains($0) }) else { return nil }
        return UInt32(t, radix: 16)
    }
    static func name(_ hex: UInt32) -> String { String(format: "#%06x", hex & 0xffffff) }
    static func isPicked(_ name: String) -> Bool { name.hasPrefix("#") && parse(name) != nil }

    // ---- 亮度 ----
    private static func lin(_ v: UInt32) -> Double { let c = Double(v & 255) / 255; return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
    private static func byte(_ l: Double) -> UInt32 { let x = min(max(l, 0), 1), c = x <= 0.0031308 ? x * 12.92 : 1.055 * pow(x, 1 / 2.4) - 0.055; return UInt32((c * 255).rounded()) }
    static func luminance(_ h: UInt32) -> Double { 0.2126 * lin(h >> 16) + 0.7152 * lin(h >> 8) + 0.0722 * lin(h) }
    static func contrast(_ a: UInt32, _ b: UInt32) -> Double { let x = luminance(a), y = luminance(b); return (max(x, y) + 0.05) / (min(x, y) + 0.05) }
    /// 把亮度挪到 l：调暗是三个分量同乘一个数，调亮是往白里掺，两种都不变色相
    static func moved(_ h: UInt32, to l: Double) -> UInt32 {
        let now = luminance(h), r = lin(h >> 16), g = lin(h >> 8), b = lin(h)
        let f: (Double) -> Double = l < now ? { $0 * l / now } : { let t = (l - now) / max(1 - now, 1e-9); return $0 + (1 - $0) * t }
        return byte(f(r)) << 16 | byte(f(g)) << 8 | byte(f(b))
    }
    static func fit(_ h: UInt32, _ range: ClosedRange<Double>) -> UInt32 {
        let l = luminance(h)
        return range.contains(l) ? h : moved(h, to: l < range.lowerBound ? range.lowerBound : range.upperBound)
    }
    /// 淡淡铺一层以后是什么颜色（和 RowStyle.mineFill 一样按分量掺）
    static func mix(_ top: UInt32, over base: UInt32, _ k: Double) -> UInt32 {
        func one(_ s: UInt32) -> UInt32 { let a = Double(top >> s & 255), b = Double(base >> s & 255); return UInt32((b + (a - b) * k).rounded()) }
        return one(16) << 16 | one(8) << 8 | one(0)
    }

    static func tones(_ h: UInt32) -> Tones {
        let main = fit(h, light), mainDark = fit(h, dark)
        // 字最难看清的地方是自己的气泡：底里掺了主色
        let bubble = mix(main, over: 0xffffff, Double(RowStyle.mineMix(dark: false).k)), bubbleDark = mix(mainDark, over: 0x1a1b20, Double(RowStyle.mineMix(dark: true).k))
        let ink = fit(main, 0...max(0, (luminance(bubble) + 0.05) / enough - 0.05)), inkDark = fit(mainDark, min(1, (luminance(bubbleDark) + 0.05) * enough - 0.05)...1)
        return Tones(main: main, mainDark: mainDark, ink: ink, inkDark: inkDark, solid: fit(h, solid), solidDark: fit(h, solidDark))
    }
    /// 收过的话告诉人一句，不然挑的和看到的不一样会以为坏了
    static func note(_ h: UInt32) -> String? {
        let l = luminance(h)
        if l > solid.upperBound + 0.12 { return "这个颜色偏浅，压白字、当字用的地方会自动调深一点，不然看不清。" }
        if l < 0.075 { return "这个颜色偏深，深色外观里会自动调亮一点，不然和底分不开。" }
        return nil
    }
    static func color(_ h: UInt32) -> Color { Color(.sRGB, red: Double(h >> 16 & 255) / 255, green: Double(h >> 8 & 255) / 255, blue: Double(h & 255) / 255) }

    // ---- 取色板 ----
    /// 横着是色相；竖着上半截从淡到正，下半截从正到暗。at 是 0–1 的位置
    static func pick(at p: CGPoint) -> UInt32 {
        let x = min(max(p.x, 0), 1), y = min(max(p.y, 0), 1)
        let s = y < 0.5 ? 0.3 + 0.7 * y * 2 : 1, b = y < 0.5 ? 1 : 1 - 0.7 * (y - 0.5) * 2
        let c = NSColor(colorSpace: .sRGB, hue: min(x, 0.9999), saturation: s, brightness: b, alpha: 1)
        func v(_ f: CGFloat) -> UInt32 { UInt32((f * 255).rounded()) }
        return v(c.redComponent) << 16 | v(c.greenComponent) << 8 | v(c.blueComponent)
    }
    /// 这个颜色在取色板上的位置；板上没有的（灰的）放在最近的地方
    static func place(_ h: UInt32) -> CGPoint {
        let c = NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1)
        let s = c.saturationComponent, b = c.brightnessComponent
        let y = b < 0.995 ? 0.5 + (1 - b) / 0.7 / 2 : (s - 0.3) / 0.7 / 2
        return CGPoint(x: c.hueComponent, y: min(max(y, 0), 1))
    }
}
