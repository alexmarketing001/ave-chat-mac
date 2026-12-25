import SwiftUI

/// 列表这一块里「白字压在主色实底上」的地方用的底色：选中的会话行、分组栏的数字角标、分组编辑面板里选中的那一项。
/// 天蓝 / 青绿 / 橙 / 玫红的主色偏亮，白字压上去对比度只有 3 上下；这里换成深一档的那个色（就是 Theme.accents 每组的第三个值，
/// 那张表是 Theme 私有的，外面读不到，所以抄了一份）。靛蓝本来就够，不动。图标、文字高亮、描边仍然用 Theme.accent。
/// Theme 里有了同样意思的 accentSolid 以后，这里可以直接换成它
enum ChatListStyle {
    static let solids: [String: UInt32] = ["blue": 0x1f6fb0, "green": 0x17805a, "orange": 0xb85f08, "pink": 0xb0336a]
    static func solidHex(_ accent: String) -> UInt32? { solids[accent] }
    static var solid: Color { Theme.accentSolid }
    /// 白字压在这个颜色上的对比度（WCAG 的算法）。测试用它守住上面那张表
    static func whiteContrast(_ hex: UInt32) -> Double {
        func lin(_ v: UInt32) -> Double { let c = Double(v & 255) / 255; return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        let l = 0.2126 * lin(hex >> 16) + 0.7152 * lin(hex >> 8) + 0.0722 * lin(hex)
        return 1.05 / (l + 0.05)
    }
}
