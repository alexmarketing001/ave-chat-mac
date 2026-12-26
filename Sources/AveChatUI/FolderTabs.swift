import SwiftUI
import ChatCore

/// 分组放在「上面」时的样子：会话列表搜索框下面的一排标签，可以横着滚；末尾固定一个打开「聊天分组」页的按钮
/// 新系统上是一条玻璃胶囊，选中块流过去；老系统上平铺，选中的下面一道线
struct FolderTabs: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var still
    @Namespace private var line
    private static let fade: CGFloat = 14
    var body: some View {
        let x = app.chatListInput, groups = app.store.groups, now = app.listFolder, native = GlassLook.native
        HStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) {
                        ForEach(ChatListLogic.builtins) { b in tab(b.id, b.name, now, ChatListLogic.badge(groups, folder: b.id, x)) }
                        ForEach(app.local.data.folders) { f in tab(f.id, ChatListLogic.tidyName(f.name), now, ChatListLogic.badge(groups, folder: f.id, x)) }
                    }
                    .flowPill(native ? now : nil, Capsule(), .fill(Theme.onGlassChosen)).padding(.horizontal, native ? 0 : 8)
                }
                // 右边渐隐的那一截算成安全区：滚到头、滚到选中的那个时都停在它外面，选中块不会被吃掉一角
                .safeAreaPadding(.trailing, native ? Self.fade : 0)
                // 右边渐渐隐掉：看得出后面还有
                .mask { HStack(spacing: 0) { Rectangle(); LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: Self.fade) } }
                .onAppear { proxy.scrollTo(now) }
                .onChange(of: now) { _, id in withAnimation(still ? nil : .easeOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .center) } }
            }
            FoldersButton(size: 28).padding(.horizontal, native ? 0 : 6)
        }
        .modifier(TabsBase(native: native))
        .animation(still ? nil : .snappy(duration: 0.24), value: now)
        .glassFollowsLook()
    }

    private func tab(_ id: String, _ name: String, _ now: String, _ badge: (count: Int, muted: Bool)) -> some View {
        let on = now == id, native = GlassLook.native, over = ChatCarry.shared.over == id
        return Button { app.pickFolder(id) } label: {
            HStack(spacing: 5) {
                Text(name).font(.system(size: 13, weight: .medium)).foregroundStyle(over ? .white : on ? (native ? Theme.text : Theme.accentInk) : Theme.muted).lineLimit(1).fixedSize()
                if badge.count > 0 { FolderBadge(count: badge.count, muted: badge.muted) }
            }
            .padding(.horizontal, native ? 11 : 8).frame(height: native ? 28 : 36).contentShape(.rect).modifier(CarryBump(id: id))
            .background { Capsule().fill(Theme.accent.opacity(0.7)).opacity(over ? 1 : 0).padding(.vertical, native ? 0 : 4) }.animation(.easeOut(duration: Motion.reduced ? Motion.Time.fade : 0.12), value: over)
            .overlay(alignment: .bottom) { if on, !native { UnevenRoundedRectangle(topLeadingRadius: 2, topTrailingRadius: 2).fill(Theme.accent).frame(height: 2.5).padding(.horizontal, 6).matchedGeometryEffect(id: "line", in: line) } }
        }
        .buttonStyle(.press).flowItem(id).id(id).background { CarryZone(id: id) }.contextMenu { FolderMenuItems(id: id, app: app) }
        .accessibilityLabel(badge.count > 0 ? "\(name)，\(badge.count) 个会话有未读" : name).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// 这一排的底
private struct TabsBase: ViewModifier {
    let native: Bool
    func body(content: Content) -> some View {
        if native { content.clipShape(.capsule).padding(4).glass(Capsule(), rim: true).padding(.horizontal, 12).padding(.bottom, 8) }
        else { content.frame(height: 36).overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }.padding(.bottom, 4) }
    }
}

/// 会话行上的分组名小标签。放不下的收成「+n」；spare：和名字挤在一行时用，放不下就把第一个截短，再窄才不画，不去压名字
struct FolderTagLine: View {
    let names: [String], on: Bool
    var spare = false
    var body: some View {
        ViewThatFits(in: .horizontal) {
            ForEach((1...max(1, min(names.count, 4))).reversed(), id: \.self) { n in line(n) }
            if spare {
                // 一个都不画的话，看着像这个会话不在任何分组里
                ForEach([84, 62, 40] as [CGFloat], id: \.self) { w in line(1, most: w) }
                ForEach([52, 44, 34] as [CGFloat], id: \.self) { w in chip(names.first ?? "").frame(maxWidth: w, alignment: .leading) }
                Color.clear.frame(width: 0, height: 0)
            } else { line(1, squeeze: true) }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("分组：" + names.joined(separator: "、"))
    }
    /// most：每个最宽多少，超过的截短
    private func line(_ n: Int, squeeze: Bool = false, most: CGFloat? = nil) -> some View {
        HStack(spacing: 4) {
            ForEach(Array(names.prefix(n).enumerated()), id: \.offset) { _, s in
                if let most { chip(s).frame(maxWidth: most, alignment: .leading) } else { chip(s).fixedSize(horizontal: !squeeze, vertical: false) }
            }
            if names.count > n { chip("+\(names.count - n)").fixedSize() }
        }
    }
    private func chip(_ s: String) -> some View { Tag(text: s, tone: on ? .white : Theme.accentInk, fill: on ? .white.opacity(0.22) : Theme.accentSoft).lineLimit(1) }
}
