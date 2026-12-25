import SwiftUI
import AppKit

/// 动画的公共开关
@MainActor enum Motion {
    /// 测试里用：不看这台电脑的系统设置
    static var forced: Bool?
    /// 系统设置里开了「减弱动态效果」：所有滑动都直接到位
    static var reduced: Bool { forced ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
}

/// 资料页盖上来多少（0 完全在右边外面，1 盖满）随时间怎么走。用不回弹的弹簧：先快后慢，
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

/// 右边内容区：下面是聊天 / 通讯录 / 设置，资料页从右边滑进来盖住它，返回时滑出去；下面那层跟着往左让一小段、稍微变暗。
/// 位移全是图层上的动画，由系统自己走：主线程这时正忙着搭资料页、画头像，画面也照样是顺的
/// （先用 SwiftUI 的 offset 做过：每一帧都要主线程来挪，忙起来一顿就是几十毫秒）。
/// 视图本身的位置、大小从头到尾不变：表格不会重新量行高，滚动位置、草稿都在，动画拆掉就是原样。整块裁住，不会盖到左边的列表。
/// ui.profile 是唯一的状态来源，这里只跟着它走（follow）
@MainActor final class SlideView: NSView {
    /// 下面那一层往左让出多宽（按内容区宽度算）、最多压暗多少
    static let under = 0.28, dim = 0.10
    static let key = "ave.slide"

    private let below: NSView
    private let make: (String) -> NSView
    /// 压在下面那层上的一层黑、资料页左沿的一道阴影。阴影画成渐变：真阴影要对整页做模糊
    private let veil = PlainView(), edge = PlainView()
    private(set) var page: NSView?
    /// 跟到了 ui.profile 的哪个值
    private(set) var target: String?
    private(set) var spring: SlideSpring?
    /// 手指正拖着：停在这里
    private var held: Double?
    /// 每次改主意加一：上一次安排的收尾晚到了就不算数
    private var turn = 0
    var clock: () -> CFTimeInterval = CACurrentMediaTime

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

    // ---- 跟着 ui.profile 走 ----
    /// speed：手指松开时往右的速度（每秒多少点）
    func follow(_ uid: String?, animated: Bool = true, speed: CGFloat = 0) {
        guard uid != target else { return }
        let from = target, at = cover, going = currentSpeed
        target = uid; turn += 1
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
        addSubview(edge, positioned: .below, relativeTo: p)
    }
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
    func grab() { guard page != nil else { return }; turn += 1; let c = cover; held = c; spring = nil; grabbed = (1 - c) * width; dress() }
    func drag(_ dx: CGFloat) { guard held != nil else { return }; held = 1 - min(1, max(0, (grabbed + dx) / width)); dress() }
    /// 松手：该返回就回 true（由外面改 ui.profile），否则弹回去盖满
    func letGo(_ dx: CGFloat, speed: CGFloat, cancelled: Bool) -> Bool {
        guard held != nil else { return false }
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

    /// 盖着时只有资料页收点击（还没搭好就谁也不收）；滑出去的页面马上不收了，点的就是下面
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let p = superview.map({ convert(point, from: $0) }), bounds.contains(p) else { return nil }
        return target != nil ? page?.hitTest(p) ?? self : below.hitTest(p)
    }

    /// 截图检查用：停在半路上
    func hold(_ v: Double) { turn += 1; spring = nil; held = v; dress() }
}

/// 只有一层颜色，不收点击
private final class PlainView: NSView { override func hitTest(_ point: NSPoint) -> NSView? { nil } }

/// 放进 SwiftUI 里用。下面那层和资料页各是一块独立的 SwiftUI 内容：各自更新，动画期间谁也不用跟着重算
struct SlideStage: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let ui = app.ui
        SlideHost(app: app, profile: ui.profile)
            // Esc 只在真的盖着的时候听：正在滑出去的页面不能再吃掉一次 Esc
            .background { if ui.profile != nil { Color.clear.modifier(EscCatcher { ui.profile = nil }) } }
    }
}
/// 下面那一层。上面盖着资料页、大图、右键菜单、面板、确认框时不收鼠标：它是单独的一块 SwiftUI，不知道自己被盖住，
/// 鼠标停在上面那层的空白处时，会冒出下面按钮的提示文字。
/// 不用 isHidden 藏起来（试过）：藏着的时候来一条消息，表格就把看得见的行全拆掉，返回、一抓住往右拖时都要当场重建，会顿一下
private struct UnderPage: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let ui = app.ui
        DetailArea().allowsHitTesting(ui.profile == nil && ui.viewer == nil && ui.menu == nil && RowPanelState.shared.stack.isEmpty && ConfirmCenter.shared.current == nil)
    }
}
private struct SlideHost: NSViewRepresentable {
    let app: AppModel, profile: String?
    func makeCoordinator() -> SwipeListener { SwipeListener() }
    func makeNSView(context: Context) -> SlideView {
        let app = app
        func host<V: View>(_ v: V) -> NSView {
            let h = NSHostingView(rootView: AnyView(v.frame(maxWidth: .infinity, maxHeight: .infinity).environment(app).environment(\.imageLoader, app.loader)))
            // 大小由外面定，也不给标题栏让位置（窗口没有标题栏，内容顶到最上面）
            h.sizingOptions = []; h.safeAreaRegions = []
            return h
        }
        return SlideView(below: host(UnderPage())) { uid in host(PersonPage(uid: uid) { app.ui.profile = nil }) }
    }
    func updateNSView(_ v: SlideView, context: Context) {
        // 页面刚建出来就盖着（换主色会整页重建）：直接摆好
        v.follow(profile, animated: v.window != nil)
        if profile != nil { context.coordinator.start(v, app.ui) } else { context.coordinator.stop() }
    }
    static func dismantleNSView(_ v: SlideView, coordinator: SwipeListener) { coordinator.stop() }
}
