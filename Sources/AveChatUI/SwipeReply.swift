import SwiftUI
import AppKit
import ChatCore

/// 触控板两指左滑一条消息 = 回复它。这里只管「一次手势走到哪一步」，不碰事件和界面，好测。
/// 和右滑返回（SwipeBack）一样，开头几下先扣着，看清是横着滑再接管；不同的是一上来就是竖着滑的马上放行，一下都不扣：
/// 消息列表的滚动最常用，不能为了等一个横滑让它慢半拍
struct SwipeLeft {
    typealias Sample = SwipeBack.Sample
    typealias Verdict = SwipeBack.Verdict
    private enum Step { case idle, deciding, dragging, passing, coasting }
    /// 滑过这么远松手才算；最多能拉出来多远
    static let enough: CGFloat = 100, most: CGFloat = 120
    private var step = Step.idle
    private var x: CGFloat = 0, y: CGFloat = 0
    var dragging: Bool { step == .dragging }
    var coasting: Bool { step == .coasting }

    /// 回的位移是手指一共往左走了多少（正数）。can 只在手势开头问一次：要去找鼠标下面是哪条消息
    mutating func feed(_ s: Sample, can: () -> Bool) -> Verdict {
        switch s.kind {
        case .began:
            guard abs(s.dy) <= abs(s.dx) || (s.dx == 0 && s.dy == 0), s.dx <= 0, can() else { step = .passing; return .pass }
            step = .deciding; x = -s.dx; y = s.dy; return .hold
        case .changed:
            switch step {
            case .deciding:
                x -= s.dx; y += s.dy
                guard abs(x) + abs(y) >= SwipeBack.slop else { return .hold }
                if x > 0, abs(x) > abs(y) * SwipeBack.bias { step = .dragging; return .grab(x) }
                step = .passing; return .giveBack
            case .dragging: x -= s.dx; return .drag(x)
            case .coasting: return .swallow
            case .idle, .passing: return .pass
            }
        case .ended, .cancelled:
            switch step {
            case .deciding: step = .idle; return .giveBack
            case .dragging: step = .coasting; return .release(x, speed: 0, cancelled: s.kind == .cancelled)
            case .coasting: return .swallow
            case .idle, .passing: step = .idle; return .pass
            }
        case .momentum: return step == .coasting ? .swallow : .pass
        case .momentumEnded: if step == .coasting { step = .idle; return .swallow }; return .pass
        case .other: return .pass
        }
    }
    /// 手指走了 x，消息跟着走多少：到线之前一比一，过了线越拉越紧
    static func pull(_ x: CGFloat) -> CGFloat {
        guard x > 0 else { return 0 }
        return x <= enough ? x : enough + (most - enough) * (1 - exp(-(x - enough) / 40))
    }
}

/// 一张消息列表上的左滑：听触控板、让那一行跟着手指走、右边露出箭头
@MainActor final class SwipeReply {
    struct Hooks {
        /// 现在让不让滑（多选、上面盖着别的层时不让）
        var can: () -> Bool = { false }
        var reply: (ChatMessage) -> Void = { _ in }
        /// 过线时触控板轻轻震一下
        var tick: () -> Void = {}
    }
    static let key = "ave.swipe"
    /// 还挂着几个监听（测试看有没有漏拆）
    static private(set) var alive = 0
    var hooks = Hooks()
    private unowned let d: MessageTableDriver
    private var monitor: Any?, track = SwipeLeft(), held: [NSEvent] = []
    private var aimed: ChatMessage?
    /// 正滑着哪一行、那一行跟着走了多少
    private(set) var row: String?
    private(set) var offset: CGFloat = 0
    /// 过线了
    private(set) var ready = false
    private(set) var badge: ReplyBadge?
    /// 位移挂在哪个行视图上。那条消息没了以后按行号找不到它，视图却会被别的消息接着用：要直接从它身上摘掉
    private weak var pulled: NSView?

    init(_ d: MessageTableDriver) { self.d = d }
    deinit { if let monitor { NSEvent.removeMonitor(monitor) } }

    func listen() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in MainActor.assumeIsolated { self?.take(e) ?? false } ? nil : e }
        Self.alive += 1
    }
    func stop() { reset(); held = []; if let m = monitor { NSEvent.removeMonitor(m); monitor = nil; Self.alive -= 1 } }

    /// 回 true = 这一下归我，别往下传
    func take(_ e: NSEvent) -> Bool {
        let s = SwipeBack.Sample(dx: e.scrollingDeltaX, dy: e.scrollingDeltaY, kind: SwipeListener.kind(e), at: e.timestamp)
        switch track.feed(s, can: { find(e) }) {
        case .pass: return false
        case .hold: held.append(e); return true
        case .giveBack: let l = held; held = []; for h in l { (h.window ?? d.table.window)?.sendEvent(h) }; return false
        case let .grab(x): held = []; if let aimed { begin("m\(aimed.seq)"); drag(x) }; return true
        case let .drag(x): drag(x); return true
        case let .release(_, _, cancelled): release(cancelled: cancelled); return true
        case .swallow: return true
        }
    }
    /// 鼠标下面是不是一条能回复的消息
    private func find(_ e: NSEvent) -> Bool {
        aimed = nil
        guard hooks.can(), let w = d.table.window, e.window == nil || e.window === w, w.attachedSheet == nil, let root = w.contentView?.superview else { return false }
        let at = e.window == nil ? w.convertPoint(fromScreen: e.locationInWindow) : e.locationInWindow
        // 输入区、顶栏盖着的地方不算
        guard root.hitTest(root.convert(at, from: nil))?.isDescendant(of: d.table) == true else { return false }
        aimed = Self.target(d.row(under: at)?.0); return aimed != nil
    }
    static func target(_ r: Row?) -> ChatMessage? { if case let .message(m, _, _, _, _)? = r, !m.recalled, !m.isTip, !m.hidden { return m }; return nil }

    // ---- 跟手 ----
    private var index: Int? { row.flatMap { id in d.rows.lastIndex { $0.id == id } } }
    func begin(_ id: String) {
        reset(); row = id
        let b = ReplyBadge(look: d.table.effectiveAppearance); badge = b; d.table.addSubview(b, positioned: .above, relativeTo: nil)
    }
    func drag(_ x: CGFloat) {
        guard row != nil else { return }
        offset = SwipeLeft.pull(x); place()
        let past = x >= SwipeLeft.enough
        guard past != ready else { return }
        ready = past
        if past { hooks.tick(); badge?.burst() }
    }
    private func place() {
        guard let i = index else { reset(); return }
        if let v = d.table.rowView(atRow: i, makeIfNecessary: false) { hold(v) }
        guard let badge else { return }
        // 很长的一条：箭头放在看得见的那一段中间
        let b = d.scroll.contentView.bounds, r = d.table.rect(ofRow: i), top = max(r.minY, b.minY + d.covered.top), low = min(r.maxY, b.maxY - d.covered.bottom), s = ReplyBadge.side
        badge.setFrameOrigin(NSPoint(x: b.width - offset / 2 - s / 2, y: (top + max(top, low)) / 2 - s / 2))
        badge.progress(min(1, offset / SwipeLeft.enough))
    }
    /// 停在手指那里：图层的位移，行自己不重排
    private func hold(_ v: NSView) {
        if pulled !== v { letGo() }
        v.wantsLayer = true; pulled = v
        let a = CABasicAnimation(keyPath: "transform.translation.x"); a.fromValue = -offset; a.toValue = -offset; a.isAdditive = true; a.duration = 1e6; a.isRemovedOnCompletion = false
        v.layer?.add(a, forKey: Self.key)
    }
    private func letGo() { pulled?.layer?.removeAnimation(forKey: Self.key); pulled = nil }
    func release(cancelled: Bool) {
        guard row != nil else { return }
        let m = ready && !cancelled ? aimed : nil
        let v = pulled; letGo()
        if index != nil, let l = v?.layer {
            if !Motion.reduced {
                let a = CABasicAnimation(keyPath: "transform.translation.x"); a.fromValue = -offset; a.toValue = 0; a.isAdditive = true; a.duration = Motion.Time.row; a.timingFunction = RowMotion.timing(RowMotion.settling)
                l.add(a, forKey: Self.key)
            }
        }
        badge?.leave(); badge = nil; row = nil; offset = 0; ready = false; aimed = nil
        if let m { hooks.reply(m) }
    }
    private func reset() {
        letGo()
        badge?.removeFromSuperview(); badge = nil; row = nil; offset = 0; ready = false
    }
    /// 行变了：滑着的那条还在就跟过去，没了就算了
    func follow() { if row != nil { place() } }
    /// 行视图会被复用
    func dress(_ v: NSView, _ i: Int) {
        guard let row else { return }
        if d.rows.indices.contains(i), d.rows[i].id == row { hold(v) } else if v === pulled { letGo() }
    }
    /// 行视图滚出去、被拆掉：位移不能跟着它去下一条
    func undress(_ v: NSView) { if v === pulled { letGo() } }
}

/// 左滑时右边露出来的圆钮：箭头跟着变大，外圈一点点走满；过线时弹一下、荡开一圈
final class ReplyBadge: NSView {
    static let side: CGFloat = 33
    private let face = CALayer(), arrow = CALayer(), ring = CAShapeLayer(), wave = CAShapeLayer()
    init(look: NSAppearance) {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.side, height: Self.side)); wantsLayer = true
        let mid = CGPoint(x: Self.side / 2, y: Self.side / 2), box = bounds
        var ink = CGColor.black, back = CGColor.white, img: CGImage?
        look.performAsCurrentDrawingAppearance {
            ink = NSColor(Theme.accentInk).cgColor; back = NSColor(Theme.card).cgColor
            let s = NSImage(systemSymbolName: "arrowshape.turn.up.left.fill", accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: 14, weight: .medium).applying(.init(paletteColors: [NSColor(Theme.accentInk)])))
            img = s?.cgImage(forProposedRect: nil, context: nil, hints: [.ctm: AffineTransform(scale: 2)]); if let s { arrow.bounds.size = s.size }
        }
        face.frame = box; face.cornerRadius = Self.side / 2; face.backgroundColor = back; face.shadowOpacity = 0.12; face.shadowRadius = 4; face.shadowOffset = .zero
        arrow.contents = img; arrow.position = mid; arrow.contentsGravity = .resizeAspect
        for l in [ring, wave] { l.frame = box; l.fillColor = nil; l.strokeColor = ink; l.lineWidth = 2 }
        // 从正上方顺着走
        ring.path = CGPath(ellipseIn: box.insetBy(dx: 1, dy: 1), transform: nil); ring.strokeEnd = 0; ring.transform = CATransform3DMakeRotation(-.pi / 2, 0, 0, 1)
        wave.path = ring.path; wave.opacity = 0
        for l in [wave, face, ring, arrow] { layer?.addSublayer(l) }
        setAccessibilityElement(false); progress(0)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    /// 0…1
    func progress(_ k: CGFloat) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer?.opacity = Float(min(1, k * 1.6)); ring.strokeEnd = k; let s = 0.65 + 0.35 * k; arrow.transform = CATransform3DMakeScale(s, s, 1)
        CATransaction.commit()
    }
    func burst() {
        guard !Motion.reduced else { return }
        let bump = CAKeyframeAnimation(keyPath: "transform.scale"); bump.values = [1, 1.1, 1]; bump.keyTimes = [0, 0.57, 1]; bump.duration = 0.35
        arrow.add(bump, forKey: "bump")
        let grow = CABasicAnimation(keyPath: "transform.scale"); grow.fromValue = 1; grow.toValue = 35 / (Self.side / 2)
        let fade = CABasicAnimation(keyPath: "opacity"); fade.fromValue = 0.6; fade.toValue = 0
        let g = CAAnimationGroup(); g.animations = [grow, fade]; g.duration = 0.3; g.timingFunction = .init(name: .easeOut)
        wave.add(g, forKey: "wave")
    }
    /// 松手：0.2 秒缩回去，然后自己走开
    func leave() {
        guard !Motion.reduced else { removeFromSuperview(); return }
        fade(to: 0, Motion.Time.row)
        DispatchQueue.main.asyncAfter(deadline: .now() + Motion.Time.row) { [weak self] in MainActor.assumeIsolated { self?.removeFromSuperview() } }
    }
}
