import AppKit
import ChatCore

/// 按住拖过几条消息，一口气选上。
/// 多选时在哪儿按下都行；平时只有按在空白处（气泡、头像以外）才算，按在正文上还是选字、双击选词、三击选整行。
/// 拖过 10 点才开始；整段照第一条来：它原来没选就都选上，选了就都去掉；往回拖，退出来的恢复成原来的样子。
/// 靠近上下两头时列表自己滚，松手就停，平时不留定时器
@MainActor final class DragPick {
    struct Hooks {
        /// 现在让不让拖（上面盖着别的层时不让）
        var can: () -> Bool = { false }
        var selecting: () -> Bool = { false }
        var picked: () -> Set<Int> = { [] }
        /// 这条能不能选
        var able: (ChatMessage) -> Bool = { _ in true }
        /// 改成选中这些；还没在多选就先进多选
        var set: (Set<Int>) -> Void = { _ in }
        /// 拖完了，最后停在哪条（接着按住 Shift 点就从它算）。空的 = 一条都没选上，退出多选
        var end: (Int?) -> Void = { _ in }
        /// 多选时点了一下
        var tap: (ChatMessage, _ shift: Bool) -> Void = { _, _ in }
    }
    static let slop: CGFloat = 10, edge: CGFloat = 40
    /// 贴着边时一格滚多少点
    static let pace: CGFloat = 15

    private struct Press { var row: String, at: NSPoint, clicks: Int, shift: Bool }
    var hooks = Hooks()
    private unowned let d: MessageTableDriver
    private var press: Press?
    /// 正拖着：从哪一行开始、开始时选着哪些
    private var from: String?, base: Set<Int> = [], fresh = false, last: Set<Int> = [], tail: Int?
    private var at = NSPoint.zero
    private var ticker: Timer?
    init(_ d: MessageTableDriver) { self.d = d }

    var pressing: Bool { press != nil }
    var dragging: Bool { from != nil }
    var scrolling: Bool { ticker != nil }

    /// run：从按下的那条起，按拖的方向排好的序号
    static func sweep(_ base: Set<Int>, _ run: [Int]) -> Set<Int> {
        guard let first = run.first else { return base }
        return base.contains(first) ? base.subtracting(run) : base.union(run)
    }
    /// 离上下两头多近、该往哪边滚多少。y、top、bottom 同一套坐标，朝下
    static func speed(_ y: CGFloat, top: CGFloat, bottom: CGFloat) -> CGFloat {
        guard bottom - top > edge * 3 else { return 0 }
        if y < top + edge { return -max(1, pace * min(1, (top + edge - y) / edge)) }
        if y > bottom - edge { return max(1, pace * min(1, (y - bottom + edge) / edge)) }
        return 0
    }

    // ---- 鼠标 ----
    /// 这一下归不归这里。只在左键按下时问：平时按在空白处要把那一行排一遍，才知道气泡有多宽
    func wants(_ e: NSEvent) -> Bool { !e.modifierFlags.contains(.control) && wants(e.locationInWindow) }
    func wants(_ p: NSPoint) -> Bool {
        guard hooks.can(), let (r, q) = d.row(under: p) else { return false }
        return hooks.selecting() || blank(r, q)
    }
    /// 行里的这一点是不是空白处
    private func blank(_ r: Row, _ p: CGPoint) -> Bool {
        let mine: Bool
        switch r {
        case .day, .unread, .tip: return ConversationLayout.gapHeight(r) == nil
        case .folded: return false
        case let .message(_, m, _, _, _): mine = m
        case .outgoing: mine = true
        }
        // 绝大多数时候一眼就看得出来：在气泡最宽也到不了的那一头
        let side = MessageTableDriver.side, most = RowStyle.bubbleWidth(row: max(0, d.width - side * 2)) + AlbumGrid.side / 8
        if mine, p.x < d.width - side - most { return true }
        if !mine, p.x > side + RowStyle.avatar + RowStyle.gap + most { return true }
        // 头像那一格
        if !mine, p.x < side + RowStyle.avatar + RowStyle.gap { return false }
        guard let b = d.bubble(r) else { return false }
        return !b.insetBy(dx: -BubbleShape.tailWidth, dy: -1).contains(p)
    }
    func down(_ p: NSPoint, clicks: Int, shift: Bool) -> Bool {
        guard wants(p), let r = d.row(under: p)?.0 else { press = nil; return false }
        press = Press(row: r.id, at: p, clicks: clicks, shift: shift); return true
    }
    func drag(_ p: NSPoint) {
        guard let s = press else { return }
        at = p
        if from == nil {
            guard hypot(p.x - s.at.x, p.y - s.at.y) > Self.slop else { return }
            fresh = !hooks.selecting(); base = fresh ? [] : hooks.picked(); last = base; from = s.row; tail = nil
        } else if !hooks.selecting(), !fresh || !last.isEmpty { stop(); return }
        follow(); pull()
    }
    func up(_ p: NSPoint) {
        guard let s = press else { return }
        if from != nil { let t = last.isEmpty && fresh ? nil : tail; let was = fresh && last.isEmpty; stop(); if t != nil || was { hooks.end(t) }; return }
        press = nil
        // 点一下：松手时还在同一行上才算，和普通按钮一样
        guard let r = d.row(under: p)?.0, r.id == s.row else { return }
        if hooks.selecting() { if case let .message(m, _, _, _, _) = r, hooks.able(m) { hooks.tap(m, s.shift) } }
        // 空白处的双击还是「回复这条」
        else if s.clicks == 2 { d.onDouble(r) }
    }
    /// 不拖了：监听、定时器都不留
    func stop() { press = nil; from = nil; ticker?.invalidate(); ticker = nil; base = []; last = []; tail = nil; fresh = false }

    /// 从开始那行到手指这行，改成该有的样子
    private func follow() {
        guard let from, let a = d.rows.firstIndex(where: { $0.id == from }) else { stop(); return }
        let q = d.table.convert(at, from: nil), b = d.scroll.contentView.bounds
        let y = min(max(q.y, b.minY + d.covered.top + 1), b.maxY - d.covered.bottom - 1)
        let hit = d.table.row(at: NSPoint(x: 1, y: y)), z = hit < 0 ? d.rows.count - 1 : min(hit, d.rows.count - 1)
        var run: [Int] = []
        for i in stride(from: a, through: z, by: a <= z ? 1 : -1) { if case let .message(m, _, _, _, _) = d.rows[i], hooks.able(m) { run.append(m.seq) } }
        let next = Self.sweep(base, run)
        if let l = run.last { tail = l }
        guard next != last || (fresh && !next.isEmpty && !hooks.selecting()) else { return }
        last = next; hooks.set(next)
    }
    private func pull() {
        let v = speed
        if v == 0 { ticker?.invalidate(); ticker = nil; return }
        guard ticker == nil else { return }
        let t = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(t, forMode: .common); ticker = t
    }
    private var speed: CGFloat {
        let b = d.scroll.contentView.bounds, y = d.table.convert(at, from: nil).y - b.minY
        return Self.speed(y, top: d.covered.top, bottom: b.height - d.covered.bottom)
    }
    func tick() {
        let v = speed
        guard from != nil, v != 0 else { ticker?.invalidate(); ticker = nil; return }
        d.pushed(by: v); follow()
    }
}
