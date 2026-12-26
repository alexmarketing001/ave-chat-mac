import SwiftUI
import AppKit
import Network

/// 连不上服务器时列表左下角的一个小圆钮：里面一圈在转。断了满 1 秒才出来，网络抖一下不闪；鼠标移上去展开写一句，连上了马上收
struct LinkKnob: View {
    @Environment(AppModel.self) private var app
    /// 断了多久才出来
    static let patience = 1.0
    @State private var shown = false
    @State private var open = false
    /// 电脑自己就没有网
    @State private var offline = false
    var body: some View {
        let down = app.store.disconnected || (app.probing && app.settings.flag("probe.offline"))
        let words = offline ? "等待网络" : "正在连接"
        ZStack(alignment: .leading) {
            if shown {
                HStack(spacing: 0) {
                    SpinRing().frame(width: 20, height: 20).frame(width: 40, height: 40)
                    if open || app.probing && app.settings.flag("probe.offline.open") { Text(words).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text2).lineLimit(1).fixedSize().padding(.trailing, 12).transition(.opacity) }
                }
                .contentShape(.capsule).floorPlate(Capsule())
                .onHover { on in withAnimation(Motion.small) { open = on } }
                .help(offline ? "这台电脑没有连上网，连上以后自动继续" : "连接中断，恢复后自动继续").accessibilityElement(children: .ignore).accessibilityLabel("连接中断：\(words)")
                .transition(Motion.appear(.scale(scale: Motion.scale(0.6), anchor: .leading)))
            }
        }
        .animation(.easeOut(duration: Motion.reduced ? Motion.Time.fade : 0.2), value: shown)
        .task(id: down) {
            guard down else { shown = false; open = false; return }
            try? await Task.sleep(for: .seconds(Self.patience))
            guard !Task.isCancelled else { return }
            shown = true
            // 只在断着的时候问系统有没有网，连上就不听了
            for await yes in Self.reach() { offline = !yes }
        }
    }
    private static func reach() -> AsyncStream<Bool> {
        AsyncStream { c in
            let m = NWPathMonitor()
            m.pathUpdateHandler = { c.yield($0.status == .satisfied) }
            c.onTermination = { _ in m.cancel() }
            m.start(queue: .main)
        }
    }
}

/// 缺一截的圆环一直转。转是图层自己转的，不用一帧帧重画；开了「减弱动态效果」就停着不转
private struct SpinRing: NSViewRepresentable {
    final class V: NSView {
        private let ring = CAShapeLayer()
        override init(frame: NSRect) {
            super.init(frame: frame); wantsLayer = true
            ring.fillColor = nil; ring.lineWidth = 2; ring.lineCap = .round; ring.strokeEnd = 0.78
            layer?.addSublayer(ring)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func layout() {
            super.layout()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            ring.frame = bounds; ring.path = CGPath(ellipseIn: bounds.insetBy(dx: 1, dy: 1), transform: nil)
            CATransaction.commit()
        }
        override func updateLayer() { effectiveAppearance.performAsCurrentDrawingAppearance { ring.strokeColor = NSColor(Theme.accent).cgColor } }
        override var wantsUpdateLayer: Bool { true }
        override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            ring.removeAllAnimations()
            guard window != nil, !Motion.reduced else { return }
            let a = CABasicAnimation(keyPath: "transform.rotation.z")
            a.fromValue = 0; a.toValue = -2 * Double.pi; a.duration = 1; a.repeatCount = .infinity; a.isRemovedOnCompletion = false
            ring.add(a, forKey: "spin")
        }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> V { V() }
    func updateNSView(_ v: V, context: Context) {}
}
