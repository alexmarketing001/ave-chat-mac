import SwiftUI
import AppKit
import ChatCore

/// 动画的公共开关
@MainActor enum Motion {
    /// 测试里用：不看这台电脑的系统设置
    static var forced: Bool?
    /// 系统设置里开了「减弱动态效果」，或者我们自己的「省电」开着：所有滑动都直接到位
    static var reduced: Bool { forced ?? (PowerSave.on || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) }
}

/// 整页盖上来多少（0 完全在右边外面，1 盖满）随时间怎么走。用不回弹的弹簧：先快后慢，
/// 中途改主意（连点、手指拖到一半松开）时位置和速度都接得上。位置能自己算出来，不用去问图层
struct SlideSpring {
    /// 走一次多久看着就到位了。真正停稳（差不到 0.1 点）要 settle 这么久
    static let duration = 0.36, settle = duration * 1.9
    static let omega = 2 * Double.pi / duration
    var from: Double, to: Double, start: CFTimeInterval
    /// 起步时的速度（每秒多少个全程，往盖上来的方向为正）
    var speed: Double
    init(from: Double, to: Double, start: CFTimeInterval, speed: Double = 0) {
        self.from = from; self.to = to; self.start = start
        // 朝着终点太快会冲过头：封在不回弹的弹簧刚好不冲过头的上限
        let d = to - from, most = Self.omega * abs(d)
        self.speed = d >= 0 ? min(speed, most) : max(speed, -most)
    }
    private func at(_ now: CFTimeInterval) -> (x: Double, v: Double) {
        let t = max(0, now - start), w = Self.omega, a = from - to, b = speed + w * a, e = exp(-w * t)
        return (to + (a + b * t) * e, (b - w * (a + b * t)) * e)
    }
    func cover(_ now: CFTimeInterval) -> Double { min(1, max(0, at(now).x)) }
    func velocity(_ now: CFTimeInterval) -> Double { at(now).v }
    func over(_ now: CFTimeInterval) -> Bool { now >= start + Self.settle }
    /// 同一条弹簧交给图层去走。values：盖上来 0 和 1 时这个属性各是多少
    @MainActor func animation(_ path: String, _ values: (Double, Double), on l: CALayer) -> CAAnimation {
        func v(_ c: Double) -> Double { values.0 + (values.1 - values.0) * c }
        let a = CASpringAnimation(keyPath: path), w = Self.omega
        a.mass = 1; a.stiffness = w * w; a.damping = 2 * w
        a.fromValue = v(from); a.toValue = v(to)
        a.initialVelocity = abs(to - from) < 1e-6 ? 0 : speed / (to - from)
        a.duration = Self.settle; a.beginTime = l.convertTime(start, from: nil)
        // 开始前停在起点，走完停在终点（由 SlideView 收尾时一起拆掉）
        a.fillMode = .both; a.isRemovedOnCompletion = false
        return a
    }
}

/// 右边内容区：下面是聊天 / 通讯录 / 设置，整页（资料、聊天分组、分组的编辑页）从右边滑进来盖住它，返回时滑出去；下面那层跟着往左让一小段、稍微变暗。
/// 位移全是图层上的动画，由系统自己走：主线程这时正忙着搭页面、画头像，画面也照样是顺的
/// （先用 SwiftUI 的 offset 做过：每一帧都要主线程来挪，忙起来一顿就是几十毫秒）。
/// 视图本身的位置、大小从头到尾不变：表格不会重新量行高，滚动位置、草稿都在，动画拆掉就是原样。整块裁住，不会盖到左边的列表。
/// ui.pages 是唯一的状态来源，这里只跟着它走（follow）。
/// 一个 SlideView 只管「一页盖着下面一层」。要再往上叠一页（分组页 → 编辑页），那一页自己也是一个 SlideView：
/// 它的「下面」是分组页，上面再滑进编辑页。每一层都是同一套弹簧、收尾、跟手，谁也不用知道自己叠在第几层
@MainActor final class SlideView: NSView {
    /// 下面那一层往左让出多宽（按内容区宽度算）、最多压暗多少
    static let under = 0.28, dim = 0.10
    static let key = "ave.slide"

    private let below: NSView
    private let make: (String) -> NSView
    /// 压在下面那层上的一层黑、上面那页左沿的一道阴影。阴影画成渐变：真阴影要对整页做模糊
    private let veil = PlainView(), edge = PlainView()
    private(set) var page: NSView?
    /// 跟到了哪一页
    private(set) var target: String?
    private(set) var spring: SlideSpring?
    /// 手指正拖着：停在这里
    private var held: Double?
    /// 每次改主意加一：上一次安排的收尾晚到了就不算数
    private var turn = 0
    var clock: () -> CFTimeInterval = CACurrentMediaTime
    /// 自己是从下往上第几个（0 = 最外面，盖着的是聊天区）
    private(set) var depth = 0
    /// 盖在 page 上面的那几页，交给 page 自己去滑
    private var rest: [String] = []
    /// 下面那层等着跟上现在的大小（见 resizeSubviews）
    private var stale = false

    init(below: NSView, page: @escaping (String) -> NSView) {
        self.below = below; make = page
        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: 600))
        wantsLayer = true; clipsToBounds = true
        for v in [below, veil] { fill(v) }
        veil.wantsLayer = true; veil.layer?.backgroundColor = .black; veil.isHidden = true
        let shade = CAGradientLayer()
        shade.colors = [0, 0.035, 0.13].map { CGColor(gray: 0, alpha: $0) }; shade.startPoint = CGPoint(x: 0, y: 0.5); shade.endPoint = CGPoint(x: 1, y: 0.5)
        edge.layer = shade; edge.wantsLayer = true; edge.isHidden = true
        edge.frame = NSRect(x: -18, y: 0, width: 18, height: bounds.height); edge.autoresizingMask = [.height, .maxXMargin]; addSubview(edge)
    }
    required init?(coder: NSCoder) { fatalError() }
    private func fill(_ v: NSView) { v.frame = bounds; v.autoresizingMask = [.width, .height]; v.wantsLayer = true; addSubview(v) }

    /// 屏幕上此刻盖上来多少
    var cover: Double { held ?? spring?.cover(clock()) ?? (target != nil && page != nil ? 1 : 0) }

    // ---- 跟着 ui.pages 走 ----
    /// 从下往上的几页。第一页归自己，其余的归那一页：全关掉时只滑最外面这一层，里面叠着的跟着一起走，不会一层一层地收
    func follow(stack: [String], animated: Bool = true) {
        let same = stack.first != nil && stack.first == target
        rest = Array(stack.dropFirst())
        follow(stack.first, animated: animated)
        // 页面还没搭出来时不用管：put 里会照 rest 直接摆好
        if same { (page as? SlideView)?.follow(stack: rest, animated: animated) }
    }
    /// 现在盖在最上面的那一层
    var top: SlideView { if let p = page as? SlideView, target != nil, p.target != nil { p.top } else { self } }
    /// speed：手指松开时往右的速度（每秒多少点）
    func follow(_ uid: String?, animated: Bool = true, speed: CGFloat = 0) {
        guard uid != target else { return }
        let from = target, at = cover, going = currentSpeed
        target = uid; turn += 1
        freshen()
        let now = turn, move = animated && !Motion.reduced
        guard let uid else {
            guard move, page != nil else { finish(); return }
            // 正滑到一半、或刚从手指上松开：接着走，不能停顿
            if at < 1 || speed != 0 { run(from: at, to: 0, speed: speed == 0 ? going : -Double(speed) / width); return }
            // 盖满着关掉，多半是要去另一个会话（发消息、点共同的群）：下面换会话要一百来毫秒，等它搭好再滑，
            // 不然动画的前半截在搭的时候就过完了，看着像闪一下。换会话的活已经排在主线程上了，排到它后面就行
            held = 1; spring = nil; dress()
            DispatchQueue.main.async { DispatchQueue.main.async { MainActor.assumeIsolated {
                guard self.turn == now else { return }
                self.below.layoutSubtreeIfNeeded()
                self.run(from: 1, to: 0, speed: 0)
            } } }
            return
        }
        // 已经盖着（或正盖上来）的时候换成另一个人：直接换内容，不再滑一次
        if from != nil, page != nil { put(uid); return }
        guard move else { put(uid); held = nil; spring = nil; dress(); return }
        // 晚一拍再搭页面：连着改几次只算最后一次
        DispatchQueue.main.async { MainActor.assumeIsolated {
            guard self.turn == now else { return }
            let half = self.page != nil ? self.cover : 0, speed = self.currentSpeed
            // 先把整页搭好、画好再起步，搭页面的时间不算在动画里
            self.put(uid); self.held = half; self.spring = nil; self.dress()
            self.layoutSubtreeIfNeeded(); self.page?.displayIfNeeded()
            self.run(from: half, to: 1, speed: speed)
        } }
    }
    private var width: Double { max(1, bounds.width) }
    private var currentSpeed: Double { held == nil ? spring?.velocity(clock()) ?? 0 : 0 }

    private func put(_ uid: String) {
        page?.removeFromSuperview()
        let p = make(uid); fill(p); page = p
        if let p = p as? SlideView { p.depth = depth + 1; p.follow(stack: rest, animated: false) }
        addSubview(edge, positioned: .below, relativeTo: p)
    }
    /// 空搭一页就扔：不放进窗口，谁也看不见
    func rehearse(_ uid: String) { let p = make(uid); p.frame = bounds; p.layoutSubtreeIfNeeded() }
    private func run(from: Double, to end: Double, speed: Double) {
        turn += 1; let now = turn
        held = nil; spring = SlideSpring(from: from, to: end, start: clock() + 0.01, speed: speed)
        dress()
        // 按时间收尾，不等系统报动画结束：窗口被挡住时系统不一定报，会留下一层看不见的页面
        DispatchQueue.main.asyncAfter(deadline: .now() + SlideSpring.settle + 0.03) { MainActor.assumeIsolated { if self.turn == now { self.finish() } } }
    }
    /// 走完了：图层上的动画全拆掉。关着就把页面也拆了，不留下看不见的层
    private func finish() {
        held = nil; spring = nil
        if target == nil { page?.removeFromSuperview(); page = nil }
        dress()
    }

    /// 把此刻该有的样子挂到图层上
    private func dress() {
        let still = spring == nil && held == nil, w = width
        veil.isHidden = still; edge.isHidden = still
        if still { [below, veil, edge, page].forEach { $0?.layer?.removeAnimation(forKey: Self.key) }; return }
        func put(_ v: NSView?, _ path: String, _ values: (Double, Double)) {
            guard let l = v?.layer else { return }
            if let spring { l.add(spring.animation(path, values, on: l), forKey: Self.key) } else {
                // 手指拖着：用一段停住不动的动画，不改图层自己的属性（那是系统管的，随时会被改回去）
                let c = held ?? 0, a = CABasicAnimation(keyPath: path)
                a.fromValue = values.0 + (values.1 - values.0) * c; a.toValue = a.fromValue
                a.duration = 1; a.fillMode = .both; a.isRemovedOnCompletion = false
                l.add(a, forKey: Self.key)
            }
        }
        put(page, "transform.translation.x", (w, 0)); put(edge, "transform.translation.x", (w, 0))
        put(below, "transform.translation.x", (0, -Self.under * w)); put(veil, "opacity", (0, Self.dim))
    }

    // ---- 触控板跟手 ----
    private var grabbed = 0.0
    /// 手指开始拖：从屏幕上此刻的位置接着走（可能还在滑进来的半路上）
    func grab() { guard page != nil else { return }; freshen(); turn += 1; let c = cover; held = c; spring = nil; grabbed = (1 - c) * width; dress() }
    func drag(_ dx: CGFloat) { guard held != nil, target != nil else { return }; held = 1 - min(1, max(0, (grabbed + dx) / width)); dress() }
    /// 松手：该返回就回 true（由外面改 ui.pages），否则弹回去盖满
    func letGo(_ dx: CGFloat, speed: CGFloat, cancelled: Bool) -> Bool {
        guard held != nil, target != nil else { return false }
        if !cancelled, Self.goesBack(offset: grabbed + dx, speed: speed, width: width) { return true }
        if Motion.reduced { finish() } else { run(from: cover, to: 1, speed: -Double(speed) / width) }
        return false
    }
    /// 松手时去哪：甩得够快听方向的，否则看拖过了多少
    static func goesBack(offset: CGFloat, speed: CGFloat, width: CGFloat) -> Bool {
        if speed > 450 { return offset > 0 }
        if speed < -450 { return false }
        return offset > width * 0.4
    }

    /// 大小变了：露着的都跟上。被整页盖住的那层看不见，先不跟：聊天区换一次宽度要把每一行重新量一遍，
    /// 拖窗口、收起分组栏时一帧一次会卡。停下来以后（或者马上要露出来时）再跟一次
    override func resizeSubviews(withOldSize old: NSSize) {
        for v in subviews {
            if v === edge { v.frame = NSRect(x: -18, y: 0, width: 18, height: bounds.height) } else if v !== below { v.frame = bounds }
        }
        guard below.frame != bounds else { return }
        // 露着的：跟着这一轮排版走，不在这里另排
        guard target != nil, page != nil, spring == nil, held == nil else { stale = false; below.frame = bounds; return }
        stale = true; let size = bounds.size
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { MainActor.assumeIsolated { if self.bounds.size == size { self.freshen() } } }
    }
    /// 大于 0：正让被盖住的那层跟上大小
    private(set) var easing = 0
    /// 被盖住的那层跟上现在的大小。消息多时每一行重新量一遍要半秒，这期间点什么都没反应：让消息列表先量看得见的，别的分批补
    private func freshen() {
        guard stale else { return }
        stale = false
        guard below.frame != bounds else { return }
        easing += 1
        below.frame = bounds
        // 这里可能正在 SwiftUI 的更新里头，不能当场排版；晚一拍排完再收回
        DispatchQueue.main.async { MainActor.assumeIsolated { self.below.layoutSubtreeIfNeeded(); self.easing -= 1 } }
    }

    /// 这个视图外面的那层整页是不是正让它跟上大小：是的话消息列表分批量（见 freshen）
    static func easing(_ v: NSView) -> Bool {
        var p: NSView? = v
        while let x = p { if let s = x as? SlideView, s.easing > 0 { return true }; p = x.superview }
        return false
    }
    /// 这个视图现在是不是被整页盖着
    static func covers(_ v: NSView) -> Bool {
        var p: NSView? = v
        while let x = p { if let s = x.superview as? SlideView, s.below === x, s.target != nil { return true }; p = x.superview }
        return false
    }
    /// 这个视图在不在右边内容区里（盖着的、被盖着的都算）
    static func holds(_ v: NSView) -> Bool { var p: NSView? = v; while let x = p { if x is SlideView { return true }; p = x.superview }; return false }

    /// 盖着时只有上面那页收点击（还没搭好就谁也不收）；滑出去的页面马上不收了，点的就是下面
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let p = superview.map({ convert(point, from: $0) }), bounds.contains(p) else { return nil }
        return target != nil ? page?.hitTest(p) ?? self : below.hitTest(p)
    }
    /// 读屏也只读得到露着的那一层
    override func accessibilityChildren() -> [Any]? { target != nil ? (page.map { [$0] } ?? []) : [below] }

    /// 截图检查用：停在半路上
    func hold(_ v: Double) { turn += 1; spring = nil; held = v; dress() }
}

/// 只有一层颜色，不收点击
private final class PlainView: NSView { override func hitTest(_ point: NSPoint) -> NSView? { nil } }

/// 放进 SwiftUI 里用。下面那层和每一页各是一块独立的 SwiftUI 内容：各自更新，动画期间谁也不用跟着重算
/// single：窗口窄、只放得下一栏。最底下那层换成列表，聊天（设置、通讯录的一页）自己也是盖上来的一页
struct SlideStage: View {
    @Environment(AppModel.self) private var app
    var single = false
    var body: some View {
        let ui = app.ui
        SlideHost(app: app, pages: (single && ui.frame.detail ? [SlideHost.detail] : []) + ui.pages.map(\.key), single: single)
            // Esc 只在真的盖着的时候听：正在滑出去的页面不能再吃掉一次 Esc。上面还开着大图时先归大图
            .background { if !ui.pages.isEmpty { Color.clear.modifier(EscCatcher(pass: { ui.viewer != nil || PageFocus.typingBeside($0.window) }) { ui.escape() }) } }
            // 换到别的会话就收起来；会话列表里右键「查看群资料」是一边换过去一边打开的，那一页要留住
            .onChange(of: app.store.selected) { _, id in if !(single && id == nil), ui.info == nil || ui.info != id { ui.closePages() } }
            .onChange(of: ui.contact) { ui.closePages() }
    }
}
/// 收不收鼠标。上面盖着别的整页、大图、右键菜单、面板、确认框时不收：每一层都是单独的一块 SwiftUI，不知道自己被盖住，
/// 鼠标停在上面那层的空白处时，会冒出下面按钮的提示文字。
/// 正在滑出去的那一页也不收：双击时系统把第二下直接送给第一下点中的那个视图，不再问一遍这里是谁，不挡就会又返回一层
/// 不用 isHidden 藏起来（试过）：藏着的时候来一条消息，表格就把看得见的行全拆掉，返回、一抓住往右拖时都要当场重建，会顿一下
private struct Uncovered: ViewModifier {
    @Environment(AppModel.self) private var app
    /// 自己是第几层：0 是聊天 / 通讯录 / 设置（单栏时是列表），往上每盖一页加一
    let depth: Int
    func body(content: Content) -> some View {
        let ui = app.ui
        content.allowsHitTesting(ui.covers == depth && ui.viewer == nil && ui.menu == nil && ui.sheet == nil && RowPanelState.shared.stack.isEmpty && ConfirmCenter.shared.current == nil)
    }
}
private struct SlideHost: NSViewRepresentable {
    let app: AppModel, pages: [String], single: Bool
    /// 单栏时聊天（设置、通讯录的一页）自己那一层
    static let detail = "#detail"
    /// 盖着时要听的两样：触控板返回、键盘焦点
    @MainActor final class Ears { let swipe = SwipeListener(), focus = PageFocus(); var tab = Tab.chats; func stop() { swipe.stop(); focus.stop() } }
    func makeCoordinator() -> Ears { Ears() }
    func makeNSView(context: Context) -> SlideView {
        let app = app, single = single
        func slide(_ below: NSView, _ depth: Int) -> SlideView {
            SlideView(below: below) { key in
                if key == Self.detail { return slide(host(DetailArea().modifier(Uncovered(depth: depth + 1))), depth + 1) }
                let page = CoverPage(key: key), v = CoverPageView(page: page, level: depth - (single && app.ui.frame.detail ? 1 : 0), folders: app.local.data.folders, chats: FolderEditPage.order(page, app))
                return slide(host(v.modifier(Uncovered(depth: depth + 1))), depth + 1)
            }
        }
        func host<V: View>(_ v: V) -> NSView {
            let h = NSHostingView(rootView: AnyView(v.frame(maxWidth: .infinity, maxHeight: .infinity).environment(app).environment(\.imageLoader, app.loader).probeLook()))
            // 大小由外面定，也不给标题栏让位置（窗口没有标题栏，内容顶到最上面）
            h.sizingOptions = []; h.safeAreaRegions = []
            return h
        }
        // 单栏时底下是会话列表，不空搭
        if single { return slide(host(ListSide().modifier(Uncovered(depth: 0))), 0) }
        let v = slide(host(DetailArea().modifier(Uncovered(depth: 0))), 0)
        if !Self.warmed { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak v] in MainActor.assumeIsolated { Self.warm(v, app) } } }
        return v
    }
    private static var warmed = false
    /// 刚启动、还没人动手时，把资料页空搭一次再扔掉。每种视图系统头一回搭都要现查类型、备玻璃，第一次点开时这些全挤在起步那一下里；查过的系统自己记着，往后就快了
    private static func warm(_ v: SlideView?, _ app: AppModel) {
        guard !warmed, !app.lock.locked, let v, v.window != nil, v.target == nil else { return }
        // 挑一个别人：自己那一页少几个钮
        warmed = true; v.rehearse(CoverPage.person(app.store.people.keys.first { $0 != app.store.me } ?? "-").key)
    }
    func updateNSView(_ v: SlideView, context: Context) {
        // 页面刚建出来就盖着（换主色会整页重建）：直接摆好
        // 单栏时用快捷键换到通讯录、设置：聊天那一页直接收掉。滑出去的话，里面已经换成了新的一页，会闪过一张空的
        let ears = context.coordinator, hop = single && ears.tab != app.ui.tab
        ears.tab = app.ui.tab
        v.follow(stack: pages, animated: v.window != nil && !hop)
        if !pages.isEmpty { context.coordinator.swipe.start(v, app.ui, single: single); context.coordinator.focus.start(v) } else { context.coordinator.stop() }
    }
    /// 给多大就多大。不写的话，每敲一个字系统都要把整块聊天区的约束过一遍来问「想要多大」，打字时最大的一块开销就在这
    func sizeThatFits(_ p: ProposedViewSize, nsView: SlideView, context: Context) -> CGSize? { p.replacingUnspecifiedDimensions(by: CGSize(width: 600, height: 600)) }
    static func dismantleNSView(_ v: SlideView, coordinator: Ears) { coordinator.stop() }
}

/// 盖上来的一页里画什么
private struct CoverPageView: View {
    @Environment(AppModel.self) private var app
    let page: CoverPage
    /// 自己下面还盖着几页
    let level: Int
    /// 搭页面那一刻的分组、编辑页里会话的顺序
    let folders: [LocalData.Folder], chats: [String]
    var body: some View {
        // 按「只留下面几页」退，不按「退一页」：连着来两下也只退自己这一层
        let ui = app.ui, level = level, back = { ui.keepPages(level) }
        switch page {
        case let .person(uid): PersonPage(uid: uid, back: back)
        case let .info(chat): GroupInfoPage(chat: chat, fresh: GroupInfoPage.fresh(app, chat), back: back)
        case .folders: FoldersPage(back: back)
        case let .folder(id): FolderEditPage(id: id, start: folders.first { $0.id == id }, order: chats, back: back)
        }
    }
}

/// 左上角的圆形返回按钮：群资料、个人资料、聊天分组页、编辑页都用它
struct PageBack: View {
    @Environment(AppModel.self) private var app
    let action: () -> Void
    var body: some View {
        // 双击的第二下不算：第一下已经退了一层，第二下会落在刚露出来、位置正好一样的下一个返回钮上
        IconButton(icon: "chevron.left", help: "返回（Esc）", size: 36, look: .glass, glyph: 15) { if AppModel.clicks(NSApp.currentEvent) != 2 { action() } }
            .accessibilityLabel("返回").padding(.leading, 12 + (app.ui.frame.single ? AppShell.lights : 0)).padding(.top, 8)
    }
}
