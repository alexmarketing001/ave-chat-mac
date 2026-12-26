import SwiftUI
import AppKit
import ChatCore

/// 消息行自己用的尺寸、颜色、形状、排法
enum RowStyle {
    static let avatar: CGFloat = 34, gap: CGFloat = 8, radius: CGFloat = 16, tight: CGFloat = 6
    /// 气泡最宽占行宽的多少：行两边各让出 20，0.72 ≈ 内容区的 68%；窗口再宽也不超过 widthLimit
    static let widthFraction: CGFloat = 0.72, widthLimit: CGFloat = 560
    static func bubbleWidth(row: CGFloat) -> CGFloat { max(180, min(widthLimit, (row * widthFraction).rounded(.down))) }

    static func dyn(_ light: UInt32, _ dark: UInt32, _ la: Double = 1, _ da: Double = 1) -> Color {
        func ns(_ h: UInt32, _ a: Double) -> NSColor { NSColor(srgbRed: Double(h >> 16 & 255) / 255, green: Double(h >> 8 & 255) / 255, blue: Double(h & 255) / 255, alpha: a) }
        return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? ns(dark, da) : ns(light, la) })
    }
    /// 红包卡片：深浅色都是红底白字
    static let packet = dyn(0xe2463f, 0xc9423c), packetDeep = dyn(0xc8322d, 0xa8332f), gold = dyn(0xffd98a, 0xf2c873)
    /// 自己的气泡掺多少主色。浅色从 0.15 提到 0.26：0.15 时靛蓝算出来和聊天背景几乎同色（对比 1.02），只剩一圈细线能分辨
    static func mineMix(dark: Bool) -> (base: (CGFloat, CGFloat, CGFloat), k: CGFloat) { dark ? ((0x1a / 255, 0x1b / 255, 0x20 / 255), 0.34) : ((1, 1, 1), 0.26) }
    /// 自己的气泡：卡片底色里掺一点主色。先调好一个颜色，画的时候只铺一层
    nonisolated(unsafe) private static var mineFills: [String: Color] = [:]   // 只在主线程上用
    static var mineFill: Color {
        let name = Theme.accentName
        if let c = mineFills[name] { return c }
        let accent = NSColor(Theme.accentColor(name))
        let c = Color(nsColor: NSColor(name: nil) { look in
            let dark = look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            var a = NSColor.gray
            look.performAsCurrentDrawingAppearance { a = accent.usingColorSpace(.sRGB) ?? .gray }
            let (base, k) = mineMix(dark: dark)
            return NSColor(srgbRed: base.0 + (a.redComponent - base.0) * k, green: base.1 + (a.greenComponent - base.1) * k, blue: base.2 + (a.blueComponent - base.2) * k, alpha: 1)
        })
        mineFills[name] = c; return c
    }
    /// 压在图片上的小字底
    static let onMedia = Color.black.opacity(0.48)
    static func tone(_ t: Tone) -> (ink: Color, fill: Color) {
        switch t {
        case .good: return (Theme.good, Theme.good.opacity(0.14))
        case .warn: return (Theme.warn, Theme.warnSoft)
        case .crit: return (Theme.crit, Theme.crit.opacity(0.13))
        case .accent: return (Theme.accentInk, Theme.accentSoft)
        case .plain: return (Theme.muted, Theme.chip)
        }
    }
    /// 图片按消息里带的宽高先占好位置（只缩不放）；没带宽高的给一个固定的框
    static func fit(_ w: Double, _ h: Double, maxWidth: CGFloat, maxHeight: CGFloat, fallback: CGSize = CGSize(width: 200, height: 140)) -> CGSize {
        guard w > 0, h > 0 else { return fallback }
        let k = min(1, maxWidth / w, maxHeight / h)
        return CGSize(width: max(48, (w * k).rounded()), height: max(48, (h * k).rounded()))
    }
}

/// 名字按账号上色：同一个人永远同一种颜色。浅色、深色各一套，都压得住气泡底色（测试里算了对比度）
enum NameColor {
    static let palette: [(light: UInt32, dark: UInt32)] = [
        (0xc4352b, 0xff8b80), (0xb5560f, 0xffa55c), (0x8a6600, 0xe8c04a), (0x23802a, 0x7ed67e),
        (0x0f7f8c, 0x5fd0de), (0x1a6fc4, 0x6cb8ff), (0x7a48d0, 0xb79cff), (0xc22f72, 0xff8cbc),
    ]
    private static let colors = palette.map { RowStyle.dyn($0.light, $0.dark) }
    /// 不用系统自带的哈希：那个每次启动都不一样
    static func index(_ uid: String) -> Int {
        var x: UInt32 = 2_166_136_261
        for u in uid.unicodeScalars { x ^= u.value; x = x &* 16_777_619 }
        return Int(x % UInt32(palette.count))
    }
    static func of(_ uid: String) -> Color { colors[index(uid)] }
}

/// 只有 1–3 个表情符号的消息放大显示
enum BigEmoji {
    private static func isEmoji(_ c: Character) -> Bool {
        guard let f = c.unicodeScalars.first else { return false }
        // 数字、# 这些在标准里也算「表情」，要带了变体符号或者组合起来才真的是
        return f.properties.isEmojiPresentation || (f.properties.isEmoji && (c.unicodeScalars.count > 1 || f.value > 0x238C))
    }
    /// 是的话回有几个，不是回 nil
    static func count(_ s: String) -> Int? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.count <= 3, t.allSatisfy(isEmoji) else { return nil }
        return t.count
    }
    static func size(_ n: Int) -> CGFloat { n == 1 ? 52 : n == 2 ? 44 : 38 }
}

/// 气泡的轮廓：四个角各自的圆角 + 可选的小尾巴（一组里最后一条才有）
struct BubbleShape: InsettableShape {
    enum Tail: Equatable { case none, left, right }
    var tail = Tail.none
    var tl = RowStyle.radius, tr = RowStyle.radius, bl = RowStyle.radius, br = RowStyle.radius
    var inset: CGFloat = 0
    static let tailWidth: CGFloat = 6, tailHeight: CGFloat = 13

    /// mine：自己的在右边。joined：上面接着同一个人的。end：这一组的最后一条
    init(mine: Bool, joined: Bool, end: Bool, tail: Bool = true) {
        let top = joined ? RowStyle.tight : RowStyle.radius, bottom = end ? RowStyle.radius : RowStyle.tight
        if mine { tr = top; br = bottom } else { tl = top; bl = bottom }
        if end, tail { self.tail = mine ? .right : .left }
    }
    func inset(by amount: CGFloat) -> BubbleShape { var s = self; s.inset += amount; return s }
    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset), k = min(r.width, r.height) / 2
        let tl = min(tl, k), tr = min(tr, k), bl = min(bl, k), br = min(br, k), th = min(Self.tailHeight, r.height / 2)
        var p = Path()
        p.move(to: CGPoint(x: r.minX + tl, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - tr, y: r.minY))
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.minY), tangent2End: CGPoint(x: r.maxX, y: r.minY + tr), radius: tr)
        if tail == .right {
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - th))
            p.addQuadCurve(to: CGPoint(x: r.maxX + Self.tailWidth, y: r.maxY), control: CGPoint(x: r.maxX, y: r.maxY - 1))
        } else {
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - br))
            p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.maxX - br, y: r.maxY), radius: br)
        }
        if tail == .left {
            p.addLine(to: CGPoint(x: r.minX - Self.tailWidth, y: r.maxY))
            p.addQuadCurve(to: CGPoint(x: r.minX, y: r.maxY - th), control: CGPoint(x: r.minX, y: r.maxY - 1))
        } else {
            p.addLine(to: CGPoint(x: r.minX + bl, y: r.maxY))
            p.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.maxY - bl), radius: bl)
        }
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + tl))
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.minX + tl, y: r.minY), radius: tl)
        p.closeSubpath()
        return p
    }
}

/// 问一行的气泡画在哪（见 MessageTableDriver.bubble）：x 从内容区左边算起，y 从气泡顶上算起
final class BubbleSpy { var at: CGRect? }

/// 一行消息怎么摆：第一个子视图是内容（气泡），靠左或靠右，最宽不超过 bubbleWidth；第二个（可以没有）是头像，贴在内容左边的底下。
/// 宽度只看整行有多宽，不看旁边多了什么（头像）；多选的勾是盖上去的，不占这里的位置：这样进出多选时文字不会重新折行，行高不变
struct RowAlign: Layout {
    /// 平时是空的；只有在屏幕外照排一遍问位置的那一小下才有
    nonisolated(unsafe) static var spy: BubbleSpy?   // 只在主线程上用
    var trailing: Bool
    /// 靠左时头像那一格的宽：内容从它右边开始，不管这一行画不画头像
    var inset: CGFloat = 0
    private func offer(_ w: CGFloat) -> ProposedViewSize { ProposedViewSize(width: RowStyle.bubbleWidth(row: w), height: nil) }
    private func width(_ p: ProposedViewSize) -> CGFloat { let w = p.width ?? 640; return w.isFinite ? w : 640 }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = width(proposal)
        return CGSize(width: w, height: subviews.first?.sizeThatFits(offer(w)).height ?? 0)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let v = subviews.first else { return }
        let size = v.sizeThatFits(offer(b.width))
        if let spy = Self.spy { spy.at = CGRect(x: trailing ? b.width - size.width : inset, y: 0, width: size.width, height: size.height) }
        v.place(at: CGPoint(x: trailing ? b.maxX - size.width : b.minX + inset, y: b.maxY), anchor: .bottomLeading, proposal: offer(b.width))
        if subviews.count > 1 { subviews[1].place(at: CGPoint(x: b.minX, y: b.maxY), anchor: .bottomLeading, proposal: .unspecified) }
    }
}

/// 一排排不下就折到下一行（表情回应、标签）
struct Flow: Layout {
    var spacing: CGFloat = 5
    private func arrange(_ subviews: Subviews, width: CGFloat) -> (size: CGSize, at: [CGPoint]) {
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0, at: [CGPoint] = []
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width { x = 0; y += line + spacing; line = 0 }
            at.append(CGPoint(x: x, y: y)); x += s.width + spacing; line = max(line, s.height); widest = max(widest, x - spacing)
        }
        return (CGSize(width: widest, height: y + line), at)
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { arrange(subviews, width: proposal.width ?? .infinity).size }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let a = arrange(subviews, width: b.width)
        for (v, p) in zip(subviews, a.at) { v.place(at: CGPoint(x: b.minX + p.x, y: b.minY + p.y), anchor: .topLeading, proposal: .unspecified) }
    }
}

/// 发送中的小钟：一个圈两根针，长的 1 秒一圈、短的 6 秒一圈，由图层自己转，不用整行跟着重算。
/// 停 1 秒才开始：发得快时看不到它动，动起来就是真的在等
struct SendClock: NSViewRepresentable {
    static let wait = 1.0, minute = 1.0, hour = 6.0, line: CGFloat = 1.1
    let color: Color
    func makeNSView(context: Context) -> V { let v = V(); v.ink = NSColor(color); return v }
    func updateNSView(_ v: V, context: Context) { v.ink = NSColor(color) }
    @MainActor final class V: NSView {
        static let key = "ave.tick"
        let ring = CAShapeLayer(), long = CAShapeLayer(), short = CAShapeLayer()
        var ink = NSColor.gray { didSet { if ink != oldValue { needsDisplay = true } } }
        override var isFlipped: Bool { true }
        override var wantsUpdateLayer: Bool { true }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        init() {
            super.init(frame: .zero); wantsLayer = true; setAccessibilityElement(false)
            for x in [ring, long, short] { x.fillColor = nil; x.lineWidth = SendClock.line; x.lineCap = .round; layer?.addSublayer(x) }
        }
        required init?(coder: NSCoder) { fatalError() }
        /// 颜色跟着深浅色变，所以在画的时候才定
        override func updateLayer() {
            CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
            effectiveAppearance.performAsCurrentDrawingAppearance { for x in [ring, long, short] { x.strokeColor = ink.cgColor } }
        }
        override func layout() {
            super.layout()
            CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
            let d = min(bounds.width, bounds.height) - SendClock.line, r = d / 2, c = CGPoint(x: bounds.midX, y: bounds.midY)
            guard r > 1 else { return }
            ring.frame = bounds; ring.path = CGPath(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: d, height: d), transform: nil)
            // 针绕着自己那一层的正中转：层以圆心为中心，从 12 点、3 点的样子开始
            func hand(_ l: CAShapeLayer, _ to: CGPoint) { l.bounds = CGRect(x: 0, y: 0, width: d, height: d); l.position = c; let p = CGMutablePath(); p.move(to: CGPoint(x: r, y: r)); p.addLine(to: CGPoint(x: r + to.x, y: r + to.y)); l.path = p }
            hand(long, CGPoint(x: 0, y: -r * 0.62)); hand(short, CGPoint(x: r * 0.46, y: 0))
        }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); turn() }
        private func turn() {
            guard window != nil, !Motion.reduced else { long.removeAnimation(forKey: Self.key); short.removeAnimation(forKey: Self.key); return }
            for (l, lap) in [(long, SendClock.minute), (short, SendClock.hour)] where l.animation(forKey: Self.key) == nil {
                let a = CABasicAnimation(keyPath: "transform.rotation.z"); a.fromValue = 0; a.toValue = Double.pi * 2; a.duration = lap; a.repeatCount = .infinity
                a.beginTime = l.convertTime(CACurrentMediaTime(), from: nil) + SendClock.wait
                l.add(a, forKey: Self.key)
            }
        }
    }
}

/// 时间（自己的消息后面带一个小对勾）。画在气泡右下角，或者压在图片上
struct Stamp: View {
    let time: String
    var mine = false
    /// 压在图片上：白字加深色底
    var onMedia = false
    /// 顶替对勾的图标（发送中的小钟、失败的感叹号）
    var icon: String? = nil
    static let clock = "clock"
    var tint: Color? = nil
    /// 指定字的颜色（红包这种深色底上用白字）
    var color: Color? = nil
    var body: some View {
        HStack(spacing: 3) {
            Text(time).font(.system(size: 11).monospacedDigit())
            if let icon {
                let mark = Image(systemName: icon).font(.system(size: 9.5, weight: .semibold))
                // 会转的小钟占的地方照原来的图标，时间不挪位
                if icon == Self.clock { mark.hidden().overlay { SendClock(color: tint ?? ink) } }
                // 压在图片上的底一直是深的：红色、橙色用深色模式那一档，才看得清
                else if onMedia { mark.foregroundStyle(tint ?? ink).environment(\.colorScheme, .dark) }
                else { mark.foregroundStyle(tint ?? ink) }
            }
            else if mine { Image(systemName: "checkmark").font(.system(size: 8.5, weight: .bold)) }
        }
        .foregroundStyle(ink).fixedSize()
        .padding(.horizontal, onMedia ? 6 : 0).frame(height: onMedia ? 18 : 13)
        .background(onMedia ? RowStyle.onMedia : .clear, in: .capsule)
        .accessibilityHidden(true)
    }
    private var ink: Color { color ?? (onMedia ? .white : mine ? Theme.accentInk.opacity(0.72) : Theme.faint) }

    /// 气泡右下角的时间：就一段字（自己的后面带一个小对勾）。每条消息都有，所以不套别的
    static func text(_ time: String, mine: Bool) -> Text {
        let t = Text(time).font(.system(size: 11).monospacedDigit())
        return mine ? t + Text("\u{2009}") + Text(Image(systemName: "checkmark")).font(.system(size: 8.5, weight: .bold)) : t
    }
    /// 接在正文最后的一段看不见的字：给右下角的时间留位置。最后一行放得下就同一行，放不下自己折到下一行
    static func roomString(_ time: String, mine: Bool) -> String { " \u{00A0}\u{00A0}" + time + (mine ? "\u{00A0}\u{00A0}\u{00A0}\u{00A0}" : "") }
    static func room(_ time: String, mine: Bool) -> Text {
        // 前面一个普通空格（能在这里折行），后面是不折行的空格
        Text(roomString(time, mine: mine)).font(.system(size: 11).monospacedDigit()).foregroundStyle(.clear)
    }
}

/// 一组连发的最后一条是哪几行。行自己不知道下一行是谁（Row.message 里只有「上面接不接」），
/// 所以这里照消息列表那一页的算法再排一遍、记住结果；数据没变就不重算
@MainActor final class RowGroups {
    static let shared = RowGroups()
    private var chat = ""
    private var messages: [ChatMessage] = []
    private var outgoing: [Outgoing] = []
    private var hidden: Set<Int> = []
    private var unread: [Int] = []
    private var me = ""
    private var govern = false
    private var ends: Set<String> = []
    private var list: [Row] = []
    /// 算的时候是哪天：过了零点，日期行的「今天 / 昨天」要重算
    private var day = 0
    /// 正文里有 @ 的消息：认不认得出昵称会影响折行
    private var naming: Set<Int> = []
    /// 有有效期的卡片（序号 → 到期时刻，毫秒）：过期后会多出「已失效」
    private var expiring: [Int: Double] = [:]
    /// 下面可能接预览卡片的消息 → 可以预览什么。存的是候选：现在轮到哪个要看取到了什么，由 PreviewStore 定
    private var targets: [Int: [PreviewTarget]] = [:]
    /// 引用的是图片、视频的：会话 → 原消息的序号 → 小图的地址。放在这里先找好：引用块自己去会话里翻的话，每一行都会订阅整个会话。
    /// 按会话分开放：预览别的会话时也会来重排，不能把正开着的这个换掉
    private var pictures: [String: [Int: String]] = [:]
    /// 被刷屏折叠收起来的消息 → 它前面还画着的那一条（同一段话的第一条）
    private var stand: [Int: Int] = [:]

    /// 消息按序号排着，对半找：几千条的群里引用很多时，一条条翻太慢
    private func findPictures(_ c: Conversation, _ app: AppModel) {
        var out: [Int: String] = [:], asked = Set<Int>()
        for q in c.messages.lazy.compactMap(\.quote) + c.outgoing.compactMap(\.quote) where !q.recalled && asked.insert(q.seq).inserted {
            var a = 0, b = c.messages.count
            while a < b { let m = (a + b) / 2; if c.messages[m].seq < q.seq { a = m + 1 } else { b = m } }
            guard a < c.messages.count, c.messages[a].seq == q.seq, let p = QuoteBar.picture(q, in: [c.messages[a]]).flatMap({ app.store.mediaPath($0) }) else { continue }
            out[q.seq] = p
        }
        if pictures.count > 40 { pictures = [:] }
        pictures[chat] = out.isEmpty ? nil : out
    }
    /// 两个数组是不是同一块存储：我们手里留着一份，数据层一改就得另起一块，所以地址一样 = 内容一样
    private static func same(_ a: [ChatMessage], _ b: [ChatMessage]) -> Bool {
        a.count == b.count && a.withUnsafeBufferPointer { x in b.withUnsafeBufferPointer { y in x.baseAddress == y.baseAddress } }
    }
    /// 聊天区要画的行，和每一组的最后一条（头像、气泡的小尾巴只画在它上面）
    func rows(_ chat: String, app: AppModel) -> (rows: [Row], ends: Set<String>) { refresh(chat, app); return (list, ends) }
    /// 这个会话里有没有「高度还看行外东西」的消息；没有的话 outside 一律是 0，不用逐行问
    var hasOutside: Bool { !naming.isEmpty || !expiring.isEmpty || pictures[chat] != nil }
    /// 不在行内容里、却会让这一行变高变矮的东西，合成一个数：变了就要重新量。先调过 rows 再用
    func outside(_ seq: Int, names: Int, now: Double) -> Int {
        (naming.contains(seq) ? names &* 2 &+ 1 : 0) &* 2 &+ (expiring[seq].map { $0 < now } == true ? 1 : 0)
    }
    /// 引用块里的小图。没有原消息、已经撤回、引用的不是图的回 nil
    func picture(_ q: Quote, chat: String) -> String? { q.recalled ? nil : pictures[chat]?[q.seq] }
    /// 引用块带不带小图，也合进那个数里：原消息晚到（往上翻才取到）时，这一行要重画、重新量
    func outside(quoting q: Quote?) -> Int { q.flatMap { picture($0, chat: chat) } == nil ? 0 : 1 << 40 }
    /// 这条消息下面可以预览什么。先调过 rows 再用
    func targets(_ seq: Int) -> [PreviewTarget] { targets[seq] ?? [] }
    /// 要跳到某条消息时用：它要是被折叠收起来了，列表里没有它那一行，就跳到同一段话还画着的那一条
    func shown(_ seq: Int, chat: String, app: AppModel) -> Int { refresh(chat, app); return stand[seq] ?? seq }
    private func refresh(_ chat: String, _ app: AppModel) {
        var c = app.store.conversations[chat] ?? Conversation()
        // 摆着很早以前的一段时，正在发的、没发出去的不排在它下面
        if c.aside { c.outgoing = [] }
        let hide = app.local.data.hiddenMessages[chat] ?? [], me = app.store.me, govern = app.store.govern
        let mark = c.unreadAfter.map { [$0, c.unreadUpTo] } ?? []
        let today = Int(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970)
        if chat != self.chat || today != day || me != self.me || govern != self.govern || hide != hidden || mark != unread || c.outgoing != outgoing || !Self.same(c.messages, messages) {
            day = today; self.chat = chat; self.me = me; self.govern = govern; hidden = hide; unread = mark; outgoing = c.outgoing; messages = c.messages
            let shown = hide.isEmpty ? c.messages : c.messages.filter { !hide.contains($0.seq) }
            let rows = Timeline().rows(shown, outgoing: c.outgoing, me: me, unread: c.unreadAfter.map { ($0, c.unreadUpTo) }, govern: govern)
            list = rows; ends = Timeline.groupEnds(rows); stand = [:]; naming = []; expiring = [:]; targets = [:]
            for m in shown {
                if m.atAll || !m.atIDs.isEmpty || m.plainText.contains("@") { naming.insert(m.seq) }
                let t = PreviewPick.targets(m); if !t.isEmpty { targets[m.seq] = t }
                for case let .template(t) in m.pieces where t.expiresAt > 0 { expiring[m.seq] = t.expiresAt }
            }
            findPictures(c, app)
            var last = 0
            for r in rows {
                if case let .message(m, _, _, _) = r { last = m.seq } else if case let .folded(_, ms, _) = r, last > 0 { for m in ms { stand[m.seq] = last } }
            }
        }
    }
}

/// 这个视图在的时候截住按键：盖在窗口上的层（看大图、合并转发的面板）用。
/// 不靠系统的快捷键：输入框多半还拿着焦点，Esc、方向键会先被它接走。handle 回 true = 这个键归我，别人不用管了
struct KeyCatcher: NSViewRepresentable {
    let handle: (NSEvent) -> Bool
    @MainActor final class Holder { var monitor: Any?; var handle: (NSEvent) -> Bool = { _ in false } }
    func makeCoordinator() -> Holder { Holder() }
    func makeNSView(context: Context) -> NSView {
        let h = context.coordinator
        h.handle = handle
        h.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak h] e in MainActor.assumeIsolated { Self.take(e) { h?.handle($0) ?? false } } ? nil : e }
        return NSView()
    }
    /// 回 true = 这次按键不再往下传。几处按键监听谁先被叫到不固定，所以用 MenuCenter.handledKey 当公共记号，先查后写：
    /// 同一次按键别的层已经处理过了，这里就不再处理（Esc 直接吞掉：一次 Esc 只收一层）；自己处理了就记上，别的层也不会再收一层
    static func take(_ e: NSEvent, _ handle: (NSEvent) -> Bool) -> Bool {
        if e.timestamp == MenuCenter.shared.handledKey { return e.keyCode == 53 }
        guard handle(e) else { return false }
        MenuCenter.shared.handledKey = e.timestamp; return true
    }
    func updateNSView(_ v: NSView, context: Context) { context.coordinator.handle = handle }
    static func dismantleNSView(_ v: NSView, coordinator: Holder) { if let m = coordinator.monitor { NSEvent.removeMonitor(m) }; coordinator.monitor = nil }
}

/// 消息行旁边的小头像：裁好的圆图、配好的颜色都记着，滚动时不重做
@MainActor enum RowAvatar {
    static let scale: CGFloat = 2
    private final class Shot { let image: CGImage; init(_ i: CGImage) { image = i } }
    private static let shots: NSCache<NSString, Shot> = { let c = NSCache<NSString, Shot>(); c.countLimit = 600; return c }()
    private static var tints: [String: (bg: Color, ink: Color)] = [:]
    /// 把头像缩到要画的大小、裁成圆的（居中铺满）。画的时候就是一张现成的小图
    static func round(_ img: NSImage, key: String) -> CGImage? {
        if let hit = shots.object(forKey: key as NSString) { return hit.image }
        let px = Int(RowStyle.avatar * scale)
        guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil), cg.width > 0, cg.height > 0,
              let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let side = CGFloat(px), w = CGFloat(cg.width), h = CGFloat(cg.height), k = max(side / w, side / h)
        ctx.interpolationQuality = .high
        ctx.addEllipse(in: CGRect(x: 0, y: 0, width: side, height: side)); ctx.clip()
        ctx.draw(cg, in: CGRect(x: (side - w * k) / 2, y: (side - h * k) / 2, width: w * k, height: h * k))
        guard let out = ctx.makeImage() else { return nil }
        shots.setObject(Shot(out), forKey: key as NSString); return out
    }
    static func colors(_ key: String) -> (bg: Color, ink: Color) {
        if let c = tints[key] { return c }
        if tints.count > 2000 { tints = [:] }
        let c = Theme.avatar(key); tints[key] = c; return c
    }
    /// 没有头像图时写的那个字：名字里第一个字母或数字
    static func letter(_ name: String) -> String { name.first { $0.isLetter || $0.isNumber }.map { String($0).uppercased() } ?? "?" }
}
