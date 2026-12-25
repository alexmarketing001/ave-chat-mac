import SwiftUI
import ChatCore

/// 「新建」：几个入口 + 一个能搜的会话列表（点了直接打开）
struct NewChatSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var focus = 0

    var body: some View {
        let all = ChatListLogic.sort(app.store.groups, pinned: app.local.data.pinnedChats)
        let q = ChatListLogic.normalized(query)
        let shown = q.isEmpty ? all : ChatListLogic.search(q, groups: all, people: [], conversations: [:], me: app.store.me).chats
        VStack(spacing: 0) {
            ChatListSheetHead(title: "新建") { dismiss() }
            VStack(spacing: 0) {
                entry("person.3.fill", "发起群聊", "选几个人建一个新群：建群接口还没有", Tag.demo) { app.demoOnly("发起群聊"); dismiss() }
                line
                entry("person.badge.plus", "加入群", "用群号或邀请链接加入：入群接口还没有", Tag.demo) { app.demoOnly("加入群"); dismiss() }
                line
                entry("bookmark.fill", "收藏的消息", "看在这台电脑上收藏的消息", Tag.local) { dismiss(); app.ui.tab = .contacts; app.ui.contact = "saved" }
            }.card().padding(.horizontal, 16).padding(.top, 4)

            HStack {
                Text("打开一个会话").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text2)
                Spacer()
                Text("\(shown.count) 个").font(.system(size: 11.5).monospacedDigit()).foregroundStyle(Theme.faint)
            }.padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 6)
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.muted)
                ChatListSearchField(text: $query, placeholder: "按名字找", focusTick: focus, onSubmit: { if let g = shown.first { open(g.id) } }, onEscape: { if query.isEmpty { dismiss() } else { query = "" } }).frame(height: 20)
            }
            .padding(.horizontal, 12).frame(height: 32).background(Theme.chip, in: .capsule).contentShape(.capsule).onTapGesture { focus += 1 }
            .padding(.horizontal, 16).padding(.bottom, 6)
            if shown.isEmpty {
                EmptyNote(icon: "magnifyingglass", title: all.isEmpty ? "还没有会话" : "没有叫这个名字的会话")
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(shown) { g in
                            ChatListResultRow(on: false, action: { open(g.id) }) {
                                HStack(spacing: 10) {
                                    Avatar(name: g.name, key: g.id, path: app.store.mediaPath(g.avatarURL), size: 34)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(ChatListSearchResults.marked(g.name, q)).font(.system(size: 13.5, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
                                        Text(g.isDirect ? "私聊" : g.memberCount > 0 ? Contacts.memberCount(g.memberCount) : "群聊").font(.system(size: 11.5)).foregroundStyle(Theme.muted)
                                    }
                                    Spacer(minLength: 4)
                                    if app.local.isArchived(g.id) { Tag(text: "已归档") }
                                    if g.isDirect { Tag.demo }
                                }
                            }
                        }
                    }.padding(.horizontal, 10).padding(.bottom, 12)
                }.scrollIndicators(.never)
            }
        }
        .frame(width: 400, height: 560).background(Theme.canvas)
    }

    private var line: some View { Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, 58) }
    private func open(_ id: String) { dismiss(); app.openFromList(id) }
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
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.accent).frame(width: 34, height: 34).background(Theme.accentSoft, in: .circle)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) { Text(name).font(.system(size: 13.5, weight: .medium)).foregroundStyle(Theme.text); tag }
                    Text(detail).font(.system(size: 11.5)).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.faint)
            }.padding(.horizontal, 12).frame(height: 54).background(hover ? Theme.hover : .clear).contentShape(.rect)
        }.buttonStyle(.plain).onHover { hover = $0 }
    }
}

/// 面板最上面一行：标题 + 关闭
struct ChatListSheetHead<Extra: View>: View {
    let title: String
    var done = "关闭"
    @ViewBuilder var extra: () -> Extra
    let close: () -> Void
    init(title: String, done: String = "关闭", @ViewBuilder extra: @escaping () -> Extra = { EmptyView() }, close: @escaping () -> Void) { self.title = title; self.done = done; self.extra = extra; self.close = close }
    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
            extra()
            Spacer()
            Button(done, action: close).keyboardShortcut(.cancelAction).controlSize(.regular)
        }.padding(.horizontal, 20).frame(height: 52)
    }
}

/// 编辑左边的自定义分组：新建、改名、选图标、勾选包含哪些会话、调先后、删除。只存在这台电脑上
struct FolderEditSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var selected: String?
    @State private var query = ""
    @State private var confirming = false

    private var folders: [LocalData.Folder] { app.local.data.folders }
    private func index(_ id: String?) -> Int? { folders.firstIndex { $0.id == id } }

    var body: some View {
        VStack(spacing: 0) {
            ChatListSheetHead(title: "编辑分组", done: "完成", extra: { Tag.local }) { dismiss() }
            Rectangle().fill(Theme.line).frame(height: 1)
            HStack(spacing: 0) {
                sidebar.frame(width: 196)
                Rectangle().fill(Theme.line).frame(width: 1)
                if let i = index(selected) { editor(i).id(folders[i].id) }
                else { EmptyNote(icon: "folder.badge.plus", title: folders.isEmpty ? "还没有自定义分组" : "选一个分组", detail: "分组出现在最左边一栏，\n把常看的会话归到一起") }
            }
            Rectangle().fill(Theme.line).frame(height: 1)
            Text("分组只保存在这台电脑上：别人看不到，换一台电脑也没有。").font(.system(size: 11.5)).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).frame(height: 36)
        }
        .frame(width: 640, height: 580).background(Theme.canvas)
        .onAppear { selected = ChatListState.shared.editing.flatMap { id in folders.first { $0.id == id }?.id } ?? folders.first?.id; ChatListState.shared.editing = nil }
        .onChange(of: selected) { old, _ in tidy(old); query = ""; confirming = false }
        .onDisappear { tidy(selected) }
    }

    /// 名字删空了就给一个，免得分组栏上一片空白
    private func tidy(_ id: String?) {
        guard let i = index(id) else { return }
        let name = ChatListLogic.tidyName(folders[i].name)
        if name != folders[i].name { app.local.data.folders[i].name = name }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(folders) { f in
                        let on = f.id == selected
                        Button { selected = f.id } label: {
                            HStack(spacing: 9) {
                                Image(systemName: f.icon).font(.system(size: 13)).frame(width: 20).foregroundStyle(on ? .white : Theme.accent)
                                Text(f.name.isEmpty ? "未命名" : f.name).font(.system(size: 13, weight: .medium)).foregroundStyle(on ? .white : Theme.text).lineLimit(1)
                                Spacer(minLength: 4)
                                Text("\(f.chats.filter { app.store.group($0) != nil }.count)").font(.system(size: 11.5).monospacedDigit()).foregroundStyle(on ? .white.opacity(0.8) : Theme.faint)
                            }.padding(.horizontal, 10).frame(height: 34).background(on ? ChatListStyle.solid : .clear, in: .rect(cornerRadius: 9)).contentShape(.rect)
                        }.buttonStyle(.plain)
                    }
                }.padding(8)
            }.scrollIndicators(.never)
            Rectangle().fill(Theme.line).frame(height: 1)
            Button {
                let f = LocalData.Folder(name: ChatListLogic.newFolderName(folders))
                app.local.data.folders.append(f); selected = f.id
            } label: {
                HStack(spacing: 7) { Image(systemName: "plus.circle.fill").font(.system(size: 14)); Text("新建分组").font(.system(size: 13, weight: .medium)); Spacer() }
                    .foregroundStyle(Theme.accent).padding(.horizontal, 16).frame(height: 42).contentShape(.rect)
            }.buttonStyle(.plain)
        }.background(Theme.card)
    }

    private func editor(_ i: Int) -> some View {
        let f = folders[i], q = ChatListLogic.normalized(query)
        let all = ChatListLogic.sort(app.store.groups, pinned: app.local.data.pinnedChats)
        let shown = q.isEmpty ? all : ChatListLogic.search(q, groups: all, people: [], conversations: [:], me: app.store.me).chats
        let name = Binding(get: { index(f.id).map { folders[$0].name } ?? "" }, set: { v in if let j = index(f.id) { app.local.data.folders[j].name = String(v.prefix(12)) } })
        return VStack(alignment: .leading, spacing: 0) {
            label("名字")
            TextField("分组的名字", text: name).textFieldStyle(.plain).font(.system(size: 13.5)).padding(.horizontal, 11).frame(height: 32).background(Theme.field, in: .rect(cornerRadius: 9)).overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.line2, lineWidth: 1))
            label("图标")
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(34), spacing: 6), count: 10), alignment: .leading, spacing: 6) {
                ForEach(ChatListLogic.folderIcons, id: \.self) { icon in
                    let on = f.icon == icon
                    Button { if let j = index(f.id) { app.local.data.folders[j].icon = icon } } label: {
                        Image(systemName: icon).font(.system(size: 14)).foregroundStyle(on ? .white : Theme.text2).frame(width: 34, height: 34).background(on ? ChatListStyle.solid : Theme.chip, in: .rect(cornerRadius: 9)).contentShape(.rect)
                    }.buttonStyle(.plain).accessibilityLabel(icon).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            HStack(alignment: .lastTextBaseline) {
                label("包含的会话")
                Text("已选 \(f.chats.filter { app.store.group($0) != nil }.count) 个").font(.system(size: 11.5).monospacedDigit()).foregroundStyle(Theme.faint)
                Spacer()
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Theme.muted)
                    ChatListSearchField(text: $query, placeholder: "按名字找", onEscape: { query = "" }).frame(width: 110, height: 18)
                }.padding(.horizontal, 9).frame(height: 26).background(Theme.chip, in: .capsule)
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(shown) { g in
                        let inFolder = f.chats.contains(g.id)
                        ChatListResultRow(on: false, action: { ChatListLogic.toggle(g.id, in: f.id, &app.local.data.folders) }) {
                            HStack(spacing: 9) {
                                Image(systemName: inFolder ? "checkmark.circle.fill" : "circle").font(.system(size: 16)).foregroundStyle(inFolder ? Theme.accent : Theme.line2)
                                Avatar(name: g.name, key: g.id, path: app.store.mediaPath(g.avatarURL), size: 26)
                                Text(g.name).font(.system(size: 13)).foregroundStyle(Theme.text).lineLimit(1)
                                Spacer(minLength: 4)
                                if app.local.isArchived(g.id) { Tag(text: "已归档") }
                                if g.isDirect { Tag.demo }
                            }
                        }.padding(.vertical, -2)
                    }
                    if shown.isEmpty { Text(all.isEmpty ? "还没有会话" : "没有叫这个名字的会话").font(.system(size: 12.5)).foregroundStyle(Theme.muted).padding(20) }
                }.padding(4)
            }.scrollIndicators(.never).background(Theme.card, in: .rect(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.line, lineWidth: 1))
            HStack(spacing: 8) {
                Button { move(f.id, -1) } label: { Label("上移", systemImage: "arrow.up") }.disabled(i == 0)
                Button { move(f.id, 1) } label: { Label("下移", systemImage: "arrow.down") }.disabled(i == folders.count - 1)
                Spacer()
                // 这两个删除按钮不带 role: .destructive：带了以后在这个面板里点了没反应（截图脚本的点击实测如此），危险用红字表示
                if confirming {
                    Text("删掉这个分组？会话不受影响").font(.system(size: 11.5)).foregroundStyle(Theme.muted).lineLimit(1)
                    Button("不删") { confirming = false }
                    Button { remove(f.id) } label: { Text("删除").foregroundStyle(Theme.crit) }
                } else {
                    Button { confirming = true } label: { Label("删除分组", systemImage: "trash").foregroundStyle(Theme.crit) }
                }
            }.controlSize(.small).padding(.top, 10)
        }.padding(.horizontal, 18).padding(.bottom, 12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func label(_ s: String) -> some View { Text(s).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.text2).padding(.top, 14).padding(.bottom, 6) }

    private func move(_ id: String, _ d: Int) { ChatListLogic.move(id, by: d, &app.local.data.folders) }
    private func remove(_ id: String) {
        let next = ChatListLogic.remove(id, &app.local.data.folders)
        // 列表正停在这个分组上：回到「全部」
        if app.ui.folder == id { app.ui.folder = "all" }
        confirming = false
        selected = next
    }
}
