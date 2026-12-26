import SwiftUI
import AppKit

/// 一直动着的图层（转圈、骨架的扫光）共用的底子：真的看得见才动。不在窗口里、窗口被挡住或收起、开了「减弱动态效果」或「省电」都停着，不白耗电
class RollingView: NSView {
    /// 窗口露没露出来。测试里的窗口都是透明的，换成一律算露着
    static var seen: (NSWindow) -> Bool = { $0.occlusionState.contains(.visible) }
    private(set) var rolling = false
    override init(frame: NSRect) {
        super.init(frame: frame); wantsLayer = true; setAccessibilityElement(false)
        for n in [NSWindow.didChangeOcclusionStateNotification, PowerSave.changed] { NotificationCenter.default.addObserver(self, selector: #selector(check), name: n, object: nil) }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(check), name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    override var wantsUpdateLayer: Bool { true }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); check() }
    override func viewDidHide() { super.viewDidHide(); check() }
    override func viewDidUnhide() { super.viewDidUnhide(); check() }
    @objc func check() {
        let on = window.map(Self.seen) == true && !isHiddenOrHasHiddenAncestor && !Motion.reduced
        guard on != rolling else { return }
        rolling = on; roll(on)
    }
    /// 开始动、停下来
    func roll(_ on: Bool) {}

    private var came = false
    static let come = "ave.come"
    /// 头一次出来：等够 wait 秒才淡进来，取得快就不露面。等和淡都由图层自己走
    func come(_ l: CALayer, wait: Double) {
        guard window != nil, !came else { return }
        came = true
        let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = 0; a.toValue = 1; a.duration = Waiting.come; a.timingFunction = .init(name: .easeOut); a.fillMode = .backwards
        a.beginTime = l.convertTime(CACurrentMediaTime(), from: nil) + wait
        l.add(a, forKey: Self.come)
    }
}

/// 「正在取」的样子什么时候出来、怎么走：全应用一个规矩
enum Waiting {
    /// 等够这么久才出来；淡进来、淡出去各多久
    static let wait = 0.2, come = 0.2, go = 0.15
    /// 出来的那一下由图层自己等、自己淡；走的时候淡掉
    @MainActor static var leave: AnyTransition { .asymmetric(insertion: .identity, removal: .opacity.animation(.easeOut(duration: go))) }
}

/// 不知道还要多久的转圈：一段圆头的弧，一边转一边变长、再从尾巴收掉。只有三档大小，颜色跟着旁边的字
struct Spinner: View {
    /// 行里的、卡片和列表里的、整块地方的
    enum Size: CGFloat { case line = 12, item = 20, page = 30 }
    var size = Size.item, tone = Theme.muted, wait = Waiting.wait
    var body: some View {
        Ring(side: size.rawValue, tone: tone, wait: wait).frame(width: size.rawValue, height: size.rawValue)
            .accessibilityElement().accessibilityLabel("正在取").transition(Waiting.leave)
    }
    /// 一圈多久；弧长出来、收回去各多久
    static let lap = 1.5, grow = 1.25
    static func line(_ side: CGFloat) -> CGFloat { side < 20 ? 1.6 : 2 }

    private struct Ring: NSViewRepresentable {
        let side: CGFloat, tone: Color, wait: Double
        func makeNSView(context: Context) -> V { let v = V(side: side, wait: wait); v.tone = NSColor(tone); return v }
        func updateNSView(_ v: V, context: Context) { let c = NSColor(tone); if v.tone != c { v.tone = c } }
        func sizeThatFits(_ p: ProposedViewSize, nsView: V, context: Context) -> CGSize? { CGSize(width: side, height: side) }
    }
    final class V: RollingView {
        static let turn = "ave.turn", breathe = "ave.breathe"
        let turner = CALayer(), arc = CAShapeLayer()
        private let wait: Double
        var tone = NSColor.gray { didSet { needsDisplay = true } }
        init(side: CGFloat, wait: Double) {
            self.wait = wait; super.init(frame: NSRect(x: 0, y: 0, width: side, height: side))
            let box = CGRect(x: 0, y: 0, width: side, height: side), w = Spinner.line(side), p = CGMutablePath()
            p.addArc(center: CGPoint(x: side / 2, y: side / 2), radius: (side - w) / 2, startAngle: -.pi / 2, endAngle: .pi * 1.5, clockwise: false)
            // 不转的时候也看得出是「在等」：停在缺一截的样子
            arc.path = p; arc.fillColor = nil; arc.lineWidth = w; arc.lineCap = .round; arc.strokeEnd = 0.78; arc.frame = box
            turner.frame = box; turner.addSublayer(arc); layer?.addSublayer(turner)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func updateLayer() { effectiveAppearance.performAsCurrentDrawingAppearance { CATransaction.begin(); CATransaction.setDisableActions(true); arc.strokeColor = tone.cgColor; CATransaction.commit() } }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); come(turner, wait: wait) }
        override func roll(_ on: Bool) {
            guard on else { turner.removeAnimation(forKey: Self.turn); arc.removeAnimation(forKey: Self.breathe); return }
            let t = CABasicAnimation(keyPath: "transform.rotation.z"); t.fromValue = 0; t.toValue = Double.pi * 2; t.duration = Spinner.lap; t.repeatCount = .infinity
            turner.add(t, forKey: Self.turn)
            func part(_ key: String, _ at: Double) -> CABasicAnimation {
                let a = CABasicAnimation(keyPath: key); a.fromValue = 0; a.toValue = 1; a.beginTime = at; a.duration = Spinner.grow; a.fillMode = .both; a.timingFunction = .init(name: .easeInEaseOut); return a
            }
            let g = CAAnimationGroup(); g.animations = [part("strokeEnd", 0), part("strokeStart", Spinner.grow)]; g.duration = Spinner.grow * 2; g.repeatCount = .infinity
            arc.add(g, forKey: Self.breathe)
        }
    }
}

/// 压在聊天背景、消息上面的转圈：垫一块圆玻璃，不然花背景上看不清。玻璃也要等，所以整块一起等
struct SpinnerPlate: View {
    let on: Bool
    var wait = Waiting.wait
    static let side: CGFloat = 30
    @State private var due = false
    var body: some View {
        ZStack {
            if on, due {
                Spinner(tone: Theme.text2, wait: 0).frame(width: Self.side, height: Self.side).glass(Circle())
                    .transition(.asymmetric(insertion: Motion.appear(.scale(scale: Motion.scale(0.6))).animation(.easeOut(duration: Waiting.come)), removal: .opacity.animation(.easeOut(duration: Waiting.go))))
            }
        }
        .animation(.easeOut(duration: Waiting.come), value: on && due)
        .task(id: on) { due = false; guard on else { return }; try? await Task.sleep(for: .seconds(wait)); if !Task.isCancelled { due = true } }
    }
}
