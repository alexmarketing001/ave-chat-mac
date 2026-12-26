import SwiftUI
import AppKit

/// 会话列表换顺序、多一行、少一行时动不动。
/// 只看「哪些会话、什么先后」变没变：预览、时间、未读数变了不归这里管，那些每几秒就变一次
@MainActor final class ListMotion {
    /// 一次变了这么多行以上就直接到位：满屏的行一起乱飞，看不清谁去了哪
    static let most = 8
    private var ids: [String]?
    private(set) var plan: Animation?
    /// 列表换了分组、刚出来时从头记
    private var folder = ""
    /// 刚用手拖着排完：落位和让位用拖动那一档，不是平时这一档
    var dropped = false

    /// 这一次画列表用什么动画；nil = 直接到位。同一份顺序多问几遍，回的一样
    func next(_ now: [String], folder f: String) -> Animation? {
        defer { ids = now; folder = f }
        guard let old = ids, f == folder else { plan = nil; dropped = false; return nil }
        guard old != now else { return plan }
        plan = dropped ? (Motion.reduced ? nil : RowDrag.spring) : Self.moves(old, now) ? Motion.row : nil
        dropped = false
        return plan
    }
    /// 这次变化值不值得动：没有原来的（刚取到）、变得太多，都直接到位
    static func moves(_ old: [String], _ now: [String]) -> Bool {
        guard !old.isEmpty, !now.isEmpty, old != now else { return false }
        return changed(old, now) <= most
    }
    /// 有几行真的动了：多出来的、没了的、换了先后的。一行从底下提到顶上算一行，被它挤下去的不算
    static func changed(_ old: [String], _ now: [String]) -> Int {
        let a = Set(old), b = Set(now)
        let was = Dictionary(old.filter(b.contains).enumerated().map { ($1, $0) }, uniquingKeysWith: { x, _ in x })
        let order = now.compactMap { was[$0] }
        // 先后没乱的那一串最长有多少（最长上升子序列），剩下的就是换了位置的
        var tails: [Int] = []
        for x in order {
            var lo = 0, hi = tails.count
            while lo < hi { let m = (lo + hi) / 2; if tails[m] < x { lo = m + 1 } else { hi = m } }
            if lo == tails.count { tails.append(x) } else { tails[lo] = x }
        }
        return a.subtracting(b).count + b.subtracting(a).count + order.count - tails.count
    }
    /// 多一行时淡入，少一行时匀速淡掉
    static var row: AnyTransition { .asymmetric(insertion: .opacity, removal: .opacity.animation(.linear(duration: Motion.reduced ? Motion.Time.fade : Motion.Time.row))) }
}

/// 列表栏里正摆着的那个滚动区（会话列表、通讯录共用）：滚过半屏没有、滚回顶上。
/// SwiftUI 的 scrollTo 带了动画在懒加载的列表里不滚（实测），所以拿底下的系统滚动区自己滚
@MainActor @Observable final class ListScroll {
    static let shared = ListScroll()
    /// 往下滚过了半屏：右下角出现「回到顶上」。只在跨过那条线时才写，滚动时不会一帧帧地触发重画
    private(set) var far = false
    @ObservationIgnored private(set) weak var view: NSScrollView?
    @ObservationIgnored private var watch: NSObjectProtocol?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var fly: (from: CGFloat, start: TimeInterval, last: CGFloat)?
    @ObservationIgnored var clock: () -> TimeInterval = { CACurrentMediaTime() }
    var flying: Bool { fly != nil }

    func attach(_ v: NSScrollView) {
        guard view !== v else { return }
        drop(); view = v
        v.contentView.postsBoundsChangedNotifications = true
        watch = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: v.contentView, queue: nil) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
        look()
    }
    /// 换页时新的一页可能先出来、旧的后拆：只放下自己那一个
    func detach(_ v: NSScrollView?) { if v == nil || view === v { drop() } }
    private func drop() { stop(); if let watch { NotificationCenter.default.removeObserver(watch) }; watch = nil; view = nil; if far { far = false } }

    /// 最上面在哪：头浮在列表上面时是负数（让开头的那一截）
    static func top(_ v: NSScrollView) -> CGFloat { -max(v.contentInsets.top, v.contentView.contentInsets.top) }
    private var gone: CGFloat { view.map { $0.contentView.bounds.minY - Self.top($0) } ?? 0 }
    var atTop: Bool { gone <= 1 }
    private func look() {
        guard let view else { return }
        let f = gone > view.contentView.bounds.height / 2
        if f != far { far = f }
    }

    /// 滚回最上面。隔得远的先挪到一屏外再滚；手一动滚轮就停下
    func top(animated: Bool = true) {
        guard let view, !atTop else { return }
        let page = view.contentView.bounds.height
        guard animated, !Motion.reduced, page > 0 else { put(0); return }
        if gone > page { put(page) }
        stop()
        fly = (gone, clock(), view.contentView.bounds.minY)
        // 滚的这不到半秒里才有，走完就拆
        let t = Timer(timeInterval: 1 / 120, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(t, forMode: .common); timer = t
    }
    /// 走到第几成了：不回弹的弹簧，和 Motion.jump 一条曲线
    static func progress(_ t: TimeInterval) -> CGFloat {
        let w = 2 * Double.pi / Motion.Time.jump
        return t <= 0 ? 0 : t >= Motion.Time.jump * 1.5 ? 1 : CGFloat(1 - (1 + w * t) * exp(-w * t))
    }
    func tick() {
        guard let f = fly, let view else { stop(); return }
        // 位置不是上一下放的那个了：有人在滚，让给他
        if abs(view.contentView.bounds.minY - f.last) > 2 { stop(); return }
        let p = Self.progress(clock() - f.start)
        put(f.from * (1 - p))
        if p >= 1 { stop() } else { fly?.last = view.contentView.bounds.minY }
    }
    private func put(_ y: CGFloat) {
        guard let view else { return }
        let clip = view.contentView
        clip.setBoundsOrigin(NSPoint(x: clip.bounds.minX, y: Self.top(view) + y)); view.reflectScrolledClipView(clip)
    }
    private func stop() { timer?.invalidate(); timer = nil; fly = nil }
}
/// 放在滚动的内容里：把外面那个滚动区交给 ListScroll
struct ListScrollGrip: NSViewRepresentable {
    final class V: NSView {
        private weak var held: NSScrollView?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { ListScroll.shared.detach(held); held = nil } else if let s = enclosingScrollView { held = s; ListScroll.shared.attach(s) }
        }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> V { V() }
    func updateNSView(_ v: V, context: Context) {}
}
