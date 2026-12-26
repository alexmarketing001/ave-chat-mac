import SwiftUI
import AppKit
import ChatCore

/// 资料页里往下拉，大头像展开成铺满一条的大图；往上滚一点就收回去。个人资料、群资料、私聊资料共用
enum FaceDropMath {
    /// 拉过这么多就展开；没到之前头像跟着手长大到这么多倍；展开以后往上滚这么多就收回
    static let snap: CGFloat = 12, swell: CGFloat = 0.15, back: CGFloat = 4
    /// 平时多大；它上面空着多少（展开时顶到页面最上沿）；图小于这么多像素不展开：放大了是糊的
    static let size: CGFloat = 108, top: CGFloat = 26, least: CGFloat = 300
    /// 大小、圆角各走多久
    static let grow = 0.2, round = 0.25
    static func height(_ room: CGSize) -> CGFloat { min(room.width * 0.75, room.height * 0.6).rounded() }
    static func opens(_ image: CGSize?) -> Bool { image.map { min($0.width, $0.height) >= least } ?? false }
}

/// 一页一个：拉到哪了、展开没有。只有头像自己读它，拉的时候别处不重画
@MainActor @Observable final class FaceDrop {
    private(set) var open = false
    /// 往下拉了多少，0…snap
    private(set) var pull: CGFloat = 0
    /// 正拉着、展开着、正在收回：这段时间画的是能变大的那张图，平时画的是原来那颗头像
    private(set) var wide = false
    /// 页面看得见的那一块多大
    var room = CGSize.zero
    /// 手里的图够不够大
    @ObservationIgnored var ready = false
    /// 收回以后要先回到顶上，才能再拉开：不然收回那一下的回弹又会把它拉开
    @ObservationIgnored private var armed = true
    /// 手指还在触控板上。松手后的惯性撞到顶上也会往下冲一截，那不算有人在拉。测试里换掉
    @ObservationIgnored var dragging: () -> Bool = {
        guard let e = NSApp.currentEvent, e.type == .scrollWheel else { return false }
        return e.momentumPhase.isEmpty && (e.phase == .changed || e.phase == .began)
    }
    @ObservationIgnored var tap: () -> Void = { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .default) }

    /// 内容离顶上多远：往下拉是负的，往上滚是正的
    func moved(_ y: CGFloat) {
        if open {
            if y > FaceDropMath.back { set(false) }
            return
        }
        if y >= 0 { armed = true }
        let p = min(FaceDropMath.snap, max(0, -y))
        guard armed, p > 0 else { if pull != 0 { pull = 0 }; if wide, !closing { wide = false }; return }
        // 拉到一半停下、松手弹回去：跟着变小；只有手还在拉的时候才变大
        if p > pull, !dragging() { return }
        if pull != p { pull = p }
        guard ready else { return }
        if !wide { wide = true }
        guard p >= FaceDropMath.snap else { return }
        armed = false; tap()
        // 一下就拉过了头：先让那张图照原来的大小画出来，下一拍再长大，不然没有起点、一下子就是大的
        DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.set(true) } }
    }
    @ObservationIgnored private var closing = false
    func set(_ on: Bool) {
        guard open != on else { return }
        armed = false; if on { wide = true }
        withAnimation(Motion.reduced ? .easeOut(duration: Motion.Time.fade) : .easeInOut(duration: FaceDropMath.grow)) { open = on; pull = 0 }
        guard !on else { return }
        closing = true
        // 收完了换回原来那颗。按时间收尾，不等系统报动画结束：窗口被挡住时它不一定报
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(FaceDropMath.round + 0.03))
            if let self { self.closing = false; if !self.open { self.wide = false } }
        }
    }
    /// 现在这一页的。只给截图检查用（facedrop）
    static weak var latest: FaceDrop?
    /// 换了人、换了头像：不带动画回到小的
    func reset() { Self.latest = self; open = false; pull = 0; wide = false; armed = true }
}

extension View {
    /// 加在滚动区的内容上：报往下拉了多少。只在顶上那一小段里报，滚名单时不跟着跑
    func faceDrop(_ d: FaceDrop) -> some View {
        onGeometryChange(for: CGFloat.self) { min(FaceDropMath.back + 1, max(-FaceDropMath.snap, -$0.frame(in: .scrollView).minY)) } action: { d.moved($0) }
    }
    /// 加在滚动区外面：报页面多大
    func faceRoom(_ d: FaceDrop) -> some View { onGeometryChange(for: CGSize.self) { $0.size } action: { d.room = $0 } }
}

/// 资料页最上面那颗头像。face 是平时的样子（带不带图、点开看大图都由它管）；展开时换成一张铺满的图。
/// path：头像的中转地址；from：点大图去看原图时写谁的
struct FaceStage<Face: View>: View {
    let drop: FaceDrop, path: String?, from: ViewSource
    @ViewBuilder let face: () -> Face
    @Environment(AppModel.self) private var app
    @Environment(\.imageLoader) private var loader
    @State private var image: NSImage?
    var body: some View {
        let on = drop.open, side = FaceDropMath.size, h = FaceDropMath.height(drop.room), w = drop.room.width
        let big = drop.wide ? image : nil, swell = 1 + (Motion.reduced ? 0 : FaceDropMath.swell * drop.pull / FaceDropMath.snap)
        ZStack(alignment: .top) {
            // 展开时原来那颗撤掉，不是藏起来：大图关掉要飞回原处，两处都登记着会飞错
            if big == nil { face().scaleEffect(swell) }
            Color.clear.frame(height: on ? max(side, h - FaceDropMath.top) : side)
        }
        .frame(maxWidth: .infinity)
        .overlay(alignment: .top) {
            if let big, let path {
                Image(nsImage: big).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
                    .frame(width: on ? w : side, height: on ? h : side)
                    .clipShape(FaceShape(corner: on ? 0 : side / 2)).animation(Motion.reduced ? nil : .easeInOut(duration: FaceDropMath.round), value: on)
                    .contentShape(.rect).onTapGesture { app.ui.viewer = FacePeek.viewing(path, from) }.handPointer().help("点开看大图")
                    .flies(Viewing.spot(face: path), corner: 0)
                    .accessibilityLabel("\(from.name)的头像").accessibilityAddTraits(.isButton)
                    .scaleEffect(swell).offset(y: on ? -FaceDropMath.top : 0)
            }
        }
        .task(id: path) {
            drop.reset(); drop.ready = false; image = nil
            guard let path, let i = await loader?.load(path), !Task.isCancelled else { return }
            image = i; drop.ready = FaceDropMath.opens(i.size)
        }
    }
}
/// 圆角能跟着动画走的方框
private struct FaceShape: Shape {
    var corner: CGFloat
    var animatableData: CGFloat { get { corner } set { corner = newValue } }
    func path(in r: CGRect) -> Path { Path(roundedRect: r, cornerRadius: min(corner, min(r.width, r.height) / 2), style: .circular) }
}
