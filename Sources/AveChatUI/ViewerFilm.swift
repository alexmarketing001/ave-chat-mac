import SwiftUI
import AppKit
import ChatCore

/// 看大图底下的两样：正中一条缩略图（手里这个群的图片、视频，点一下就到），和图上的一段字（跟图一起发的那段话）

enum FilmMath {
    /// 一条多高；正看着的那张、别的各多宽；隔多远；圆角；没选中的压多暗；换的时候走多久
    static let height: CGFloat = 56, on: CGFloat = 56, off: CGFloat = 28, gap: CGFloat = 4, corner: CGFloat = 5, dim = 0.35, move = 0.2
    /// 左边的来源、右边一排按钮要让开多少。两边让得一样多，正看着的那张才在屏幕正中
    static let side: CGFloat = MediaViewer.margin + MediaViewer.cell * 6 + 12
    /// 太窄就不画：只露得出一两张没有用
    static let least: CGFloat = 150

    static func width(_ all: CGFloat) -> CGFloat? { let w = all - side * 2; return w >= least ? min(w, 900) : nil }
    /// 第 i 张的中心离正中多远。d：离正看着的那张几个
    static func center(_ d: Int) -> CGFloat { d == 0 ? 0 : CGFloat(d) * (off + gap) + (d > 0 ? 1 : -1) * (on - off) / 2 }
    /// 正中左右各画几张：多画一张，淡出去的那一截里才有东西
    static func reach(_ width: CGFloat) -> Int { max(0, Int(((width - on) / 2 / (off + gap)).rounded(.up))) }
    static func range(_ index: Int, total: Int, width: CGFloat) -> Range<Int> {
        guard total > 0, index >= 0, index < total else { return 0..<0 }
        let r = reach(width); return max(0, index - r)..<min(total, index + r + 1)
    }
    /// 按着缩略图条拖了这么远，该到第几张。往左拖是往后翻
    static func scrub(_ from: Int, _ dx: CGFloat, total: Int) -> Int { min(max(0, from - Int((dx / (off + gap)).rounded())), max(0, total - 1)) }
}

/// 缩略图条。只画看得见的那十几张，翻到哪、哪几张才去取小图
struct ViewerFilm: View {
    let model: ViewerModel, width: CGFloat
    @Environment(AppModel.self) private var app
    /// 按住时正看着的是第几张
    @State private var start: Int?
    var body: some View {
        let all = model.around, at = model.index
        ZStack {
            ForEach(Array(FilmMath.range(at, total: all.count, width: width)), id: \.self) { i in
                FilmCell(v: all[i], on: i == at).position(x: width / 2 + FilmMath.center(i - at), y: FilmMath.height / 2)
                    .accessibilityLabel("第 \(i + 1) 张").accessibilityAddTraits(i == at ? [.isButton, .isSelected] : .isButton).accessibilityAction { go(i) }
            }
        }
        .frame(width: width, height: FilmMath.height)
        .animation(.easeInOut(duration: Motion.reduced ? 0.001 : FilmMath.move), value: at)
        .mask { HStack(spacing: 0) { LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: 26); Rectangle(); LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 26) } }
        .contentShape(.rect)
        // 点一下到那一张；按住左右拖，一张一张地过
        .gesture(DragGesture(minimumDistance: 0).onChanged { g in
            let s = start ?? model.index; if start == nil { start = s }
            if abs(g.translation.width) > 5 { go(FilmMath.scrub(s, g.translation.width, total: all.count)) }
        }.onEnded { g in
            defer { start = nil }
            guard abs(g.translation.width) <= 5, let i = hit(g.location.x) else { return }
            go(i)
        }).firstMouse()
        .accessibilityElement(children: .contain).accessibilityLabel("缩略图")
    }
    private func hit(_ x: CGFloat) -> Int? { Self.hit(x, index: model.index, total: model.around.count, width: width) }
    static func hit(_ x: CGFloat, index: Int, total: Int, width: CGFloat) -> Int? {
        FilmMath.range(index, total: total, width: width).first { i in abs(x - width / 2 - FilmMath.center(i - index)) <= ((i == index ? FilmMath.on : FilmMath.off) + FilmMath.gap) / 2 }
    }
    private func go(_ i: Int) { if model.around.indices.contains(i), i != model.index { app.ui.viewer = model.around[i] } }
}
private struct FilmCell: View {
    let v: Viewing, on: Bool
    var body: some View {
        RemoteImage(path: v.thumb ?? (MediaGallery.isVideo(v) ? nil : v.full)) { SoftBase(path: v.small, fetch: false) { Color(white: 0.22) } }
            .frame(width: on ? FilmMath.on : FilmMath.off, height: FilmMath.height)
            .overlay { if MediaGallery.isVideo(v) { Image(systemName: "play.fill").font(.system(size: on ? 15 : 10)).foregroundStyle(.white).shadow(color: .black.opacity(0.5), radius: 2) } }
            .overlay { Color.black.opacity(on ? 0 : FilmMath.dim) }
            .clipShape(.rect(cornerRadius: FilmMath.corner))
    }
}

// ---- 图上的那段字 ----
/// 什么时候露、什么时候收。鼠标停在图上 5 秒、在图外 1.5 秒后收起来；靠近底下、停在字上时一直露着。
/// 只在换了地方时才动：鼠标在同一块里怎么晃都不重新计时。收了以后不留定时器
@MainActor @Observable final class CaptionClock {
    enum Spot { case inside, outside, near }
    /// 靠近底边多少算「靠近」
    static let reach: CGFloat = 150
    static func stay(_ s: Spot) -> Double? { switch s { case .inside: 5; case .outside: 1.5; case .near: nil } }
    static func spot(_ p: CGPoint, picture: CGRect, height: CGFloat) -> Spot { p.y > height - reach ? .near : picture.contains(p) ? .inside : .outside }

    private(set) var shown = true
    @ObservationIgnored private(set) var spot = Spot.inside
    @ObservationIgnored private var wait: Task<Void, Never>?
    /// 等几秒。测试里换掉，不真等
    @ObservationIgnored var sleep: (Double) async -> Void = { try? await Task.sleep(for: .seconds($0)) }
    var waiting: Bool { wait != nil }

    /// 换了一张图：重新露出来
    func fresh() { shown = true; arm() }
    func moved(_ s: Spot) {
        guard s != spot else { return }
        spot = s
        if s == .near { shown = true }
        if shown { arm() }
    }
    func stop() { wait?.cancel(); wait = nil }
    private func arm() {
        stop()
        guard let t = Self.stay(spot) else { return }
        wait = Task { [weak self] in
            await self?.sleep(t)
            guard !Task.isCancelled, let self else { return }
            self.wait = nil; self.shown = false
        }
    }
}

enum ViewerCaption {
    static let most: CGFloat = 120, wide: CGFloat = 620
    /// 跟这张图一起发的字。头像、合并转发里的图没有
    @MainActor static func text(_ v: Viewing, _ app: AppModel) -> String {
        guard v.from.seq > 0, !v.from.face, let m = app.store.conversations[v.from.chat]?.held.first(where: { $0.seq == v.from.seq }) else { return "" }
        return m.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
/// 字多了在框里滚，框最高 120
struct CaptionBox: View {
    let text: String, clock: CaptionClock
    @State private var tall: CGFloat = 0
    var body: some View {
        ScrollView {
            Text(text).font(.system(size: 14)).foregroundStyle(.white).lineSpacing(2.5).multilineTextAlignment(text.count > 40 ? .leading : .center).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16).padding(.vertical, 10).onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tall = $0 }
        }
        .scrollIndicators(tall > ViewerCaption.most ? .automatic : .never).scrollDisabled(tall <= ViewerCaption.most)
        .frame(height: min(max(tall, 38), ViewerCaption.most)).fixedSize(horizontal: false, vertical: true)
        .background(.black.opacity(0.62), in: .rect(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.10), lineWidth: 0.5).allowsHitTesting(false))
        .onHover { if $0 { clock.moved(.near) } }
        .onTapGesture {}
        .accessibilityElement(children: .combine)
    }
}
