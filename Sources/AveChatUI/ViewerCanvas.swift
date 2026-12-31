import SwiftUI
import AppKit

/// 看大图时画图的那一块：近黑底、当前这张图、滑动翻页时露出来的下一张。飞进飞出、缩放、拖动、旋转、左右翻都在这里。
/// 位置自己算、每一帧自己摆（不用 SwiftUI 的动画）：中途改主意、手指接着拖时，从现在停在哪接着走，不会跳
@MainActor final class ViewerCanvas: NSView {
    /// 图此刻的样子。x、y 是中心（左上角为原点）；w、h 是没转之前的宽高；back 是黑底有多实
    struct Pose: Equatable {
        var x = 0.0, y = 0.0, w = 0.0, h = 0.0, angle = 0.0, corner = 0.0, alpha = 1.0, back = 1.0
        static func mix(_ a: Pose, _ b: Pose, _ t: Double) -> Pose {
            func m(_ k: KeyPath<Pose, Double>) -> Double { a[keyPath: k] + (b[keyPath: k] - a[keyPath: k]) * t }
            return Pose(x: m(\.x), y: m(\.y), w: m(\.w), h: m(\.h), angle: m(\.angle), corner: m(\.corner), alpha: m(\.alpha), back: m(\.back))
        }
        /// 转完以后占的那一块
        var rect: CGRect { let odd = Int((angle / (.pi / 2)).rounded()) % 2 != 0, s = odd ? CGSize(width: h, height: w) : CGSize(width: w, height: h); return CGRect(x: x - s.width / 2, y: y - s.height / 2, width: s.width, height: s.height) }
    }
    private struct Move { var from: Pose, to: Pose, drag: (Double, Double), start: CFTimeInterval, long: Double, curve: (Double) -> Double, flight: Bool, done: () -> Void }

    /// 近黑：参考图上量出来的
    static let ink = CGColor(srgbRed: 0.102, green: 0.102, blue: 0.102, alpha: 1)
    let backdrop = CALayer(), main = CALayer(), side = CALayer()
    private(set) var pose = Pose()
    /// 整张图跟着手指左右挪了多少
    private(set) var drag = 0.0
    private var move: Move?
    private var link: CADisplayLink?, timer: Timer?
    /// 截图检查用：飞到这么多（0…1）就停住
    static var hold: Double?

    /// 图原来多大；还没取到时是 0
    private(set) var natural = CGSize.zero
    private(set) var zoom: CGFloat = 1
    private(set) var offset = CGSize.zero
    /// 往左转了几个 90 度：一直累加，不回头
    private(set) var turns = 0
    /// 头像至少画这么大；视频可以拉大到撑满
    var floor: CGFloat = 0, stretch = false
    /// 飞着的、正在关的时候不理鼠标和触控板
    var locked = false

    /// 画面变了（倍数、位置、挪了多少），外面的按钮跟着变
    var changed: () -> Void = {}
    /// 点了空白、在图上点了右键、翻到第几张（1 下一张、-1 上一张）
    var blank: () -> Void = {}, asked: (CGPoint) -> Void = { _ in }, paged: (Int) -> Void = { _ in }
    /// 下一张、上一张是哪张图：滑的时候露出来。nil = 到头了
    var beside: (Int) -> (image: CGImage?, size: CGSize, stretch: Bool)? = { _ in nil }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true; clipsToBounds = true
        backdrop.backgroundColor = Self.ink; backdrop.opacity = 0
        for l in [main, side] { l.contentsGravity = .resizeAspectFill; l.masksToBounds = true; l.minificationFilter = .trilinear; l.actions = [:] }
        side.isHidden = true
        for l in [backdrop, side, main] { layer?.addSublayer(l) }
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    // ---- 摆在哪 ----
    var box: CGRect { ViewerMath.box(bounds.size) }
    private var fitted: CGSize { ViewerMath.fit(natural, turns: turns, in: box.size, floor: floor, stretch: stretch) }
    /// 转完、放大以后占多大
    private func shown(_ z: CGFloat) -> CGSize { let s = ViewerMath.turned(fitted, turns); return CGSize(width: s.width * z, height: s.height * z) }
    private func reach(_ z: CGFloat) -> CGSize { ViewerMath.reach(shown(z), in: box.size) }
    /// 停稳时的样子
    var rest: Pose {
        let f = fitted, b = box
        return Pose(x: b.midX + offset.width, y: b.midY + offset.height, w: f.width * zoom, h: f.height * zoom, angle: -Double(turns) * .pi / 2)
    }
    var moving: Bool { move != nil }
    var pannable: Bool { let r = reach(zoom); return r.width > 0.5 || r.height > 0.5 }
    /// 鼠标、触控板的位置，从图平时的中心算起
    private func from(_ p: CGPoint) -> CGSize { CGSize(width: p.x - box.midX, height: p.y - box.midY) }

    // ---- 换图 ----
    /// 换到另一张：倍数、位置、角度都清零，不带动画
    func show(_ image: CGImage?, size: CGSize) {
        finish(); natural = size; zoom = 1; offset = .zero; turns = 0; drag = 0
        put(image, on: main); side.isHidden = true
        pose = rest; apply()
    }
    /// 同一张图的原图到了：接着现在的倍数、位置，淡入
    func sharpen(_ image: CGImage, size: CGSize) {
        let was = natural == .zero; natural = size
        if was || main.contents != nil || move == nil { let t = CATransition(); t.type = .fade; t.duration = ViewerMath.fade; main.add(t, forKey: "fade") }
        put(image, on: main)
        if var m = move { if m.to.back > 0 { m.to = rest; move = m } } else { pose = rest; apply() }
    }
    /// 只改宽高，图不换（视频能播了才知道它多大）
    func resize(_ s: CGSize) { natural = s; if move == nil { pose = rest; apply() } }
    private func put(_ image: CGImage?, on l: CALayer) { CATransaction.begin(); CATransaction.setDisableActions(true); l.contents = image; CATransaction.commit() }
    var hasImage: Bool { main.contents != nil }

    private func apply() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        backdrop.frame = bounds; backdrop.opacity = Float(pose.back)
        func set(_ l: CALayer, _ p: Pose, _ dx: Double) {
            l.bounds = CGRect(x: 0, y: 0, width: p.w, height: p.h); l.position = CGPoint(x: p.x + dx, y: p.y)
            l.transform = CATransform3DMakeRotation(p.angle, 0, 0, 1); l.cornerRadius = p.corner; l.opacity = Float(p.alpha)
        }
        set(main, pose, drag)
        // 滑开的时候旁边那一张跟着露出来
        if drag != 0, let n = beside(drag < 0 ? 1 : -1) {
            let f = ViewerMath.fit(n.size, in: box.size, stretch: n.stretch), key = drag < 0 ? "1" : "-1"
            if side.name != key || side.isHidden { side.contents = n.image; side.name = key; side.isHidden = false }
            set(side, Pose(x: box.midX, y: box.midY, w: f.width, h: f.height), drag + (drag < 0 ? bounds.width : -bounds.width))
        } else if !side.isHidden { side.isHidden = true; side.contents = nil }
        CATransaction.commit()
        changed()
    }
    override func layout() {
        super.layout()
        guard pose.back > 0 || move != nil else { return }
        // 窗口变大变小：重新摆，正在走的动画改去新的终点
        if var m = move { if !m.flight { m.to = rest; move = m } } else if !locked { offset = ViewerMath.clamp(offset, reach(zoom)); pose = rest }
        apply()
    }

    // ---- 动画 ----
    private func go(to p: Pose, drag d: Double = 0, _ long: Double, curve: @escaping (Double) -> Double = ViewerMath.easeOut, flight: Bool = false, done: @escaping () -> Void = {}) {
        // 上一段还没走完：从现在这个样子接着走，它要做的收尾照做
        let old = move; move = nil; old?.done()
        move = Move(from: pose, to: p, drag: (drag, d), start: CACurrentMediaTime(), long: Motion.reduced && !flight ? 0.001 : long, curve: curve, flight: flight, done: done)
        tick(); if move != nil { run() }
        // 窗口看不见时系统会停掉刷新：到点还没走完就直接到位，不会卡在半路关不掉
        let start = move?.start
        DispatchQueue.main.asyncAfter(deadline: .now() + long + 0.25) { [weak self] in if let self, let start, self.move?.start == start, Self.hold == nil { self.finish() } }
    }
    private func run() {
        guard link == nil, timer == nil else { return }
        // 截图检查时窗口在屏幕外，跟着屏幕刷新走会停住
        if !Backstage.on, let w = window, w.isVisible { let l = displayLink(target: self, selector: #selector(frame(_:))); l.add(to: .main, forMode: .common); link = l }
        else { let t = Timer(timeInterval: 1 / 120, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }; RunLoop.main.add(t, forMode: .common); timer = t }
    }
    private func halt() { link?.invalidate(); link = nil; timer?.invalidate(); timer = nil }
    @objc private func frame(_ l: CADisplayLink) { tick() }
    private func tick() {
        guard let m = move else { halt(); return }
        let t = min(1, max(0, (CACurrentMediaTime() - m.start) / m.long)), stop = m.flight ? Self.hold : nil
        let e = stop.map { min($0, m.curve(t)) } ?? m.curve(t)
        pose = .mix(m.from, m.to, e); drag = m.drag.0 + (m.drag.1 - m.drag.0) * e
        if t >= 1, stop == nil { pose = m.to; drag = m.drag.1; move = nil; halt(); apply(); m.done() } else { apply() }
    }
    /// 翻过去了却没有换成下一张：滑回来
    func comeBack() { go(to: rest, ViewerMath.page, curve: ViewerMath.glide) }
    /// 正在走的动画直接到位
    func finish() { guard let m = move else { return }; pose = m.to; drag = m.drag.1; move = nil; halt(); apply(); m.done() }
    /// 收摊：不再动，也不做收尾
    func stop() { move = nil; halt(); locked = true }

    // ---- 飞进飞出 ----
    /// at：缩略图现在的位置（自己这块里的坐标）；nil = 没有来处，只淡入
    func enter(from at: CGRect?, corner: CGFloat, done: @escaping () -> Void) {
        locked = true
        let end = rest
        if let at, hasImage { pose = Pose(x: at.midX, y: at.midY, w: at.width, h: at.height, corner: corner, back: 0) } else { pose = end; pose.alpha = 0; pose.back = 0 }
        apply()
        go(to: end, at != nil && hasImage ? ViewerMath.fly : ViewerMath.fade, curve: ViewerMath.glide, flight: true) { [weak self] in self?.locked = false; done() }
    }
    /// 飞回 at；nil = 原来那张不在屏内了，只淡出
    func leave(to at: CGRect?, corner: CGFloat, done: @escaping () -> Void) {
        // 还在飞进来、翻到一半就关：从现在这个样子直接往回走
        move = nil; drag = 0; locked = true; side.isHidden = true
        var end = pose
        if let at, hasImage {
            // 转过的：就近转回正的，不倒着转好几圈
            let whole = (pose.angle / (2 * .pi)).rounded() * 2 * .pi
            end = Pose(x: at.midX, y: at.midY, w: at.width, h: at.height, angle: whole, corner: corner, back: 0)
            go(to: end, ViewerMath.fly, curve: ViewerMath.glide, flight: true, done: done)
        } else { end.alpha = 0; end.back = 0; go(to: end, ViewerMath.fade, flight: true, done: done) }
    }
    /// 落回原处以后，飞的这张淡掉，底下原来那张（带着时间、边框）露出来
    func melt(done: @escaping () -> Void) { var end = pose; end.alpha = 0; go(to: end, ViewerMath.fly / 2, flight: true, done: done) }

    // ---- 缩放、旋转 ----
    /// p：放大时不动的那一点；不给就是画面中间
    func setZoom(_ to: CGFloat, at p: CGPoint? = nil, _ long: Double) {
        guard !locked, natural != .zero else { return }
        let z = ViewerMath.clampZoom(to), m = p.map(from) ?? .zero
        offset = z == 1 ? .zero : ViewerMath.clamp(ViewerMath.zoom(offset, at: m, from: zoom, to: z), reach(z))
        zoom = z; go(to: rest, long)
    }
    func double(at p: CGPoint) { setZoom(zoom > 1.01 ? 1 : ViewerMath.double, at: p, ViewerMath.tap) }
    /// 往左转 90 度。放大着转：看着的那一处还留在中间
    func rotate() {
        guard !locked, natural != .zero else { return }
        turns += 1; offset = ViewerMath.clamp(CGSize(width: offset.height, height: -offset.width), reach(zoom))
        go(to: rest, ViewerMath.spin)
    }
    /// 松手：越界的弹回来
    private func settle() {
        let z = ViewerMath.clampZoom(zoom)
        offset = z == 1 ? .zero : ViewerMath.clamp(z == zoom ? offset : ViewerMath.zoom(offset, at: anchor, from: zoom, to: z), reach(z))
        zoom = z; if pose != rest { go(to: rest, ViewerMath.settle) }
    }
    private var anchor = CGSize.zero, pinched: CGFloat = 1
    override func magnify(with e: NSEvent) { pinch(e.magnification, phase: e.phase, at: convert(e.locationInWindow, from: nil)) }
    func pinch(_ d: CGFloat, phase: NSEvent.Phase, at p: CGPoint) {
        guard !locked, natural != .zero, drag == 0 else { return }
        if phase.contains(.began) { finish(); pinched = zoom }
        if phase.contains(.ended) || phase.contains(.cancelled) { settle(); return }
        pinched = max(0.2, pinched * (1 + d)); anchor = from(p)
        let z = ViewerMath.softZoom(pinched)
        offset = ViewerMath.zoom(offset, at: anchor, from: zoom, to: z); zoom = z
        // 没有放大到超出边的方向一直居中
        let r = reach(z); if z > 1 { offset = ViewerMath.clamp(offset, r) }
        pose = rest; apply()
    }
    override func smartMagnify(with e: NSEvent) { double(at: convert(e.locationInWindow, from: nil)) }

    // ---- 鼠标 ----
    private var pressed: (at: CGPoint, offset: CGSize, inside: Bool, moved: Bool)?
    override func mouseDown(with e: NSEvent) {
        guard !locked else { return }
        window?.makeFirstResponder(self)
        let p = convert(e.locationInWindow, from: nil); pressed = (p, offset, pose.rect.contains(p), false)
    }
    override func mouseDragged(with e: NSEvent) {
        guard !locked, var d = pressed else { return }
        let p = convert(e.locationInWindow, from: nil), by = CGSize(width: p.x - d.at.x, height: p.y - d.at.y)
        if !d.moved { guard hypot(by.width, by.height) > 3 else { return }; d.moved = true; pressed = d; finish(); if pannable { NSCursor.closedHand.set() } }
        guard pannable, d.inside else { return }
        offset = ViewerMath.soft(CGSize(width: d.offset.width + by.width, height: d.offset.height + by.height), reach(zoom)); pose = rest; apply()
    }
    override func mouseUp(with e: NSEvent) {
        guard !locked, let d = pressed else { return }
        pressed = nil
        if d.moved { settle(); window?.invalidateCursorRects(for: self); return }
        if !d.inside { if e.clickCount == 1 { blank() } } else if e.clickCount == 2 { double(at: d.at) }
    }
    /// 点在图上的哪里：0…1，左上角为原点，转过的换回没转之前的
    func spot(_ p: CGPoint) -> CGPoint? { let r = pose.rect; return r.width > 0 && r.height > 0 && r.contains(p) ? QRCode.unturn(CGPoint(x: (p.x - r.minX) / r.width, y: (p.y - r.minY) / r.height), turns) : nil }
    override func rightMouseDown(with e: NSEvent) { let p = convert(e.locationInWindow, from: nil); if !locked, pose.rect.contains(p) { asked(p) } }
    override func resetCursorRects() { if !locked, pannable { addCursorRect(pose.rect.intersection(bounds), cursor: .openHand) } }

    // ---- 双指滑动：放大时平移，没放大时左右翻页 ----
    private enum Swipe { case idle, wait(CGFloat, CGFloat), page, pan(CGSize), dead }
    private var swipe = Swipe.idle, speed: CGFloat = 0, last: TimeInterval = 0
    override func scrollWheel(with e: NSEvent) { scroll(CGSize(width: e.scrollingDeltaX, height: e.scrollingDeltaY), phase: e.phase, coasting: !e.momentumPhase.isEmpty, precise: e.hasPreciseScrollingDeltas, at: e.timestamp) }
    func scroll(_ d: CGSize, phase: NSEvent.Phase, coasting: Bool = false, precise: Bool = true, at now: TimeInterval) {
        guard !locked, pressed == nil else { return }
        // 普通滚轮、松手后的惯性：放大着就平移，碰到边就停
        if phase.isEmpty {
            guard pannable, zoom > 1 else { return }
            if coasting, case .dead = swipe { return }
            finish(); let k: CGFloat = precise ? 1 : 8
            offset = ViewerMath.clamp(CGSize(width: offset.width + d.width * k, height: offset.height + d.height * k), reach(zoom)); pose = rest; apply(); return
        }
        if phase.contains(.began) || phase.contains(.mayBegin) { finish(); speed = 0; last = now; swipe = zoom > 1.01 ? .pan(offset) : .wait(0, 0) }
        if phase.contains(.ended) || phase.contains(.cancelled) {
            switch swipe {
            case .page: release(phase.contains(.cancelled) || now - last > 0.1 ? 0 : speed); swipe = .dead
            case .pan: settle(); swipe = .idle
            default: swipe = .dead
            }
            return
        }
        switch swipe {
        case let .pan(o):
            let n = CGSize(width: o.width + d.width, height: o.height + d.height); swipe = .pan(n)
            offset = ViewerMath.soft(n, reach(zoom)); pose = rest; apply()
        case let .wait(x, y):
            // 先看是横着滑还是竖着滑：竖着的不管
            let x = x + d.width, y = y + d.height; swipe = .wait(x, y)
            if abs(x) + abs(y) > 6 { swipe = abs(x) > abs(y) ? .page : .dead; if case .page = swipe { pull(x, now) } }
        case .page: pull(d.width, now)
        case .idle, .dead: break
        }
    }
    /// 手指总共滑了多少（没打折的）
    private var pulled: CGFloat = 0
    private func pull(_ d: CGFloat, _ now: TimeInterval) {
        if drag == 0 { pulled = 0 }
        let dt = max(0.004, now - last); speed = speed * 0.4 + d / CGFloat(dt) * 0.6; last = now
        pulled += d
        // 到头了：拖得动，但是很重
        drag = beside(pulled < 0 ? 1 : -1) == nil ? pulled * ViewerMath.resist : pulled; apply()
    }
    private func release(_ v: CGFloat) {
        let to = ViewerMath.turnPage(moved: pulled, speed: v, width: bounds.width)
        guard to != 0, beside(to) != nil else { go(to: rest, ViewerMath.page, curve: ViewerMath.glide); return }
        go(to: rest, drag: to > 0 ? -bounds.width : bounds.width, ViewerMath.page, curve: ViewerMath.glide) { [weak self] in self?.paged(to) }
    }
}

/// 把上面那块放进 SwiftUI
struct ViewerCanvasHost: NSViewRepresentable {
    let canvas: ViewerCanvas
    func makeNSView(context: Context) -> ViewerCanvas { canvas }
    func updateNSView(_ v: ViewerCanvas, context: Context) {}
}
