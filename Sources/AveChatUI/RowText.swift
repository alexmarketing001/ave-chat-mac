import SwiftUI
import AppKit
import ChatCore

/// 文字消息里的网址、合约地址、@ 人。切法照网页版
enum RichText {
    enum Token: Equatable {
        case text(String)
        /// 显示的字、点了去哪
        case link(String, URL)
        /// 合约地址 / 交易哈希：点一下复制
        case address(String)
        /// 「@名字」；me = @ 到我（或者 @所有人）
        case mention(String, me: Bool)
        /// 原消息里的那几个字
        var string: String { switch self { case let .text(s), let .link(s, _), let .address(s), let .mention(s, _): return s } }
        /// 画的时候两头要不要各垫一个窄空格（带圆角底的才垫）。选字、复制时靠它把垫的去掉
        var padded: Bool { switch self { case .address: return true; case let .mention(_, me): return me; default: return false } }
    }

    // 网址：http、https 和 www. 开头的一段，到空白、引号、尖括号、中文和中文标点、表情符号、零宽字符为止
    private static let urls = try! NSRegularExpression(pattern: #"(?:https?://|www\.)[^\s<>"'`\x{200b}-\x{206f}\x{2190}-\x{2bff}\x{3000}-\x{303f}\x{4e00}-\x{9fff}\x{fe00}-\x{fe0f}\x{ff00}-\x{ffef}\x{1f000}-\x{1fbff}]+"#, options: .caseInsensitive)
    // 0x + 40 位（地址）或 64 位（哈希）十六进制；Solana 那种 32–44 位的 base58
    private static let addresses = try! NSRegularExpression(pattern: #"0x[0-9a-fA-F]{64}|0x[0-9a-fA-F]{40}|[1-9A-HJ-NP-Za-km-z]{32,44}"#)
    private static let atStop = try! NSRegularExpression(pattern: #"^[^\s@，。、！？：；,!?:;()（）\[\]【】<>"'“”‘’]{1,20}"#)
    private static let hostTrick = try! NSRegularExpression(pattern: #"^https?://[^/?#]*[@\\]"#, options: .caseInsensitive)
    private static let goodHref = try! NSRegularExpression(pattern: #"^https?://[^\s/?#]"#, options: .caseInsensitive)
    /// 这些名字就是「所有人」
    static let everyone: Set<String> = ["所有人", "全体成员", "all", "All", "everyone"]
    static let copyScheme = "avechat-copy"

    private static func alnum(_ s: NSString, _ i: Int) -> Bool {
        guard i >= 0, i < s.length else { return false }
        let c = s.character(at: i)
        return (48...57).contains(c) || (65...90).contains(c) || (97...122).contains(c)
    }
    private static func hit(_ re: NSRegularExpression, _ s: String) -> Bool { re.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil }

    /// nicks：这个对话里见过的昵称（带空格的昵称靠它才认得全）；me：我自己的几个名字；atAll：这条消息 @ 了所有人
    static func tokens(_ text: String, nicks: [String] = [], me: [String] = [], atAll: Bool = false) -> [Token] {
        let s = text as NSString
        var out: [Token] = [], last = 0, pos = 0
        func push(_ t: String) { if t.isEmpty { return }; if case let .text(a) = out.last { out[out.count - 1] = .text(a + t) } else { out.append(.text(t)) } }

        // 一段里的 @：前面紧挨着字母数字的是邮箱之类，不算
        func mentions(_ t: NSString) {
            var done = 0, from = 0
            while from < t.length {
                let i = t.range(of: "@", range: NSRange(location: from, length: t.length - from)).location
                guard i != NSNotFound else { break }
                from = i + 1
                if alnum(t, i - 1) { continue }
                let rest = t.substring(from: i + 1) as NSString
                // 认得的昵称要对到头：我叫 Alex，「@Alexander」不是在叫我
                var name = nicks.first { n in let k = (n as NSString).length; return k > 0 && rest.hasPrefix(n) && !(alnum(n as NSString, k - 1) && alnum(rest, k)) } ?? ""
                if name.isEmpty, let m = atStop.firstMatch(in: rest as String, range: NSRange(location: 0, length: rest.length)) { name = rest.substring(with: m.range) }
                if name.isEmpty { continue }
                push(t.substring(with: NSRange(location: done, length: i - done)))
                out.append(.mention("@" + name, me: me.contains(name) || (atAll && everyone.contains(name))))
                done = i + 1 + (name as NSString).length; from = done
            }
            push(t.substring(from: done))
        }
        // 一段里的合约地址：前后紧挨着字母数字的不算（那是更长的一串的一部分）；剩下的再认 @
        func plain(_ t: NSString) {
            var done = 0
            for m in addresses.matches(in: t as String, range: NSRange(location: 0, length: t.length)) {
                let a = t.substring(with: m.range), i = m.range.location
                if alnum(t, i - 1) || alnum(t, i + m.range.length) { continue }
                // base58 的要数字、大写、小写都有，免得把一长串英文认成地址
                if !a.hasPrefix("0x"), !(a.contains { $0.isNumber } && a.contains { $0.isUppercase } && a.contains { $0.isLowercase }) { continue }
                mentions(t.substring(with: NSRange(location: done, length: i - done)) as NSString)
                out.append(.address(a)); done = i + m.range.length
            }
            mentions(t.substring(from: done) as NSString)
        }

        while pos < s.length, let m = urls.firstMatch(in: text, range: NSRange(location: pos, length: s.length - pos)) {
            let i = m.range.location
            var u = s.substring(with: m.range) as NSString
            pos = i + u.length
            let www = u.lowercased.hasPrefix("www.")
            // www. 前面紧挨着字母数字、@、/、点、横线的不是网址开头（邮箱、别的网址的一部分）
            if www, i > 0, alnum(s, i - 1) || "_@/.-".utf16.contains(s.character(at: i - 1)) { continue }
            // 末尾的标点不算；右括号只在多出来的时候去掉（网址里成对的括号留着）
            var extra = 0, end = u.length
            for k in 0..<u.length { let c = u.character(at: k); if c == 41 { extra += 1 } else if c == 40 { extra -= 1 } }
            let square = u.range(of: "[").location != NSNotFound, curly = u.range(of: "{").location != NSNotFound
            while end > 0 {
                let c = u.character(at: end - 1)
                if ".,;:!?'\"".utf16.contains(c) || (c == 93 && !square) || (c == 125 && !curly) { end -= 1 }
                else if c == 41, extra > 0 { extra -= 1; end -= 1 } else { break }
            }
            u = u.substring(to: end) as NSString
            let href = www ? "https://" + (u as String) : u as String
            // 主机那一段里带 @ 或反斜杠的不做成链接（「可信的站名@别的站」点开去的是后面那个站）；路径里的 @ 不受影响
            guard hit(goodHref, href), !hit(hostTrick, href), !href.contains("\\"), let url = URL(string: href), url.host?.isEmpty == false else { continue }
            plain(s.substring(with: NSRange(location: last, length: i - last)) as NSString)
            out.append(.link(u as String, url))
            last = i + u.length; pos = last
        }
        plain(s.substring(from: last) as NSString)
        return out
    }

    static func attributed(_ tokens: [Token], size: CGFloat) -> AttributedString {
        var out = AttributedString()
        for t in tokens {
            switch t {
            case let .text(s): out += AttributedString(s)
            case let .link(s, url):
                var a = AttributedString(s); a.link = url; a.foregroundColor = Theme.accentInk
                out += a
            case let .address(s):
                // 两头各垫一个不折行的窄空格，底色才像一个小胶囊（能折行的话，空格会被单独留在上一行，拖出一条底色）
                var a = AttributedString("\u{202F}" + s + "\u{202F}")
                a.link = URL(string: "\(copyScheme):\(s)"); a.foregroundColor = Theme.accentInk
                a.font = .system(size: max(11, size - 1.5), design: .monospaced); a.backgroundColor = Theme.accent.opacity(0.13)
                out += a
            case let .mention(s, me):
                var a = AttributedString(s); a.foregroundColor = Theme.accentInk; a.font = TextFace.font(size).weight(.medium)
                if me { a.backgroundColor = Theme.accent.opacity(0.16) }
                out += a
            }
        }
        return out
    }

    private static let cache: NSCache<NSString, Box> = { let c = NSCache<NSString, Box>(); c.countLimit = 4000; return c }()
    private final class Box { let v: AttributedString; init(_ v: AttributedString) { self.v = v } }
    private static let cut: NSCache<NSString, Cut> = { let c = NSCache<NSString, Cut>(); c.countLimit = 6000; return c }()
    private final class Cut { let v: [Token]; init(_ v: [Token]) { self.v = v } }
    /// 切好的结果记住：滚动时同一条消息不重新切。version：通讯录变了（认昵称用）就换一批
    static func cached(_ s: String, nicks: @autoclosure () -> [String] = [], me: [String] = [], atAll: Bool = false, version: Int = 0) -> [Token] {
        let key = "\(atAll)\u{1}\(version)\u{1}\(me.joined(separator: "\u{2}"))\u{1}\(s)" as NSString
        if let hit = cut.object(forKey: key) { return hit.v }
        let t = tokens(s, nicks: s.contains("@") ? nicks() : [], me: me, atAll: atAll)
        cut.setObject(Cut(t), forKey: key); return t
    }
    /// 排好的富文本（网址、合约地址做成能点的链接）。算一次记住
    static func make(_ s: String, nicks: @autoclosure () -> [String] = [], me: [String] = [], atAll: Bool = false, version: Int = 0) -> AttributedString {
        let key = "\(Theme.accentName)\u{1}\(Theme.textSize)\u{1}\(TextFace.now)\u{1}\(atAll)\u{1}\(version)\u{1}\(me.joined(separator: "\u{2}"))\u{1}\(s)" as NSString
        if let hit = cache.object(forKey: key) { return hit.v }
        let a = attributed(cached(s, nicks: nicks(), me: me, atAll: atAll, version: version), size: Theme.textSize)
        cache.setObject(Box(a), forKey: key); return a
    }
    /// 一眼就能看出没有网址、地址、@ 的字（绝大多数消息）：不用去切。拿不准的回 false，交给上面细切
    static func isPlain(_ s: String) -> Bool {
        var run = 0, prev: UInt8 = 0, prev2: UInt8 = 0
        for b in s.utf8 {
            if b == 64 { return false }                                              // @
            if b == 47, prev == 47, prev2 == 58 { return false }                     // ://
            if b == 46, prev | 0x20 == 119, prev2 | 0x20 == 119 { return false }     // ww.
            if b | 0x20 == 120, prev == 48 { return false }                          // 0x
            run = (48...57).contains(b) || (65...90).contains(b) || (97...122).contains(b) ? run + 1 : 0
            if run >= 32 { return false }                                            // 够长的一串字母数字：可能是地址
            prev2 = prev; prev = b
        }
        return true
    }
    /// 一段正文切好的结果。没有 @ 的消息不去碰通讯录：通讯录变了也不用重画
    @MainActor static func cut(_ text: String, atAll: Bool, _ app: AppModel) -> [Token] {
        let at = text.contains("@")
        return cached(text, nicks: NickBook.shared.names(app), me: at ? NickBook.shared.mine(app) : [], atAll: atAll, version: at ? NickBook.shared.version(app) : 0)
    }
    /// 点了网址、地址。复制和开浏览器都走公共入口：截图检查时不动剪贴板、不真的打开
    @MainActor static func act(_ t: Token, _ app: AppModel) {
        switch t {
        case let .address(a): app.copy(a); app.toast("已复制")
        case let .link(_, url): app.openExternal(url)
        default: break
        }
    }
    static func copyTarget(_ url: URL) -> String? { url.scheme == copyScheme ? String(url.absoluteString.dropFirst(copyScheme.count + 1)) : nil }
}

/// 这个应用里见过的昵称，长的排前面（@ 人时带空格的昵称靠它才认得全）。人数没变就不重排
@MainActor final class NickBook {
    static let shared = NickBook()
    private var count = -1, names: [String] = []
    func version(_ app: AppModel) -> Int { app.store.people.count }
    func names(_ app: AppModel) -> [String] {
        let p = app.store.people
        if p.count != count {
            count = p.count
            names = Set(p.values.map(\.name) + [app.store.myName]).filter { !$0.isEmpty }.sorted { ($0.count, $0) > ($1.count, $1) }
        }
        return names
    }
    /// 我自己可能被叫的几个名字
    func mine(_ app: AppModel) -> [String] { [app.store.myName, app.store.people[app.store.me]?.name ?? ""].filter { !$0.isEmpty } }
}

/// 一段正文：网址能点、合约地址点了复制、@ 高亮。trailing：接在最后的那段给时间留位置的字
struct RichTextView: View {
    let text: String
    var atAll = false
    var trailing: Text? = nil
    /// 这里的字能不能用鼠标选（只有消息列表里的能，见 TextPick）。能选才换成 I 形光标：合并转发面板里不能选，换了会骗人
    var pickable = false
    @Environment(AppModel.self) private var app
    var body: some View {
        let tokens = RichText.cut(text, atAll: atAll, app)
        if tokens.count <= 1, tokens.allSatisfy({ if case .text = $0 { return true }; return false }) {
            // 绝大多数消息就是一段字：走最省事的画法
            (trailing.map { Text("\(Text(verbatim: text))\($0)") } ?? Text(verbatim: text)).richBody(pickable)
        } else if #available(macOS 15, *) {
            TokenText(tokens: tokens, trailing: trailing, pickable: pickable)
        } else {
            // 老系统没有自己画字的接口：退回系统自带的链接（样子是方角的底色）
            let a = RichText.attributed(tokens, size: Theme.textSize)
            (trailing.map { Text("\(Text(a))\($0)") } ?? Text(a)).richBody(pickable).tint(Theme.accentInk)
                .environment(\.openURL, OpenURLAction { url in
                    // 网址也走公共入口：截图检查时不真的开浏览器
                    guard let addr = RichText.copyTarget(url) else { app.openExternal(url); return .handled }
                    app.copy(addr); app.toast("已复制"); return .handled
                })
        }
    }
}

extension Text {
    /// 正文的字号、行距、颜色
    /// pickable：能选字的地方，鼠标移上来是 I 形光标（网址、地址上盖的按钮自己是手形）
    @ViewBuilder func richBody(_ pickable: Bool) -> some View {
        if !pickable { plainBody() }
        else if #available(macOS 15, *) { plainBody().pointerStyle(.horizontalText) }
        else { plainBody().onContinuousHover { if case .active = $0 { NSCursor.iBeam.set() } else { NSCursor.arrow.set() } } }
    }
    private func plainBody() -> some View { font(TextFace.font(Theme.textSize)).lineSpacing(2).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true) }
}

/// 记在一段字上的标记：这是第几个网址 / 地址 / @
@available(macOS 15, *)
private struct TokenMark: TextAttribute { let id: Int; let kind: Int }

/// 自己画这段字：地址、@我 垫一个圆角的底（系统自带的底色是方角的，而且折行时会拖出一条）
@available(macOS 15, *)
private struct TokenPainter: TextRenderer {
    /// 每个标记在每一行里占的那一块（同一行里属于同一个标记的几段合成一块）
    static func boxes(_ line: Text.Layout.Line) -> [(mark: TokenMark, rect: CGRect)] {
        var out: [(mark: TokenMark, rect: CGRect)] = []
        for run in line {
            guard let m = run[TokenMark.self] else { continue }
            let r = run.typographicBounds.rect
            if let last = out.last, last.mark.id == m.id { out[out.count - 1].rect = last.rect.union(r) } else { out.append((m, r)) }
        }
        return out
    }
    func draw(layout: Text.Layout, in ctx: inout GraphicsContext) {
        for line in layout {
            for b in Self.boxes(line) where b.mark.kind == 1 || b.mark.kind == 2 {
                ctx.fill(Path(roundedRect: b.rect.insetBy(dx: 0, dy: 0.5), cornerRadius: 5), with: .color(Theme.accent.opacity(b.mark.kind == 1 ? 0.13 : 0.17)))
            }
            ctx.draw(line)
        }
    }
}

@available(macOS 15, *)
private struct TokenText: View {
    let tokens: [RichText.Token]
    let trailing: Text?
    let pickable: Bool
    @Environment(AppModel.self) private var app
    private struct Spot: Identifiable { let id: Int, token: Int, rect: CGRect }

    var body: some View {
        var t = Text(verbatim: "")
        for (i, tok) in tokens.enumerated() { let p = part(tok, i); t = Text("\(t)\(p)") }
        if let trailing { t = Text("\(t)\(trailing)") }
        return t.richBody(pickable).textRenderer(TokenPainter())
            // 网址、地址上各盖一个看不见的按钮：手形光标、悬停提示、朗读时能点都靠它；鼠标点它时由选字那边代劳（按住拖动是选字，见 TextPick）。
            // 不用系统自带的链接点击：在消息列表里它收不到鼠标；
            // 也不给整段字挂手势：那样双击回复就落不到表格上了
            .overlayPreferenceValue(Text.LayoutKey.self) { layouts in
                GeometryReader { geo in
                    ForEach(spots(layouts, geo)) { s in
                        Button { act(s.token) } label: { Color.clear.contentShape(.rect) }
                            .buttonStyle(.plain).pointerStyle(.link).frame(width: s.rect.width, height: s.rect.height).position(x: s.rect.midX, y: s.rect.midY)
                            .help(hint(s.token)).accessibilityLabel(hint(s.token))
                    }
                }
            }
    }
    private func spots(_ layouts: Text.LayoutKey.Value, _ geo: GeometryProxy) -> [Spot] {
        var out: [Spot] = []
        for l in layouts {
            let o = geo[l.origin]
            for line in l.layout { for b in TokenPainter.boxes(line) where b.mark.kind <= 1 { out.append(Spot(id: out.count, token: b.mark.id, rect: b.rect.offsetBy(dx: o.x, dy: o.y))) } }
        }
        return out
    }
    private func part(_ t: RichText.Token, _ i: Int) -> Text {
        switch t {
        case let .text(s): return Text(verbatim: s)
        case let .link(s, _): return Text(verbatim: s).foregroundStyle(Theme.accentInk).customAttribute(TokenMark(id: i, kind: 0))
        // 两头各垫一个不折行的窄空格，圆角底不贴着字
        case let .address(s): return Text(verbatim: "\u{202F}\(s)\u{202F}").font(.system(size: max(11, Theme.textSize - 1.5), design: .monospaced)).foregroundStyle(Theme.accentInk).customAttribute(TokenMark(id: i, kind: 1))
        case let .mention(s, me): return Text(verbatim: me ? "\u{202F}\(s)\u{202F}" : s).fontWeight(.medium).foregroundStyle(Theme.accentInk).customAttribute(TokenMark(id: i, kind: me ? 2 : 3))
        }
    }
    private func hint(_ i: Int) -> String {
        guard tokens.indices.contains(i) else { return "" }
        switch tokens[i] { case .address: return "点一下复制"; case let .link(_, url): return "在浏览器里打开 \(url.absoluteString)"; default: return "" }
    }
    private func act(_ i: Int) {
        if tokens.indices.contains(i) { RichText.act(tokens[i], app) }
    }
}
