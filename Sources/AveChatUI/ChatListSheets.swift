import SwiftUI
import ChatCore

/// 「新建」：几个入口 + 一个能搜的会话列表（点了直接打开）
struct NewChatSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.closeSheet) private var close
    @State private var query = ""
    @State private var focus = 0

    var body: some View {
        let all = ChatListLogic.sort(app.store.groups, pinned: app.local.data.pinnedChats)
        let q = ChatListLogic.normalized(query)
        let shown = q.isEmpty ? all : ChatListLogic.search(q, groups: all, people: [], conversations: [:], me: app.store.me).chats
        VStack(spacing: 0) {
            SheetHead(title: "新建")
            VStack(spacing: 0) {
                entry("person.2.fill", "发起群聊", "选几个人建一个新群：建群接口还没有", Tag.demo) { app.demoOnly("发起群聊"); close() }
                line
                entry("person.badge.plus", "加入群", "用群号或邀请链接加入：入群接口还没有", Tag.demo) { app.demoOnly("加入群"); close() }
                line
                entry("bookmark.fill", "收藏的消息", "看在这台电脑上收藏的消息", Tag.local) { close(); app.ui.tab = .contacts; app.ui.openContact("saved") }
            }.card().padding(.horizontal, 16).padding(.top, 4)

            HStack {
                Text("打开一个会话").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text2)
                Spacer()
                Text("\(shown.count) 个").font(.system(size: 11.5).monospacedDigit()).foregroundStyle(Theme.faint)
            }.padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 6)
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.muted)
                ChatListSearchField(text: $query, placeholder: "按名字找", focusTick: focus, tabs: true, onSubmit: { if let g = shown.first { open(g.id) } }, onEscape: { if query.isEmpty { close() } else { query = "" } }).frame(height: 20)
            }
            .padding(.horizontal, 12).frame(height: 32).background(GlassLook.native ? Theme.onGlassHover : Theme.chip, in: .capsule).contentShape(.capsule).onTapGesture { focus += 1 }
            .padding(.horizontal, 16).padding(.bottom, GlassLook.native ? 10 : 6)
            Group { if shown.isEmpty {
                EmptyNote(icon: "magnifyingglass", title: all.isEmpty ? "还没有会话" : "没有叫这个名字的会话")
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(shown) { g in
                            ChatListResultRow(on: false, action: { open(g.id) }) {
                                HStack(spacing: 10) {
                                    Avatar(name: g.name, key: g.id, path: app.store.mediaPath(g.avatarURL), size: 34)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(ChatListSearchResults.marked(g.name, q)).font(.system(size: 13.5, weight: .regular)).foregroundStyle(Theme.text).lineLimit(1)
                                        Text(g.isDirect ? "私聊" : g.memberCount > 0 ? Contacts.memberCount(g.memberCount) : "群聊").font(.system(size: 11.5)).foregroundStyle(Theme.muted)
                                    }
                                    Spacer(minLength: 4)
                                    if app.local.isArchived(g.id) { Tag(text: "已归档") }
                                    if g.isDirect { Tag.demo }
                                }
                            }
                        }
                    }.padding(.horizontal, GlassLook.native ? 5 : 10).padding(.top, GlassLook.native ? 5 : 0).padding(.bottom, 18)
                }.scrollIndicators(.never).fadesOut()
            } }.sheetWell().padding([.horizontal, .bottom], GlassLook.native ? 16 : 0)
        }
        // 这个高度下名单正好露出半行，看得出还能往下滚
        .frame(width: 400).sheetHeight(GlassLook.native ? 596 : 572).sheetBase()
    }

    private var line: some View { Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, 59) }
    private func open(_ id: String) { close(); app.openFromList(id) }
    private func entry(_ icon: String, _ name: String, _ detail: String, _ tag: Tag, _ action: @escaping () -> Void) -> some View {
        ChatListEntryRow(icon: icon, name: name, detail: detail, tag: tag, action: action)
    }
}

private struct ChatListEntryRow: View {
    let icon: String, name: String, detail: String, tag: Tag
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            // 图标的左边、和字的间距跟下面名单里的头像一样
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.accent).frame(width: 34, height: 34).background(Theme.accentSoft, in: .circle)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) { Text(name).font(.system(size: 13.5, weight: .medium)).foregroundStyle(Theme.text); tag }
                    Text(detail).font(.system(size: 11.5)).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.faint)
            }.padding(.horizontal, 15).frame(height: 54).background(hover ? Theme.hover : .clear).contentShape(.rect)
        }.buttonStyle(.plain).onHover { hover = $0 }
    }
}
