import SwiftUI
import AppKit

/// 面板从点的那个按钮长出来，关的时候收回去。位置、宽、高各走各的弹簧，所以会先往中间去、再撑开；没有来源（从菜单、快捷键打开）时从下面上来。
/// 画面上只有玻璃底在变大变小，里面的内容一开始就按最终大小排好，只是裁着、跟着走，不会一帧帧重排
enum SheetGrow {
    /// 弹簧走到时刻 t（秒）走了多少：0 → 1。z < 1 会冲过一点再回来，z = 1 不回弹
    static func spring(_ t: Double, _ w: Double, _ z: Double) -> Double {
        guard t > 0 else { return 0 }
        if z >= 1 { return 1 - exp(-w * t) * (1 + w * t) }
        let d = w * (1 - z * z).squareRoot()
        return 1 - exp(-z * w * t) * (cos(d * t) + z * w / d * sin(d * t))
    }
    /// 打开走多久、没有来源时走多久、关掉走多久（秒）
    static let open = 0.6, rise = 0.2, close = 0.18
    /// 没有来源时从多低的地方上来
    static let below: CGFloat = 100
    /// 四样各走到哪了
    struct Stage: Equatable { var place = 1.0, width = 1.0, height = 1.0, fade = 1.0 }
    static func stage(_ t: Double) -> Stage {
        // 弹簧理论上走不完：到点就算到了
        t >= open ? Stage() : Stage(place: spring(t, 20.5, 0.82), width: spring(t, 22, 0.74), height: spring(t, 19, 0.76), fade: spring(t, 21, 1))
    }
    /// 关掉：从 a 收回 0，不回弹，最后一定收干净
    static func back(_ a: Stage, _ t: Double) -> Stage {
        let left = t >= close ? 0 : 1 - spring(t, 26, 1), fade = max(0, 1 - t / close)
        return Stage(place: a.place * left, width: a.width * left, height: a.height * left, fade: a.fade * fade)
    }
    /// 这一刻玻璃底多大。last：面板最后多大
    static func size(_ s: Stage, from: CGSize, last: CGSize) -> CGSize { CGSize(width: max(1, from.width + (last.width - from.width) * s.width), height: max(1, from.height + (last.height - from.height) * s.height)) }
}

/// 面板从哪里长出来：窗口里的一块（左上角为原点）。
@MainActor enum SheetSource {
    /// 正在处理的这次点击点在哪，就从那一块长出来。键盘、菜单栏打开的没有来源
    static func now(in w: NSWindow?) -> CGRect? { now(in: w, event: NSApp.currentEvent) }
    static func now(in w: NSWindow?, event e: NSEvent?, at now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> CGRect? {
        guard let w, let e, [.leftMouseDown, .leftMouseUp].contains(e.type), e.window === w, now - e.timestamp < 0.6, let h = w.contentView?.bounds.height else { return nil }
        return CGRect(x: e.locationInWindow.x - 18, y: h - e.locationInWindow.y - 18, width: 36, height: 36)
    }
}

/// 面板的底和内容跟着时间走。t 由一段匀速的动画推着，各样东西走到哪由上面算，四条弹簧只用一段动画
struct SheetMorph: ViewModifier, Animatable {
    var t: Double, out: Double
    /// 关的时候是从打开到第几秒的样子收回去的；nil = 正在打开、已经开着
    var closing: Double?
    let source: CGRect?, window: CGSize, radius: CGFloat
    nonisolated var animatableData: AnimatablePair<Double, Double> { get { .init(t, out) } set { t = newValue.first; out = newValue.second } }

    func body(content: Content) -> some View {
        let calm = Motion.reduced
        let s = stage(calm), dx = source.map { ($0.midX - window.width / 2) * (1 - s.place) } ?? 0
        let dy = source.map { ($0.midY - window.height / 2) * (1 - s.place) } ?? (calm ? 0 : SheetGrow.below * (1 - s.place))
        let from = calm ? nil : source?.size
        // 里面的字比底晚一点点出来：刚长出来的那一小块里挤着半截字不好看
        let ink = source == nil || calm ? 1 : max(0, min(1, (s.width - 0.25) / 0.5))
        content
            .opacity(ink)
            .clipShape(MorphClip(stage: s, from: from, radius: radius))
            .background {
                GeometryReader { g in
                    let z = from.map { SheetGrow.size(s, from: $0, last: g.size) } ?? g.size
                    // 玻璃上再垫一层灰底：面板大、字多，后面的头像和气泡只透出一点点颜色，里面的卡片也分得出来
                    Color.clear.background(Theme.chip.opacity(0.62), in: .rect(cornerRadius: radius, style: .continuous)).glassPlate(radius).frame(width: z.width, height: z.height).position(x: g.size.width / 2, y: g.size.height / 2)
                }
            }
            .environment(\.flatButtons, GlassLook.native)
            .opacity(s.fade).offset(x: dx, y: dy).allowsHitTesting(closing == nil)
    }
    private func stage(_ calm: Bool) -> SheetGrow.Stage {
        if source == nil || calm {
            // 上来、只淡：都是一条先快后慢的线
            func ease(_ t: Double) -> Double { let x = 1 - min(1, max(0, t / SheetGrow.rise)); return 1 - x * x * x }
            let v = closing.map { ease($0) * max(0, 1 - out / SheetGrow.close) } ?? ease(t)
            return .init(place: closing == nil ? v : 1, width: 1, height: 1, fade: v)
        }
        return closing.map { SheetGrow.back(SheetGrow.stage($0), out) } ?? SheetGrow.stage(t)
    }
}
/// 裁成玻璃底现在那么大，居中
private struct MorphClip: Shape {
    var stage: SheetGrow.Stage, from: CGSize?, radius: CGFloat
    func path(in r: CGRect) -> Path {
        let z = from.map { SheetGrow.size(stage, from: $0, last: r.size) } ?? r.size
        return RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: CGRect(x: r.midX - z.width / 2, y: r.midY - z.height / 2, width: z.width, height: z.height))
    }
}
