import SwiftUI
import ChatCore

/// 群资料、个人资料往下滚时的顶栏：大头像、圆钮渐渐收掉，名字缩小走进顶上那一条，停在正中。
/// 名字在内容里时跟着内容一起滚，谁也不重画；快到顶了才换成顶栏里的那一份接着走，顶栏只在这一小段里跟着重画
enum PageHeadMath {
    /// 顶栏多高（返回钮在它正中）；名字、下面那行停在哪条线上
    static let bar: CGFloat = 52, nameAt: CGFloat = 17, subAt: CGFloat = 35.5
    /// 名字在最后多少点里缩小、顶栏的底在多少点里显出来
    static let run: CGFloat = 36, veil: CGFloat = 72
    /// 名字从多大缩到多大
    static let big: CGFloat = 20, small: CGFloat = 15, subBig: CGFloat = 13, subSmall: CGFloat = 12
    /// 分段吸顶、松开各在哪：错开几点，停在边上时不会来回跳
    static let grip: CGFloat = 0.5, slack: CGFloat = 4
    /// 换副标题：多久、上移多少
    static let swap = 0.24, rise: CGFloat = 5
    /// 名字两行：缩进一行的顶栏接不上，改成原地淡掉、顶栏里淡进来
    static func folded(_ nameHeight: CGFloat) -> Bool { nameHeight > 34 }

    struct Pose: Equatable {
        /// 顶栏里的名字画不画、多实
        var opacity = 0.0
        var nameY = nameAt, nameScale = small / big, subY = subAt, subScale = subSmall / subBig
        /// 顶栏的底多实
        var veil = 0.0
    }
    /// 滚过了 offset 时顶栏的样子。name、sub 是两行字在内容里的中线
    static func pose(_ offset: CGFloat, name: CGFloat, sub: CGFloat, folded: Bool = false) -> Pose {
        guard name > 0 else { return Pose() }
        // 名字离停下来的地方还有多远
        let left = name - offset - nameAt
        if left >= run { return Pose() }
        let k = min(1, max(0, 1 - left / run)), d = max(0, left)
        var p = Pose(veil: Double(min(1, max(0, (run - left) / veil))))
        if folded { p.opacity = Double(k); return p }
        p.opacity = 1
        p.nameY = nameAt + d; p.nameScale = 1 + (small / big - 1) * k
        p.subY = p.nameY + (sub - name) + ((subAt - nameAt) - (sub - name)) * k; p.subScale = 1 + (subSmall / subBig - 1) * k
        return p
    }
    /// 滚到哪一段里要重画：两头以外停住不变
    static func span(name: CGFloat) -> ClosedRange<CGFloat> { let at = name - nameAt; return (at - run - 4)...(at - run + max(veil, run) + 4) }
    /// 滚过这么远以后就不用再报了：头部早就收完了
    static let far: CGFloat = 800
    /// 分段现在算不算吸住了。y：它的上沿离窗口上沿多远
    static func stuck(_ y: CGFloat, was: Bool) -> Bool { was ? y < slack : y < grip }
    /// 大头像、圆钮这些滚到顶栏底下之前要淡完。bottom：它的下沿；height：它多高
    static func tuck(bottom: CGFloat, height: CGFloat) -> CGFloat { min(1, max(0, (bottom - bar + 10 - min(height, 20)) / min(70, max(20, height)))) }
}

/// 顶栏要知道的几样。页面自己不读它：滚动时重画的只有顶栏
@MainActor @Observable final class PageHead {
    nonisolated static let space = "page.head"
    /// 名字、下面那行在内容里的位置。滚动时不变，版面变了才变
    fileprivate(set) var name = CGRect.zero { didSet { if name != oldValue { scrolled(at) } } }
    fileprivate(set) var sub = CGRect.zero
    private(set) var offset: CGFloat = 0
    /// 真滚到哪了
    @ObservationIgnored private var at: CGFloat = 0
    /// 测试里直接告诉它名字在哪
    func measured(_ r: CGRect) { name = r }
    /// 滚到了 y。只在顶栏会变的那一小段里才写 offset。
    /// 要用到名字在哪，所以放在这里算，不在 HeadContent 里：那里一读名字的位置，名字刚量出来时整页的内容就要全部重排一遍，打开时会顿
    func scrolled(_ y: CGFloat) {
        at = y; let span = PageHeadMath.span(name: name.midY), v = min(span.upperBound, max(span.lowerBound, y))
        if v != offset { offset = v }
    }
    /// 分段吸在顶栏下面了
    fileprivate(set) var stuck = false
    var pose: PageHeadMath.Pose { PageHeadMath.pose(offset, name: name.midY, sub: sub.midY, folded: PageHeadMath.folded(name.height)) }
}

extension View {
    /// 套在头部外面，名字在哪从它的左上角量起。它得贴着内容的最上沿。
    /// 别套在整页内容上：下面的长列表也要跟着算，群资料打开时会多排一遍版
    func headTop() -> some View { coordinateSpace(.named(PageHead.space)) }
    /// 加在滚动区的内容上：报滚到哪了
    func headContent(_ h: PageHead) -> some View { modifier(HeadContent(head: h)) }
    /// 加在大名字、名字下面那行上：报自己在哪；快到顶时让给顶栏里的那一份
    func headName(_ h: PageHead) -> some View { modifier(HeadText(head: h, at: \.name)) }
    func headSub(_ h: PageHead) -> some View { modifier(HeadText(head: h, at: \.sub)) }
    /// 加在分段外面：报吸没吸住
    func headTabs(_ h: PageHead) -> some View { modifier(HeadTabs(head: h)) }
    /// 头部别的东西（大头像、圆钮、账号）：滚到顶栏底下之前渐渐收掉，不让头像、字齐刷刷切一刀
    func tucksAway() -> some View {
        visualEffect { c, g in
            let f = g.frame(in: .scrollView), k = PageHeadMath.tuck(bottom: f.maxY, height: f.height)
            return c.scaleEffect(0.86 + 0.14 * k, anchor: .bottom).opacity(k)
        }
    }
}
private struct HeadContent: ViewModifier {
    let head: PageHead
    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { min(PageHeadMath.far, -$0.frame(in: .scrollView).minY) } action: { head.scrolled($0) }
    }
}
private struct HeadText: ViewModifier {
    let head: PageHead, at: ReferenceWritableKeyPath<PageHead, CGRect>
    func body(content: Content) -> some View {
        // 名字一行：离顶栏还有 run 那么远时换手。多叠一点再藏，换手那一帧不会两边都没有
        let folded = PageHeadMath.folded(head.name.height), gap = head[keyPath: at].midY - head.name.midY
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(PageHead.space)) } action: { if head[keyPath: at] != $0 { head[keyPath: at] = $0 } }
            .visualEffect { c, g in
                let f = g.frame(in: .scrollView), left = f.midY - gap - PageHeadMath.nameAt
                return c.opacity(folded ? PageHeadMath.tuck(bottom: f.maxY, height: f.height) : left < PageHeadMath.run - 3 ? 0 : 1)
            }
    }
}
private struct HeadTabs: ViewModifier {
    let head: PageHead
    func body(content: Content) -> some View {
        let was = head.stuck
        content.onGeometryChange(for: Bool.self) { PageHeadMath.stuck($0.frame(in: .scrollView).minY, was: was) } action: { head.stuck = $0 }
    }
}

/// 顶栏自己。盖在滚动区上面、返回钮下面
struct PageHeadBar: View {
    @Environment(AppModel.self) private var app
    let head: PageHead
    let title: String, line: String
    /// 分段吸顶以后换上的那句（「312 张图片和视频（已加载）」）；空的就不换
    var counted = ""
    var body: some View {
        let p = head.pose, swapped = head.stuck && !counted.isEmpty, reduced = Motion.reduced
        ZStack(alignment: .top) {
            // 分段吸住以后由它后面那一层一起垫着，这一层让掉：两层叠着会看出一道边
            ZStack { if p.veil > 0 { Color.clear.contentShape(.rect); ScrollFade(color: Theme.page, reach: 14).padding(.bottom, -8).opacity(p.veil) } }
                .frame(height: PageHeadMath.bar).opacity(head.stuck ? 0 : 1).animation(.easeOut(duration: 0.16), value: head.stuck)
            if p.opacity > 0 {
                Group {
                    Text(title).font(.system(size: PageHeadMath.big, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1).frame(height: 24)
                        .scaleEffect(p.nameScale).offset(y: p.nameY - 12)
                    ZStack {
                        Text(swapped ? counted : line).font(.system(size: PageHeadMath.subBig)).monospacedDigit().foregroundStyle(Theme.muted).lineLimit(1)
                            .id(swapped)
                            .transition(reduced ? .opacity : .asymmetric(insertion: .offset(y: PageHeadMath.rise), removal: .offset(y: -PageHeadMath.rise)).combined(with: .opacity))
                    }
                    .frame(height: 16).animation(.easeOut(duration: reduced ? Motion.Time.fade : PageHeadMath.swap), value: swapped)
                    .scaleEffect(p.subScale).offset(y: p.subY - 8)
                }
                // 缩小以后两边要给返回钮让位；缩小前的字宽，按放大的那么多留
                .frame(maxWidth: .infinity).padding(.horizontal, app.ui.frame.single ? 62 + AppShell.lights : 62).opacity(p.opacity).allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
        .accessibilityHidden(p.opacity < 1)
    }
}
