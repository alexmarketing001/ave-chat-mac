import SwiftUI
import AppKit

/// 分段切换按住时的透镜：选中的那一块从底下浮上来，变成一片透明的玻璃盖在字上（字在边上被折弯，是系统画的），
/// 按别的一段它就滑过去，按住能拖着走，松手落回最近的一段。
/// 平时没有这一层，也不留定时器；老系统、开了「减弱动态效果」时不出现，照旧点一下换过去
enum LensMath {
    /// 浮起来多大、多久；等多久再挪、挪多久；落下多久。手指动了这么多才算拖
    static let big: CGFloat = 1.12, lift = 0.3, wait = 0.1, slide = 0.4, land = 0.45, slip: CGFloat = 3
    /// x 落在哪一段上；在两段的缝里、在两头外面就取最近的
    static func nearest(_ x: CGFloat, _ spots: [CGRect]) -> Int? { spots.indices.min { abs(spots[$0].midX - x) - spots[$0].width / 2 < abs(spots[$1].midX - x) - spots[$1].width / 2 } }
    /// 拖着走时中心能到哪：不出两头那两段的正中
    static func clamp(_ x: CGFloat, _ spots: [CGRect]) -> CGFloat { guard let a = spots.first, let b = spots.last else { return x }; return min(max(a.midX, x), b.midX) }
    /// 中心在两段之间时多宽：两段宽窄不一样，慢慢变过去
    static func width(_ x: CGFloat, _ spots: [CGRect]) -> CGFloat {
        guard let i = spots.lastIndex(where: { $0.midX <= x }) else { return spots.first?.width ?? 0 }
        guard i + 1 < spots.count else { return spots[i].width }
        let a = spots[i], b = spots[i + 1], t = (x - a.midX) / max(1, b.midX - a.midX)
        return a.width + (b.width - a.width) * t
    }
    /// 按下以后过了 gone 秒松手，还要等多久才落：点得快的时候等它滑到
    static func rest(gone: Double, moved: Bool) -> Double { moved ? max(0, wait + slide - gone) : max(0, 0.12 - gone) }
}

extension View {
    /// 挂在 .flowItem 那一排外面。ids：从左到右；up：浮起来时告诉外面，底下那块要让开
    func glassLens<ID: Hashable>(_ ids: [ID], _ selection: Binding<ID>, up: Binding<Bool>) -> some View { modifier(LensLayer(ids: ids, selection: selection, up: up)) }
}

private struct LensLayer<ID: Hashable>: ViewModifier {
    let ids: [ID]
    @Binding var selection: ID
    /// 浮着
    @Binding var up: Bool
    /// 这一层在不在：浮着和正在落下
    @State private var here = false
    @State private var x: CGFloat = 0
    @State private var width: CGFloat = 0
    @State private var press: (at: CGPoint, time: Date, grab: CGFloat, dragging: Bool)?
    @State private var later: Task<Void, Never>?
    func body(content: Content) -> some View {
        if GlassLook.native, !Motion.reduced {
            content.overlayPreferenceValue(FlowSpots.self) { spots in
                GeometryReader { geo in
                    let l = ids.compactMap { spots[AnyHashable($0)] }.map { geo[$0] }
                    if l.count == ids.count, let first = l.first {
                        let k: CGFloat = up ? LensMath.big : 1
                        ZStack(alignment: .topLeading) {
                            // 鼠标都归这一层（窗口在后面时第一下也算数，和按钮一样）；下面的按钮留给键盘和旁白
                            Color.clear.contentShape(.rect).gesture(DragGesture(minimumDistance: 0).onChanged { moved($0, l) }.onEnded { ended($0, l) }).firstMouse().accessibilityHidden(true)
                            if here {
                                Color.clear.frame(width: width * k, height: first.height * k).lensGlass(Capsule())
                                    .position(x: x, y: first.midY).opacity(up ? 1 : 0).allowsHitTesting(false).transition(.identity)
                            }
                        }
                    }
                }
            }
            .onDisappear { later?.cancel(); up = false; here = false }
        } else { content }
    }
    private func moved(_ g: DragGesture.Value, _ l: [CGRect]) {
        guard let now = ids.firstIndex(of: selection), let hit = LensMath.nearest(g.startLocation.x, l) else { return }
        if press == nil {
            later?.cancel()
            // 上一次还没落稳又按下：从它现在的地方接着来
            if !here { x = l[now].midX; width = l[now].width; here = true }
            press = (g.startLocation, g.time, hit == now ? g.startLocation.x - l[now].midX : 0, false)
            withAnimation(.spring(duration: LensMath.lift, bounce: 0)) { up = true }
            if hit != now { slide(to: l[hit], after: LensMath.wait) }
        }
        guard var p = press else { return }
        if !p.dragging {
            guard abs(g.translation.width) > LensMath.slip else { return }
            p.dragging = true; press = p; later?.cancel()
        }
        let to = LensMath.clamp(g.location.x - p.grab, l)
        withAnimation(.interactiveSpring(duration: 0.16)) { x = to; width = LensMath.width(to, l) }
    }
    private func ended(_ g: DragGesture.Value, _ l: [CGRect]) {
        guard let p = press, let now = ids.firstIndex(of: selection) else { return }
        press = nil
        // 没拖、手指挪到上下很远的地方才松：当作反悔了
        let off = !p.dragging && abs(g.translation.height) > 40
        let hit = off ? now : LensMath.nearest(p.dragging ? LensMath.clamp(g.location.x - p.grab, l) : p.at.x, l) ?? now
        if hit != now { selection = ids[hit] }
        let gone = g.time.timeIntervalSince(p.time)
        later?.cancel()
        later = Task {
            if !p.dragging, hit != now, gone < LensMath.wait { try? await Task.sleep(for: .seconds(LensMath.wait - gone)); if Task.isCancelled { return }; go(to: l[hit]) }
            let rest = p.dragging ? 0 : LensMath.rest(gone: max(gone, hit != now && gone < LensMath.wait ? LensMath.wait : gone), moved: hit != now)
            if rest > 0 { try? await Task.sleep(for: .seconds(rest)); if Task.isCancelled { return } }
            withAnimation(.spring(duration: LensMath.land, bounce: 0.12)) { up = false; x = l[hit].midX; width = l[hit].width }
            try? await Task.sleep(for: .seconds(LensMath.land + 0.05)); if !Task.isCancelled { here = false }
        }
    }
    private func slide(to r: CGRect, after s: Double) { later = Task { try? await Task.sleep(for: .seconds(s)); if !Task.isCancelled { go(to: r) } } }
    private func go(to r: CGRect) { withAnimation(.spring(duration: LensMath.slide, bounce: 0)) { x = r.midX; width = r.width } }
}
