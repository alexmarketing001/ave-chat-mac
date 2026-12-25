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
    /// 量过的行高按这个名字留着（会话 + 会影响行高的设置）。空的 = 不留
    var cache = ""
    @ViewBuilder let content: (Row) -> Content

    func makeCoordinator() -> MessageTableDriver { MessageTableDriver() }
    func makeNSView(context: Context) -> NSScrollView { apply(context.coordinator); return context.coordinator.scroll }
    func updateNSView(_ v: NSScrollView, context: Context) { apply(context.coordinator); context.coordinator.update(rows, toEnd: toEnd, extra: extra, reach: reach); if let jump { context.coordinator.jump(to: jump.id, tick: jump.tick) } else { context.coordinator.jumpCleared() } }
    private func apply(_ d: MessageTableDriver) {
        d.view = { AnyView(content($0)) }
        d.cacheKey = cache
        d.onAtBottom = { atBottom = $0 }
        d.onNearTop = onNearTop; d.onMenu = onMenu; d.onDouble = onDouble
    }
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

@MainActor final class MessageTableDriver: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    static let side: CGFloat = 20, foot: CGFloat = 14
    /// 行数不超过这么多时，宽度一变马上重新量；再多就等宽度稳定下来（见 resized）
    static let measureNow = 300, settleAfter = 0.15
    let scroll = NSScrollView(), table = MessageTableView()
    var onMenu: (Row, CGPoint) -> Void = { _, _ in }
    var onDouble: (Row) -> Void = { _ in }
    var cacheKey = ""
    private var extras: [String: Int] = [:]
    private var jumped = 0
    /// 表格还没量出宽度时来的跳转：先记着，量出宽度再跳
    private var pending: (id: String, tick: Int)?
    /// 内容不满一屏时已经为哪个开头问过更早的消息了
    private var askedFor = ""
    private var settle: DispatchWorkItem?
    var view: (Row) -> AnyView = { _ in AnyView(EmptyView()) }
    var onAtBottom: (Bool) -> Void = { _ in }
    var onNearTop: () -> Void = {}
    private(set) var rows: [Row] = []
    private var heights: [String: CGFloat] = [:]
    private var width: CGFloat = 0
    private var end = 0
    private(set) var atBottom = true
    private var moving = false
    private let ruler = NSHostingController(rootView: AnyView(EmptyView()))

    override init() {
        super.init()
        let col = NSTableColumn(identifier: .init("m")); table.addTableColumn(col)
        table.headerView = nil; table.style = .plain; table.intercellSpacing = .zero; table.backgroundColor = .clear
        table.selectionHighlightStyle = .none; table.refusesFirstResponder = true; table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = self; table.delegate = self
        table.onRightClick = { [weak self] i, at in
            guard let self, self.rows.indices.contains(i), let w = self.table.window, let h = w.contentView?.bounds.height else { return }
            self.onMenu(self.rows[i], CGPoint(x: at.x, y: h - at.y))
        }
        table.target = self; table.doubleAction = #selector(doubled)
        scroll.documentView = table; scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        scroll.automaticallyAdjustsContentInsets = false
        // 滚动条盖在内容上、不占地方：接着鼠标时系统默认给它单独留 15 点，消息左右就不对称了。插拔鼠标时系统会改回去，所以听着通知再设一次
        scroll.scrollerStyle = .overlay
        NotificationCenter.default.addObserver(self, selector: #selector(overlayScroller), name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
        let clip = scroll.contentView; clip.postsBoundsChangedNotifications = true; clip.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(moved), name: NSView.boundsDidChangeNotification, object: clip)
        NotificationCenter.default.addObserver(self, selector: #selector(resized), name: NSView.frameDidChangeNotification, object: clip)
    }

    @objc private func overlayScroller() { DispatchQueue.main.async { self.scroll.scrollerStyle = .overlay } }
    @objc private func doubled() { let i = table.clickedRow; if rows.indices.contains(i) { onDouble(rows[i]) } }
    /// 滚到某一行，放在中间
    func jump(to id: String, tick: Int) {
        guard tick != jumped else { return }
        // 表格刚建出来、还没量出宽度：行都还没有位置，这时记掉这次跳转等于白用，随后又会滚到底
        guard width > 0 else { pending = (id, tick); return }
        // 找不到这一行也算处理过：免得之后这一行出现时突然跳过去
        pending = nil; jumped = tick
        guard let i = rows.firstIndex(where: { $0.id == id }) else { return }
        let r = table.rect(ofRow: i); go(r.midY - scroll.contentView.bounds.height / 2); moved()
    }
    /// 外面把跳转清掉了：下一次跳转的次数可能又从 1 数起，不能被上一次的记号挡住。还没来得及跳的那一次留着
    func jumpCleared() { jumped = 0 }
    func update(_ new: [Row], toEnd: Int, extra: (Row) -> Int = { _ in 0 }, reach: Int = 0) {
        let jump = toEnd != end; end = toEnd
        let now = Dictionary(new.map { ($0.id, extra($0)) }, uniquingKeysWith: { a, _ in a })
        if new != rows || now != extras {
            // 内容变了的行重新量，没变的用量过的
            let old = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for r in new where old[r.id] != r || extras[r.id] != now[r.id] { heights[r.id] = nil }
            // 只是头尾的留白、日期变了（顶栏多一条、输入框变高）：只动那几行，别的行不拆
            let diff = now == extras && new.count == rows.count ? new.indices.filter { new[$0] != rows[$0] } : nil
            extras = now
            if let diff, width > 0, diff.allSatisfy({ if case .day = new[$0] { return new[$0].id == rows[$0].id }; return false }) {
                let set = IndexSet(diff)
                keepPlace {
                    rows = new
                    NSAnimationContext.runAnimationGroup { $0.duration = 0; table.noteHeightOfRows(withIndexesChanged: set) }
                    table.reloadData(forRowIndexes: set, columnIndexes: IndexSet(integer: 0))
                }
            } else { keepPlace { rows = new; table.reloadData() } }
        }
        if jump { toBottom(animated: true) }
        self.reach = reach; fillIfShort()
    }
    private var reach = 0
    /// 内容不满一屏时滚不动，moved() 里「快到顶了就往上取」永远轮不到，这里补问一次。
    /// 同一个开头只问一次：取失败时界面会重画、又走到这里，不记的话断网时会连着重试、连着弹提示
    private func fillIfShort() {
        guard width > 0, !rows.isEmpty, lowest <= 0 else { return }
        let mark = "\(rows.count)|\(rows.count > 1 ? rows[1].id : "")|\(reach)"
        guard mark != askedFor else { return }
        askedFor = mark; DispatchQueue.main.async { self.onNearTop() }
    }

    /// 改动前记住最上面看得见的那条和它露出多少，改完放回同一个地方；本来贴着底的继续贴底
    private func keepPlace(_ change: () -> Void) {
        moving = true
        let top = scroll.contentView.bounds.minY
        var i = table.row(at: NSPoint(x: 1, y: max(top, 0) + 1))
        // 顶部空白行、日期行不能当锚点：更早的消息会插在它们后面，拿它们当锚点会一直停在顶上、不停往前取
        while rows.indices.contains(i), case .day = rows[i] { i += 1 }
        let mark = rows.indices.contains(i) ? (rows[i].id, table.rect(ofRow: i).minY - top) : nil
        change()
        if atBottom { toBottom(animated: false) }
        else if let (id, gap) = mark, let j = rows.firstIndex(where: { $0.id == id }) { go(table.rect(ofRow: j).minY - gap) }
        moving = false; moved()
    }
    private var lowest: CGFloat { max(0, (rows.isEmpty ? 0 : table.rect(ofRow: rows.count).maxY) - scroll.contentView.bounds.height) }
    private func go(_ y: CGFloat) { scroll.contentView.scroll(to: NSPoint(x: 0, y: min(max(0, y), lowest))); scroll.reflectScrolledClipView(scroll.contentView) }
    private func toBottom(animated: Bool) {
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { go(lowest); return }
        NSAnimationContext.runAnimationGroup { $0.duration = 0.2; scroll.contentView.animator().setBoundsOrigin(NSPoint(x: 0, y: lowest)) } completionHandler: { MainActor.assumeIsolated { self.go(self.lowest) } }
    }

    @objc private func moved() {
        guard !moving, width > 0, !rows.isEmpty else { return }
        let b = scroll.contentView.bounds, low = b.minY >= lowest - 30
        // 可能正在画界面，晚一拍再改状态
        if low != atBottom { atBottom = low; DispatchQueue.main.async { self.onAtBottom(self.atBottom) } }
        if !low, b.minY < b.height { DispatchQueue.main.async { self.onNearTop() } }
    }
    @objc private func resized() {
        let w = scroll.contentView.bounds.width
        guard w > 0 else { return }
        if w == width { settle?.cancel(); settle = nil; if atBottom { go(lowest) } }
        // 行多时每一行都重新量一遍要几秒（5000 条实测 3–6 秒）：拖窗口、侧栏滑出时宽度是连着变的，等它停下来只量一次
        else if width > 0, rows.count > Self.measureNow {
            settle?.cancel()
            let job = DispatchWorkItem { [weak self] in self?.remeasure() }
            settle = job; DispatchQueue.main.asyncAfter(deadline: .now() + Self.settleAfter, execute: job)
            if atBottom { go(lowest) }
        } else { remeasure() }
        fillIfShort()
    }
    /// 按现在的宽度把每一行重新量一遍，画面留在原处
    private func remeasure() {
        settle?.cancel(); settle = nil
        let w = scroll.contentView.bounds.width
        guard w > 0, w != width else { return }
        keepPlace { width = w; heights = [:]; table.tableColumns[0].width = w; table.reloadData() }
        if let p = pending { jump(to: p.id, tick: p.tick) }
        fillIfShort()
    }

    private func cell(_ r: Row) -> AnyView { AnyView(view(r).frame(width: max(0, width - Self.side * 2)).padding(.horizontal, Self.side).id(r.id)) }
    /// 最后多一行空白：底部留白是列表的一部分，系统自己校正位置时也不会把它吃掉
    func numberOfRows(in tableView: NSTableView) -> Int { width > 0 ? rows.count + 1 : 0 }
    func tableView(_ t: NSTableView, heightOfRow i: Int) -> CGFloat {
        guard i < rows.count else { return Self.foot }
        let r = rows[i]
        if let h = heights[r.id] { return h }
        let x = extras[r.id] ?? 0
        // 上次打开这个会话时量过、内容和宽度都没变：直接用
        if let h = RowHeightCache.height(cacheKey, width: width, row: r, extra: x) { heights[r.id] = h; return h }
        ruler.rootView = cell(r)
        let h = max(1, ruler.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height.rounded(.up))
        heights[r.id] = h
        RowHeightCache.put(cacheKey, width: width, row: r, extra: x, height: h)
        return h
    }
    func tableView(_ t: NSTableView, viewFor c: NSTableColumn?, row i: Int) -> NSView? {
        guard i < rows.count else { return nil }
        let id = NSUserInterfaceItemIdentifier("row")
        let v = t.makeView(withIdentifier: id, owner: nil) as? NSHostingView<AnyView> ?? { let n = NSHostingView(rootView: AnyView(EmptyView())); n.identifier = id; n.sizingOptions = []; return n }()
        v.rootView = cell(rows[i])
        return v
    }
}

/// 右键不弹系统菜单，交给外面画自己的菜单
final class MessageTableView: NSTableView {
    var onRightClick: ((Int, NSPoint) -> Void)?
    override func menu(for event: NSEvent) -> NSMenu? { report(event); return nil }
    override func rightMouseDown(with event: NSEvent) { report(event) }
    private func report(_ e: NSEvent) { let i = row(at: convert(e.locationInWindow, from: nil)); if i >= 0 { onRightClick?(i, e.locationInWindow) } }
}
