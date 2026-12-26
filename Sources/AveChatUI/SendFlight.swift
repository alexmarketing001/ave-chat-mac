import AppKit
import ChatCore

/// 发送时文字从输入框飞进气泡。
/// 按下发送、草稿还没清掉的那一刻，输入框把字照原样拍下来（lift）；列表里那条新消息摆好以后，
/// 在窗口最上面盖一层：一块气泡底色从输入框的大小变到气泡的大小，字跟着走，到位以后露出真的那一行、自己淡掉。
/// 横着的（左右、宽）立刻走，竖着的（上下、高）晚一点点再弹过去，看着像从输入框里抽出来的。
/// 真的那一行一直在它该在的位置上，只是先不画出来：飞到一半点它、选它的字、滚动，都不受影响
@MainActor final class SendFlight {
    enum Pace {
        static let across = 0.185, wait = 0.07, stiffness: CGFloat = 272, damping: CGFloat = 33
        /// 底色和真的那一行交接、字换成气泡里折行的样子
        static let fade = 0.1, words = 0.08
        static let inset = CGSize(width: 9, height: 5)
        /// 竖着的弹簧走到看不出差别要多久（临界阻尼，不会弹过头）
        static let settle = 0.42
        static let land = wait + settle
        /// 拍下来以后这么久还没等到那条消息就不飞了；最多几行
        static let fresh = 0.6, lines = 6
    }
    /// 输入框里的字拍下来的样子。位置都是窗口坐标（左下角为原点）
    struct Source {
        var text: String, image: CGImage, words: CGRect, field: CGRect, lines: Int, at: CFTimeInterval
        weak var window: NSWindow?
    }
    /// 截图检查用：飞到这一刻（秒）定住不动
    static var held: Double?
    /// 刚拍的那一张。只留一张：等着的那条消息马上就到
    static var waiting: Source?

    /// 按下发送时调：text 是真正要发的那几个字（去掉了头尾的空白）。拍不了就什么都不留，照旧从下面升上来
    static func lift(_ tv: NSTextView?, _ text: String) {
        waiting = nil
        guard !Motion.reduced, let tv, let w = tv.window, let lm = tv.layoutManager, let tc = tv.textContainer, let scroll = tv.enclosingScrollView else { return }
        let chars = (tv.string as NSString).range(of: text)
        guard chars.length > 0 else { return }
        lm.ensureLayout(for: tc)
        let glyphs = lm.glyphRange(forCharacterRange: chars, actualCharacterRange: nil)
        var lines = 0
        lm.enumerateLineFragments(forGlyphRange: glyphs) { _, _, _, _, stop in lines += 1; if lines > Pace.lines { stop.pointee = true } }
        let box = lm.boundingRect(forGlyphRange: glyphs, in: tc), o = tv.textContainerOrigin, at = box.offsetBy(dx: o.x, dy: o.y)
        // 框里滚动着、有几行没露出来：拍到的不全
        guard lines <= Pace.lines, box.width > 0, box.height > 0, tv.visibleRect.insetBy(dx: -4, dy: -4).contains(at) else { return }
        var shot: CGImage?
        tv.effectiveAppearance.performAsCurrentDrawingAppearance {
            let img = NSImage(size: box.size, flipped: true) { _ in lm.drawGlyphs(forGlyphRange: glyphs, at: NSPoint(x: -box.minX, y: -box.minY)); return true }
            shot = img.cgImage(forProposedRect: nil, context: nil, hints: [.ctm: AffineTransform(scale: max(2, w.backingScaleFactor))])
        }
        guard let shot else { return }
        // 字框外面还有一圈才是输入框：左边 16，右边是表情按钮和让给发送键的那一格
        var f = scroll.convert(scroll.bounds, to: nil)
        f = CGRect(x: f.minX - 16, y: f.minY - 8, width: f.width + 16 + TuckKey.size + 6 + SendKey.gain, height: f.height + 16)
        waiting = Source(text: text, image: shot, words: tv.convert(at, to: nil), field: f, lines: lines, at: CACurrentMediaTime(), window: w)
    }

    // ---- 飞 ----
    typealias Stage = FlightDeck.Stage
    private final class One { var row: String; let view: Stage; var goal: CGRect; let land: CFTimeInterval; init(_ r: String, _ v: Stage, _ g: CGRect, _ t: CFTimeInterval) { row = r; view = v; goal = g; land = t } }
    private unowned let d: MessageTableDriver
    private var list: [One] = []
    /// 正飞着的是哪几行（测试、截图检查用）
    var rows: [String] { list.map(\.row) }
    var stages: [Stage] { list.map(\.view) }
    init(_ d: MessageTableDriver) { self.d = d }

    /// 这一行的气泡在窗口里的位置
    private func place(_ id: String) -> (index: Int, box: CGRect, frame: CGRect)? {
        guard let i = d.rows.lastIndex(where: { $0.id == id }), let b = d.bubble(d.rows[i]) else { return nil }
        let o = d.table.rect(ofRow: i).origin
        return (i, b, d.table.convert(b.offsetBy(dx: o.x, dy: o.y), to: nil))
    }
    /// 真的那一行先不画，等飞到了再露出来
    private func hold(_ one: One) -> RowMotion.Flight { .init(dy: 0, alpha: 0, start: one.land - Pace.fade, duration: Pace.fade) }

    /// 新的这一行就是刚才拍的那几个字：让它飞过去。回它该挂的动画；不合适飞的回 nil，照旧升上来
    func launch(_ id: String) -> RowMotion.Flight? {
        guard let s = Self.waiting else { return nil }
        Self.waiting = nil
        guard !Motion.reduced, CACurrentMediaTime() - s.at < Pace.fresh, let w = d.table.window, w === s.window, let deck = FlightDeck.Deck.of(w), d.canGlide(),
              let i = d.rows.lastIndex(where: { $0.id == id }), case let .outgoing(o, _, _) = d.rows[i], o.image == nil, o.text == s.text,
              let at = place(id), at.box.height < d.scroll.contentView.bounds.height, let words = d.picker.layout(d.rows[i])?.blocks.first, let pic = d.picture(i) else { return nil }
        // 气泡里的字和时间：只截里面那一块，气泡自己的边由飞着的底色来画
        let k = CGFloat(pic.width) / max(1, d.table.rect(ofRow: i).width), inner = at.box.insetBy(dx: Pace.inset.width, dy: Pace.inset.height)
        guard let look = pic.cropping(to: CGRect(x: inner.minX * k, y: inner.minY * k, width: inner.width * k, height: inner.height * k)) else { return nil }
        let v = deck.stage()
        let start = d.clock() + 0.01, one = One(id, v, at.frame, start + Pace.land); list.append(one)
        // 折行一样、没有网址和 @（气泡里它们有自己的颜色）：拍下来的字一路飞到底；不一样的，一起步就换成气泡里的样子
        let same = words.lines.count == s.lines && words.text.tokens.allSatisfy { if case .text = $0 { return true }; return false }
        let row = d.table.rect(ofRow: i).origin, corner = d.table.convert(CGPoint(x: row.x + words.frame.minX, y: row.y + words.frame.minY), to: nil)
        draw(s, look, to: v.convert(at.frame, from: nil), words: v.convert(corner, from: nil), same: same, in: v, start)
        if let t = Self.held, let l = v.layer { let now = CACurrentMediaTime(); l.speed = 0; l.timeOffset = now + t; return hold(one) }
        DispatchQueue.main.asyncAfter(deadline: .now() + Pace.land + 0.01) { [weak self, weak one] in MainActor.assumeIsolated { if let self, let one { self.finish(one) } } }
        return hold(one)
    }

    private func draw(_ s: Source, _ look: CGImage, to goal: CGRect, words: CGPoint, same: Bool, in v: Stage, _ start: CFTimeInterval) {
        guard let root = v.layer else { return }
        let from = v.convert(s.field, from: nil), text = v.convert(s.words, from: nil)
        let plate = CALayer(), face = CALayer(), ink = CALayer()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        // 都按左上角放：横着的、竖着的各走各的
        for l in [plate, face, ink] { l.anchorPoint = CGPoint(x: 0, y: 1) }
        v.effectiveAppearance.performAsCurrentDrawingAppearance { plate.backgroundColor = NSColor(RowStyle.mineFill).cgColor; plate.borderColor = NSColor(Theme.accent).withAlphaComponent(0.4).cgColor }
        plate.borderWidth = 0.5; plate.masksToBounds = true; plate.cornerCurve = .continuous; plate.cornerRadius = RowStyle.radius
        plate.position = CGPoint(x: goal.minX, y: goal.maxY); plate.bounds.size = goal.size
        let pad = Pace.inset
        face.contents = look; face.bounds.size = CGSize(width: goal.width - pad.width * 2, height: goal.height - pad.height * 2); face.position = CGPoint(x: pad.width, y: goal.height - pad.height); face.opacity = same ? 0 : 1
        // 输入框的字号是固定的 14，气泡里的跟着设置走
        let k = Theme.textSize / 14
        ink.contents = s.image; ink.bounds.size = text.size; ink.position = words; ink.transform = CATransform3DMakeScale(k, k, 1); ink.opacity = same ? 1 : 0
        plate.addSublayer(face); root.addSublayer(plate); root.addSublayer(ink)
        CATransaction.commit()
        let t = root.convertTime(start, from: nil)
        func add(_ l: CALayer, _ a: CABasicAnimation, _ path: String, _ x: Any, _ y: Any, _ wait: Double = 0) {
            a.keyPath = path; a.fromValue = x; a.toValue = y; a.beginTime = t + wait; a.fillMode = .backwards; l.add(a, forKey: "ave." + path)
        }
        func across() -> CABasicAnimation { let a = CABasicAnimation(); a.duration = Pace.across; a.timingFunction = .init(name: .easeInEaseOut); return a }
        func drop() -> CABasicAnimation { let a = CASpringAnimation(); a.mass = 1; a.stiffness = Pace.stiffness; a.damping = Pace.damping; a.duration = a.settlingDuration; return a }
        func fade(_ d: Double) -> CABasicAnimation { let a = CABasicAnimation(); a.duration = d; a.timingFunction = .init(name: .easeOut); return a }
        add(plate, across(), "position.x", from.minX, goal.minX); add(plate, across(), "bounds.size.width", from.width, goal.width)
        add(plate, drop(), "position.y", from.maxY, goal.maxY, Pace.wait); add(plate, drop(), "bounds.size.height", from.height, goal.height, Pace.wait)
        // 里面那张图按左上角贴着：框的高在变，它的位置跟着变
        add(face, drop(), "position.y", from.height - pad.height, goal.height - pad.height, Pace.wait)
        add(plate, across(), "cornerRadius", min(from.height / 2, ComposerBar.side / 2), RowStyle.radius); add(plate, fade(Pace.fade), "opacity", 0, 1)
        add(ink, across(), "position.x", text.minX, words.x); add(ink, drop(), "position.y", text.maxY, words.y, Pace.wait)
        if abs(k - 1) > 0.01 { add(ink, across(), "transform.scale", 1, k) }
        if !same { add(face, fade(Pace.words), "opacity", 0, 1); add(ink, fade(Pace.words), "opacity", 1, 0) }
    }

    /// 列表又变了（正式消息换上来、又发了一条、输入框变矮了）：位置挪了的跟着挪，和旧消息让位用同一条曲线；那一行没了就收掉
    func keep(_ next: [String: RowMotion.Flight], _ duration: Double, _ curve: RowMotion.Curve) -> [String: RowMotion.Flight] {
        guard !list.isEmpty else { return next }
        var next = next
        for one in list {
            guard let at = place(one.row) else { drop(one); continue }
            // 气泡变了大小（网址的卡片到了）：飞着的那个样子已经不对，就地淡掉，真的那一行马上露出来
            if abs(at.frame.width - one.goal.width) > 12 || abs(at.frame.height - one.goal.height) > 2 {
                next[one.row] = .init(dy: next[one.row]?.dy ?? 0, alpha: 0, start: d.clock() + 0.01, duration: Pace.fade * 1.5); finish(one); continue
            }
            // 自己的气泡靠右：右边对着右边。「正在发」换成对勾时会窄一两点
            let dx = at.frame.maxX - one.goal.maxX, dy = at.frame.maxY - one.goal.maxY
            one.goal = at.frame; next[one.row] = hold(one)
            guard abs(dx) > 0.5 || abs(dy) > 0.5, let l = one.view.layer else { continue }
            one.view.setFrameOrigin(NSPoint(x: one.view.frame.minX + dx, y: one.view.frame.minY + dy))
            let a = CABasicAnimation(keyPath: "transform.translation.y")
            a.fromValue = -dy; a.toValue = 0; a.isAdditive = true; a.duration = duration; a.timingFunction = RowMotion.timing(curve)
            l.add(a, forKey: nil)
        }
        return next
    }
    func rename(_ m: [String: String]) { for one in list { if let to = m[one.row] { one.row = to } } }
    /// 不飞了：真的那一行马上露出来（自己滚了、换了一页、列表收起来了）
    func cancel() {
        guard !list.isEmpty else { return }
        for one in list {
            d.rowFlights[one.row] = nil
            if let i = d.rows.lastIndex(where: { $0.id == one.row }) { RowMotion.clear(d.table.rowView(atRow: i, makeIfNecessary: false)?.layer) }
            one.view.removeFromSuperview()
        }
        list = []
    }
    private func drop(_ one: One) { one.view.removeFromSuperview(); list.removeAll { $0 === one } }
    /// 到了：真的那一行已经在底下露出来了，盖着的淡掉
    private func finish(_ one: One) {
        guard list.contains(where: { $0 === one }) else { return }
        list.removeAll { $0 === one }
        one.view.fade(to: 0, Pace.fade)
        let v = one.view; DispatchQueue.main.asyncAfter(deadline: .now() + Pace.fade) { MainActor.assumeIsolated { v.removeFromSuperview() } }
    }
}
