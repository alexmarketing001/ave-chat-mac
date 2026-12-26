import SwiftUI
import AppKit
import ChatCore

/// 最左边的分组栏：全部、@我、群聊、私聊、归档 + 自定义分组；最下面是打开「聊天分组」页的按钮。
/// 通讯录、设置页也显示，点了回到聊天页。
/// 新系统上是一块四边内缩的玻璃，浮在壁纸的底色上；老系统上还是一条实底
struct FolderRail: View {
    @Environment(AppModel.self) private var app
    /// 玻璃离窗口边、离会话列表多远；玻璃的圆角、里面选中块的圆角。窗口圆角是 16，一圈一圈往里收，三条弧线同心
    static let inset: CGFloat = 6, corner: CGFloat = 12, pillCorner: CGFloat = GlassLook.native ? 8 : 12
    private static let fade: CGFloat = 12
    /// 让开窗口左上角的红黄绿
    static let lights: CGFloat = GlassLook.native ? 34 : 44
    var body: some View {
        let native = GlassLook.native
        VStack(spacing: 0) {
            Color.clear.frame(height: Self.lights)
            if native { bar.glass(RoundedRectangle(cornerRadius: Self.corner, style: .continuous), lift: 0.03).glassFollowsLook().padding(.horizontal, Self.inset).padding(.bottom, Self.inset) } else { bar }
        }
        .frame(maxWidth: .infinity)
        .background { if native { RailWall(style: app.settings.wallpaper) } else { Theme.rail } }
    }
    private var bar: some View {
        let x = app.chatListInput, groups = app.store.groups, native = GlassLook.native
        // 不在聊天页时哪个都不算选中：点一下回到聊天页
        let now = app.ui.tab == .chats ? app.listFolder : nil
        return VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    VStack(spacing: native ? 2 : 4) {
                        ForEach(ChatListLogic.builtins) { b in
                            FolderRailItem(id: b.id, icon: b.icon, name: b.name, on: now == b.id, badge: ChatListLogic.badge(groups, folder: b.id, x))
                        }
                        if !app.local.data.folders.isEmpty { Rectangle().fill(native ? Color.primary.opacity(0.12) : Theme.line2).frame(width: 28, height: 1).padding(.vertical, 5) }
                        let mine = app.local.data.folders
                        ForEach(Array(mine.enumerated()), id: \.element.id) { i, f in
                            FolderRailItem(id: f.id, icon: f.icon, name: f.name, on: now == f.id, badge: ChatListLogic.badge(groups, folder: f.id, x))
                                // 按住一会儿拿起来换先后；固定的那几个不动
                                .modifier(DragSort(drag: .rail, id: f.id, index: i, count: mine.count, row: FolderRailItem.height + (native ? 2 : 4), hold: true, plate: false) { ChatListLogic.place(f.id, at: $0, &app.local.data.folders) })
                                .accessibilityAction(named: "上移") { ChatListLogic.move(f.id, by: -1, &app.local.data.folders) }.accessibilityAction(named: "下移") { ChatListLogic.move(f.id, by: 1, &app.local.data.folders) }
                        }
                    }
                    // 选中块画在滚动的内容里面：滚到哪它都贴着自己那一项
                    .flowPill(RowDrag.rail.busy ? nil : now, RoundedRectangle(cornerRadius: Self.pillCorner, style: .continuous), .fill(native ? Theme.onGlassChosen : Theme.accentSoft))
                    .frame(maxWidth: .infinity)
                }
                // 上下留的边算成安全区：滚到某一项时不会让它停在渐隐的那一截里
                .safeAreaPadding(.top, 4).safeAreaPadding(.bottom, Self.fade)
                // 分组多到要滚时，上下两边渐渐隐掉，不齐刷刷切一刀
                .mask { VStack(spacing: 0) { LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 4); Rectangle(); LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: Self.fade) } }
                .onAppear { if let now { proxy.scrollTo(now) } }
                // 用快捷键、菜单换到露在外面的分组：把它滚进来
                .onChange(of: now) { _, id in if let id { withAnimation(Motion.flow) { proxy.scrollTo(id) } } }
            }
            FoldersButton(size: 36).padding(.top, native ? 2 : 6).padding(.bottom, native ? 6 : 14)
        }
    }
}

/// 分组栏玻璃底下垫的：聊天壁纸的颜色淡淡地延过来。不画图案，玻璃后面压着线条会显脏。
/// 深色里只留一丝颜色：多了会和旁边中性灰的列表格格不入，整条比顶栏还亮、还花
private struct RailWall: View {
    let style: String
    @Environment(\.colorScheme) private var scheme
    var body: some View { ZStack { Theme.rail; ChatWallpaper(style: style == "plain" ? "plain" : "gradient").opacity(scheme == .dark ? 0.2 : 0.6) } }
}

private struct FolderRailItem: View {
    @Environment(AppModel.self) private var app
    let id: String, icon: String, name: String, on: Bool
    let badge: (count: Int, muted: Bool)
    @State private var hover = false
    static let height: CGFloat = 54
    var body: some View {
        let native = GlassLook.native, size = CGSize(width: native ? 58 : 62, height: Self.height)
        // 正在排先后时流动的选中块先收起来，底画在这一项自己身上，跟着它走
        let own = on && RowDrag.rail.busy
        // 正拖着一个会话停在它上面
        let over = ChatCarry.shared.over == id
        Button { app.pickFolder(id) } label: {
            VStack(spacing: 3) {
                Image(systemName: icon).symbolVariant(.fill).font(.system(size: 20)).frame(width: 34, height: 26).modifier(BadgeOn(count: badge.count, muted: badge.muted)).scaleEffect(over ? Motion.scale(1.15) : 1).modifier(CarryBump(id: id))
                Text(name).font(.system(size: 11, weight: .medium)).lineLimit(1).truncationMode(.tail).padding(.horizontal, 2)
            }
            .foregroundStyle(over ? .white : on ? Theme.accentInk : Theme.text2).frame(width: size.width, height: size.height)
            .background { RoundedRectangle(cornerRadius: FolderRail.pillCorner, style: .continuous).fill(Theme.accent.opacity(0.7)).opacity(over ? 1 : 0) }.animation(.easeOut(duration: Motion.reduced ? Motion.Time.fade : 0.12), value: over)
            .background(own ? (native ? Theme.onGlassChosen : Theme.accentSoft) : hover && !on ? (native ? Theme.onGlassHover : Theme.line2.opacity(0.5)) : .clear, in: .rect(cornerRadius: FolderRail.pillCorner)).animation(.easeOut(duration: Motion.reduced ? Motion.Time.fade : 0.15), value: hover).contentShape(.rect)
        }
        .buttonStyle(.press).onHover { hover = $0 }.flowItem(id).id(id).background { CarryZone(id: id) }.help(name).contextMenu { FolderMenuItems(id: id, app: app) }
        .accessibilityLabel(badge.count > 0 ? "\(name)，\(badge.count) 个会话有未读" : name).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// 图标右上角的角标。角标四周在图标上挖掉一圈，压在图标上不糊：底下是玻璃还是选中块都露得出来，不用去配底色
private struct BadgeOn: ViewModifier {
    let count: Int, muted: Bool
    func body(content: Content) -> some View {
        if count > 0 {
            content.overlay(alignment: .topTrailing) { badge.padding(1.5).background(.black, in: .capsule).blendMode(.destinationOut).offset(x: 11, y: -6) }.compositingGroup()
                .overlay(alignment: .topTrailing) { badge.padding(1.5).offset(x: 11, y: -6) }
        } else { content }
    }
    private var badge: some View { FolderBadge(count: count, muted: muted) }
}

/// 分组栏、列表上面那排标签的小角标：比列表里的未读数小一号
struct FolderBadge: View {
    let count: Int, muted: Bool
    var body: some View {
        Text(count > 99 ? "99+" : "\(count)").font(.system(size: 10, weight: .medium).monospacedDigit()).foregroundStyle(.white).rolls(count)
            .padding(.horizontal, 4).frame(minWidth: 16, minHeight: 16).background(muted ? Theme.faint : ChatListStyle.solid, in: .capsule)
    }
}

/// 打开 / 收起「聊天分组」页的按钮：分组栏最下面、列表上面那一排标签的末尾都用它
struct FoldersButton: View {
    @Environment(AppModel.self) private var app
    var size: CGFloat = 32
    var body: some View {
        IconButton(icon: "slider.horizontal.3", help: "聊天分组", size: size, active: app.ui.foldersOpen) {
            // 双击的第二下不算：不然刚滑进来又滑回去，看着像没反应
            if AppModel.clicks(NSApp.currentEvent) != 2 { app.ui.toggleFolders() }
        }.task { await FoldersWarm.run() }
    }
}
