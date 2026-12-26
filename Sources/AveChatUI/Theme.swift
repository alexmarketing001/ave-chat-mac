import SwiftUI
import AppKit

/// 配色照网页版（ui.css 第五版界面 + social.css 群聊部分），深浅各一套
enum Theme {
    private static func c(_ light: UInt32, _ dark: UInt32, _ la: Double = 1, _ da: Double = 1) -> Color {
        func ns(_ h: UInt32, _ a: Double) -> NSColor { NSColor(srgbRed: Double(h >> 16 & 255) / 255, green: Double(h >> 8 & 255) / 255, blue: Double(h & 255) / 255, alpha: a) }
        return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? ns(dark, da) : ns(light, la) })
    }
    /// 主色跟着设置走（AppShell 在设置变了以后整页重画）
    nonisolated(unsafe) static var accentName = "indigo"
    /// 消息正文字号
    nonisolated(unsafe) static var textSize: CGFloat = 14
    private static let accents: [String: (UInt32, UInt32, UInt32, UInt32)] = ["indigo": (0x424adf, 0x5b63ee, 0x3a41cf, 0xa3a8ff), "blue": (0x2481cc, 0x3a9be8, 0x1f6fb0, 0x8fc8f5), "green": (0x1d9a6c, 0x2fb583, 0x17805a, 0x7fdcb6), "orange": (0xd9730d, 0xee8a2a, 0xb85f08, 0xf5b97a), "pink": (0xd0407f, 0xe65a97, 0xb0336a, 0xf5a3c4)]
    static let accentNames = ["indigo", "blue", "green", "orange", "pink"]
    /// 每种主色只建一次。没有名字的动态颜色，每建一个系统都当成不同的颜色：每次现建的话，用它着色的玻璃每重算一遍都算变了
    private static let made: [String: (main: Color, ink: Color, solid: Color)] = accents.mapValues { (c($0.0, $0.1), c($0.2, $0.3), c($0.2, $0.2)) }
    /// 自选的主色（"#rrggbb"）：第一次用到时算好几档，也只建一次，见 AccentTone。只在主线程上用
    nonisolated(unsafe) private static var picked: [String: (main: Color, ink: Color, solid: Color)] = [:]
    private static func shades(_ name: String) -> (main: Color, ink: Color, solid: Color) {
        if let m = made[name] ?? picked[name] { return m }
        guard name.hasPrefix("#"), let hex = AccentTone.parse(name) else { return made["indigo"]! }
        let t = AccentTone.tones(hex), m = (main: c(t.main, t.mainDark), ink: c(t.ink, t.inkDark), solid: c(t.solid, t.solidDark))
        if picked.count > 40 { picked = [:] }
        picked[name] = m; return m
    }
    static func accentColor(_ name: String) -> Color { shades(name).main }
    static var accent: Color { accentColor(accentName) }
    static var accentInk: Color { shades(accentName).ink }
    /// 上面要压白字的实底用这个：浅一点的主色（橙、绿、天蓝）直接垫白字不够清楚，换成同色系深一档的；靛蓝本来就够深，不变
    static var accentSolid: Color { accentName == "indigo" ? accent : shades(accentName).solid }
    static var accentSoft: Color { accent.opacity(0.14) }
    /// 最左边那一条分组栏、聊天背景的底色
    /// 资料页的底色：上面放白卡
    static let page = c(0xefeff4, 0x111216)
    static let rail = c(0xeceef3, 0x141519), wall = c(0xe4e7f2, 0x0f1014), wallInk = c(0x5b64c9, 0x8d93e8)
    static let card = c(0xffffff, 0x1a1b20), canvas = c(0xf6f7fa, 0x111216), field = c(0xffffff, 0x1a1b20)
    static let line = c(0xe9ebf0, 0x27282f), line2 = c(0xdcdfe7, 0x34353e)
    static let text = c(0x16181f, 0xededf0), text2 = c(0x464a57, 0xbdbdc6), muted = c(0x666a78, 0x93939d), faint = c(0x8b8e9a, 0x77777f)
    static let chip = c(0xeef0f5, 0x27282f), hover = c(0xf5f6fa, 0x22232a)
    /// 老系统上选中的那一块：深色里要比毛玻璃亮出一截才看得出来
    static let chosen = c(0xeef0f5, 0x3b3c46)
    /// 浮在聊天上面那几条里的次要文字：深色里玻璃比底亮，照 muted 的灰对比度刚好压在 4.5 上，亮一档留出余量
    static let onGlassMuted = c(0x666a78, 0xa9a9b3)
    static let other = c(0xffffff, 0x212228), mine = c(0xe6e7fb, 0x2e315e), mineLine = c(0xc1c4ec, 0x3d417f)
    static let pill = c(0x16181f, 0x3f414d, 0.64, 0.88)
    static let crit = c(0xc23a30, 0xf2887a), warn = c(0x93600f, 0xf0bd6a), warnSoft = c(0xfbf1df, 0xe2a03a, 1, 0.16), good = c(0x1a7857, 0x56c99f)
    static func avatar(_ key: String) -> (bg: Color, ink: Color) {
        let hue = Double(key.unicodeScalars.reduce(UInt32(0)) { $0 &* 31 &+ $1.value } % 360) / 360
        func ns(_ s: Double, _ b: Double) -> NSColor { NSColor(hue: hue, saturation: s, brightness: b, alpha: 1) }
        return (Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? ns(0.45, 0.34) : ns(0.16, 0.95) }),
                Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? ns(0.25, 0.92) : ns(0.7, 0.45) }))
    }
}
