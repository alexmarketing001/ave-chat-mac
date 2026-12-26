import SwiftUI
import AppKit
import ChatCore

/// 往上翻时浮在顶上的日期：看的是哪天。滚动时淡进来，停手两秒后淡出去。
/// 摆法照列表里的日期行：停在顶栏下面 8 点；下一天的日期行顶上来时把它往上推走，和原位那个叠着时原位那个先藏起来，看着就是同一个。
/// 位置跟着滚动直接改视图的坐标，不经过 SwiftUI，也不让列表重排；没在滚的时候什么都不留
@MainActor final class FloatingDay {
    nonisolated static let stay = 2.0, fade = 0.2, tall: CGFloat = 24
    /// 离顶栏、置顶条多远；日期行里胶囊上面空着多少（见 RowView）；两个胶囊挨着时留的缝
    static let off: CGFloat = 8, lead: CGFloat = 10, seam: CGFloat = 4
    /// 鼠标在它周围这么一圈里时不收
    static let halo = CGSize(width: 12, height: 6)

    private unowned let d: MessageTableDriver
    private let box = Box()
    /// 哪几行是日期行
    private var days: [Int]?
    private(set) var shown = false
    /// 现在写的是哪一行的日期；原位藏起来的是哪一行
    private(set) var label = ""
    private(set) var hidden: String?
    private var last: CFTimeInterval = 0
    private var pending = false

    init(_ d: MessageTableDriver) {
        self.d = d
        box.alphaValue = 0; box.isHidden = true
        box.onExit = { [weak self] in guard let self, self.shown else { return }; self.last = self.d.clock(); self.arm() }
    }

    /// 停在 line 的胶囊该画在哪。own：这一天的日期行里胶囊的上沿；next：下一天的。都是列表内容的坐标
    static func place(line: CGFloat, own: CGFloat, next: CGFloat?) -> (y: CGFloat, covers: Bool) {
        let y = next.map { min(line, $0 - tall - seam) } ?? line
        return (y, own + tall > y)
    }
    /// 浮着时在列表里露出来的那个框（测试、截图检查用），没露出来是 nil
    var frame: CGRect? { shown && !box.isHidden ? box.frame.insetBy(dx: Self.halo.width, dy: Self.halo.height) : nil }

    func rowsChanged() { days = nil }
    /// 滚动了一下（手滚的、滚过去的）
    func nudge() {
        last = d.clock()
        if !shown, layout() { show() }
        if shown { arm() }
    }
    /// 列表的位置变了：露着的时候跟着走
    func moved() { if shown, !layout() { hide(now: true) } }

    private func list() -> [Int] {
        if let days { return days }
        let l = d.rows.indices.filter { if case .day = d.rows[$0], ConversationLayout.gapHeight(d.rows[$0]) == nil { return true }; return false }
        days = l; return l
    }
    /// 放到该在的地方。回 false：最早那天的日期行还没滚到顶上，用不着它
    private func layout() -> Bool {
        let l = list(), b = d.scroll.contentView.bounds
        guard d.width > 0, !l.isEmpty, b.minY > 1 else { return false }
        // 头一行空白比顶栏多 4 点，见 ConversationPane 垫的那一行
        let line = b.minY + max(0, d.covered.top - 4) + Self.off
        func top(_ k: Int) -> CGFloat { d.table.rect(ofRow: l[k]).minY + Self.lead }
        var lo = 0, hi = l.count
        while lo < hi { let m = (lo + hi) / 2; if top(m) <= line { lo = m + 1 } else { hi = m } }
        guard lo > 0, case let .day(_, text) = d.rows[l[lo - 1]] else { return false }
        let p = Self.place(line: line, own: top(lo - 1), next: lo < l.count ? top(lo) : nil)
        if text != label { label = text; box.write(text) }
        if box.superview == nil { d.scroll.addSubview(box, positioned: .above, relativeTo: d.scroll.contentView) }
        let at = NSPoint(x: ((b.width - box.frame.width) / 2).rounded(), y: p.y - b.minY + d.scroll.contentView.frame.minY - Self.halo.height)
        if box.frame.origin != at { box.setFrameOrigin(at) }
        cover(p.covers ? d.rows[l[lo - 1]].id : nil)
        return true
    }
    /// 原位的那个藏起来 / 放出来
    private func cover(_ id: String?) {
        guard id != hidden else { return }
        let old = hidden; hidden = id
        for x in [old, id].compactMap({ $0 }) { if let i = list().first(where: { d.rows[$0].id == x }), let v = d.table.rowView(atRow: i, makeIfNecessary: false) { dress(v, i) } }
    }
    /// 行视图会被复用：每次摆上去都要核一遍
    func dress(_ v: NSView, _ i: Int) {
        let a: CGFloat = hidden != nil && d.rows.indices.contains(i) && d.rows[i].id == hidden ? 0 : 1
        if v.alphaValue != a { v.alphaValue = a }
    }

    private func show() { shown = true; box.isHidden = false; run(1) }
    private func hide(now: Bool = false) {
        guard shown else { return }
        shown = false
        // 原位那个跟着放回来
        let row = hidden.flatMap { id in list().first { d.rows[$0].id == id } }.flatMap { d.table.rowView(atRow: $0, makeIfNecessary: false) }
        hidden = nil
        if now { box.alphaValue = 0; box.isHidden = true; row?.alphaValue = 1; return }
        run(0); if let row { row.fade(to: 1, Self.fade) }
    }
    private func run(_ a: CGFloat) {
        box.fade(to: a, Self.fade)
        if a == 0 { DispatchQueue.main.asyncAfter(deadline: .now() + Self.fade) { [weak self] in MainActor.assumeIsolated { if let self, !self.shown { self.box.isHidden = true } } } }
    }
    /// 到点了看一眼：这期间又滚过就再等剩下的。收起以后不再有下一次
    private func arm(_ wait: Double = stay) {
        guard !pending else { return }
        pending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in MainActor.assumeIsolated { self?.check() } }
    }
    private func check() {
        pending = false
        guard shown else { return }
        let left = Self.stay - (d.clock() - last)
        if left > 0.01 { arm(left); return }
        // 鼠标正停在上面：等它离开再说
        if box.hovered() { return }
        hide()
    }

    /// 比胶囊大一圈的透明框：只用来知道鼠标在不在附近，点击照样落到下面的消息上
    private final class Box: NSView {
        var onExit: () -> Void = {}
        private var pill: NSHostingView<Pill>?
        private var area: NSTrackingArea?
        override var isFlipped: Bool { true }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        func write(_ s: String) {
            let h = pill ?? { let n = NSHostingView(rootView: Pill(text: s)); n.sizingOptions = []; addSubview(n); pill = n; setAccessibilityElement(false); return n }()
            h.rootView = Pill(text: s)
            // 和 Pill 里的字号、左右留白一致
            let w = ((s as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12)]).width + 24).rounded(.up)
            setFrameSize(NSSize(width: w + halo.width * 2, height: tall + halo.height * 2))
            h.frame = NSRect(x: halo.width, y: halo.height, width: w, height: tall)
        }
        /// 鼠标在不在这一圈里。在的话盯着它什么时候出去
        func hovered() -> Bool {
            guard let w = window, bounds.contains(convert(w.mouseLocationOutsideOfEventStream, from: nil)), NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0) == w.windowNumber else { return false }
            if let area { removeTrackingArea(area) }
            let a = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .assumeInside], owner: self); addTrackingArea(a); area = a
            return true
        }
        override func mouseExited(with e: NSEvent) { if let area { removeTrackingArea(area) }; area = nil; onExit() }
    }
}

extension NSView {
    /// 淡到这个透明度：值马上就是新的，图层上补一段从现在画着的样子过去的动画。
    /// 不用 animator()：窗口没人看着时它不往前走，值会一直停在旧的上
    func fade(to a: CGFloat, _ time: Double) {
        wantsLayer = true
        let from = layer?.presentation()?.opacity ?? Float(alphaValue)
        alphaValue = a
        let f = CABasicAnimation(keyPath: "opacity"); f.fromValue = from; f.toValue = a; f.duration = Motion.reduced ? Motion.Time.fade : time; f.timingFunction = .init(name: .easeOut)
        layer?.add(f, forKey: "ave.alpha")
    }
}
