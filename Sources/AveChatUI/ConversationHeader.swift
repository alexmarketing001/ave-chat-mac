import SwiftUI
import AppKit
import ChatCore

/// 浮在消息上面的顶栏：左边一个胶囊（头像、名字、人数，点了开关群资料），右边一个小胶囊（搜索、更多）
struct ConversationHeader: View {
    @Environment(AppModel.self) private var app
    let group: ChatGroup
    @Binding var moreOpen: Bool
    /// 聊天区很窄：把地方让给名字，不放「演示数据」标签
    var compact = false
    static let height: CGFloat = 48

    var body: some View {
        HStack(spacing: 8) {
            Button { app.ui.inspector.toggle() } label: {
                HStack(spacing: 10) {
                    Avatar(name: group.name, key: group.id, path: app.store.mediaPath(group.avatarURL), size: 36)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Text(group.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                            if app.local.isMuted(group.id) { Image(systemName: "bell.slash.fill").font(.system(size: 10)).foregroundStyle(Theme.faint).help("已免打扰（仅本机）") }
                            if app.local.isPinned(group.id) { Image(systemName: "pin.fill").font(.system(size: 10)).foregroundStyle(Theme.faint).help("已置顶（仅本机）") }
                        }
                        Text(Self.subtitle(group)).font(.system(size: 12).monospacedDigit()).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    // 写「演示数据」不写「演示」：「演示」专指没有接口的功能（私聊副标题里那个），这里说的是数据来源，和设置里的说法一样
                    if app.demo, !compact { Tag(text: "演示数据", tone: Theme.warn, fill: Theme.warnSoft).fixedSize().help("现在看到的是演示数据，不是真的群") }
                }
                .padding(.leading, 6).padding(.trailing, 16).frame(height: Self.height).contentShape(.capsule)
            }
            .buttonStyle(.plain).glass(Capsule()).help(app.ui.inspector ? "收起资料" : group.isDirect ? "查看资料" : "查看群资料").accessibilityLabel("\(group.name)，\(Self.subtitle(group))")

            HStack(spacing: 2) {
                IconButton(icon: "magnifyingglass", help: "在这个会话里搜索", size: 38, active: app.ui.chatSearch != nil) { app.ui.chatSearch = app.ui.chatSearch == nil ? "" : nil }
                IconButton(icon: "ellipsis", help: "更多", size: 38, active: moreOpen) { moreOpen.toggle() }
            }.padding(.horizontal, 5).frame(height: Self.height).glass(Capsule())
        }
    }

    /// 人数取不到（0）时写「—」，不编数字
    static func subtitle(_ g: ChatGroup) -> String { g.isDirect ? "私聊 · 演示" : g.memberCount > 0 ? "\(g.memberCount) 位成员" : "— 位成员" }
}

/// 顶栏「更多」的菜单：在窗口里画的浮层。只存在这台电脑上的几项都带「仅本机」
struct ConversationMoreMenu: View {
    @Environment(AppModel.self) private var app
    let group: ChatGroup
    let close: () -> Void

    var body: some View {
        let local = app.local, id = group.id
        let muted = local.isMuted(id), pinned = local.isPinned(id), archived = local.isArchived(id)
        let hidden = local.data.hiddenMessages[id]?.count ?? 0
        VStack(alignment: .leading, spacing: 0) {
            PanelRow(icon: "magnifyingglass", title: "在这个会话里搜索") { close(); app.ui.chatSearch = app.ui.chatSearch ?? "" }
            PanelRow(icon: "sidebar.right", title: app.ui.inspector ? "收起资料" : group.isDirect ? "查看资料" : "群资料") { close(); app.ui.inspector.toggle() }
            PanelRow(icon: "checkmark.circle", title: "多选消息") { close(); app.ui.selecting = true }
            PanelDivider()
            PanelRow(icon: muted ? "bell" : "bell.slash", title: muted ? "取消免打扰" : "免打扰", mark: .local) { close(); local.toggleMute(id); app.localOnly(muted ? "已取消免打扰" : "已免打扰") }
            PanelRow(icon: pinned ? "pin.slash" : "pin", title: pinned ? "取消置顶" : "置顶这个会话", mark: .local) { close(); local.togglePin(id); app.localOnly(pinned ? "已取消置顶" : "已置顶") }
            PanelRow(icon: "envelope.badge", title: "标为未读", mark: .local) { close(); local.data.unreadMarks.insert(id); app.localOnly("已标为未读") }
            PanelRow(icon: "archivebox", title: archived ? "移出归档" : "归档", mark: .local) { close(); local.toggleArchive(id); app.localOnly(archived ? "已移出归档" : "已归档") }
            PanelDivider()
            PanelRow(icon: "arrow.uturn.backward", title: hidden > 0 ? "清空本机删除记录（\(hidden) 条）" : "清空本机删除记录", mark: .local, disabled: hidden == 0) {
                close(); local.data.hiddenMessages[id] = nil; app.toast("本机删掉的 \(hidden) 条消息已经放回来了")
            }
            Text(hidden > 0 ? "清空后，只在本机删掉的消息会重新显示。带「仅本机」的都只保存在这台电脑上。" : "带「仅本机」的只保存在这台电脑上，别人看不到。")
                .font(.system(size: 11)).foregroundStyle(Theme.faint).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 9).padding(.top, 6).padding(.bottom, 4)
        }
        .padding(6).frame(width: 264).glass(RoundedRectangle(cornerRadius: 14))
    }
}
