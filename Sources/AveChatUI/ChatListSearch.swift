import SwiftUI
import ChatCore

/// 搜索结果：会话、联系人、消息三段。上下键走的光标在 ChatListState.cursor
struct ChatListSearchResults: View {
    @Environment(AppModel.self) private var app
    /// 全部结果；屏幕上先各显示前几个
    let all: ChatListLogic.Results
    let query: String

    var body: some View {
        let state = ChatListState.shared, results = all.capped(expanded: state.expanded)
        let items = results.items, cursor = state.cursor
        let at = items.indices.contains(cursor) ? items[cursor].id : ""
        if all.isEmpty {
            EmptyNote(icon: "magnifyingglass", title: "没有找到「\(query)」", detail: "消息只搜这台电脑已经取到的部分，\n更早的要先在群里往上翻").padding(.bottom, 60)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    // 结果最多几十行，不用懒加载：每一行都在，上下键才能滚到还没露出来的那一行
                    VStack(alignment: .leading, spacing: 0) {
                        if !results.chats.isEmpty {
                            head("会话", all.chats.count)
                            ForEach(results.chats) { g in row(.chat(g.id), at) { chat(g) } }
                            if results.chats.count < all.chats.count { more("chats", all.chats.count) }
                        }
                        if !results.people.isEmpty {
                            head("联系人", all.people.count)
                            ForEach(results.people) { p in row(.person(p.id), at) { person(p) } }
                            if results.people.count < all.people.count { more("people", all.people.count) }
                        }
                        if !results.messages.isEmpty {
                            head("消息", results.messages.count, note: "只搜已经取到的")
                            ForEach(results.messages) { m in row(.message(chat: m.chat, seq: m.seq), at) { message(m) } }
                        }
                    }.padding(.horizontal, 6).padding(.bottom, ChatListPane.tabBarRoom + 4)
                }
                .scrollIndicators(.never)
                .onChange(of: at) { _, id in if !id.isEmpty { proxy.scrollTo("t:" + id) } }
            }
        }
    }

    private func head(_ name: String, _ n: Int, note: String = "") -> some View {
        HStack(spacing: 6) {
            Text(name).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text2)
            Text("\(n)").font(.system(size: 11.5).monospacedDigit()).foregroundStyle(Theme.faint)
            Spacer()
            if !note.isEmpty { Text(note).font(.system(size: 11)).foregroundStyle(Theme.faint) }
        }.padding(.horizontal, 10).padding(.top, 12).padding(.bottom, 5)
    }

    private func more(_ part: String, _ n: Int) -> some View {
        Button { ChatListState.shared.expanded.insert(part) } label: {
            HStack(spacing: 4) { Text("显示全部 \(n) 个"); Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)) }
                .font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.accentInk).padding(.leading, 56).frame(height: 28).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
        }.buttonStyle(.plain)
    }

    private func row<V: View>(_ item: ChatListLogic.Item, _ at: String, @ViewBuilder _ content: @escaping () -> V) -> some View {
        ChatListResultRow(on: item.id == at, action: { app.activate(item) }, content: content)
            // 滚动的目标比这一行往下多出一截：滚到它，这一行就不会停在底下浮着的标签栏后面
            .background(alignment: .top) { Color.clear.frame(height: 56 + ChatListPane.tabBarRoom, alignment: .top).id("t:" + item.id).allowsHitTesting(false) }
    }

    private func chat(_ g: ChatGroup) -> some View {
        let n = app.store.unread(g)
        return HStack(spacing: 10) {
            Avatar(name: g.name, key: g.id, path: app.store.mediaPath(g.avatarURL), size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.marked(g.name, query)).font(.system(size: 13.5, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
                Text(g.isDirect ? "私聊" : g.memberCount > 0 ? Contacts.memberCount(g.memberCount) : "群聊").font(.system(size: 11.5)).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 4)
            // 私聊现在只有演示数据里有（接口只有群）：出现的地方都标出来
            if g.isDirect { Tag.demo }
            if app.local.isArchived(g.id) { Tag(text: "已归档") }
            if n > 0 { Badge(count: n, muted: app.local.isMuted(g.id)) }
        }
    }

    private func person(_ p: Person) -> some View {
        let name = app.name(of: p.id, fallback: p.name), shared = p.roles.keys.filter { app.store.group($0) != nil }.count
        return HStack(spacing: 10) {
            PersonAvatar(uid: p.id, name: p.name, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.marked(name, query)).font(.system(size: 13.5, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
                // 备注盖住了昵称时，把昵称也写出来：按昵称搜到的人不至于看不出为什么命中
                Text(name != p.name && !p.name.isEmpty ? Self.marked("昵称：\(p.name)", query) : AttributedString(shared > 0 ? "在 \(shared) 个群里见过" : "群友")).font(.system(size: 11.5)).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }

    private func message(_ m: ChatListLogic.MessageHit) -> some View {
        let g = app.store.group(m.chat)
        return HStack(alignment: .top, spacing: 10) {
            Avatar(name: m.chatName, key: m.chat, path: app.store.mediaPath(g?.avatarURL ?? ""), size: 36)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(m.chatName).font(.system(size: 13.5, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
                    if g?.isDirect == true { Tag.demo }
                    Spacer(minLength: 4)
                    Text(Timeline().shortTime(m.at)).font(.system(size: 11).monospacedDigit()).foregroundStyle(Theme.muted).layoutPriority(1)
                }
                Text(Self.who(m.sender, direct: g?.isDirect ?? false) + Self.marked(m.line, query)).font(.system(size: 12.5)).foregroundStyle(Theme.muted).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private static func who(_ name: String, direct: Bool) -> AttributedString {
        var a = AttributedString(direct && name != "我" ? "" : name + "：")
        a.foregroundColor = Theme.text2
        return a
    }
    /// 命中的字用主色标出来
    static func marked(_ line: String, _ query: String) -> AttributedString {
        var out = AttributedString()
        for part in ChatListLogic.highlight(line, query) {
            var a = AttributedString(part.text)
            if part.hit { a.foregroundColor = Theme.accentInk; a.backgroundColor = Theme.accentSoft }
            out += a
        }
        return out
    }
}

/// 搜索结果里的一行：鼠标移上去、或者上下键走到时变色
struct ChatListResultRow<Content: View>: View {
    let on: Bool
    let action: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            content().padding(.horizontal, 10).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
                .background(on ? Theme.chip : hover ? Theme.hover : .clear, in: .rect(cornerRadius: 10)).contentShape(.rect)
        }.buttonStyle(.plain).onHover { hover = $0 }
    }
}
