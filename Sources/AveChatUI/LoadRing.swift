import SwiftUI
import AppKit

/// 一张图（或一个视频）取到哪了。进度环只看这个，图片那一行不用跟着重画
@MainActor @Observable final class LoadState {
    enum Phase: Equatable { case idle, loading, off }
    /// idle：没在取，或者已经有了；off：没取到，或者被人停下了，要点一下才再取
    var phase = Phase.idle
    /// 走了多少。对方没报大小时一直是 0，环只转不长
    var share = 0.0
    /// 点了「再取一次」就加一：等着这张图的地方照它重来
    var turn = 0
    /// 取到过几次。同一张图可能有好几处在等，不管是谁取到的，都照它换上
    var got = 0
}

/// 圆的进度环：半透明的黑底、一段白弧一边长一边转，中间一个小图形。转和长都由图层自己走，主线程不参与
struct LoadRing: NSViewRepresentable {
    enum Glyph: Equatable { case none, cross, arrow }
    /// 一开始也留一小段，不然看不出在转
    static let least = 0.05, line: CGFloat = 2, lap = 2.0, glide = 0.2, swap = 0.22
    /// 单张的、拼在相册里的、全屏看的
    static let big: CGFloat = 40, small: CGFloat = 30, stage: CGFloat = 50
    var share: Double, glyph = Glyph.cross, side = LoadRing.big, plate = true, spinning = true

    static func shown(_ v: Double) -> CGFloat { CGFloat(min(1, max(least, v.isFinite ? v : 0))) }

    func makeNSView(context: Context) -> V { let v = V(side: side, plate: plate); v.set(share, glyph, spinning, moving: false); return v }
    func updateNSView(_ v: V, context: Context) { v.set(share, glyph, spinning, moving: true) }
    func sizeThatFits(_ p: ProposedViewSize, nsView: V, context: Context) -> CGSize? { CGSize(width: side, height: side) }

    @MainActor final class V: NSView {
        static let spin = "ave.spin"
        let turner = CALayer(), arc = CAShapeLayer(), mark = CAShapeLayer()
        private let side: CGFloat
        private(set) var glyph = Glyph.none, spinning = false
        override var isFlipped: Bool { true }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        init(side: CGFloat, plate: Bool) {
            self.side = side; super.init(frame: NSRect(x: 0, y: 0, width: side, height: side)); wantsLayer = true; setAccessibilityElement(false)
            guard let l = layer else { return }
            let box = CGRect(x: 0, y: 0, width: side, height: side), mid = CGPoint(x: side / 2, y: side / 2)
            if plate { let p = CALayer(); p.frame = box; p.cornerRadius = side / 2; p.backgroundColor = NSColor.black.withAlphaComponent(0.6).cgColor; l.addSublayer(p) }
            for x in [arc, mark] { x.fillColor = nil; x.strokeColor = NSColor.white.cgColor; x.lineWidth = LoadRing.line; x.lineCap = .round; x.lineJoin = .round; x.frame = box }
            // 从正上方开始，顺时针
            let p = CGMutablePath(); p.addArc(center: mid, radius: side / 2 - 3, startAngle: -.pi / 2, endAngle: .pi * 1.5, clockwise: false); arc.path = p
            turner.frame = box; turner.addSublayer(arc); l.addSublayer(turner); l.addSublayer(mark)
        }
        required init?(coder: NSCoder) { fatalError() }
        func set(_ share: Double, _ g: Glyph, _ spinning: Bool, moving: Bool) {
            self.spinning = spinning
            CATransaction.begin(); CATransaction.setAnimationDuration(moving && !Motion.reduced ? LoadRing.glide : 0); CATransaction.setAnimationTimingFunction(.init(name: .easeOut))
            // 只往前长。重新来的那一次从头开始，不倒着缩回去
            let to = LoadRing.shown(share), back = to < arc.strokeEnd - 0.001
            if back { CATransaction.setDisableActions(true) }
            arc.strokeEnd = to; arc.opacity = spinning ? 1 : 0
            CATransaction.commit()
            if g != glyph || mark.path == nil {
                let old = mark.path; glyph = g
                CATransaction.begin(); CATransaction.setDisableActions(true); mark.path = Self.draw(g, side); CATransaction.commit()
                if old != nil, moving { let a = CATransition(); a.type = .fade; a.duration = LoadRing.swap; mark.add(a, forKey: "swap") }
            }
            turn()
        }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); turn() }
        /// 不在窗口里、不用转的时候把转的动画拿掉；放回来要重新加（图层离开窗口时系统会清掉它）
        private func turn() {
            guard window != nil, spinning, !Motion.reduced else { turner.removeAnimation(forKey: Self.spin); return }
            guard turner.animation(forKey: Self.spin) == nil else { return }
            let a = CABasicAnimation(keyPath: "transform.rotation.z"); a.fromValue = 0; a.toValue = Double.pi * 2; a.duration = LoadRing.lap; a.repeatCount = .infinity
            turner.add(a, forKey: Self.spin)
        }
        static func draw(_ g: Glyph, _ side: CGFloat) -> CGPath {
            let p = CGMutablePath(), c = side / 2
            switch g {
            case .none: break
            case .cross:
                let r: CGFloat = side < 40 ? 4.5 : 7
                p.move(to: CGPoint(x: c - r, y: c - r)); p.addLine(to: CGPoint(x: c + r, y: c + r)); p.move(to: CGPoint(x: c + r, y: c - r)); p.addLine(to: CGPoint(x: c - r, y: c + r))
            case .arrow:
                let h = side * 0.18, w = side * 0.15, end = c + h + side * 0.02
                p.move(to: CGPoint(x: c, y: end - h * 2)); p.addLine(to: CGPoint(x: c, y: end)); p.move(to: CGPoint(x: c - w, y: end - w)); p.addLine(to: CGPoint(x: c, y: end)); p.addLine(to: CGPoint(x: c + w, y: end - w))
            }
            return p
        }
    }
}

/// 图还没到时压在正中的环。取得快就不露面；点叉停下，停下或没取到变成向下的箭头，点一下再取
struct MediaRing: View {
    /// 过这么久还没到才出来：一闪而过反而晃眼
    static let wait = 0.12
    let path: String
    var side = LoadRing.big
    /// 正中已经有播放键：只在外圈画弧，不能点
    var around = false
    /// 一墙小格子用：取的时候不画（不然满屏都在转），只在没取到时给一个再取的箭头
    var quiet = false
    @Environment(\.imageLoader) private var loader
    @State private var due = false
    var body: some View {
        let s = loader?.state(path), phase = s?.phase ?? .idle, on = due && (phase == .loading && !quiet || phase == .off && !around)
        ZStack {
            if on, let s, let loader {
                if around { LoadRing(share: s.share, glyph: .none, side: side, plate: false).allowsHitTesting(false).transition(.opacity) } else {
                    Button { phase == .loading ? loader.stop(path) : loader.again(path) } label: {
                        LoadRing(share: s.share, glyph: phase == .loading ? .cross : .arrow, side: side, spinning: phase == .loading).contentShape(.circle)
                    }
                    .buttonStyle(.plain).help(phase == .loading ? "停下" : "再取一次").accessibilityLabel(phase == .loading ? "正在取图，按下停止" : "没有取到，按下再取一次").transition(.opacity)
                }
            }
        }
        .animation(.easeOut(duration: LoadRing.swap), value: on)
        .task(id: phase) { if phase == .idle { return }; if !due { try? await Task.sleep(for: .seconds(Self.wait)); if !Task.isCancelled { due = true } } }
    }
}

/// 只看不点的环：链接卡片的图、全屏看的大图和视频。没取到就收起来，由外面说明
struct QuietRing: View {
    let state: LoadState
    var side = LoadRing.big, wait = MediaRing.wait
    @State private var due = false
    var body: some View {
        let on = due && state.phase == .loading
        ZStack { if on { LoadRing(share: state.share, glyph: .none, side: side).transition(.opacity) } }
            .animation(.easeOut(duration: LoadRing.swap), value: on).allowsHitTesting(false)
            .accessibilityElement(children: .ignore).accessibilityLabel(on ? "正在取图" : "").accessibilityHidden(!on)
            .task(id: state.phase) { due = false; if state.phase == .loading { try? await Task.sleep(for: .seconds(wait)); if !Task.isCancelled { due = true } } }
    }
}

/// 播放钮在取内容时的样子：钮自己就是底，一圈弧加一个叉，点了停下
struct ButtonRing: View {
    let share: Double, side: CGFloat
    var body: some View { LoadRing(share: share, glyph: .cross, side: side, plate: false).transition(.opacity) }
}

/// 表情包没到时：一块淡淡的圆角底，隔一会儿从上往下扫过一道光。表情多半是透明底，用实心灰块换过去会跳一下
struct StickerWait: View {
    let path: String?
    @Environment(\.imageLoader) private var loader
    var body: some View {
        let phase = path.flatMap { loader?.state($0).phase } ?? .off
        ZStack {
            Gleam(on: phase == .loading)
            if let path, phase == .off { MediaRing(path: path, side: LoadRing.small, quiet: true) }
        }
    }
}
/// 扫光由图层自己走；不在窗口里、开了「减弱动态效果」或「省电」时只留底色
struct Gleam: NSViewRepresentable {
    var on = true, corner: CGFloat = 10
    static let tint = NSColor(srgbRed: 0x74 / 255, green: 0x83 / 255, blue: 0x91 / 255, alpha: 1), band: CGFloat = 250, sweep = 1.5, rest = 1.0
    func makeNSView(context: Context) -> V { let v = V(corner); v.on = on; return v }
    func updateNSView(_ v: V, context: Context) { v.on = on }
    @MainActor final class V: NSView {
        static let key = "ave.gleam"
        let light = CAGradientLayer()
        var on = true { didSet { if on != oldValue { run() } } }
        override var isFlipped: Bool { true }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        init(_ corner: CGFloat) {
            super.init(frame: .zero); wantsLayer = true; setAccessibilityElement(false)
            layer?.backgroundColor = Gleam.tint.withAlphaComponent(0.2).cgColor; layer?.cornerRadius = corner; layer?.masksToBounds = true
            light.colors = [0, 0.35, 0].map { Gleam.tint.withAlphaComponent($0).cgColor }; layer?.addSublayer(light)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); run() }
        override func layout() {
            super.layout()
            let f = CGRect(x: 0, y: -Gleam.band, width: bounds.width, height: Gleam.band)
            guard f != light.frame else { return }
            CATransaction.begin(); CATransaction.setDisableActions(true); light.frame = f; CATransaction.commit()
            light.removeAnimation(forKey: Self.key); run()
        }
        private func run() {
            guard on, window != nil, bounds.height > 0, !Motion.reduced else { light.removeAnimation(forKey: Self.key); return }
            guard light.animation(forKey: Self.key) == nil else { return }
            let a = CABasicAnimation(keyPath: "transform.translation.y"); a.fromValue = 0; a.toValue = bounds.height + Gleam.band; a.duration = Gleam.sweep; a.timingFunction = .init(name: .easeOut)
            let g = CAAnimationGroup(); g.animations = [a]; g.duration = Gleam.sweep + 0.5; g.repeatCount = .infinity; g.beginTime = CACurrentMediaTime() + Gleam.rest
            light.add(g, forKey: Self.key)
        }
    }
}

/// 垫在底下的糊图：拿最小那一档缩小、抹匀再放大。做好的留着，滚动时直接贴
struct SoftBase<Fallback: View>: View {
    /// 稍等一下再取：上面那张往往马上就到，不白取一次
    static var wait: Double { 0.15 }
    let path: String?
    /// 上面要盖的那张。它到了就不用取了
    var main: String? = nil
    /// 小格子只用现成的糊图，不为它单独去取
    var fetch = true
    @ViewBuilder let fallback: () -> Fallback
    @Environment(\.imageLoader) private var loader
    @State private var got: NSImage?
    var body: some View {
        let img = got ?? path.flatMap { loader?.softened($0) }
        ZStack {
            if img == nil { fallback() }
            if let img { Image(nsImage: img).resizable().interpolation(.high).aspectRatio(contentMode: .fill) }
        }
        .task(id: path) {
            got = nil
            guard fetch, let path, let loader, loader.softened(path) == nil else { return }
            try? await Task.sleep(for: .seconds(Self.wait))
            guard !Task.isCancelled, main.flatMap(loader.cached) == nil else { return }
            // 直接换上，不做动画：正往上翻时一屏的图一起到，每帧重画整行会掉帧
            let i = await loader.soft(path); if !Task.isCancelled { got = i }
        }
    }
}
