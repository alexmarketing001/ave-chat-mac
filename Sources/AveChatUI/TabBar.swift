import SwiftUI
import ChatCore

/// 列表栏底部浮着的那一层：标签栏，和它后面的渐隐。三个标签页的列表都从它底下滚过去。
/// 浮在标签栏上方的（撤销条、断线圆钮、回到顶上）也在这里，不用动 AppShell
struct ListFloor: View {
    @Environment(\.colorScheme) private var scheme
    /// 标签栏的上沿离窗口底边多高（离底 12 + 自身 50）
    static let bar: CGFloat = 62
    @Environment(\.listSlim) private var slim
    var body: some View {
        // 只剩一列头像时标签栏竖着放，撤销条比这一列宽，从左边伸到聊天上面
        ZStack(alignment: .bottom) {
            // 列表滚到标签栏后面时渐渐隐掉，不让半截的字和头像从标签栏四周露出来
            // 一直淡到窗口底边、最深也不盖死，也不虚化：那一行的头像还是圆的，未读数还认得出
            LinearGradient(gradient: .eased(Theme.card, most: 0.86), startPoint: .top, endPoint: .bottom).frame(height: (slim ? TabBar.slimRoom : ChatListPane.tabBarRoom) + 18).allowsHitTesting(false)
            // 切换深浅色时重建：系统的玻璃要过两三秒才换颜色，这期间深色里会亮着一条白的
            TabBar().id(scheme).padding(.bottom, 12)
            FloorKnobs()
            UndoBar().padding(.horizontal, slim ? 0 : 12).frame(width: slim ? ListFit.normal - 24 : nil).frame(width: slim ? ListFit.narrow - 24 : nil, alignment: .leading).padding(.bottom, (slim ? TabBar.slimRoom - 8 : Self.bar) + 12)
        }
    }
}

/// 标签栏上方两个角上的圆钮：左边是断线提示，右边是回到顶上。撤销条出来时一起往上让
private struct FloorKnobs: View {
    @Environment(\.listSlim) private var slim
    var body: some View {
        let up: CGFloat = UndoCenter.shared.item == nil ? 0 : UndoBar.height + 8, bar = slim ? TabBar.slimRoom - 8 : ListFloor.bar
        ZStack(alignment: .bottom) {
            LinkKnob().padding(.leading, slim ? 25 : 20).padding(.bottom, bar + 12).frame(maxWidth: .infinity, alignment: .leading)
            BackTop().padding(.trailing, slim ? 0 : 10).padding(.bottom, bar + (slim ? 58 : 10)).frame(maxWidth: .infinity, alignment: slim ? .center : .trailing)
        }.offset(y: -up).animation(.easeInOut(duration: Motion.reduced ? Motion.Time.fade : 0.2), value: up)
    }
}

/// 列表滚过半屏时右下角的向上圆钮，会话列表和通讯录共用
private struct BackTop: View {
    var body: some View {
        let on = ListScroll.shared.far
        ZStack {
            if on { IconButton(icon: "chevron.up", help: "回到最上面", size: 36, look: .glass, rim: true) { ListScroll.shared.top() }.glassFollowsLook().transition(.opacity) }
        }.animation(.easeOut(duration: Motion.reduced ? Motion.Time.fade : 0.2), value: on)
    }
}

/// 列表栏底部浮着的标签栏：通讯录、聊天、设置
struct TabBar: View {
    @Environment(AppModel.self) private var app
    @Environment(\.listSlim) private var slim
    /// 竖着放时占的高度：离底 12 + 三个 40 + 间隔和边 + 上面留的 8
    static let slimRoom: CGFloat = 154
    private var side: CGFloat { slim ? 44 : 64 }
    var body: some View {
        let unread = ChatListLogic.tabBadge(app.store.groups, app.local.data) { app.store.unread($0) }
        (slim ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 4))) {
            item(.contacts, "person.crop.circle.fill", "通讯录") { ListScroll.shared.top() }
            item(.chats, "bubble.left.and.bubble.right.fill", "聊天") { app.tapChatsAgain() }
                .overlay(alignment: .topTrailing) { TabBadge(count: unread.count, muted: unread.muted).offset(x: slim ? 2 : -5, y: 1).allowsHitTesting(false) }
                .accessibilityValue(unread.count > 0 ? "\(unread.count) 个会话有未读" : "")
                .contextMenu {
                    Button { Self.askReadAll(app) } label: { Label("全部已读", systemImage: "checkmark.message") }.disabled(!app.hasUnreadToClear)
                }
            Button { app.ui.tab = .settings } label: {
                // 和资料页、成员列表里的自己用同一个头像（见过自己的头像图就用图，没有才是字头像）
                PersonAvatar(uid: app.store.me, name: app.store.myName.isEmpty ? app.store.me : app.store.myName, size: 28).overlay(Circle().strokeBorder(app.ui.tab == .settings ? Theme.accent : .clear, lineWidth: 2).padding(-3))
                    .frame(width: side, height: 40).contentShape(.capsule)
            }.buttonStyle(.press(0.92)).flowItem(Tab.settings).help("设置").accessibilityLabel("设置")
        }
        // 标签栏整条是一块玻璃，选中块在它里面只填色（玻璃上不再叠玻璃）
        .flowPill(app.ui.tab, Capsule(), .fill(Theme.onGlassChosen)).padding(5).glass(Capsule(), press: true, rim: true)
    }
    /// again：已经在这一页，又点了一下
    private func item(_ t: Tab, _ icon: String, _ name: String, again: @escaping () -> Void) -> some View {
        Button { if app.ui.tab == t { again() } else { app.ui.tab = t } } label: { Image(systemName: icon).font(.system(size: 19)).foregroundStyle(app.ui.tab == t ? Theme.accentInk : Theme.text).frame(width: side, height: 40).contentShape(.capsule) }
            .buttonStyle(.press(0.92)).flowItem(t).help(name).accessibilityLabel(name)
    }
    /// 藏在右键里、一下子清掉所有未读：先问一句
    static func askReadAll(_ app: AppModel) {
        Confirm.ask("全部标为已读？", app.store.canMarkRead ? "所有会话的未读数都会清掉，App 里也一样。" : "只在这台电脑上清掉。没开「同步已读」，App 里的未读数不变。", ok: "全部已读") { app.markAllReadFromList() }
    }
}

/// 标签栏上的未读数
struct TabBadge: View {
    let count: Int, muted: Bool
    var body: some View {
        ZStack {
            if count > 0 {
                Text(count > 99 ? "99+" : "\(count)").font(.system(size: 11, weight: .bold).monospacedDigit()).foregroundStyle(.white).rolls(count)
                    .padding(.horizontal, 5).frame(minWidth: 18, minHeight: 18).background(muted ? Theme.faint : PushButton.red, in: .capsule)
                    .badgePops()
            }
        }.animation(Motion.small, value: count > 0)
    }
}
