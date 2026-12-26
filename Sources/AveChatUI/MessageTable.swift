import SwiftUI
import AppKit
import ChatCore

/// 消息列表：滚动、定位用 AppKit 的 NSTableView，每一行还是 SwiftUI 画。
/// 不用 SwiftUI 的 LazyVStack：它的行高是估的，往上加了更早的消息以后画面会跳到别处（实测过）。
/// 这里每行先量准高度再摆：本来在底部就贴着底，不在底部就让最上面看得见的那条留在原位。
struct MessageTable<Content: View>: NSViewRepresentable {
    let rows: [Row]
    /// 加一次就回到最新
    let toEnd: Int
    /// 要滚过去的那一行（id + 第几次）；跟上次不一样才滚
    var jump: (id: String, tick: Int)? = nil
    /// 每行除了消息本身还会影响高度的东西（比如表情回应）：这个数变了就重新量那一行
    var extra: (Row) -> Int = { _ in 0 }
    /// 手里最早一条消息的序号。内容不满一屏时靠它知道「又取到一页了」（取到的那页可能一行都画不出来，行数不变）
    var reach = 0
    @Binding var atBottom: Bool
    let onNearTop: () -> Void
    /// 右键点了哪一行、点在窗口里哪个位置（左上角为原点）
    var onMenu: (Row, CGPoint) -> Void = { _, _ in }
    var onDouble: (Row) -> Void = { _ in }
    /// 跳过去的那一行露出来了：可以开始亮了
    var onArrive: (String) -> Void = { _ in }
    /// 正文选字要用到的几个动作（见 TextPick）
    var pick = TextPicker.Hooks()
    /// 左滑回复要用到的几个动作（见 SwipeReply）
    var swipe = SwipeReply.Hooks()
    /// 吸底的头像、拖着连选要用的
    var faces = FloatingAvatar.Hooks()
    var sweep = DragPick.Hooks()
    /// 手里最末一条是不是真的最新一条。跳到很早以前看的那一段不是：到了底下接着往后取，不贴着底
    var newest = true
    /// 量过的行高按这个名字留着（会话 + 会影响行高的设置）。空的 = 不留
    var cache = ""
    /// 有「以下是新消息」这一行、它下面一屏放不下时，第一次摆出来停在它那里（放得下照旧贴底）
    var stopAtUnread = false
    /// 看得见哪些消息报告给它
    var dock: UnreadDock? = nil
    @ViewBuilder let content: (Row) -> Content

    func makeCoordinator() -> MessageTableDriver { MessageTableDriver() }
    func makeNSView(context: Context) -> NSScrollView { apply(context.coordinator); return context.coordinator.scroll }
    func updateNSView(_ v: NSScrollView, context: Context) { apply(context.coordinator); context.coordinator.update(rows, toEnd: toEnd, extra: extra, reach: reach); if let jump { context.coordinator.jump(to: jump.id, tick: jump.tick) } else { context.coordinator.jumpCleared() } }
    private func apply(_ d: MessageTableDriver) {
        d.view = { AnyView(content($0)) }
        d.cacheKey = cache; d.stopAtUnread = stopAtUnread
        if d.dock !== dock { d.dock = dock; dock?.recheck = { [weak d] in d?.report() }; dock?.page = { [weak d] in d?.page($0) }; dock?.go = { [weak d] in d?.go(to: $0) } }
        d.onAtBottom = { atBottom = $0 }
        d.onNearTop = onNearTop; d.onMenu = onMenu; d.onDouble = onDouble; d.onArrive = onArrive; d.picker.hooks = pick; d.swipe.hooks = swipe
        d.faces.hooks = faces; d.sweep.hooks = sweep; d.newest = newest
    }
}

/// 滚动条一直盖在内容上、不占地方：接着鼠标时系统默认给它单独留十几点，消息左右就不对称了。
/// 插拔鼠标、应用第一次开窗口时系统会来改，这里不让它改：等它改了再改回来，宽度来回变一次，每一行要白量两遍
private final class OverlayScrollView: NSScrollView {
    override var scrollerStyle: NSScroller.Style { get { super.scrollerStyle } set { super.scrollerStyle = .overlay } }
}

/// 量过的行高跨会话留着：切回一个看过的会话时，表格是新建的，不留的话每一行都要重新量一遍
/// （量一行约 1 毫秒，一页 50 行就是几十毫秒，切换会话时能感觉到一顿）。
/// 只有这一行的内容、附带的数（表情回应）、宽度都和量的时候一样才用；字号等设置算在名字里。最多留最近 12 个会话
@MainActor enum RowHeightCache {
    struct Entry { let row: Row; let extra: Int; let height: CGFloat }
    static let keep = 12, perChat = 6000, total = 12000
    private static var chats: [String: (width: CGFloat, rows: [String: Entry])] = [:]
    private static var recent: [String] = []
    static func height(_ key: String, width: CGFloat, row: Row, extra: Int) -> CGFloat? {
        guard !key.isEmpty, let c = chats[key], c.width == width, let e = c.rows[row.id], e.extra == extra, e.row == row else { return nil }
        return e.height
    }
    static func put(_ key: String, width: CGFloat, row: Row, extra: Int, height: CGFloat) {
        guard !key.isEmpty, width > 0 else { return }
        // 宽度变了：这个会话以前量的都不作数
        if chats[key]?.width != width { chats[key] = (width, [:]) }
        if recent.last != key {
            recent.removeAll { $0 == key }; recent.append(key)
            while recent.count > keep { chats[recent.removeFirst()] = nil }
        }
        // 合起来太多了：从最久没看的会话开始整个丢
        while recent.count > 1, chats.values.reduce(0, { $0 + $1.rows.count }) >= total { chats[recent.removeFirst()] = nil }
        guard chats[key]!.rows.count < perChat || chats[key]!.rows[row.id] != nil else { return }
        chats[key]!.rows[row.id] = Entry(row: row, extra: extra, height: height)
    }
    static func clear() { chats = [:]; recent = [] }
    static var chatCount: Int { chats.count }
}

/// 这一行附带的数（MessageTable.extra），给「画什么要现看时间、现查别处」的内容用，比如卡片过没过期：行没变、只是这个数变了时，
/// 行里别的输入都一样，SwiftUI 不会重算它，行高按新的量了、画的还是旧的。读一下这个数，它变了就会重算。
/// 不拿它当行的身份：那样整行会重建，正在播的动图从头来、跳转的高亮重新闪一次（点个表情回应也会变）
private struct RowExtraKey: EnvironmentKey { static let defaultValue = 0 }
extension EnvironmentValues { var rowExtra: Int { get { self[RowExtraKey.self] } set { self[RowExtraKey.self] = newValue } } }

@MainActor final class MessageTableDriver: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    nonisolated static let side: CGFloat = 20, foot: CGFloat = 14
    /// 行数不超过这么多时，宽度一变马上重新量；再多就等宽度稳定下来（见 resized）
    static let measureNow = 300, settleAfter = 0.15
    let scroll: NSScrollView = OverlayScrollView(), table = MessageTableView()
    var onMenu: (Row, CGPoint) -> Void = { _, _ in }
    var onDouble: (Row) -> Void = { _ in }
    var cacheKey = ""
    private var extras: [String: Int] = [:]
    private var jumped = 0
    /// 表格还没量出宽度时来的跳转：先记着，量出宽度再跳
    private var pending: (id: String, tick: Int)?
    /// 刚跳到的那一行，和记到什么时候为止。跳过来以后它上面的预览卡片还会陆续取到、变高，照平时的规矩（最上面那行不动、贴底的贴底）会把它挤出屏幕。
    /// 用户自己滚动、回到最新就不记了
    var aim: (id: String, until: CFTimeInterval)?
    static let aimFor = 15.0
    /// 现在守着哪一行（测试用）
    var aimedAt: String? { aim?.id }
    /// 内容不满一屏时已经为哪个开头问过更早的消息了
    private var askedFor = ""
    private var settle: DispatchWorkItem?
    var view: (Row) -> AnyView = { _ in AnyView(EmptyView()) }
    var onAtBottom: (Bool) -> Void = { _ in }
    var onNearTop: () -> Void = {}
    private(set) var rows: [Row] = []
    private var heights: [String: CGFloat] = [:]
    private(set) var width: CGFloat = 0
    private var end = 0
    private(set) var atBottom = true
    private var moving = false
    private let ruler = NSHostingController(rootView: AnyView(EmptyView()))
    /// 正文选字
    private(set) lazy var picker = TextPicker(self)

    override init() {
        super.init()
        table.picker = picker; table.sweep = sweep
        let col = NSTableColumn(identifier: .init("m")); table.addTableColumn(col)
        table.headerView = nil; table.style = .plain; table.intercellSpacing = .zero; table.backgroundColor = .clear
        table.selectionHighlightStyle = .none; table.refusesFirstResponder = true; table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = self; table.delegate = self
        table.onRightClick = { [weak self] i, at in
            guard let self, self.rows.indices.contains(i), let w = self.table.window, let h = w.contentView?.bounds.height else { return }
            self.onMenu(self.rows[i], CGPoint(x: at.x, y: h - at.y))
        }
        table.onWindow = { [weak self] on in if on { self?.swipe.listen() } else { self?.swipe.stop(); self?.sends.cancel(); self?.faces.clear(); self?.sweep.stop() } }
        table.target = self; table.doubleAction = #selector(doubled)
        scroll.documentView = table; scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        scroll.automaticallyAdjustsContentInsets = false
        scroll.scrollerStyle = .overlay
        let clip = scroll.contentView; clip.postsBoundsChangedNotifications = true; clip.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(moved), name: NSView.boundsDidChangeNotification, object: clip)
        NotificationCenter.default.addObserver(self, selector: #selector(resized), name: NSView.frameDidChangeNotification, object: clip)
        // 用户自己滚的（触控板、滚轮、拖滚动条）。普通滚轮没有「开始滚」这个通知，只有「滚了」，所以两个都听；程序自己滚的两个都不发
        NotificationCenter.default.addObserver(self, selector: #selector(handDown), name: NSScrollView.willStartLiveScrollNotification, object: scroll)
        NotificationCenter.default.addObserver(self, selector: #selector(scrolledByHand), name: NSScrollView.didLiveScrollNotification, object: scroll)
    }

    /// 手指刚放上来（普通滚轮不发这个）：飞到一半也听手的
    @objc private func handDown() { scrolledByHand() }
    @objc private func scrolledByHand() { stopFlying(); sends.cancel(); aim = nil; park = .off; floating.nudge() }
    /// 拖着连选到了边上，替手滚这么多
    func pushed(by v: CGFloat) { scrolledByHand(); go(scroll.contentView.bounds.minY + v) }
    @objc private func doubled() { let i = table.clickedRow; if rows.indices.contains(i) { onDouble(rows[i]) } }
    /// 头尾垫的空白有多高 = 上下各被顶栏、输入区盖住多少
    var covered: (top: CGFloat, bottom: CGFloat) { (rows.first.flatMap(ConversationLayout.gapHeight) ?? 0, rows.last.flatMap(ConversationLayout.gapHeight) ?? 0) }
    /// 滚到某一行，放在中间。中间按没被盖住的那一块算：输入框能长到半屏，按整个列表算的话，正中刚好是输入框的上沿，跳过去只看得到半截
    func jump(to id: String, tick: Int) {
        guard tick != jumped else { return }
        // 表格刚建出来、还没量出宽度：行都还没有位置，这时记掉这次跳转等于白用，随后又会滚到底
        guard width > 0 else { pending = (id, tick); return }
        // 找不到这一行也算处理过：免得之后这一行出现时突然跳过去
        pending = nil; jumped = tick; aim = nil
        guard let i = rows.firstIndex(where: { $0.id == id }) else { return }
        park = .off; stopFlying()
        aim = (id, clock() + Self.aimFor)
        glide(to: .row(rows[i].id)); moved()
    }
    /// 外面把跳转清掉了：下一次跳转的次数可能又从 1 数起，不能被上一次的记号挡住。还没来得及跳的那一次留着
    func jumpCleared() { jumped = 0 }
    func update(_ new: [Row], toEnd: Int, extra: (Row) -> Int = { _ in 0 }, reach: Int = 0) {
        let jump = toEnd != end; end = toEnd
        if jump { aim = nil; park = .off }
        if picker.holding, new != rows || !picker.hooks.can() { picker.follow(new, renamed: RowMotion.change(from: rows, to: new)?.renamed ?? [:]) }
        let now = Dictionary(new.map { ($0.id, extra($0)) }, uniquingKeysWith: { a, _ in a })
        if new != rows || now != extras {
            let change = RowMotion.change(from: rows, to: new), before = motionBefore(new, change), renamed = change?.renamed ?? [:]
            // 不是「末尾来了新的」：删了、插了、变高变矮了，看得见的行各自从原来的地方让过去（见 MessageShift）
            let shift = before == nil ? shiftBefore(new, renamed, leaving: jump && !atBottom) : nil
            // 自己刚发了一条：马上就要回到最新，不再守着刚跳到的那一行
            if aim != nil, let f = change?.fresh, new.suffix(f.count + 8).contains(where: { f.contains($0.id) && RowMotion.isMine($0) }) { aim = nil }
            // 晚到的分界线把画面带到了它那里：不是贴着底往上让位，不走那段动画
            let parked = parkedAt
            defer {
                if let before { if case .at = park { stopMotion() } else { move(before) } }
                else if let shift { if parked == nil, parkedAt != nil { stopMotion() } else { settle(shift) } }
            }
            // 内容变了的行重新量，没变的用量过的
            let old = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for r in new where old[r.id] != r || extras[r.id] != now[r.id] { heights[r.id] = nil }
            // 头尾的留白、日期变了（顶栏多一条、输入框变高），末尾多了几条，某几条自己变了（发送中变成已发送）：只动那几行，别的行不拆。
            // 整个重画要把看得见的十几行都重建一遍（实测七八十毫秒），发一条就卡一下
            let few = width > 0 ? RowSteps.make(from: rows, to: new, renamed: renamed) { extras[$0] != now[$0] } : nil
            extras = now
            // 锚点那条要是被删了，换成它下面第一条还在的
            let stays: (Row) -> Bool = { r in now[renamed[r.id] ?? r.id] != nil }
            if let few {
                keepPlace(outsideOnly: new == rows, renamed: renamed, stays: stays) {
                    rows = new; floating.rowsChanged(); faces.rowsChanged()
                    NSAnimationContext.runAnimationGroup {
                        $0.duration = 0
                        // 先去掉再插入：两步之间行数和手里的对不上，放在一次更新里，表格到最后才来问
                        table.beginUpdates()
                        if !few.removed.isEmpty { table.removeRows(at: few.removed, withAnimation: []) }
                        if !few.added.isEmpty { table.insertRows(at: few.added, withAnimation: []) }
                        table.endUpdates()
                        table.noteHeightOfRows(withIndexesChanged: few.changed)
                    }
                    // 新的一行在屏幕外面时，表格先拿平均高度顶着，「最底」就不准：回到最新会停在半路，再一下跳到底。问一次它的位置，表格才真去量
                    for i in few.added { _ = table.rect(ofRow: i) }
                    // 已经建出来的原地换内容，不让表格去换一个视图：行里正在走的动画（勾选圈、表情回应、状态图标）才接得上。没建出来的滚到了自然会建
                    for i in few.changed { if let v = table.view(atColumn: 0, row: i, makeIfNecessary: false) as? NSHostingView<AnyView> { v.rootView = cell(rows[i], pick: picker.mark(rows[i])) } }
                }
            } else { keepPlace(outsideOnly: new == rows, renamed: renamed, stays: stays) { rows = new; floating.rowsChanged(); faces.rowsChanged(); table.reloadData() } }
        }
        if jump { toBottom(animated: true) }
        swipe.follow()
        self.reach = reach; fillIfShort()
    }
    // ---- 末尾多了几条时的动画（为什么这么做见 RowMotion） ----
    /// 整张表格的位移：旧消息一起让位。挂在表格上而不是每一行上：行视图随时会被重建、复用
    var tableFlight: RowMotion.Flight?
    /// 单独还要多走一段的行（新气泡）
    var rowFlights: [String: RowMotion.Flight] = [:]
    /// 正在变高的行：从多高露到多高
    var rowGrows: [String: RowGrow] = [:]
    /// 有行身上还挂着遮罩。不能只看 rowGrows：走完的那几段会先从里面去掉，遮罩还在行上
    var masked = false
    /// 删掉的行留在原处淡出的那几张图
    var ghosts: [NSView] = []
    /// 测试里拨时间用
    var clock: () -> CFTimeInterval = CACurrentMediaTime
    /// 内容第一次摆出来的时间。刚打开的那一下，后台补到的几条直接放好，不当成「新来的」升上来
    var born: CFTimeInterval?
    static let settleIn = 0.5
    /// 改之前：看得见的每一行在屏幕上的位置（不含动画的位移），和当时正在走的动画
    private struct Before { var change: RowMotion.Change, spots: [String: CGFloat], mine: Bool, table: RowMotion.Flight?, rows: [String: RowMotion.Flight] }

    /// 改行之前：判断这次该不该动，记下看得见的行现在在哪
    private func motionBefore(_ new: [Row], _ change: RowMotion.Change?) -> Before? {
        let t = clock()
        if tableFlight?.over(t) == true { tableFlight = nil }
        rowFlights = rowFlights.filter { !$0.value.over(t) }
        if born == nil, width > 0, !new.isEmpty { born = t }
        rowGrows = rowGrows.filter { !$0.value.over(t) }
        let flying = tableFlight != nil
        guard width > 0, atBottom, newest, !Motion.reduced, let c = change else { return nil }
        // 没有新的、也没有正在升的：归 shiftBefore 管（换成正式消息、表情回应、输入框变高）
        guard flying || !c.fresh.isEmpty else { return nil }
        let fresh = Set(c.fresh), mine = !fresh.isEmpty && new.contains { fresh.contains($0.id) && RowMotion.isMine($0) }
        guard flying || mine || t - (born ?? t) > Self.settleIn else { return nil }
        rename(c.renamed)
        var spots: [String: CGFloat] = [:]
        // 正滑到一半时，屏幕上看得见的还有排在可见区上面、被位移带下来的那几行
        let top = scroll.contentView.bounds.minY, seen = table.rows(in: above(table.ahead))
        for i in seen.lowerBound..<min(seen.upperBound, rows.count) where ConversationLayout.gapHeight(rows[i]) == nil { spots[c.renamed[rows[i].id] ?? rows[i].id] = table.rect(ofRow: i).minY - top }
        return Before(change: c, spots: spots, mine: mine, table: tableFlight, rows: rowFlights)
    }
    /// 改完行、已经滚到底之后：算出每一行该从哪走过来，挂上位移
    private func move(_ b: Before) {
        let fresh = Set(b.change.fresh), top = scroll.contentView.bounds.minY
        var gaps: [String: CGFloat] = [:], anchor: String?
        // 改之前看得见的行，现在最多上移了新加的那几行：往上多找一屏就够
        let screen = scroll.contentView.bounds.height, near = table.rows(in: above(screen + table.ahead))
        for i in near.lowerBound..<min(near.upperBound, rows.count) {
            guard let y = b.spots[rows[i].id] else { continue }
            gaps[rows[i].id] = y - (table.rect(ofRow: i).minY - top)
            // 以「不在自己走一段」的最后一条旧消息为准，整张表格跟它一起让位
            if b.rows[rows[i].id] == nil { anchor = rows[i].id }
        }
        let gap = anchor.flatMap { gaps[$0] } ?? gaps.values.max() ?? 0
        // 位置没有变、也没有新的（状态从发送中变成已发送、换成正式消息）：正在走的接着走，重画的行挂上同一段
        if fresh.isEmpty, gaps.values.allSatisfy({ abs($0) < 0.5 }) { rowFlights = sends.keep(rowFlights, RowMotion.mine, RowMotion.curve); attachRows(); return }
        // 正在走的动画在图层上一直没停：从「起步那一刻」它走到的地方接
        let start = clock() + 0.01, base = gap + (b.table?.shift(start) ?? 0)
        let duration = b.mine || fresh.isEmpty ? RowMotion.mine : RowMotion.others
        var next: [String: RowMotion.Flight] = [:]
        for id in fresh { next[id] = .init(dy: 0, alpha: 0, start: start, duration: duration) }
        for r in rows.suffix(fresh.count + b.change.renamed.count + 8) where fresh.contains(r.id) { next[r.id]!.dy = RowMotion.isMine(r) ? RowMotion.extraMine : RowMotion.extraOthers }
        var show = max(0, base)
        for (id, g) in gaps {
            let f = b.rows[id], own = g - gap + (f?.shift(start) ?? 0), alpha = f?.opacity(start) ?? 1
            if abs(own) >= 0.5 || alpha < 1 { next[id] = .init(dy: own, alpha: alpha, start: start, duration: duration) }
            show = max(show, base + own)
        }
        // 插在旧的一条上面的（我那条还没发成，别人又说了话）：底下那条不动，上面的旧消息才刚开始让位。
        // 原地等它们让开了再淡入，不然字压着字；从下面升上来也不行，会从底下那条身上滑过去
        if let last = rows.lastIndex(where: { gaps[$0.id] != nil }) {
            for r in rows[..<last].suffix(near.length) { if let f = next[r.id], f.alpha < 0.01 { next[r.id] = .init(dy: 0, alpha: 0, start: start + duration * RowMotion.wait, duration: duration * (1 - RowMotion.wait)) } }
        }
        next = sends.keep(next, duration, RowMotion.curve)
        // 表格已经滚到底，位移把可见区上面的行带下来：这几行要先建好，走完之前也不能当成滚出去了拆掉
        reveal(min(screen, show), until: start + duration)
        // 刚从输入框里发出来的一条：字从输入框飞过来，不用升上来那一下
        if fresh.count == 1, let id = fresh.first, let f = sends.launch(id) { next[id] = f }
        // 让出一整屏还多（很长的一条）：旧消息整个滑出去了，表格最多从一屏以下走上来
        rowFlights = next; tableFlight = .init(dy: max(-screen, min(screen, base)), start: start, duration: duration)
        RowMotion.attach(tableFlight!, to: table)
        attachRows()
    }
    func rename(_ m: [String: String]) {
        sends.rename(m)
        for (a, b) in m { rowFlights[b] = rowFlights.removeValue(forKey: a); rowGrows[b] = rowGrows.removeValue(forKey: a) }
    }
    /// 可见区再往上 more 点、往下 below 点
    func above(_ more: CGFloat, below: CGFloat = 0) -> NSRect { let b = scroll.contentView.bounds, y = max(0, b.minY - more); return NSRect(x: b.minX, y: y, width: b.width, height: b.maxY + below - y) }
    private var revealed = 0
    func reveal(_ more: CGFloat, below: CGFloat = 0, until end: CFTimeInterval) {
        revealed += 1; let now = revealed
        // 没有要提前搭的（输入框长一行时多半是这样）就不当场排：晚一点露出来的行由 didAdd 接上动画
        if more > 0 || below > 0 || table.ahead != 0 || table.behind != 0 {
            table.ahead = more; table.behind = below; table.needsLayout = true
            table.prepareContent(in: scroll.contentView.bounds); table.layoutSubtreeIfNeeded()
        }
        // 连着来时只有最后一次收尾：前一次的到点了，后一次还在走
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, end - clock()) + 0.03) { [weak self] in MainActor.assumeIsolated { if let self, self.revealed == now { self.unreveal() } } }
    }
    private func unreveal() {
        revealed += 1; if table.ahead != 0 || table.behind != 0 { table.ahead = 0; table.behind = 0; table.needsLayout = true }
        ghosts.forEach { $0.removeFromSuperview() }; ghosts = []
        // 遮罩走完了要拿掉：留着的话以后这一行再变高会被它切掉
        rowGrows = [:]
        if masked { masked = false; table.enumerateAvailableRowViews { v, _ in if v.layer?.mask?.name == RowMotion.growKey { v.layer?.mask = nil } } }
    }
    func attachRows() { table.enumerateAvailableRowViews { v, i in self.dress(v, i) } }
    /// 行视图会被复用：先清掉上一条留下的，再看这一条有没有正在走的
    private func dress(_ v: NSView, _ i: Int) {
        RowMotion.clear(v.layer); floating.dress(v, i); swipe.dress(v, i)
        guard rows.indices.contains(i) else { return }
        if let f = rowFlights[rows[i].id], !f.over(clock()) { RowMotion.attach(f, to: v) }
        if let g = rowGrows[rows[i].id], !g.over(clock()) { g.attach(to: v); masked = true }
    }
    func stopMotion() {
        unreveal(); sends.cancel()
        guard tableFlight != nil || !rowFlights.isEmpty else { return }
        tableFlight = nil; rowFlights = [:]; RowMotion.clear(table.layer); table.enumerateAvailableRowViews { v, _ in RowMotion.clear(v.layer) }
    }
    func tableView(_ t: NSTableView, didAdd v: NSTableRowView, forRow i: Int) { dress(v, i) }
    func tableView(_ t: NSTableView, didRemove v: NSTableRowView, forRow i: Int) { RowMotion.clear(v.layer); swipe.undress(v) }

    private var reach = 0
    /// 内容不满一屏时滚不动，moved() 里「快到顶了就往上取」永远轮不到，这里补问一次。
    /// 同一个开头只问一次：取失败时界面会重画、又走到这里，不记的话断网时会连着重试、连着弹提示
    private func fillIfShort() {
        guard width > 0, !rows.isEmpty, lowest <= 0 else { return }
        let mark = "\(rows.count)|\(rows.count > 1 ? rows[1].id : "")|\(reach)"
        guard mark != askedFor else { return }
        askedFor = mark; DispatchQueue.main.async { self.onNearTop() }
    }

    /// 改动前后以哪一行为准（它留在原处）。平时是最上面看得见的那条。
    /// 只有附带的数变了（多半是预览卡片到了）时是屏幕正中那条：往上翻时，顶上刚露头的那条最容易这时长出卡片，它往下长，以它为准会把正在看的整屏往下推
    private func anchorRow(outsideOnly: Bool, stays: (Row) -> Bool) -> Int? {
        let b = scroll.contentView.bounds
        var i = table.row(at: NSPoint(x: 1, y: outsideOnly ? b.midY : max(b.minY, 0) + 1))
        // 顶部空白行、日期行不能当锚点：更早的消息会插在它们后面，拿它们当锚点会一直停在顶上、不停往前取
        while rows.indices.contains(i) { if case .day = rows[i] {} else if stays(rows[i]) { break }; i += 1 }
        return rows.indices.contains(i) ? i : nil
    }
    /// 改动前记住锚点那条和它露出多少，改完放回同一个地方；本来贴着底的继续贴底。
    /// 贴着底又守着刚跳到的那条时：上面的卡片变高听它的，输入区长高（底下的空白变高）听贴底的，不然最新几条连同它一起被输入框盖住
    private func keepPlace(outsideOnly: Bool = false, renamed: [String: String] = [:], stays: (Row) -> Bool = { _ in true }, _ change: () -> Void) {
        moving = true
        // 刚跳到的那条最优先：它上面的卡片陆续到货、变高时，它要留在原处
        let top = scroll.contentView.bounds.minY, held = aimed()
        let mark = (held ?? anchorRow(outsideOnly: outsideOnly, stays: stays)).map { (renamed[rows[$0].id] ?? rows[$0].id, table.rect(ofRow: $0).minY - top) }
        let under = covered.bottom
        change()
        // 正滚过去的半路上：终点跟着变了的行高走，接着滚
        if let g = flight { go(glideY(g)) }
        else if held == nil, let y = parkY() { go(y) }
        else if atBottom, newest, held == nil || covered.bottom > under { toBottom(animated: false) }
        else if let (id, gap) = mark, let j = rows.firstIndex(where: { $0.id == id }) { go(table.rect(ofRow: j).minY - gap) }
        moving = false; moved()
    }
    /// 刚跳到的那一行现在是第几行；过了时候、不在了、已经看不见了回 nil
    private func aimed() -> Int? {
        guard let a = aim else { return nil }
        guard clock() < a.until, let i = rows.firstIndex(where: { $0.id == a.id }), flight != nil || table.rect(ofRow: i).intersects(scroll.contentView.bounds) else { aim = nil; return nil }
        return i
    }

    // ---- 进群停在「以下是新消息」 ----
    var stopAtUnread = false
    /// waiting：还没有分界线，或者它下面一屏放得下（贴着底）；at：停在分界线那里；off：用户动过了、跳走了，不再管
    private enum Park { case waiting, at(CGFloat), off }
    private var park = Park.waiting
    func leavePark() { park = .off }
    private var parkedAt: CGFloat? { if case let .at(y) = park { return y }; return nil }
    /// 分界线是什么时候出现的。刚摆出来时顶栏、输入区的高度还会变一两次，要跟着重新摆；过了这一会儿还贴着底，就一直当贴底
    private var lined: CFTimeInterval?
    static let parkFor = 1.0
    /// 要停在分界线处的话，画面顶端该在哪。回 nil：照平时的规矩
    private func parkY() -> CGFloat? {
        if case .off = park { return nil }
        guard stopAtUnread, pending == nil, width > 0, let i = rows.firstIndex(of: .unread) else { return nil }
        let t = clock()
        if lined == nil { lined = t }
        // 头一行是给顶栏让位的空白：减掉它，分界线正好在顶栏下面
        let y = max(0, table.rect(ofRow: i).minY - (rows.first.flatMap(ConversationLayout.gapHeight) ?? 0))
        if case .waiting = park, t - lined! > Self.parkFor { park = .off; return nil }
        // 差一点点就到底的也算放得下
        guard y < lowest - 30 else { park = t - lined! > Self.parkFor ? .off : .waiting; return nil }
        park = .at(y); return y
    }

    // ---- 报告看得见哪些消息 ----
    weak var dock: UnreadDock?
    private var telling = false
    /// 滚动时每一帧都会来：没有东西等着看就什么都不算；要算也是晚一拍算一次（这时可能正在画界面、行还没摆好）
    func report() {
        guard !telling, flight == nil, width > 0, !rows.isEmpty, let dock, dock.wants else { return }
        telling = true
        DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated {
            guard let self else { return }
            self.telling = false
            if self.flight == nil, !self.rows.isEmpty { self.dock?.look(self.visible(), atEnd: self.atBottom); self.dock?.lookFailed { self.shows($0) } }
        } }
    }
    /// 没被顶栏、输入区盖住的那一块里看得见的消息：最早、最晚的序号。露出一半（很长的露出 60 点）就算看见
    func visible() -> ClosedRange<Int>? {
        let b = scroll.contentView.bounds
        let top = b.minY + (rows.first.flatMap(ConversationLayout.gapHeight) ?? 0), bottom = b.maxY - (rows.last.flatMap(ConversationLayout.gapHeight) ?? 0)
        guard bottom > top else { return nil }
        let near = table.rows(in: NSRect(x: 0, y: top, width: max(1, b.width), height: bottom - top))
        func seq(_ i: Int) -> ClosedRange<Int>? {
            guard rows.indices.contains(i) else { return nil }
            let r = table.rect(ofRow: i)
            guard min(r.maxY, bottom) - max(r.minY, top) >= min(r.height / 2, 60) else { return nil }
            switch rows[i] {
            case let .message(m, _, _, _): return m.seq...m.seq
            case let .tip(s, _, _): return s...s
            case let .folded(s, ms, _): return s...max(s, ms.last?.seq ?? s)
            default: return nil
            }
        }
        let all = near.lowerBound..<max(near.lowerBound, near.upperBound)
        guard let a = all.lazy.compactMap(seq).first, let z = all.reversed().lazy.compactMap(seq).first else { return nil }
        return a.lowerBound...max(a.lowerBound, z.upperBound)
    }
    var lowest: CGFloat { max(0, (rows.isEmpty ? 0 : table.rect(ofRow: rows.count).maxY) - scroll.contentView.bounds.height) }
    func go(_ y: CGFloat) { scroll.contentView.scroll(to: NSPoint(x: 0, y: min(max(0, y), lowest))); scroll.reflectScrolledClipView(scroll.contentView) }
    private func toBottom(animated: Bool) {
        // 已经在底部了（贴着底时自己发一条：上面已经到位，正在升上来）：不再叠一段滚动
        guard animated, abs(scroll.contentView.bounds.minY - lowest) >= 1 else { stopFlying(); go(lowest); return }
        glide(to: .end)
    }
    /// 正滚过去的那一段（见 MessageShift）
    var flight: Glide?
    var ticker: CADisplayLink?
    /// 第几次滚过去：收尾晚到的那一次不算数
    var flights = 0
    /// 这一段里已经报过「露出来了」的那条
    var arrived: String?
    var lastFound = 0
    /// 现在能不能一格一格地滚过去：窗口没摆出来时直接到位
    lazy var canGlide: () -> Bool = { [weak self] in self?.table.window?.isVisible == true }
    /// 跳过去的那一条露出来了（该开始亮了）
    var onArrive: (String) -> Void = { _ in }

    /// 浮在上面的日期、左滑回复
    private(set) lazy var floating = FloatingDay(self)
    private(set) lazy var swipe = SwipeReply(self)
    /// 发送时飞进气泡的字、吸底的头像、拖着连选
    private(set) lazy var sends = SendFlight(self)
    private(set) lazy var faces = FloatingAvatar(self)
    private(set) lazy var sweep = DragPick(self)
    var newest = true

    @objc func moved() {
        guard !moving, width > 0, !rows.isEmpty else { return }
        let b = scroll.contentView.bounds, low = b.minY >= lowest - 30
        // 不是这里摆的位置变了（用户滚了、别处让它滚了）：不再守着分界线
        switch park { case let .at(y): if abs(b.minY - min(y, lowest)) > 1 { park = .off }; case .waiting: if !low { park = .off }; case .off: break }
        report(); floating.moved(); faces.moved()
        // 可能正在画界面，晚一拍再改状态
        if low != atBottom { atBottom = low; DispatchQueue.main.async { self.onAtBottom(self.atBottom) } }
        if !low, b.minY < b.height { DispatchQueue.main.async { self.onNearTop() } }
    }
    @objc private func resized() {
        let w = scroll.contentView.bounds.width
        guard w > 0 else { return }
        if width > 0, w != width, rows.count > Self.gentleOver, SlideView.easing(scroll) { remeasureGently(); return }
        if w == width { settle?.cancel(); settle = nil; if atBottom, newest { go(lowest) }; faces.moved() }
        // 行多时每一行都重新量一遍要几秒（5000 条实测 3–6 秒）：拖窗口、侧栏滑出时宽度是连着变的，等它停下来只量一次
        else if width > 0, rows.count > Self.measureNow {
            settle?.cancel()
            let job = DispatchWorkItem { [weak self] in self?.remeasure() }
            settle = job; DispatchQueue.main.asyncAfter(deadline: .now() + Self.settleAfter, execute: job)
            if atBottom { go(lowest) }
        } else { remeasure() }
        fillIfShort()
    }
    /// 整页盖着时换宽度（SlideView.easing），先只量看得见的那几行，其余的分批补。
    /// 行数不超过这么多就不用分批；每批最多占主线程多久
    static let gentleOver = 40, batch = 0.006
    /// 高度还是按旧宽度量的那些行
    private var loose: Set<String> = []
    /// 还没按新宽度量完、一共分了几批（测试用）
    var catchingUp: Bool { !loose.isEmpty }
    private(set) var batches = 0
    private func remeasureGently() {
        settle?.cancel(); settle = nil
        let w = scroll.contentView.bounds.width
        // 先都用旧高度占着位置
        loose = Set(heights.keys)
        keepPlace { width = w; table.tableColumns[0].width = w }
        if !SlideView.covers(scroll) { measureSeen() }
        fillIfShort(); catchUp()
    }
    /// 看得见的几行一次量好、重画。上下各多量一屏：变宽以后每行矮了，露出来的会多几行
    private func measureSeen() {
        let b = scroll.contentView.bounds, near = table.rows(in: b.insetBy(dx: 0, dy: -b.height)), low = max(0, near.lowerBound)
        let now = rows[min(low, rows.count)..<max(min(low, rows.count), min(rows.count, near.upperBound))].map(\.id)
        loose.subtract(now)
        keepPlace { for id in now { heights[id] = nil }; table.reloadData() }
    }
    /// 补量下一批，从现在看得见的地方往两头找。量出来和占着的不一样才告诉表格，画面留在原处
    private func catchUp() {
        guard !loose.isEmpty else { return }
        let at = width
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.008) { [weak self] in MainActor.assumeIsolated {
            guard let self, self.width == at, !self.loose.isEmpty else { return }
            // 量到一半露出来了（点了返回）：看得见的几行不能再一行一行地变
            let seen = self.table.rows(in: self.scroll.contentView.bounds)
            if !SlideView.covers(self.scroll), (seen.lowerBound..<seen.upperBound).contains(where: { self.rows.indices.contains($0) && self.loose.contains(self.rows[$0].id) }) { self.measureSeen(); self.catchUp(); return }
            self.batches += 1
            let end = CACurrentMediaTime() + Self.batch, mid = max(0, self.table.row(at: NSPoint(x: 1, y: self.scroll.contentView.bounds.midY)))
            var changed = IndexSet(), drawn = IndexSet(), left = false
            search: for d in 0...max(mid, self.rows.count) {
                for i in d == 0 ? [mid] : [mid - d, mid + d] where self.rows.indices.contains(i) {
                    let id = self.rows[i].id
                    guard self.loose.contains(id) else { continue }
                    if CACurrentMediaTime() > end || drawn.count > 1 { left = true; break search }
                    self.loose.remove(id)
                    let old = self.heights.removeValue(forKey: id)
                    if self.tableView(self.table, heightOfRow: i) != old { changed.insert(i) }
                    if self.table.rowView(atRow: i, makeIfNecessary: false) != nil { drawn.insert(i) }
                }
            }
            // 剩下的都是已经不在列表里的
            if !left { self.loose = [] }
            if !changed.isEmpty { self.keepPlace { NSAnimationContext.runAnimationGroup { $0.duration = 0; self.table.noteHeightOfRows(withIndexesChanged: changed) } } }
            // 已经画着的行还是按旧宽度画的
            if !drawn.isEmpty { self.table.reloadData(forRowIndexes: drawn, columnIndexes: IndexSet(integer: 0)) }
            self.catchUp()
        } }
    }
    /// 按现在的宽度把每一行重新量一遍，画面留在原处
    private func remeasure() {
        settle?.cancel(); settle = nil; loose = []
        let w = scroll.contentView.bounds.width
        guard w > 0, w != width else { return }
        keepPlace { width = w; heights = [:]; table.tableColumns[0].width = w; table.reloadData() }
        if born == nil, !rows.isEmpty { born = clock() }
        if let p = pending { jump(to: p.id, tick: p.tick) }
        fillIfShort()
    }

    private func cell(_ r: Row, pick: PickMark? = nil) -> AnyView { AnyView(view(r).frame(width: max(0, width - Self.side * 2)).padding(.horizontal, Self.side).id(r.id).environment(\.rowExtra, extras[r.id] ?? 0).environment(\.pickMark, pick)) }

    // ---- 给选字用的（见 TextPick） ----
    /// 行没变、这个也没变，字就还画在老地方
    func pickKey(_ r: Row) -> String { "\(cacheKey)|\(width)|\(extras[r.id] ?? 0)" }
    /// 把这一行在屏幕外照原样排一遍，问出每个字画在哪。只在鼠标按下去（和选着字的行重画）时做，屏幕上的那一行不动
    func probe(_ r: Row, old: Bool = false) -> PickLayout? {
        guard width > 0, let i = rows.lastIndex(of: r) else { return nil }
        let p = PickProbe(old: old), host = NSHostingView(rootView: cell(r, pick: PickMark(.probe(p))))
        host.sizingOptions = []; host.frame = NSRect(x: 0, y: 0, width: width, height: tableView(table, heightOfRow: i)); host.layoutSubtreeIfNeeded()
        return p.layout
    }
    /// 气泡（和它底下的按钮、表情回应）画在这一行的哪里。没有气泡的（日期、提示）回 nil。也是在屏幕外照排一遍问出来的
    func bubble(_ r: Row) -> CGRect? {
        guard width > 0, let i = rows.lastIndex(of: r) else { return nil }
        let h = tableView(table, heightOfRow: i), spy = BubbleSpy(), host = NSHostingView(rootView: cell(r))
        RowAlign.spy = spy; defer { RowAlign.spy = nil }
        host.sizingOptions = []; host.frame = NSRect(x: 0, y: 0, width: width, height: h); host.layoutSubtreeIfNeeded()
        return spy.at.map { CGRect(x: Self.side + $0.minX, y: h - $0.height, width: $0.width, height: $0.height) }
    }
    /// 窗口里的这个点落在哪一行、那一行里的什么位置
    func row(under at: NSPoint) -> (Row, CGPoint)? {
        let p = table.convert(at, from: nil), i = table.row(at: p)
        guard rows.indices.contains(i), scroll.contentView.bounds.contains(p) else { return nil }
        let o = table.rect(ofRow: i).origin
        return (rows[i], CGPoint(x: p.x - o.x, y: p.y - o.y))
    }
    func point(_ at: NSPoint, in r: Row) -> CGPoint? {
        guard let i = rows.lastIndex(where: { $0.id == r.id }) else { return nil }
        let p = table.convert(at, from: nil), o = table.rect(ofRow: i).origin
        return CGPoint(x: p.x - o.x, y: p.y - o.y)
    }
    /// 选中的变了：只重画那一行，别的行不动
    func repaint(_ id: String) {
        guard let i = rows.lastIndex(where: { $0.id == id }), i < table.numberOfRows, let v = table.view(atColumn: 0, row: i, makeIfNecessary: false) as? NSHostingView<AnyView> else { return }
        v.rootView = cell(rows[i], pick: picker.mark(rows[i]))
    }

    /// 最后多一行空白：底部留白是列表的一部分，系统自己校正位置时也不会把它吃掉
    func numberOfRows(in tableView: NSTableView) -> Int { width > 0 ? rows.count + 1 : 0 }
    func tableView(_ t: NSTableView, heightOfRow i: Int) -> CGFloat {
        guard i < rows.count else { return Self.foot }
        let r = rows[i]
        if let h = heights[r.id] { return h }
        let x = extras[r.id] ?? 0
        // 上次打开这个会话时量过、内容和宽度都没变：直接用
        if let h = RowHeightCache.height(cacheKey, width: width, row: r, extra: x) { heights[r.id] = h; return h }
        // 带上附带的数当身份：刚量过的就是这一行、行的内容没变只是附带的数变了（预览卡片取到了）时，不换身份量到的还是上一次的高度
        ruler.rootView = AnyView(cell(r).id(x))
        let h = max(1, ruler.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height.rounded(.up))
        heights[r.id] = h
        RowHeightCache.put(cacheKey, width: width, row: r, extra: x, height: h)
        return h
    }
    func tableView(_ t: NSTableView, viewFor c: NSTableColumn?, row i: Int) -> NSView? {
        guard i < rows.count else { return nil }
        let id = NSUserInterfaceItemIdentifier("row")
        let v = t.makeView(withIdentifier: id, owner: nil) as? NSHostingView<AnyView> ?? { let n = NSHostingView(rootView: AnyView(EmptyView())); n.identifier = id; n.sizingOptions = []; return n }()
        v.rootView = cell(rows[i], pick: picker.mark(rows[i]))
        return v
    }
}

/// 右键不弹系统菜单，交给外面画自己的菜单
final class MessageTableView: NSTableView {
    var onRightClick: ((Int, NSPoint) -> Void)?
    /// 可见区往上多算多少点。来新消息的动画期间用：图层的位移把上面的行带进了屏幕，表格自己不知道，会当成滚出去了马上拆掉。
    /// 单独调 prepareContent、单独把行建出来都没用，下一次排版照样拆，只有改可见区管用（实测过）。只影响建哪些行，滚动位置、贴不贴底都不看它
    var ahead: CGFloat = 0
    /// 往下多算多少点：行往下让位时，最底下那几条已经排到屏幕外面了，画面上还在
    var behind: CGFloat = 0
    private func up(_ r: NSRect) -> NSRect {
        let d = max(0, min(ahead, r.minY)), e = max(0, min(behind, bounds.maxY - r.maxY))
        return d + e > 0 && !r.isEmpty ? NSRect(x: r.minX, y: r.minY - d, width: r.width, height: r.height + d + e) : r
    }
    override var visibleRect: NSRect { up(super.visibleRect) }
    override func prepareContent(in rect: NSRect) { super.prepareContent(in: up(rect)) }
    /// 进了窗口、离开窗口
    var onWindow: ((Bool) -> Void)?
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); onWindow?(window != nil) }
    /// 正文选字。按在正文上时表格自己接鼠标，不给行里的按钮：从网址上按住拖动也要能选字。点一下网址该做的事由它代劳
    weak var picker: TextPicker?
    /// 按在空白处、多选时按在哪儿都行：可能要拖着连选，也由表格接鼠标
    weak var sweep: DragPick?
    override func hitTest(_ p: NSPoint) -> NSView? {
        guard let v = super.hitTest(p) else { return nil }
        // 只在左键按下的那一刻去问：要把那一行排一遍，平时鼠标移动、滚动都不做
        guard let e = NSApp.currentEvent, e.type == .leftMouseDown, e.window === window, picker?.wants(e) == true || sweep?.wants(e) == true else { return v }
        return self
    }
    override func mouseDown(with e: NSEvent) {
        // 按住 Control 点就是右键：系统先来问 menu(for:)（自绘菜单已经弹出来了），接着照样发一次按下。这里再当左键点，就会清掉选中的字、顺手打开网址
        if e.modifierFlags.contains(.control) { return }
        let at = e.locationInWindow, shift = e.modifierFlags.contains(.shift)
        if picker?.down(at, clicks: e.clickCount, shift: shift) != true, sweep?.down(at, clicks: e.clickCount, shift: shift) != true { super.mouseDown(with: e) }
    }
    override func mouseDragged(with e: NSEvent) { if picker?.pressing == true { picker?.drag(e.locationInWindow) } else if sweep?.pressing == true { sweep?.drag(e.locationInWindow) } else { super.mouseDragged(with: e) } }
    override func mouseUp(with e: NSEvent) { if picker?.pressing == true { picker?.up(e.locationInWindow) } else if sweep?.pressing == true { sweep?.up(e.locationInWindow) } else { super.mouseUp(with: e) } }
    override func menu(for event: NSEvent) -> NSMenu? { report(event); return nil }
    override func rightMouseDown(with event: NSEvent) { report(event) }
    private func report(_ e: NSEvent) { let i = row(at: convert(e.locationInWindow, from: nil)); if i >= 0 { onRightClick?(i, e.locationInWindow) } }
}
