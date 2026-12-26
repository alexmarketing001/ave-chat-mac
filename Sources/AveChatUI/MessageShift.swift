import AppKit
import ChatCore

// 消息列表里「行变了、别的行让位」和「滚过去」两件事。末尾来新消息的那段动画另有一套，在 MessageMotion。
//
// 让位的做法：改之前记下看得见的每一行画在屏幕上哪，表格一步改到位，再给每一行的图层加一段「从原来的地方走到现在」的位移。
// 删掉的行留一张图在原处淡出，变高的行用遮罩从旧高露到新高。滚动位置、行高从来不等动画，中途再变一次就从屏幕上此刻的位置接着走。

/// 从现在的行变成另一份，要去掉哪几行（按旧的数）、加哪几行、重画哪几行（按新的数）
struct RowSteps: Equatable {
    var removed = IndexSet(), added = IndexSet(), changed = IndexSet()
    /// 一下变了很多行（改昵称、打开预览）、加减很多行（往上取了一页）：一行行改反而比整个重画慢
    static let changeMost = 30, moveMost = 40

    /// 回 nil：前后的次序对不上，或者变得太多，只能整个重画。
    /// renamed：发出去的那条换成了正式消息，旧 id → 新 id；touched：内容没变、但附带的数变了的行
    static func make(from old: [Row], to new: [Row], renamed: [String: String] = [:], touched: (String) -> Bool = { _ in false }) -> RowSteps? {
        let n = old.count, m = new.count, most = min(n, m)
        // 从空的变成有：整个摆一遍最省事
        guard n > 0 else { return m == 0 ? RowSteps() : nil }
        // 头尾一样的先去掉：几千条的群绝大多数时候只动末尾几条
        var a = 0, b = 0
        while a < most, old[a] == new[a] { a += 1 }
        while b < most - a, old[n - 1 - b] == new[m - 1 - b] { b += 1 }
        func key(_ r: Row) -> String { let id = r.id; return renamed[id] ?? id }
        let was = Set(old[a..<(n - b)].map(key)), now = Set(new[a..<(m - b)].map(\.id))
        var s = RowSteps(), i = a, j = a
        /// 上面那条要重画：画不画小尾巴、头像看的是它下面那条
        func above(_ j: Int) { if j > 0, j - 1 < m { if case .day = new[j - 1] { return }; s.changed.insert(j - 1) } }
        while i < n - b || j < m - b {
            if i < n - b, !now.contains(key(old[i])) { s.removed.insert(i); above(j); i += 1; continue }
            guard j < m - b else { return nil }
            if !was.contains(new[j].id) { s.added.insert(j); above(j); j += 1; continue }
            guard i < n - b, key(old[i]) == new[j].id else { return nil }
            if old[i] != new[j] { s.changed.insert(j); above(j) }
            i += 1; j += 1
            if s.removed.count + s.added.count > moveMost { return nil }
        }
        for k in 0..<m where touched(new[k].id) && !s.added.contains(k) { s.changed.insert(k); above(k) }
        // 上面那条正好是新加的：反正要画，不用再算一遍
        s.changed.subtract(s.added)
        return s.changed.count > changeMost || s.removed.count + s.added.count > moveMost ? nil : s
    }
}

/// 一行从多高露到多高
struct RowGrow {
    var from: CGFloat, to: CGFloat, start: CFTimeInterval, duration: Double
    func over(_ now: CFTimeInterval) -> Bool { now >= start + duration }
    func height(_ now: CFTimeInterval) -> CGFloat { from + (to - from) * RowMotion.eased((now - start) / duration, RowMotion.settling) }
    @MainActor func attach(to v: NSView) {
        v.wantsLayer = true
        guard let l = v.layer else { return }
        let m = CALayer(); m.name = RowMotion.growKey; m.backgroundColor = .black
        // 从上往下露：行视图是从上往下排的，图层的 0 在上面；万一不是，就从另一头算
        let down = v.isFlipped || l.contentsAreFlipped()
        // 左右多留一截：闪一下的底色、选中的底色会画到行外面
        m.anchorPoint = CGPoint(x: 0, y: down ? 0 : 1); m.position = CGPoint(x: -40, y: down ? 0 : to); m.bounds = CGRect(x: 0, y: 0, width: v.bounds.width + 80, height: to)
        let a = CABasicAnimation(keyPath: "bounds.size.height")
        a.fromValue = from; a.toValue = to; a.duration = duration; a.timingFunction = RowMotion.timing(RowMotion.settling)
        a.beginTime = l.convertTime(start, from: nil); a.fillMode = .backwards
        l.mask = m; m.add(a, forKey: RowMotion.growKey)
    }
}

/// 删掉的那一行留下的一张图：不接鼠标，读屏也看不见
private final class GhostRow: NSView {
    init(_ img: CGImage, frame: NSRect) {
        super.init(frame: frame); wantsLayer = true; layerContentsRedrawPolicy = .never
        layer?.contents = img; layer?.contentsGravity = .resize; layer?.zPosition = -1
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
}

/// 正在滚过去的一段。终点每一格都重新问：半路上卡片到了、上面的行变高，终点跟着挪，不会停错地方
struct Glide {
    enum Goal: Equatable { case row(String), end, at(CGFloat) }
    var goal: Goal, rest: CGFloat, start: CFTimeInterval, duration: Double
    func left(_ now: CFTimeInterval) -> CGFloat { rest * (1 - RowMotion.eased((now - start) / duration, RowMotion.gliding)) }
    func over(_ now: CFTimeInterval) -> Bool { now >= start + duration }
}

extension MessageTableDriver {
    // ---- 让位 ----
    struct Spot: Equatable { var y: CGFloat, height: CGFloat, alpha = 1.0 }
    /// 改之前：看得见的（上下各多一屏）每一行画在屏幕上哪、多高，和要删掉的那几行的样子
    struct Shift { var spots: [String: Spot], known: Set<String>, gone: [(id: String, image: CGImage, frame: NSRect, alpha: Double)] }

    /// 这次改动该不该动、现在各在哪。回 nil 时把正在走的也停掉，直接到位
    func shiftBefore(_ new: [Row], _ renamed: [String: String], leaving: Bool) -> Shift? {
        let t = clock()
        func still() -> Shift? { stopMotion(); return nil }
        if born == nil, width > 0, !new.isEmpty { born = t }
        // 刚打开的那一下、马上要滚走的、正滚着的都不动
        guard width > 0, !Motion.reduced, !leaving, flight == nil, let b = born, t - b > Self.settleIn, table.window != nil, !rows.isEmpty else { return still() }
        // 往上取到了更早的：看着的那条本来就不动，上面多出来的不用走
        if let a = rows.lazy.compactMap(seq).first, let z = new.lazy.compactMap(seq).first, z < a { return still() }
        let now = Set(new.map(\.id))
        // 末尾一下来了很多条：逐条让位看不清，直接到位
        let was = Set(rows.map { renamed[$0.id] ?? $0.id })
        var tail = 0
        for r in new.reversed() where ConversationLayout.gapHeight(r) == nil { if was.contains(r.id) { break }; tail += 1; if tail > RowMotion.most { return still() } }

        rename(renamed)
        // 正拉过头弹着的时候按到底了算：不把弹出来的那一截也当成行自己走的
        let clip = scroll.contentView.bounds, top = min(clip.minY, lowest), screen = clip.height
        let near = table.rows(in: above(screen, below: screen)), whole = tableFlight?.shift(t) ?? 0
        var out = Shift(spots: [:], known: was, gone: []), left = false
        for i in near.lowerBound..<min(near.upperBound, rows.count) {
            let id = renamed[rows[i].id] ?? rows[i].id, r = table.rect(ofRow: i), f = rowFlights[id]
            let y = r.minY - top + whole + (f?.shift(t) ?? 0), alpha = f?.opacity(t) ?? 1
            if now.contains(id) { out.spots[id] = Spot(y: y, height: rowGrows[id]?.height(t) ?? r.height, alpha: alpha); if ConversationLayout.gapHeight(rows[i]) == nil { left = true }; continue }
            // 要删掉的、看得见的：留个样子
            if y < screen, y + r.height > 0, out.gone.count < 12, ConversationLayout.gapHeight(rows[i]) == nil, let img = picture(i) { out.gone.append((id, img, NSRect(x: 0, y: y, width: r.width, height: r.height), alpha)) }
        }
        // 前后没有一条是一样的：换了一整页，不动
        return left ? out : still()
    }
    private func seq(_ r: Row) -> Int? { switch r { case let .message(m, _, _, _, _): return m.seq; case let .tip(s, _, _), let .folded(s, _, _): return s; default: return nil } }

    func picture(_ i: Int) -> CGImage? {
        guard let v = table.view(atColumn: 0, row: i, makeIfNecessary: false), v.bounds.width > 0, v.bounds.height > 0, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return nil }
        v.cacheDisplay(in: v.bounds, to: r); return r.cgImage
    }

    /// 行已经改好、滚动位置也放好了：算出每一行从哪走过来
    func settle(_ s: Shift) {
        let start = clock() + 0.01, d = Motion.Time.row, clip = scroll.contentView.bounds, top = clip.minY, screen = clip.height
        let near = table.rows(in: above(screen, below: screen)), range = near.lowerBound..<max(near.lowerBound, min(near.upperBound, rows.count))
        // 整张表格的位移并进每一行里
        if tableFlight != nil { tableFlight = nil; RowMotion.clear(table.layer) }
        var next: [String: RowMotion.Flight] = [:], grows: [String: RowGrow] = [:], up: CGFloat = 0, down: CGFloat = 0
        func gap(_ i: Int) -> CGFloat? { s.spots[rows[i].id].map { $0.y - (table.rect(ofRow: i).minY - top) } }
        for i in range {
            let id = rows[i].id, r = table.rect(ofRow: i), y = r.minY - top
            var dy: CGFloat = 0, alpha = 1.0, from = start, long = d
            if let p = s.spots[id] {
                dy = p.y - y; alpha = p.alpha
                if ConversationLayout.gapHeight(rows[i]) == nil, r.height > p.height + 0.5, y < screen, y + r.height > 0 { grows[id] = RowGrow(from: p.height, to: r.height, start: start, duration: d) }
            } else if s.known.contains(id) {
                // 原来在一屏以外、现在露出来了：跟着离它最近的那条走
                for k in 1...max(1, range.count) { if let g = (range.contains(i - k) ? gap(i - k) : nil) ?? (range.contains(i + k) ? gap(i + k) : nil) { dy = g; break } }
            } else {
                // 新插进来的：等旧的让开一大半了再露出来，不然字压着字
                guard y < screen, y + r.height > 0 else { continue }
                alpha = 0; from = start + d * RowMotion.wait; long = d * (1 - RowMotion.wait)
            }
            dy = max(-screen, min(screen, dy))
            guard abs(dy) >= 0.5 || alpha < 1 else { continue }
            next[id] = .init(dy: dy, alpha: alpha, start: from, duration: long, curve: RowMotion.settling)
            // 已经排到屏幕外面、画面上还看得见的
            if y + r.height <= 0, y + dy + r.height > 0 { up = max(up, dy) } else if y >= screen, y + dy < screen { down = max(down, -dy) }
        }
        next = sends.keep(next, d, RowMotion.settling)
        rowFlights = next; rowGrows = grows
        guard !next.isEmpty || !grows.isEmpty || !s.gone.isEmpty else { attachRows(); return }
        reveal(up, below: down, until: start + d)
        // 自己删的、撤回的碎成小点飘走；别的照旧淡掉
        let dust = scatter(s.gone, top)
        for g in s.gone where !dust.contains(g.id) {
            let v = GhostRow(g.image, frame: g.frame.offsetBy(dx: 0, dy: top))
            table.addSubview(v, positioned: .below, relativeTo: nil); ghosts.append(v)
            v.layer?.opacity = 0
            let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = g.alpha; a.toValue = 0; a.duration = d; a.timingFunction = RowMotion.timing(RowMotion.settling)
            v.layer?.add(a, forKey: RowMotion.fadeKey)
        }
        attachRows()
    }

    /// 回哪几行已经碎掉了
    private func scatter(_ gone: [(id: String, image: CGImage, frame: NSRect, alpha: Double)], _ top: CGFloat) -> Set<String> {
        let ids = Dust.shared.take(faces.hooks.chat, gone.map { ($0.id, $0.frame.height) })
        guard !ids.isEmpty, canGlide(), let kit = Dust.shared.kit,
              let v = DustView(gone.filter { ids.contains($0.id) }.map { ($0.image, $0.frame.offsetBy(dx: 0, dy: top)) }, scale: table.window?.backingScaleFactor ?? 2, kit) else { return [] }
        table.addSubview(v, positioned: .above, relativeTo: nil); v.start(); return ids
    }

    // ---- 滚过去 ----
    /// 终点：某一行放中间（中间按没被盖住的那一块算：输入框能长到半屏，按整个列表算，正中刚好是输入框的上沿）；比那一块还高的上沿贴着顶栏，从头看起
    func goalY(_ g: Glide.Goal) -> CGFloat? {
        switch g {
        case .end: return lowest
        case let .at(y): return min(max(0, y), lowest)
        case let .row(id):
            guard let i = index(of: id) else { return nil }
            let r = table.rect(ofRow: i), top = covered.top, low = max(top, scroll.contentView.bounds.height - covered.bottom)
            return min(max(0, r.height > low - top ? r.minY - top : r.midY - (top + low) / 2), lowest)
        }
    }
    /// 这一行现在是第几行。滚着的时候每一格都要问，先看上次那个位置
    private func index(of id: String) -> Int? {
        if rows.indices.contains(lastFound), rows[lastFound].id == id { return lastFound }
        guard let i = rows.firstIndex(where: { $0.id == id }) else { return nil }
        lastFound = i; return i
    }
    func glideY(_ g: Glide) -> CGFloat { (goalY(g.goal) ?? scroll.contentView.bounds.minY + g.left(clock())) - g.left(clock()) }

    /// 滚过去：不到一屏直接滚；更远的先到离终点一屏的地方再滚，一路飞过去什么都看不清，还要把经过的行都建一遍
    func glide(to goal: Glide.Goal, _ duration: Double = Motion.Time.jump) {
        stopFlying()
        guard let end = goalY(goal) else { return }
        let at = scroll.contentView.bounds.minY, screen = scroll.contentView.bounds.height
        guard canGlide(), !Motion.reduced, abs(end - at) >= 1 else { go(end); arrive(goal); return }
        let rest = max(-screen, min(screen, end - at))
        flights += 1; let mine = flights
        flight = Glide(goal: goal, rest: rest, start: clock(), duration: duration)
        if abs(rest - (end - at)) > 0.5 { go(end - rest) }
        floating.nudge()
        let link = scroll.displayLink(target: self, selector: #selector(glided)); link.add(to: .main, forMode: .common); ticker = link
        // 屏幕睡着、窗口被整个盖住时一格都不会来：到点了自己收尾
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.1) { [weak self] in MainActor.assumeIsolated { if let self, self.flights == mine, self.flight != nil { self.land() } } }
        glided()
    }
    @objc func glided() {
        guard let g = flight else { return }
        // 要去的那一行半路上没了：停在这里
        guard goalY(g.goal) != nil else { stopFlying(); return }
        if g.over(clock()) { land(); return }
        go(glideY(g))
        if case let .row(id) = g.goal, shows(id) { arrive(g.goal) }
    }
    private func land() {
        guard let g = flight else { return }
        let told = arrived
        stopFlying(); if let y = goalY(g.goal) { go(y) }
        if case let .row(id) = g.goal, id != told { onArrive(id) }
        moved(); report()
    }
    /// 停在现在的位置
    func stopFlying() { ticker?.invalidate(); ticker = nil; guard flight != nil else { return }; flight = nil; arrived = nil; report() }
    /// 露出 10 点就算露出来了
    func shows(_ id: String) -> Bool {
        guard let i = index(of: id) else { return false }
        let r = table.rect(ofRow: i), b = scroll.contentView.bounds
        return min(r.maxY, b.maxY - covered.bottom) - max(r.minY, b.minY + covered.top) >= min(10, r.height)
    }
    private func arrive(_ g: Glide.Goal) {
        guard case let .row(id) = g, arrived != id else { return }
        // 滚着的这一段只报一次
        arrived = flight == nil ? nil : id
        onArrive(id)
    }
    /// 滚到某一行：没发出去的那些还没有正式序号，走不了 jump
    func go(to id: String) {
        guard width > 0, rows.contains(where: { $0.id == id }) else { return }
        leavePark(); stopFlying(); aim = (id, clock() + Self.aimFor); glide(to: .row(id)); moved()
    }
    /// 翻一屏：留 40 点和上一屏接着看。连着按就从上一次的终点接着数
    func page(_ way: Int) {
        guard width > 0, way != 0 else { return }
        let step = max(80, scroll.contentView.bounds.height - covered.top - covered.bottom - 40)
        var from = scroll.contentView.bounds.minY
        if let g = flight, case let .at(y) = g.goal { from = y }
        aim = nil; leavePark(); glide(to: .at(min(max(0, from + CGFloat(way) * step), lowest)), 0.25); floating.nudge(); moved()
    }
}
