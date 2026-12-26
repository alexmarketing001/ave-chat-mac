import SwiftUI
import AppKit
import ChatCore

/// 触控板两指左右滑一行会话，露出几个圆钮：往左是置顶、归档，往右是已读 / 未读。滑到底直接做最外面那个。
/// 一次手势走到哪一步，不碰事件和界面，好测。和左滑回复（SwipeLeft）一样，一上来就是竖着滑的马上放行，一下都不扣
struct RowPull {
    typealias Sample = SwipeBack.Sample
    typealias Verdict = SwipeBack.Verdict
    private enum Step { case idle, deciding, dragging, passing, coasting }
    private var step = Step.idle
    private var x: CGFloat = 0, y: CGFloat = 0
    private var trail: [(at: TimeInterval, dx: CGFloat)] = []
    var dragging: Bool { step == .dragging }

    /// 回的位移是手指一共走了多少，往右是正。can 只在手势开头问一次
    mutating func feed(_ s: Sample, can: () -> Bool) -> Verdict {
        switch s.kind {
        case .began:
            guard abs(s.dy) <= abs(s.dx), can() else { step = .passing; return .pass }
            step = .deciding; x = s.dx; y = s.dy; trail = [(s.at, s.dx)]; return .hold
        case .changed:
            switch step {
            case .deciding:
                x += s.dx; y += s.dy; trail.append((s.at, s.dx))
                guard abs(x) + abs(y) >= SwipeBack.slop else { return .hold }
                if abs(x) > abs(y) * SwipeBack.bias { step = .dragging; return .grab(x) }
                step = .passing; return .giveBack
            case .dragging: x += s.dx; trail.append((s.at, s.dx)); trail.removeAll { s.at - $0.at > 0.1 }; return .drag(x)
            case .coasting: return .swallow
            case .idle, .passing: return .pass
            }
        case .ended, .cancelled:
            defer { trail = [] }
            switch step {
            case .deciding: step = .idle; return .giveBack
            case .dragging: step = .coasting; return .release(x, speed: SwipeBack.speed(trail, now: s.at), cancelled: s.kind == .cancelled)
            case .coasting: return .swallow
            case .idle, .passing: step = .idle; return .pass
            }
        case .momentum: return step == .coasting ? .swallow : .pass
        case .momentumEnded: if step == .coasting { step = .idle; return .swallow }; return .pass
        case .other: return .pass
        }
    }
}

/// 尺寸和「停在哪」。偏移量往右是正：正的露出左边那几个，负的露出右边那几个
enum RevealMath {
    static let knob: CGFloat = 40, gap: CGFloat = 10, edge: CGFloat = 10, fling: CGFloat = 50
    enum Rest: Equatable { case closed, open, fire }
    /// n 个钮全露出来要多宽
    static func open(_ n: Int) -> CGFloat { n == 0 ? 0 : edge * 2 + CGFloat(n) * knob + CGFloat(n - 1) * gap }
    /// 滑过多远算到底
    static func full(_ n: Int, width: CGFloat) -> CGFloat { max(open(n) + 20, width * 0.525) }
    /// 手指走到 x，这一行挪多少。那一边没有钮就越拉越紧，最多出去一小截
    static func pull(_ x: CGFloat, left: Int, right: Int, width: CGFloat) -> CGFloat {
        if (x > 0 ? left : right) == 0 { return 16 * (1 - exp(-abs(x) / 60)) * (x < 0 ? -1 : 1) }
        return min(max(x, -width), width)
    }
    /// 松手停在哪。speed 往右是正
    static func rest(_ x: CGFloat, speed: CGFloat, count n: Int, width: CGFloat) -> Rest {
        guard n > 0, x != 0 else { return .closed }
        let far = abs(x), out = speed * (x > 0 ? 1 : -1)
        if far >= full(n, width: width) { return .fire }
        if out < -fling { return .closed }
        return far > open(n) / 2 || out > fling ? .open : .closed
    }
    /// 从外往里数第 i 个钮露出来几成：先露外面的
    static func shown(_ i: Int, far: CGFloat) -> CGFloat { min(1, max(0, (far - edge - CGFloat(i) * (knob + gap)) / knob)) }
}

/// 一个圆钮
struct RevealAct: Identifiable {
    enum Tone { case accent, green, gray }
    let id: String, name: String, icon: String, tone: Tone
    /// 做完这一行多半会从列表里走掉：滑到底时整行先滑出去
    var leaves = false
    let run: @MainActor () -> Void
    @MainActor var color: Color { switch tone { case .accent: ChatListStyle.solid; case .green: Self.green; case .gray: Self.gray } }
    private static let green = RowStyle.dyn(0x1c8a62, 0x23855f)
    static let gray = RowStyle.dyn(0x767b8a, 0x5d606e)
    /// 先写外面的：滑到底做的是第一个
    struct Pair { var left: [RevealAct] = [], right: [RevealAct] = [] }
    @MainActor static func pair(_ id: String, _ app: AppModel) -> Pair {
        guard app.store.group(id) != nil else { return Pair() }
        let local = app.local, pinned = local.isPinned(id), archived = local.isArchived(id)
        let read = ListActions.isUnread(id, app)
            ? RevealAct(id: "read", name: "标为已读", icon: "checkmark.message.fill", tone: .accent) { ListActions.read(id, app) }
            : RevealAct(id: "unread", name: "标为未读", icon: "message.badge.fill", tone: .accent) { ListActions.unread(id, app) }
        return Pair(left: [read], right: [
            RevealAct(id: "archive", name: archived ? "取消归档" : "归档", icon: archived ? "tray.and.arrow.up.fill" : "archivebox.fill", tone: .gray, leaves: true) { ListActions.archive(id, app) },
            RevealAct(id: "pin", name: pinned ? "取消置顶" : "置顶", icon: pinned ? "pin.slash.fill" : "pin.fill", tone: .green) { ListActions.pin(id, app) }
        ])
    }
}

extension ListActions {
    static func isUnread(_ id: String, _ app: AppModel) -> Bool {
        guard let g = app.store.group(id) else { return false }
        return app.store.unread(g) > 0 || app.local.data.unreadMarks.contains(id) || !app.unseenMentions(id).isEmpty
    }
    static func pin(_ id: String, _ app: AppModel) { let was = app.local.isPinned(id); app.local.togglePin(id); app.localOnly(was ? "取消置顶" : "置顶") }
    static func unread(_ id: String, _ app: AppModel) { app.local.data.unreadMarks.insert(id); app.localOnly("标为未读") }
    /// 本机的标记先去掉；没开「同步已读」时只在这台电脑上算，说清楚（往不往服务器写由数据层那道检查管）
    static func read(_ id: String, _ app: AppModel) {
        let store = app.store, n = store.group(id).map { store.unread($0) } ?? 0
        app.local.data.unreadMarks.remove(id); store.clearMentions(id)
        guard n > 0 else { return }
        Task { await store.markRead(id) }
        if !store.canMarkRead { app.toast("已在这台电脑上标为已读（没开「同步已读」，App 里的未读数不变）") }
    }
}

/// 现在滑着哪一行、滑出去多少。放在列表外面：手指每动一下只有那一行重摆，整列不重算
@MainActor @Observable final class RowReveal {
    static let shared = RowReveal()
    static var row: Animation { Motion.reduced ? .easeOut(duration: Motion.Time.fade) : .spring(duration: 0.5, bounce: 0) }
    static var button: Animation { Motion.reduced ? .easeOut(duration: Motion.Time.fade) : .spring(duration: 0.5, bounce: 0.3) }
    private(set) var id: String?
    private(set) var x: CGFloat = 0
    /// 过了「到底」那条线
    private(set) var armed = false
    @ObservationIgnored private(set) var acts = RevealAct.Pair()
    @ObservationIgnored private var from: CGFloat = 0
    @ObservationIgnored private var width: CGFloat = 0
    @ObservationIgnored private var turn = 0
    @ObservationIgnored private var watch: Any?
    /// 停在展开，等人点
    private(set) var resting = false
    @ObservationIgnored var tick: () -> Void = {}
    /// 还挂着点按监听没有（测试看有没有漏拆）
    var watching: Bool { watch != nil }

    func side(_ x: CGFloat) -> [RevealAct] { x > 0 ? acts.left : acts.right }
    func begin(_ id: String, width: CGFloat, acts: RevealAct.Pair) {
        turn += 1
        // 接着上一次停着的地方滑
        from = self.id == id ? x : 0
        if self.id != id { x = 0; armed = false; self.id = id }
        self.acts = acts; self.width = width; resting = false; unwatch()
    }
    func drag(_ dx: CGFloat) {
        guard id != nil else { return }
        x = RevealMath.pull(from + dx, left: acts.left.count, right: acts.right.count, width: width)
        let l = side(x), past = !l.isEmpty && abs(x) >= RevealMath.full(l.count, width: width)
        if past != armed { withAnimation(Self.button) { armed = past }; if past { tick() } }
    }
    func release(speed: CGFloat, cancelled: Bool) {
        guard id != nil else { return }
        let l = side(x)
        switch cancelled ? .closed : RevealMath.rest(x, speed: speed, count: l.count, width: width) {
        case .closed: close()
        case .open:
            let to = RevealMath.open(l.count) * (x > 0 ? 1 : -1)
            withAnimation(Self.row) { x = to; armed = false }
            resting = true; listen()
        case .fire: fire(l[0])
        }
    }
    /// 做一件事。滑到底、点圆钮都走这里
    func fire(_ a: RevealAct) {
        guard id != nil else { return }
        resting = false; unwatch()
        if a.leaves, armed, !Motion.reduced {
            withAnimation(.easeOut(duration: Motion.Time.row)) { x = x > 0 ? width : -width }
            turn += 1; let t = turn
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(Motion.Time.row)); a.run()
                // 等这一行淡掉再放下；它没走（看的那个分组里归档了也还在）就滑回来
                try? await Task.sleep(for: .seconds(Motion.Time.row + 0.05)); if let self, self.turn == t { self.close() }
            }
        } else { a.run(); close() }
    }
    func close(animated: Bool = true) {
        unwatch(); resting = false; turn += 1
        guard id != nil else { return }
        guard animated, x != 0 else { id = nil; x = 0; armed = false; acts = .init(); return }
        let t = turn
        withAnimation(Self.row) { x = 0; armed = false }
        // 滑回去的这一会儿钮还画着，到位了再收
        Task { [weak self] in try? await Task.sleep(for: .seconds(0.5)); if let self, self.turn == t { self.id = nil; self.acts = .init() } }
    }

    // 停在展开时点别处、按 Esc 收回去。只在停着的这一会儿听
    private func listen() {
        guard watch == nil else { return }
        watch = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] e in MainActor.assumeIsolated { self?.take(e) ?? false } ? nil : e }
    }
    private func unwatch() { if let watch { NSEvent.removeMonitor(watch) }; watch = nil }
    /// 圆钮在窗口里的位置（窗口坐标），由那一行报上来：点在钮上的放过去
    @ObservationIgnored weak var zone: NSView?
    func take(_ e: NSEvent) -> Bool {
        if e.type == .keyDown {
            guard e.keyCode == 53, resting else { return false }
            MenuCenter.shared.handledKey = e.timestamp; close(); return true
        }
        if let zone, zone.window === e.window, zone.convert(zone.bounds, to: nil).contains(e.locationInWindow) { return false }
        close()
        // 点别处只是收回去，这一下不当成打开会话
        return e.type == .leftMouseDown
    }
}

/// 垫在整列会话后面，只有一份：滑开的那一行露出来的几个圆钮。那一行自己怎么挪在 DragSort 里
struct RevealUnder: View {
    let ids: [String], row: CGFloat
    private let state = RowReveal.shared
    init(ids: [String], row: CGFloat) { self.ids = ids; self.row = row }
    var body: some View {
        let i = state.id.flatMap { ids.firstIndex(of: $0) }
        ZStack(alignment: .top) { if let i { RevealKnobs(state: state).frame(height: row).offset(y: CGFloat(i) * row).transition(.opacity) } }
            // 归档以后这一行没了：钮跟着淡掉，不是一下子没
            .animation(.easeOut(duration: Motion.Time.fade), value: i == nil)
    }
}

/// 盖在整列会话上面，只有一份：正被拖去分组的那一行淡一点
struct CarryFade: View {
    let ids: [String], row: CGFloat
    var body: some View {
        if let i = ChatCarry.shared.id.flatMap({ ids.firstIndex(of: $0) }) { Theme.card.opacity(0.6).frame(height: row).offset(y: CGFloat(i) * row).allowsHitTesting(false) }
    }
}

private struct RevealKnobs: View {
    let state: RowReveal
    var body: some View {
        let x = state.x, left = x > 0, far = abs(x), l = state.side(x), armed = state.armed
        ZStack(alignment: left ? .leading : .trailing) {
            Color.clear
            ForEach(Array(l.enumerated()), id: \.element.id) { i, a in
                // 到底以后最外面那个拉长，占满露出来的地方，里面的让开
                let k = armed && i > 0 ? 0 : RevealMath.shown(i, far: far), long = armed && i == 0, w = long ? max(RevealMath.knob, far - RevealMath.edge * 2) : RevealMath.knob
                Button { state.fire(a) } label: {
                    Image(systemName: a.icon).font(.system(size: 16, weight: .medium)).foregroundStyle(.white).frame(width: w, height: RevealMath.knob).background(a.color, in: .capsule).contentShape(.capsule)
                }
                .buttonStyle(.press(0.92)).help(a.name).accessibilityLabel(a.name)
                .scaleEffect(Motion.scale(0.4 + 0.6 * k)).opacity(k)
                .padding(left ? .leading : .trailing, RevealMath.edge + CGFloat(i) * (RevealMath.knob + RevealMath.gap))
            }
        }
        .background(alignment: left ? .leading : .trailing) { Zone(state: state).frame(width: far) }
    }
    private struct Zone: NSViewRepresentable {
        let state: RowReveal
        final class V: NSView { override func hitTest(_ p: NSPoint) -> NSView? { nil } }
        func makeNSView(context: Context) -> V { let v = V(); state.zone = v; return v }
        func updateNSView(_ v: V, context: Context) { state.zone = v }
    }
}

/// 垫在整列会话后面：听触控板，按高度算出手指下面是第几行。整个列表只有一个监听，列表不在屏幕上就拆掉
struct RevealListener: NSViewRepresentable {
    let ids: [String], row: CGFloat, on: Bool, app: AppModel
    /// 把自己交给拖动那边换算坐标（见 CarryRows）
    let grip: CarryGrip
    final class V: NSView {
        /// 还挂着几个监听（测试看有没有漏拆）
        static private(set) var alive = 0
        /// 现在屏幕上的那一份
        static private(set) weak var now: V?
        /// 一行会话的正中离窗口顶边多高；不在屏幕上就是 nil
        static func middle(of id: String) -> CGFloat? {
            guard let v = now, let i = v.ids.firstIndex(of: id), let root = v.window?.contentView else { return nil }
            return root.bounds.height - v.convert(CGPoint(x: 0, y: (CGFloat(i) + 0.5) * v.row), to: nil).y
        }
        var ids: [String] = [], row: CGFloat = 0, on = false
        weak var app: AppModel?
        private var monitor: Any?, track = RowPull(), held: [NSEvent] = [], aimed: String?
        override var isFlipped: Bool { true }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window == nil { stop() } else if monitor == nil { start() } }
        private func start() {
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in MainActor.assumeIsolated { self?.take(e) ?? false } ? nil : e }
            Self.alive += 1; Self.now = self
        }
        private func stop() { held = []; aimed = nil; if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil; Self.alive -= 1; RowReveal.shared.close(animated: false) } }
        /// 回 true = 这一下归我，别往下传
        func take(_ e: NSEvent) -> Bool {
            let s = RowPull.Sample(dx: e.scrollingDeltaX, dy: e.scrollingDeltaY, kind: SwipeListener.kind(e), at: e.timestamp), r = RowReveal.shared
            switch track.feed(s, can: { find(e) }) {
            // 列表自己滚起来了：停着的那一行收回去
            case .pass: if r.resting, s.dy != 0 { r.close() }; return false
            case .hold: held.append(e); return true
            case .giveBack: let l = held; held = []; for h in l { (h.window ?? window)?.sendEvent(h) }; return false
            case let .grab(x): held = []; if let aimed, let app { r.tick = { if !app.probing { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) } }; r.begin(aimed, width: bounds.width, acts: RevealAct.pair(aimed, app)); r.drag(x) }; return true
            case let .drag(x): r.drag(x); return true
            case let .release(_, speed, cancelled): r.release(speed: speed, cancelled: cancelled); return true
            case .swallow: return true
            }
        }
        private func find(_ e: NSEvent) -> Bool {
            aimed = nil
            guard on, RowDrag.pins.held == nil, ChatCarry.shared.id == nil, let app, app.ui.menu == nil, app.ui.sheet == nil, app.ui.viewer == nil, ConfirmCenter.shared.current == nil, let w = window, e.window == nil || e.window === w, w.attachedSheet == nil, let scroll = enclosingScrollView, let root = w.contentView?.superview else { return false }
            let at = e.window == nil ? w.convertPoint(fromScreen: e.locationInWindow) : e.locationInWindow
            // 标签栏、列表的头、单栏时盖着的聊天：都不算
            guard scroll.convert(scroll.bounds, to: nil).contains(at), root.hitTest(root.convert(at, from: nil))?.isDescendant(of: scroll) == true else { return false }
            guard let i = ChatRowDrop.index(convert(at, from: nil).y, row: row, count: ids.count) else { return false }
            aimed = ids[i]; return true
        }
    }
    func makeNSView(context: Context) -> V { V() }
    func updateNSView(_ v: V, context: Context) { grip.view = v; v.ids = ids; v.row = row; v.on = on; v.app = app; if !on, RowReveal.shared.id != nil { DispatchQueue.main.async { RowReveal.shared.close(animated: false) } } }
}
