import SwiftUI
import AppKit

/// 点了一个表情回应：表情从菜单里沿一条弧线飞到那条消息下面的小标签上，落下时弹一下。
/// 菜单那头先记下「从哪飞、飞去哪条」（aim）；小标签摆好以后报出自己在窗口里的位置，这才起飞。
/// 小标签不在屏幕上、开了「减弱动态效果」时什么都不飞，表情照常直接出现
@MainActor final class EmojiFlight {
    static let shared = EmojiFlight()
    /// 飞着的那个多大；最快、最慢多久；落下时先大一点；等多久还没有落点就算了
    static let side: CGFloat = 22, quick = 0.2, slow = 0.3, bump: CGFloat = 1.15, patience = 0.3
    private struct Aim { var key: String, from: NSPoint, at: CFTimeInterval; weak var window: NSWindow? }
    private var aim: Aim?
    /// 正飞着几个（测试用）
    private(set) var flying = 0
    var clock: () -> CFTimeInterval = CACurrentMediaTime
    static func key(_ chat: String, _ seq: Int, _ emoji: String) -> String { "\(chat)|\(seq)|\(emoji)" }

    /// from：窗口里的位置（左下角为原点）
    func aim(_ chat: String, _ seq: Int, _ emoji: String, from: NSPoint, in w: NSWindow?) {
        aim = nil
        guard !Motion.reduced, let w else { return }
        aim = Aim(key: Self.key(chat, seq, emoji), from: from, at: clock(), window: w)
    }
    /// 有一个正要飞到这里
    func expects(_ chat: String, _ seq: Int, _ emoji: String) -> Bool {
        guard let a = aim, a.key == Self.key(chat, seq, emoji) else { return false }
        if clock() - a.at > Self.patience { aim = nil; return false }
        return true
    }
    /// 越远越久，最多 0.3 秒
    static func time(_ from: CGPoint, _ to: CGPoint) -> Double { min(slow, quick + hypot(to.x - from.x, to.y - from.y) / 4000) }
    /// 中间那个控制点：两头里高的那一头再往上抬一截（y 朝上）
    static func bend(_ from: CGPoint, _ to: CGPoint) -> CGPoint { CGPoint(x: (from.x + to.x) / 2, y: max(from.y, to.y) + min(70, max(24, abs(to.x - from.x) * 0.3))) }

    /// 小标签摆好了：spot 是表情那个字所在的一小块。landed：到了，该把真的露出来了。回 false = 不飞
    func land(on spot: NSView, _ key: String, landed: @escaping () -> Void) -> Bool {
        guard let a = aim, a.key == key, let w = spot.window, w === a.window, let deck = FlightDeck.Deck.of(w) else { return false }
        aim = nil
        let r = spot.convert(spot.bounds, to: nil)
        // 落点被滚出去了、盖住了
        guard !Motion.reduced, r.width > 0, !spot.visibleRect.isEmpty else { return false }
        let v = deck.stage(), from = v.convert(a.from, from: nil), to = v.convert(CGPoint(x: r.midX, y: r.midY), from: nil), d = Self.time(from, to)
        let l = CALayer(), emoji = String(key.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false).last ?? "")
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let (img, size) = Self.picture(emoji, scale: max(2, w.backingScaleFactor)); l.contents = img; l.bounds.size = size; l.position = to
        // 小标签里的表情是 13 号字
        let k = 13 / Self.side; l.transform = CATransform3DMakeScale(k, k, 1); v.layer?.addSublayer(l); CATransaction.commit()
        let path = CGMutablePath(); path.move(to: from); path.addQuadCurve(to: to, control: Self.bend(from, to))
        let go = CAKeyframeAnimation(keyPath: "position"); go.path = path; go.calculationMode = .paced; go.timingFunction = .init(name: .easeIn)
        let small = CABasicAnimation(keyPath: "transform.scale"); small.fromValue = 1; small.toValue = k * Self.bump; small.timingFunction = .init(name: .easeIn)
        let all = CAAnimationGroup(); all.animations = [go, small]; all.duration = d; all.fillMode = .forwards; all.isRemovedOnCompletion = false
        l.add(all, forKey: "ave.fly"); flying += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + d) { [weak self] in MainActor.assumeIsolated { self?.flying -= 1; landed(); DispatchQueue.main.async { v.removeFromSuperview() } } }
        return true
    }
    static func picture(_ s: String, scale: CGFloat) -> (CGImage?, CGSize) {
        let t = NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: side)]), size = CGSize(width: t.size().width.rounded(.up), height: t.size().height.rounded(.up))
        guard size.width > 0, size.height > 0 else { return (nil, size) }
        let img = NSImage(size: size, flipped: false) { t.draw(in: $0); return true }
        return (img.cgImage(forProposedRect: nil, context: nil, hints: [.ctm: AffineTransform(scale: scale)]), size)
    }
}

/// 垫在小标签的表情底下：摆好了就报位置。只在真的有一个要飞过来时才挂
struct EmojiLanding: NSViewRepresentable {
    /// landed：该把真的露出来了；真的飞过来的才是 true
    let key: String, landed: (Bool) -> Void
    final class V: NSView {
        var key = "", landed: (Bool) -> Void = { _ in }, asked = false
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil, !asked else { return }
            asked = true
            // 晚一拍：这时这一行、整张列表都已经摆到最后的位置上
            DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { 
                guard let self else { return }
                let done = self.landed
                if !EmojiFlight.shared.land(on: self, self.key, landed: { done(true) }) { done(false) }
            } }
        }
    }
    func makeNSView(context: Context) -> V { let v = V(); v.key = key; v.landed = landed; v.setAccessibilityElement(false); return v }
    func updateNSView(_ v: V, context: Context) {}
}
