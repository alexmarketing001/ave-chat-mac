import SwiftUI
import ChatCore

/// 最左边的分组栏：全部、未读、@我、群聊、私聊、归档 + 自定义分组；最下面是编辑分组。
/// 通讯录、设置页也显示，点了回到聊天页
struct FolderRail: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let x = app.chatListInput, groups = app.store.groups
        VStack(spacing: 0) {
            Color.clear.frame(height: 44) // 让开窗口左上角的红黄绿
            ScrollView(showsIndicators: false) {
                VStack(spacing: 4) {
                    ForEach(ChatListLogic.builtins) { b in
                        FolderRailItem(id: b.id, icon: b.icon, name: b.name, badge: ChatListLogic.badge(groups, folder: b.id, x))
                    }
                    if !app.local.data.folders.isEmpty { Rectangle().fill(Theme.line2).frame(width: 28, height: 1).padding(.vertical, 5) }
                    ForEach(app.local.data.folders) { f in
                        FolderRailItem(id: f.id, icon: f.icon, name: f.name, badge: ChatListLogic.badge(groups, folder: f.id, x))
                    }
                }.padding(.top, 4).padding(.bottom, 8)
            }
            IconButton(icon: "slider.horizontal.3", help: "编辑分组（仅本机）", size: 36) { ChatListState.shared.editing = nil; app.ui.sheet = .folders }.padding(.top, 6).padding(.bottom, 14)
        }.frame(maxWidth: .infinity).background(Theme.rail)
    }
}

private struct FolderRailItem: View {
    @Environment(AppModel.self) private var app
    let id: String, icon: String, name: String
    let badge: (count: Int, muted: Bool)
    @State private var hover = false
    var body: some View {
        // 不在聊天页时哪个都不算选中：点一下回到聊天页
        let on = app.ui.folder == id && app.ui.tab == .chats
        Button { app.ui.folder = id; app.ui.tab = .chats } label: {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 20)).frame(width: 34, height: 26)
                    .overlay(alignment: .topTrailing) { if badge.count > 0 { FolderBadge(count: badge.count, muted: badge.muted).offset(x: 11, y: -6) } }
                Text(name).font(.system(size: 11, weight: on ? .semibold : .medium)).lineLimit(1).truncationMode(.tail).padding(.horizontal, 2)
            }
            .foregroundStyle(on ? Theme.accent : Theme.text2).frame(width: 62, height: 54)
            .background(on ? Theme.accentSoft : hover ? Theme.line2.opacity(0.5) : .clear, in: .rect(cornerRadius: 12)).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { hover = $0 }.help(name)
        .accessibilityLabel(badge.count > 0 ? "\(name)，\(badge.count) 个会话有未读" : name).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// 分组栏上的小角标：比列表里的未读数小一号，外面留一圈底色，压在图标上不糊
private struct FolderBadge: View {
    let count: Int, muted: Bool
    var body: some View {
        Text(count > 99 ? "99+" : "\(count)").font(.system(size: 10, weight: .semibold).monospacedDigit()).foregroundStyle(.white)
            .padding(.horizontal, 4).frame(minWidth: 16, minHeight: 16).background(muted ? Theme.faint : ChatListStyle.solid, in: .capsule)
            .padding(1.5).background(Theme.rail, in: .capsule)
    }
}
