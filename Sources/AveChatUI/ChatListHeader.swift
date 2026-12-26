import SwiftUI
import ChatCore

/// 会话列表最上面一条：左边「新建」，中间分组名，右边「一键已读」
struct ChatListHeader: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let folder = app.listFolder, custom = app.local.data.folders.contains { $0.id == folder }
        let name = ChatListLogic.title(folder, app.local.data)
        // 归档、自定义分组是只存在这台电脑上的；私聊现在只有演示数据里有
        let tag: Tag? = custom || folder == "archived" ? .local : folder == "direct" ? .demo : nil
        GlassGroup {
            ChatListHeaderLayout(from: app.settings.foldersOnTop ? ChatListHeaderLayout.clear : ChatListHeaderLayout.side) {
                IconButton(icon: "square.and.pencil", help: "新建", look: GlassLook.native ? .glass : .bare, rim: true) { app.ui.sheet = .newChat }
                title(name, tag)
                ReadAllButton(active: app.hasUnreadToClear) { app.markAllReadFromList() }
            }
            // 玻璃按钮有边：和下面搜索框的两头对齐
            .padding(.horizontal, GlassLook.native ? 2 : 0)
        }.id(scheme).frame(height: 52)   // 玻璃跟着深浅色当场换，见 AppShell 里的标签栏
    }
    /// 名字和小标签一行放不下就把标签放到名字下面，名字能多留四五个字（自定义分组名最长 12 个字）
    private func title(_ name: String, _ tag: Tag?) -> some View {
        let text = Text(name).font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { text; tag?.fixedSize() }
            VStack(spacing: 1) { text.minimumScaleFactor(0.88); tag?.fixedSize() }
        }.help(name)
    }
}

/// 图标加四个字的按钮，悬停、按下和旁边的图标按钮一个样
struct ReadAllButton: View {
    /// 没有未读时变淡，但还能点：点了告诉人「没有未读的会话」，比灰着点不动清楚
    let active: Bool
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        let native = GlassLook.native
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "checkmark.message").font(.system(size: 13.5, weight: .medium))
                Text("一键已读").font(.system(size: 12.5, weight: .medium))
            }
            .foregroundStyle(active ? Theme.text2 : Theme.faint).lineLimit(1).fixedSize()
            .padding(.horizontal, native ? 11 : 9).frame(height: 32).background(hover && !native ? Theme.hover : .clear, in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(.press(native ? 1 : 0.97)).onHover { hover = $0 }.modifier(Floating(on: native))
        .help(active ? "一键已读：所有会话都标为已读" : "没有未读的会话").accessibilityLabel("一键已读")
    }
}

/// 新系统上自己是一块玻璃，老系统上平铺
private struct Floating: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View { if on { content.glass(Capsule(), press: true, rim: true) } else { content } }
}

/// 标题在整条里居中；名字太长、居中会碰到两边的按钮时，挪到两个按钮之间，再长才截断。
/// 不用 ZStack 叠：那样要写死标题最宽多少，写小了名字白白被截，写大了压到按钮
struct ChatListHeaderLayout: Layout {
    static let side: CGFloat = 10, gap: CGFloat = 4
    /// 分组放在列表上面时，最左边的分组栏收起来了，这一条顶到窗口左上角：让开红黄绿三个按钮
    static let clear: CGFloat = 86
    /// 左边从哪开始
    var from = side
    /// 标题左边放在哪。total 整条多宽，lead、trail 两边按钮多宽，title 标题多宽
    static func titleX(total: CGFloat, lead: CGFloat, trail: CGFloat, title: CGFloat, start: CGFloat = side) -> CGFloat {
        let from = start + lead + gap, to = total - side - trail - gap
        return max(from, min((total - title) / 2, to - title))
    }
    static func room(total: CGFloat, lead: CGFloat, trail: CGFloat, start: CGFloat = side) -> CGFloat { max(0, total - start - side - lead - trail - gap * 2) }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.replacingUnspecifiedDimensions().width, height: proposal.height ?? 52)
    }
    func placeSubviews(in r: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else { return }
        let lead = subviews[0].sizeThatFits(.unspecified).width, trail = subviews[2].sizeThatFits(.unspecified).width
        let give = ProposedViewSize(width: Self.room(total: r.width, lead: lead, trail: trail, start: from), height: r.height)
        let title = subviews[1].sizeThatFits(give).width
        subviews[0].place(at: CGPoint(x: r.minX + from, y: r.midY), anchor: .leading, proposal: .unspecified)
        subviews[1].place(at: CGPoint(x: r.minX + Self.titleX(total: r.width, lead: lead, trail: trail, title: title, start: from), y: r.midY), anchor: .leading, proposal: give)
        subviews[2].place(at: CGPoint(x: r.maxX - Self.side, y: r.midY), anchor: .trailing, proposal: .unspecified)
    }
}
