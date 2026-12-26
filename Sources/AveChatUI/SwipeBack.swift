import SwiftUI
import AppKit

/// 触控板两指右滑返回：一次手势走到哪一步。只管判断，不碰事件和界面，好测。
/// 刚开始的几下先扣着不往下传：等看清是横着滑还是竖着滑。竖着滑就把扣着的还给滚动区（不然滚动区已经开始滚了又收不到结尾）
struct SwipeBack {
    enum Kind { case began, changed, ended, cancelled, momentum, momentumEnded, other }
    struct Sample { var dx: CGFloat, dy: CGFloat, kind: Kind, at: TimeInterval }
    enum Verdict: Equatable {
        /// 不归我管，照常往下传
        case pass
        /// 先扣着
        case hold
        /// 竖着滑的：把扣着的几下连同这一下都还回去
        case giveBack
        /// 从这一下起归我；dx = 手指一共往右走了多少
        case grab(CGFloat), drag(CGFloat)
        case release(CGFloat, speed: CGFloat, cancelled: Bool)
        /// 吞掉（松手后的惯性）
        case swallow
    }
    private enum Step { case idle, deciding, dragging, passing, coasting }
    /// 走出这么远才判断方向；横的要明显多过竖的才接管
    static let slop: CGFloat = 5, bias: CGFloat = 1.5
    private var step = Step.idle
    private var x: CGFloat = 0, y: CGFloat = 0
    private var trail: [(at: TimeInterval, dx: CGFloat)] = []
    /// 松手后的惯性还没过完
    var coasting: Bool { step == .coasting }
    var dragging: Bool { step == .dragging }

    /// can：这一下能不能开始一次新的返回手势（在内容区里、上面没有别的层）
    mutating func feed(_ s: Sample, can: Bool) -> Verdict {
        switch s.kind {
        case .began:
            guard can else { step = .passing; return .pass }
            step = .deciding; x = s.dx; y = s.dy; trail = [(s.at, s.dx)]
            return .hold
        case .changed:
            switch step {
            case .deciding:
                x += s.dx; y += s.dy; trail.append((s.at, s.dx))
                guard abs(x) + abs(y) >= Self.slop else { return .hold }
                if x > 0, abs(x) > abs(y) * Self.bias { step = .dragging; return .grab(x) }
                step = .passing; return .giveBack
            case .dragging: x += s.dx; trail.append((s.at, s.dx)); trail.removeAll { s.at - $0.at > 0.1 }; return .drag(x)
            case .coasting: return .swallow
            case .idle, .passing: return .pass
            }
        case .ended, .cancelled:
            defer { trail = [] }
            switch step {
            case .deciding: step = .idle; return .giveBack
            case .dragging:
                step = .coasting
                return .release(x, speed: Self.speed(trail, now: s.at), cancelled: s.kind == .cancelled)
            case .coasting: return .swallow
            case .idle, .passing: step = .idle; return .pass
            }
        case .momentum: return step == .coasting ? .swallow : .pass
        case .momentumEnded: if step == .coasting { step = .idle; return .swallow }; return .pass
        case .other: return .pass
        }
    }
    /// 松手时的速度（每秒多少点）：只看最后 0.1 秒，手指停住了再抬起来就是 0
    static func speed(_ trail: [(at: TimeInterval, dx: CGFloat)], now: TimeInterval) -> CGFloat {
        let near = trail.filter { now - $0.at <= 0.1 }
        guard let first = near.first, near.count > 1 else { return 0 }
        // 第一下的位移是它之前那一小段走出来的，不算
        return near.dropFirst().reduce(0) { $0 + $1.dx } / CGFloat(max(0.008, near.last!.at - first.at))
    }
}

/// 有整页盖着的时候听触控板。页面关了一定拆掉监听；只有刚滑完、惯性还没过去时多留一会儿，免得那点惯性漏给下面的聊天区
@MainActor final class SwipeListener: ScrollTaker {
    /// 还挂着几个监听（测试看有没有漏拆）
    static private(set) var alive = 0
    private var on = false, swipe = SwipeBack(), held: [NSEvent] = [], wanted = false
    private weak var view: SlideView?, ui: UIState?
    /// 单栏：最外面那层盖着的是列表，不算在 ui.pages 里
    private var single = false
    /// 手指抓着的是哪一层：最上面的那一层
    private weak var grabbed: SlideView?

    func start(_ v: SlideView, _ ui: UIState, single: Bool = false) {
        view = v; self.ui = ui; self.single = single; wanted = true
        guard !on else { return }
        on = true; ScrollTurns.shared.join(self); Self.alive += 1
    }
    func stop() {
        guard wanted else { return }
        wanted = false; held = []
        if swipe.dragging || swipe.coasting { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { MainActor.assumeIsolated { self.remove() } } } else { remove() }
    }
    private func remove() { guard !wanted, on else { return }; on = false; ScrollTurns.shared.leave(self); Self.alive -= 1 }
    var home: NSWindow? { view?.window }

    static func kind(_ e: NSEvent) -> SwipeBack.Kind {
        // 普通鼠标滚轮没有「开始 / 结束」，也不是一点一点的位移：不参与
        guard e.hasPreciseScrollingDeltas else { return .other }
        if e.momentumPhase.contains(.ended) || e.momentumPhase.contains(.cancelled) { return .momentumEnded }
        if !e.momentumPhase.isEmpty { return .momentum }
        if e.phase.contains(.began) { return .began }
        if e.phase.contains(.changed) || e.phase.contains(.stationary) { return .changed }
        if e.phase.contains(.ended) { return .ended }
        if e.phase.contains(.cancelled) { return .cancelled }
        return .other
    }
    func hear(_ e: NSEvent) -> ScrollSay {
        // scrollingDeltaX 已经按系统的「自然滚动」换过方向：内容该往右走就是正的，和系统里别处「两指返回」是同一个方向，不再自己翻
        let v = swipe.feed(.init(dx: e.scrollingDeltaX, dy: e.scrollingDeltaY, kind: Self.kind(e), at: e.timestamp), can: can(e))
        switch v {
        case .pass: return .pass
        case .hold: held.append(e); return .mine
        case .giveBack: let l = held; held = []; return .back(l)
        case let .grab(x): held = []; if wanted { grabbed = view?.top; grabbed?.grab(); grabbed?.drag(x) }; return .mine
        case let .drag(x): if wanted { grabbed?.drag(x) }; return .mine
        case let .release(x, speed, cancelled):
            // 拖到一半别处已经把这一页关了：不再管
            guard wanted, let view = grabbed, view.letGo(x, speed: speed, cancelled: cancelled) else { return .mine }
            view.follow(nil, speed: speed)
            if let ui { if single, ui.frame.detail { if view.depth == 0 { ui.toList() } else { ui.keepPages(view.depth - 1) } } else { ui.keepPages(view.depth) } }
            return .mine
        case .swallow: return .mine
        }
    }
    private func can(_ e: NSEvent) -> Bool {
        guard wanted, let v = view, let w = v.window, e.window == nil || e.window === w, w.attachedSheet == nil, let ui, ui.sheet == nil, ui.covers > 0, !ui.pages.isEmpty || SettingsDepth.shared.page == nil, ui.menu == nil, ui.viewer == nil, ChatPeek.shared.chat == nil, ConfirmCenter.shared.current == nil else { return false }
        // 事件不带窗口时，它的位置是屏幕上的
        return v.convert(v.bounds, to: nil).contains(e.window == nil ? w.convertPoint(fromScreen: e.locationInWindow) : e.locationInWindow)
    }
}
