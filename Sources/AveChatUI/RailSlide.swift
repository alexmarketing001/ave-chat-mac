import AppKit
import QuartzCore

/// 分组栏换到上面 / 换回左边时的平移。
/// 直接让栏宽慢慢变，或者让 SwiftUI 一帧一帧地算平移，主线程一忙就掉帧。这里先一次排到最终位置，
/// 再给窗口里的每一块各加一个「从原来的地方挪过来」的动画：走起来全归图层管，和盖上来的整页（SlideView）一个做法
@MainActor enum RailSlide {
    nonisolated static let key = "ave.rail"
    /// 一块该从哪里挪过来
    struct Step: Equatable { var x: CGFloat = 0, y: CGFloat = 0, fade = false }

    /// frame：这一块排好以后的位置（左上角是原点）；edge：右边内容区排好以后的左沿；list：列表的上沿（头浮在列表上面时是头的下沿）；dx：整块差多少；lift：列表的上沿差多少（通讯录、设置页没有那排标签，是 0）
    static func step(_ frame: CGRect, edge: CGFloat, list: CGFloat, dx: CGFloat, lift: CGFloat, whole: CGFloat) -> Step? {
        // 铺满窗口的底色、盖在最上面的那几层不动
        if frame.width >= whole - 1 { return nil }
        // 内容区：宽度差 72，居中的内容正好差一半，从那里挪过来看着就是连着的
        if frame.minX >= edge - 0.5 { return Step(x: dx / 2) }
        guard frame.maxX <= edge + 0.5 else { return nil }
        var s = Step(x: dx)
        // 搜索框下面那排标签冒出来 / 收走，列表跟着让开；标签是新冒出来的，淡入（上下各放宽 6 点：玻璃的图层可能带着阴影，比看到的大一圈）
        if abs(frame.minY - list) < 0.5, frame.height > 200 { s.y = lift }
        else if lift < 0, frame.minX >= 0, frame.minY >= list + lift - 6, frame.maxY <= list + 6 { s.fade = true }
        return s
    }

    /// change：换位置（只改状态）。改完当场排好，动画从原来的样子接上；量不出来就直接到位，不会停在半路
    static func run(in window: NSWindow?, _ change: () -> Void) {
        guard let root = window?.contentView, let slide = find(root) else { change(); return }
        var stage: NSView = slide
        while let p = stage.superview, p.bounds.width < root.bounds.width - 1 { stage = p }
        guard let box = stage.superview, let layer = box.layer, let page = stage.layer else { change(); return }
        // 上一次还没走完又点了：从此刻的样子接着走
        let left = (page.presentation()?.value(forKeyPath: "transform.translation.x") as? CGFloat ?? 0) * 2
        let was = stage.frame.minX, before = column(box, edge: was)
        change()
        box.needsLayout = true; box.layoutSubtreeIfNeeded()
        let edge = stage.frame.minX, dx = was - edge + left
        guard abs(was - edge) > 1 else { return }
        let now = column(box, edge: edge), list = now?.top ?? 0, lift = list > 0 ? (before?.top ?? list) - list : 0
        // 头浮在列表上面：滚动区自己从窗口顶上开始，没有动，是里面的内容跟着头往下让。停在中间时内容本来就不动
        if let now, now.floats, let was = before?.body, abs(was - now.body) > 0.5, let l = now.view.documentView?.layer { move(l, "y", was - now.body) }
        for l in layer.sublayers ?? [] {
            guard let s = step(l.frame, edge: edge, list: list, dx: dx, lift: lift, whole: box.bounds.width) else { continue }
            move(l, "x", s.x); if s.y != 0 { move(l, "y", s.y) }
            if s.fade { let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = 0; a.toValue = l.opacity; a.duration = 0.26; l.add(a, forKey: key + ".fade") }
        }
    }
    /// 左边那一列里的列表。top：它的上沿，头浮在上面时是头的下沿；body：内容此刻从哪开始；floats：头是不是浮在列表上面
    private static func column(_ box: NSView, edge: CGFloat) -> (view: NSScrollView, top: CGFloat, body: CGFloat, floats: Bool)? {
        func find(_ v: NSView) -> NSScrollView? {
            if let s = v as? NSScrollView {
                let f = box.convert(s.bounds, from: s)
                if f.width > 300, f.height > 200, f.minX >= 0, f.maxX <= edge + 0.5 { return s }
            }
            return v.subviews.lazy.compactMap(find).first
        }
        guard let s = find(box), let d = s.documentView else { return nil }
        let inset = max(s.contentInsets.top, s.contentView.contentInsets.top)
        return (s, box.convert(s.bounds, from: s).minY + inset, box.convert(d.bounds, from: d).minY, inset > 0)
    }
    private static func move(_ l: CALayer, _ axis: String, _ from: CGFloat) {
        let a = CASpringAnimation(keyPath: "transform.translation.\(axis)")
        a.mass = 1; a.stiffness = 330; a.damping = 2 * (330 as CGFloat).squareRoot()
        a.fromValue = from; a.toValue = 0; a.duration = a.settlingDuration; l.add(a, forKey: "\(key).\(axis)")
    }
    private static func find(_ v: NSView) -> SlideView? { v as? SlideView ?? v.subviews.lazy.compactMap(find).first }
}
