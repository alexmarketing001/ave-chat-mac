import SwiftUI
import AppKit
import ChatCore

// 选字的另一半：每个字画在哪，选中的底色怎么垫

/// 画在屏幕上的字和原消息的字怎么对。合约地址、@我 两头垫了窄空格，最后还接着给时间留位置的空白：
/// 这些都不是消息里的字，选不中、也复制不到
struct PickText {
    let source: String
    /// 画出来的那一串（不含最后给时间留的位置）
    let shown: String
    let tokens: [RichText.Token]
    /// 每个标记在原文里占哪一段
    let ranges: [NSRange]
    private let pads: [Int]

    init(_ source: String, _ tokens: [RichText.Token]) {
        self.source = source; self.tokens = tokens
        var out = "", ranges: [NSRange] = [], pads: [Int] = [], at = 0, drawn = 0
        for t in tokens {
            let s = t.string, n = (s as NSString).length
            if t.padded { pads.append(drawn); out += "\u{202F}\(s)\u{202F}"; drawn += n + 2; pads.append(drawn - 1) } else { out += s; drawn += n }
            ranges.append(NSRange(location: at, length: n)); at += n
        }
        shown = out; self.ranges = ranges; self.pads = pads
    }
    /// 画出来的第 i 个编码前面有几个原文的编码
    func original(_ i: Int) -> Int { min(max(0, i - pads.reduce(0) { $0 + ($1 < i ? 1 : 0) }), (source as NSString).length) }
}

/// 一个字（emoji、连字算一个）画在哪、是原文的哪一段
struct PickCell: Equatable { var range: NSRange, minX: CGFloat, maxX: CGFloat, rtl = false }
/// 画出来的一行
struct PickLine: Equatable { var top: CGFloat, bottom: CGFloat, cells: [PickCell] }

/// 一段正文排好以后的样子。坐标以这段字的左上角为原点
struct PickBlock {
    var block: Int
    var text: PickText
    /// 这段字在整行里的位置
    var frame: CGRect
    var lines: [PickLine]

    /// glyphs：每个字形对着画出来的第几个编码、占哪一块。同一个字拆成好几个字形的合起来
    static func line(_ glyphs: [(index: Int, rect: CGRect, rtl: Bool)], next: Int, _ t: PickText) -> PickLine? {
        let shown = t.shown as NSString, end = min(next, shown.length), order = Set(glyphs.map(\.index)).sorted()
        var cells: [PickCell] = [], top = CGFloat.infinity, bottom = -CGFloat.infinity
        for g in glyphs.sorted(by: { $0.rect.minX < $1.rect.minX }) {
            top = min(top, g.rect.minY); bottom = max(bottom, g.rect.maxY)
            guard g.index < end else { continue }
            let to = min(end, order.first { $0 > g.index } ?? end)
            let r = shown.rangeOfComposedCharacterSequences(for: NSRange(location: g.index, length: max(1, to - g.index)))
            var a = t.original(r.location), b = t.original(NSMaxRange(r))
            let src = t.source as NSString
            // 换行符不算这一行的字
            while b > a, [10, 13, 0x85, 0x2028, 0x2029].contains(src.character(at: b - 1)) { b -= 1 }
            if a > b { a = b }
            guard b > a else { continue }
            let cell = PickCell(range: NSRange(location: a, length: b - a), minX: g.rect.minX, maxX: g.rect.maxX, rtl: g.rtl)
            if let i = cells.lastIndex(where: { NSIntersectionRange($0.range, cell.range).length > 0 }) {
                cells[i].range = NSUnionRange(cells[i].range, cell.range); cells[i].minX = min(cells[i].minX, cell.minX); cells[i].maxX = max(cells[i].maxX, cell.maxX)
            } else { cells.append(cell) }
        }
        // 没有字的行（连着两个换行；末尾只有时间的那一行）不要：鼠标落在那里时算离它最近的那一行
        return top < bottom && !cells.isEmpty ? PickLine(top: top, bottom: bottom, cells: cells) : nil
    }

    /// 系统报的字的位置是按段落各自从 0 数的，空的一段只有一行、里面没有字。这里认出每一行属于第几段，换成从头数的。
    /// 每一行给的是「这一行里字的位置」，回每一行要加上多少
    static func bases(_ lines: [[Int]], _ s: String) -> [Int] {
        let n = s as NSString
        var starts: [Int] = [], at = 0
        repeat { starts.append(at); var end = 0; n.getParagraphStart(nil, end: &end, contentsEnd: nil, for: NSRange(location: at, length: 0)); if end <= at { break }; at = end } while at <= n.length
        // last：这一段里数到哪了；-1 = 还没开始，max = 空段，下一行一定是下一段
        var k = 0, last = -1
        return lines.map { l in
            if let low = l.min(), let high = l.max() { if last >= 0, low <= last { k += 1 }; last = high }
            else { if last >= 0 { k += 1 }; last = .max }
            return starts[min(k, starts.count - 1)]
        }
    }
    @available(macOS 15, *)
    static func lines(_ layouts: [(origin: CGPoint, layout: Text.Layout)], _ t: PickText) -> [PickLine] {
        var raw: [[(index: Int, rect: CGRect, rtl: Bool)]] = []
        // 系统只肯给两个位置之间差多少，不给绝对的数。这个类型的内存布局是公开固定的（就是一个整数），拿 0 当起点
        let zero = unsafeBitCast(0, to: Text.Layout.CharacterIndex.self)
        for (o, l) in layouts { for line in l {
            var g: [(index: Int, rect: CGRect, rtl: Bool)] = []
            for run in line { for s in run { for c in s.characterIndices { g.append((zero.distance(to: c), s.typographicBounds.rect.offsetBy(dx: o.x, dy: o.y), run.layoutDirection == .rightToLeft)) } } }
            raw.append(g)
        } }
        let bases = bases(raw.map { $0.map(\.index) }, t.shown)
        for i in raw.indices { for j in raw[i].indices { raw[i][j].index += bases[i] } }
        return raw.indices.compactMap { i in line(raw[i], next: raw[(i + 1)...].lazy.compactMap { $0.map(\.index).min() }.first ?? .max, t) }
    }

    /// macOS 14 问不出系统把字画在哪：用同样的字体、行距、宽度自己排一遍。折行规则一样，行高按实际画出来的总高摊平
    static func oldLines(_ t: PickText, room: String?, size: CGSize, font: CGFloat) -> [PickLine] {
        let s = NSMutableAttributedString(), p = NSMutableParagraphStyle(); p.lineSpacing = 2
        func add(_ x: String, _ f: NSFont) { s.append(NSAttributedString(string: x, attributes: [.font: f, .paragraphStyle: p])) }
        for k in t.tokens {
            let x = k.padded ? "\u{202F}\(k.string)\u{202F}" : k.string
            switch k {
            case .address: add(x, .monospacedSystemFont(ofSize: max(11, font - 1.5), weight: .regular))
            case .mention: add(x, .systemFont(ofSize: font, weight: .medium))
            default: add(x, .systemFont(ofSize: font))
            }
        }
        if let room { add(room, .monospacedDigitSystemFont(ofSize: 11, weight: .regular)) }
        let storage = NSTextStorage(attributedString: s), lm = NSLayoutManager(), tc = NSTextContainer(size: CGSize(width: size.width + 0.5, height: .greatestFiniteMagnitude))
        tc.lineFragmentPadding = 0; lm.addTextContainer(tc); storage.addLayoutManager(lm); lm.ensureLayout(for: tc)
        var out: [PickLine] = []
        lm.enumerateLineFragments(forGlyphRange: lm.glyphRange(for: tc)) { box, _, _, glyphs, _ in
            var g: [(index: Int, rect: CGRect, rtl: Bool)] = []
            for i in glyphs.location..<NSMaxRange(glyphs) {
                let r = lm.boundingRect(forGlyphRange: NSRange(location: i, length: 1), in: tc)
                g.append((lm.characterIndexForGlyph(at: i), CGRect(x: r.minX, y: box.minY, width: r.width, height: box.height), false))
            }
            let next = NSMaxRange(lm.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil))
            if let l = line(g, next: next, t) { out.append(l) }
        }
        let all = lm.usedRect(for: tc).height, k = all > 0 ? size.height / all : 1
        return out.map { PickLine(top: $0.top * k, bottom: $0.bottom * k, cells: $0.cells) }
    }
}

/// 一行消息里所有能选的字。位置是这一行自己的坐标（左上角为原点）
struct PickLayout {
    let text: String
    let blocks: [PickBlock]
    /// 每段正文从整串的第几个编码开始
    private let bases: [Int]
    /// 正文周围这么宽的一圈也归选字：从气泡的边上开始拖很常见。上下不伸：紧挨着引用、卡片
    static let margin = CGSize(width: 9, height: 2)

    init?(_ blocks: [PickBlock]) {
        guard !blocks.isEmpty else { return nil }
        let b = blocks.sorted { $0.block < $1.block }
        var at = 0, bases: [Int] = []
        for x in b { bases.append(at); at += (x.text.source as NSString).length + 1 }
        self.blocks = b; self.bases = bases; text = b.map(\.text.source).joined(separator: "\n")
    }
    func near(_ p: CGPoint) -> Bool { blocks.contains { $0.frame.insetBy(dx: -Self.margin.width, dy: -Self.margin.height).contains(p) } }

    /// 这个点指着哪个字。点在外面时找最近的一行、一个字
    func spot(_ p: CGPoint) -> PickSpot {
        var best: (gap: CGFloat, block: Int, line: PickLine)?
        for (i, b) in blocks.enumerated() { for l in b.lines {
            let top = b.frame.minY + l.top, bottom = b.frame.minY + l.bottom, gap = p.y < top ? top - p.y : p.y > bottom ? p.y - bottom : 0
            if best == nil || gap < best!.gap { best = (gap, i, l) }
        } }
        guard let (gap, i, l) = best else { return PickSpot(caret: 0, char: 0, onText: false) }
        let x = p.x - blocks[i].frame.minX, base = bases[i]
        guard let c = l.cells.min(by: { Self.away(x, $0) < Self.away(x, $1) }) else { return PickSpot(caret: base, char: base, onText: false) }
        // 拖到整段字的上面、下面：选到头、选到尾（和系统的文本框一样），不看横着的位置
        if gap > 6 {
            if i == 0, l == blocks[i].lines.first, p.y < blocks[i].frame.minY + l.top { return PickSpot(caret: base, char: base, onText: false) }
            if i == blocks.count - 1, l == blocks[i].lines.last, p.y > blocks[i].frame.minY + l.bottom { let n = (text as NSString).length; return PickSpot(caret: n, char: max(0, n - 1), onText: false) }
        }
        let after = (x > (c.minX + c.maxX) / 2) != c.rtl
        return PickSpot(caret: base + (after ? NSMaxRange(c.range) : c.range.location), char: base + c.range.location, onText: gap <= 1.5 && Self.away(x, c) <= 2)
    }
    private static func away(_ x: CGFloat, _ c: PickCell) -> CGFloat { x < c.minX ? c.minX - x : x > c.maxX ? x - c.maxX : 0 }

    /// 这个字属于哪个网址 / 地址
    func token(at i: Int) -> RichText.Token? {
        guard let k = bases.lastIndex(where: { $0 <= i }) else { return nil }
        let t = blocks[k].text
        guard let j = t.ranges.firstIndex(where: { NSLocationInRange(i - bases[k], $0) }) else { return nil }
        switch t.tokens[j] { case .link, .address: return t.tokens[j]; default: return nil }
    }
    /// 选中的这一段要垫哪几块底色：第几段正文 → 几块（坐标以那段字的左上角为原点）
    func boxes(_ r: NSRange) -> [Int: [CGRect]] {
        var out: [Int: [CGRect]] = [:]
        for (i, b) in blocks.enumerated() {
            var list: [CGRect] = []
            for (n, l) in b.lines.enumerated() {
                // 行和行之间的缝补上，连着选的几行看着是一整片；隔着空行的不补
                let above = n > 0 ? l.top - b.lines[n - 1].bottom : .infinity, below = n + 1 < b.lines.count ? b.lines[n + 1].top - l.bottom : .infinity
                let top = l.top - (above < 6 ? above / 2 : 0), bottom = l.bottom + (below < 6 ? below / 2 : 0)
                var open: CGRect?
                for c in l.cells {
                    if NSIntersectionRange(NSRange(location: c.range.location + bases[i], length: c.range.length), r).length > 0 {
                        let one = CGRect(x: c.minX, y: top, width: c.maxX - c.minX, height: bottom - top); open = open?.union(one) ?? one
                    } else if let o = open { list.append(o); open = nil }
                }
                if let open { list.append(open) }
            }
            if !list.isEmpty { out[b.block] = list }
        }
        return out
    }
    /// 第几个到第几个字画在哪（整行的坐标）。截图脚本找字用
    func frames(_ r: NSRange) -> [CGRect] { boxes(r).flatMap { k, v in v.map { $0.offsetBy(dx: blocks.first { $0.block == k }!.frame.minX, dy: blocks.first { $0.block == k }!.frame.minY) } } }
}

/// 收着屏幕外排的那一遍问出来的结果
@MainActor final class PickProbe {
    private(set) var found: [Int: PickBlock] = [:]
    /// 测试里在新系统上走一遍 macOS 14 的那条路
    let old: Bool
    init(old: Bool = false) { self.old = old }
    func take(_ b: PickBlock) { found[b.block] = b }
    var layout: PickLayout? { PickLayout(Array(found.values)) }
}

/// 传给一行消息的：要么是「把字的位置报上来」，要么是「给这几块垫上底色」。平时是 nil，行里什么都不多挂
struct PickMark: Equatable {
    enum Kind { case probe(PickProbe), shown([Int: [CGRect]]) }
    let kind: Kind
    init(_ k: Kind) { kind = k }
    static func == (a: Self, b: Self) -> Bool {
        switch (a.kind, b.kind) { case let (.probe(x), .probe(y)): return x === y; case let (.shown(x), .shown(y)): return x == y; default: return false }
    }
}
private struct PickMarkKey: EnvironmentKey { static let defaultValue: PickMark? = nil }
extension EnvironmentValues { var pickMark: PickMark? { get { self[PickMarkKey.self] } set { self[PickMarkKey.self] = newValue } } }

/// 只有正在问位置、或者选着字的那一行才挂。不改字的大小和位置，行高不受影响
struct PickSurface: ViewModifier {
    let mark: PickMark, block: Int, text: String
    var atAll = false, mine = false
    /// 给时间留位置的那段空白（macOS 14 自己排时要用）
    var room: String? = nil
    @Environment(AppModel.self) private var app
    private var parts: PickText { PickText(text, RichText.cut(text, atAll: atAll, app)) }

    func body(content: Content) -> some View {
        switch mark.kind {
        case let .probe(p):
            if #available(macOS 15, *), !p.old {
                content.overlayPreferenceValue(Text.LayoutKey.self) { found in
                    GeometryReader { g in
                        let t = parts, _ = p.take(PickBlock(block: block, text: t, frame: g.frame(in: .global), lines: PickBlock.lines(found.map { (g[$0.origin], $0.layout) }, t)))
                        Color.clear
                    }
                }
            } else {
                content.overlay {
                    GeometryReader { g in
                        let t = parts, _ = p.take(PickBlock(block: block, text: t, frame: g.frame(in: .global), lines: PickBlock.oldLines(t, room: room, size: g.size, font: Theme.textSize)))
                        Color.clear
                    }
                }
            }
        case let .shown(boxes):
            content.background(alignment: .topLeading) { PickPaint(boxes: boxes[block] ?? [], mine: mine).accessibilityHidden(true) }
        }
    }
}

/// 选中的底色：垫在字下面，字的颜色不变
private struct PickPaint: View {
    let boxes: [CGRect], mine: Bool
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        // 自己的气泡本来就掺了主色，要深一点才看得出
        Path { p in for b in boxes { p.addRect(b) } }.fill(Theme.accent.opacity(scheme == .dark ? (mine ? 0.62 : 0.5) : mine ? 0.34 : 0.26))
    }
}
