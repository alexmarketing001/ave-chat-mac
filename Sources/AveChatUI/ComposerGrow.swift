import SwiftUI
import AppKit

/// 输入区能长多高、面板放哪，在一次排版里算完。
///
/// 高度不经过界面状态：以前是「画完 → 量字高 → 改状态 → 再画一遍」，换到草稿很长的群会先矮后高跳一下。
/// 现在聊天区有多高由排版从外往里报下来，字有多高由输入框当场报回去，窗口拉高拉矮、引用条和待发图出现时都跟着对，不用谁去通知谁
enum ComposerGrow {
    /// 输入区四周留的边：上 6、下 12
    static let top: CGFloat = 6, bottom: CGFloat = 12
    /// 面板离输入区、离窗口顶边留多少
    static let gap: CGFloat = 8
    /// 再矮的窗口也至少看得到三行
    static let leastField: CGFloat = line * 3 + inset
    /// 外面没说聊天区多高时（系统问「你想要多大」）按这个算，免得一段长草稿把窗口的理想高度撑大
    static let unknownPane: CGFloat = 372

    /// 引用条、待发图、输入框加起来最高多少：连同四周留的边，正好是聊天区的一半
    static func limit(pane: CGFloat) -> CGFloat { max(0, (pane / 2).rounded(.down) - top - bottom) }
    /// 浮在输入区上面的面板最高多少：顶到窗口上沿为止，盖住顶栏没关系（它本来就画在顶栏上面）
    static func room(pane: CGFloat, bar: CGFloat) -> CGFloat { max(0, pane - bottom - bar - gap * 2) }
    /// 一行字多高、文字上边（下边一样）留的空
    static let line: CGFloat = 17, inset: CGFloat = 3
    /// 输入框画多高：字多高就多高，超过给的地方就停住、在框里滚。
    /// 停住时取整行：不取整的话最上面总露着被切掉一半的字，带引用条时紧贴着引用，很乱。
    /// 只加一边的空：滚起来时另一边的空不在画面里，多给 3 点就会露出上一行的字脚
    static func field(content: CGFloat, given: CGFloat?) -> CGFloat {
        let want = max(ComposerField.minHeight, content)
        // 玻璃分组会拿算好的高度再问一遍，小数尾巴差一点点不算不够高，不然会少掉一行
        guard let given, given.isFinite, want > given + 0.01 else { return want }
        return min(want, max(leastField, ((given + 0.01 - inset) / line).rounded(.down) * line + inset))
    }
}

/// 面板要不要撑到规定的高（表情面板：里面能滚，自己说不出该多高）。写在最外面一层才读得到
struct PanelTall: LayoutValueKey {
    static let defaultValue = false
    /// 窗口高减 250，最矮 300、最高 550；上面剩的地方不够就再矮一点
    static func height(pane: CGFloat, room: CGFloat) -> CGFloat { min(room, min(550, max(300, pane - 250))) }
}

/// 第一个子视图是输入区，后面的（有的话）是浮在它上面的面板。面板不占地方，消息列表不会因为开了面板往上挪
struct ComposerStage: Layout {
    private func pane(_ p: ProposedViewSize) -> CGFloat {
        guard let h = p.height, h.isFinite else { return ComposerGrow.unknownPane }
        return h + ComposerGrow.top + ComposerGrow.bottom
    }
    private func bar(_ p: ProposedViewSize) -> ProposedViewSize { ProposedViewSize(width: p.width, height: ComposerGrow.limit(pane: pane(p))) }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { subviews.first?.sizeThatFits(bar(proposal)) ?? .zero }
    func placeSubviews(in r: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let first = subviews.first else { return }
        first.place(at: r.origin, proposal: ProposedViewSize(width: r.width, height: ComposerGrow.limit(pane: pane(proposal))))
        let room = ComposerGrow.room(pane: pane(proposal), bar: r.height)
        for s in subviews.dropFirst() { s.place(at: CGPoint(x: r.minX, y: r.minY - ComposerGrow.gap), anchor: .bottomLeading, proposal: ProposedViewSize(width: r.width, height: s[PanelTall.self] ? PanelTall.height(pane: pane(proposal), room: room) : room)) }
    }
}

/// 几块东西底边对齐叠在一起（输入区和多选条互相换的那一下），把聊天区有多高原样告诉每一块。
/// 不能用 ZStack、玻璃分组代替：它们先问好多高、再按那个高度重新分一遍，输入区就以为聊天区只有那么高了
struct PaneBottom: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.reduce(.zero) { let s = $1.sizeThatFits(proposal); return CGSize(width: max($0.width, s.width), height: max($0.height, s.height)) }
    }
    func placeSubviews(in r: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for s in subviews { s.place(at: CGPoint(x: r.minX, y: r.maxY), anchor: .bottomLeading, proposal: proposal) }
    }
}

/// 装输入框的滚动区。框的高度变了以后光标要还看得见，写得下时要停在最上面
final class ComposerScrollView: NSScrollView {
    /// 字高刚变，框还没摆到新高度。
    /// SwiftUI 连着更新时会把「摆到新位置」拖到下一帧，消息列表却在这一帧就让开了：框和列表差一帧，看着像抖了一下（实测约五次里有一次）。
    /// 所以在系统把这一帧交给屏幕之前（次序 2000000）插一步：有这个记号就叫整个窗口当场排完版，两边一起动
    var resized = false
    private var beforeCommit: CFRunLoopObserver?
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let o = beforeCommit { CFRunLoopObserverInvalidate(o); beforeCommit = nil }
        guard window != nil else { return }
        let o = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 1_999_999) { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self, self.resized else { return }
                self.resized = false
                if let v = self.window?.contentView { v.needsLayout = true; v.layoutSubtreeIfNeeded() }
            }
        }
        beforeCommit = o; CFRunLoopAddObserver(CFRunLoopGetMain(), o, .commonModes)
    }
    override func setFrameSize(_ s: NSSize) {
        let changed = s != frame.size
        super.setFrameSize(s)
        if changed { showCaret() }
    }
    /// 粘贴、换行时文字框会先按「还没长高的框」滚一下，框长高以后那一下就多滚了：先收回到不越界的位置，再看光标在不在里面
    func showCaret() {
        guard let tv = documentView as? NSTextView, contentView.bounds.height > 0 else { return }
        let at = contentView.constrainBoundsRect(contentView.bounds).origin
        if at != contentView.bounds.origin { contentView.scroll(to: at); reflectScrolledClipView(contentView) }
        // 选着一段字时不动：全选了一篇长草稿，滚到「选中的那一段」会跳到开头
        if tv.selectedRange().length == 0 { tv.scrollRangeToVisible(tv.selectedRange()) }
    }
}
