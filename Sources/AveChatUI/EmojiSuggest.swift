import SwiftUI
import AppKit
import ChatCore

/// 光标前面正在打的那个「:关键词」。位置都按 UTF-16，跟 NSTextView 的光标对得上
struct EmojiQuery: Equatable {
    /// 从冒号到光标的这一段
    var range: NSRange
    var keyword: String
    /// 最多往回看多少个字
    static let reach = 20

    /// 光标前没有正在打的回 nil。冒号要在最开头，或者前面是空格、换行：「12:30」「https://」「注意：」都不算。
    /// 关键词只认字母、汉字和 + - _，第一个不能是数字；「:D」「:P」这种单个大写字母是字符脸，不联想
    static func find(in text: String, caret: Int) -> EmojiQuery? {
        let ns = text as NSString
        guard caret > 1, caret <= ns.length else { return nil }
        var i = caret - 1
        while i >= 0, caret - i <= reach + 1 {
            let c = ns.character(at: i)
            if c == 0x3A || c == 0xFF1A {
                if i > 0 { guard let before = Unicode.Scalar(ns.character(at: i - 1)), CharacterSet.whitespacesAndNewlines.contains(before) else { return nil } }
                let word = ns.substring(with: NSRange(location: i + 1, length: caret - i - 1))
                guard let first = word.first, !(first.isASCII && first.isNumber) || word == "100" else { return nil }
                if word.count == 1, first.isASCII, first.isUppercase { return nil }
                return EmojiQuery(range: NSRange(location: i, length: caret - i), keyword: word)
            }
            guard let s = Unicode.Scalar(c), CharacterSet.alphanumerics.contains(s) || c == 0x2B || c == 0x2D || c == 0x5F else { return nil }
            i -= 1
        }
        return nil
    }
    /// 联想出来的，最多 30 个
    static func options(_ keyword: String) -> [String] { EmojiWords.find(keyword, limit: 30) }
    /// 左右键换一个，到头停住
    static func step(_ at: Int, _ d: Int, count: Int) -> Int { min(max(0, count - 1), max(0, at + d)) }
}

/// 打冒号联想出来的那一排，贴在输入框上沿
struct EmojiSuggestBar: View {
    let items: [String], selected: Int
    let onPick: (String) -> Void
    static let side: CGFloat = 40
    /// 从输入框的上沿滑出来，边滑边淡入
    @MainActor static var transition: AnyTransition { Motion.appear(.offset(y: side)).animation(Motion.reduced ? .easeOut(duration: Motion.Time.fade) : .easeOut(duration: 0.4)) }
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element) { i, e in
                        Button { onPick(e) } label: {
                            Text(e).font(.system(size: 24)).frame(width: 32, height: 32).background(i == selected ? Theme.accentSoft : .clear, in: .rect(cornerRadius: 5)).frame(width: Self.side, height: Self.side).contentShape(.rect)
                        }.buttonStyle(.press(0.85)).id(e).accessibilityLabel(e).accessibilityAddTraits(i == selected ? .isSelected : [])
                    }
                }.padding(.horizontal, 4)
            }.scrollIndicators(.never)
            .onChange(of: selected) { _, i in if items.indices.contains(i) { withAnimation(Motion.row) { proxy.scrollTo(items[i]) } } }
        }
        .frame(maxWidth: CGFloat(items.count) * Self.side + 8).frame(height: Self.side)
        .clipShape(.rect(cornerRadius: 14, style: .continuous)).background(Theme.chip.opacity(GlassLook.native ? 0.45 : 0), in: .rect(cornerRadius: 14, style: .continuous)).glassPlate(14)
    }
}
