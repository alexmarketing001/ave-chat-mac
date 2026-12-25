import SwiftUI
import ChatCore

/// 中间一栏（聊天页）：标题、搜索、会话列表 / 搜索结果
struct ChatListPane: View {
    @Environment(AppModel.self) private var app
    @State private var keys = ChatListKeys()
    @State private var typing = false
    /// 点放大镜、点空白处也能让搜索框拿到焦点
    @State private var poke = 0
    private var state: ChatListState { .shared }
    /// 列表栏底部浮着的标签栏占的高度（AppShell 里：离底 12 + 自身 50）
    static let tabBarRoom: CGFloat = 66
    /// 列表里那个「上次滚到这」的记号
    private static let memo = "chatlist-memo"

    var body: some View {
        let store = app.store, x = app.chatListInput
        let chats = ChatListLogic.arrange(store.groups, folder: app.ui.folder, x)
        VStack(spacing: 0) {
            header
            if store.disconnected { offline }
            searchBar
            if app.ui.folder == "mentions", !state.searching { mentionsNote }
            if state.searching { ChatListSearchResults(all: app.chatSearchResults(state.query), query: ChatListLogic.normalized(state.query)) }
            else if chats.isEmpty { empty }
            else { list(chats, x) }
        }
        .onAppear {
            state.adopt(store); keys.start(app); ChatListSeed.run(app)
            // 人在通讯录 / 设置页时按了 ⌘K：这一页是刚建出来的，没赶上那一下，这里补上
            if app.ui.searchTick != state.seenSearchTick { state.seenSearchTick = app.ui.searchTick; poke += 1 }
        }
        .onDisappear { keys.stop() }
        .onChange(of: app.ui.searchTick) { _, t in state.seenSearchTick = t }
        // 从别处打开会话（搜索结果、通讯录、转发后跳转）也要把手动标的「未读」去掉
        .onChange(of: store.selected) { _, id in if let id, app.local.data.unreadMarks.contains(id) { app.local.data.unreadMarks.remove(id) } }
    }

    private var header: some View {
        let folder = app.ui.folder, custom = app.local.data.folders.contains { $0.id == folder }
        return ZStack {
            HStack(spacing: 6) {
                Text(ChatListLogic.title(folder, app.local.data)).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                // 归档、自定义分组是只存在这台电脑上的；私聊现在只有演示数据里有
                if custom || folder == "archived" { Tag.local } else if folder == "direct" { Tag.demo }
            }.frame(maxWidth: 168)
            HStack(spacing: 2) {
                Spacer()
                IconButton(icon: "checkmark.message", help: "全部标为已读") { app.markAllReadFromList() }
                IconButton(icon: "square.and.pencil", help: "新建") { app.ui.sheet = .newChat }
            }.padding(.trailing, 10)
        }.frame(height: 52)
    }

    /// 连不上服务器时标题下面的一条细提示
    private var offline: some View {
        HStack(spacing: 5) {
            Image(systemName: "wifi.exclamationmark").font(.system(size: 10.5, weight: .semibold))
            Text("连接中断，恢复后自动继续").font(.system(size: 11.5))
        }.foregroundStyle(Theme.warn).frame(maxWidth: .infinity).frame(height: 24).background(Theme.warnSoft).padding(.bottom, 6)
            .accessibilityElement(children: .combine)
    }

    /// 「@我」只认得出一部分：常驻写明，不只在空的时候说
    private var mentionsNote: some View {
        Text("只统计已经取到的消息和最新一条摘要里的 @").font(.system(size: 11.5)).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.9)
            .frame(maxWidth: .infinity).padding(.horizontal, 12).padding(.bottom, 8)
    }

    private var searchBar: some View {
        @Bindable var state = state
        return HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(typing ? Theme.accent : Theme.muted)
            ChatListSearchField(text: $state.query, placeholder: "搜索（⌘K）", focusTick: app.ui.searchTick + poke, blurTick: state.blurTick,
                                onMove: { d in state.move(d, count: app.chatSearchShown(state.query).items.count) },
                                onSubmit: { let l = app.chatSearchShown(state.query).items; if l.indices.contains(state.cursor) { app.activate(l[state.cursor]) } },
                                onEscape: { state.clear(); state.blurTick += 1 },
                                onFocus: { typing = $0 })
                .frame(height: 20)
            if state.searching { Button { state.clear() } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 13)).foregroundStyle(Theme.faint) }.buttonStyle(.plain).help("清空").accessibilityLabel("清空搜索") }
        }
        .padding(.horizontal, 12).frame(height: 32)
        // 有焦点时外面一圈主色。用两层实心胶囊叠出来，不用描边：描边在胶囊两头会多画出一小根竖线
        // （那根线是离屏截图画连续圆角时才有的，真窗口里没有；这样写两边都干净，就不改回描边了）
        .background { ZStack { Capsule().fill(typing ? Theme.accent.opacity(0.6) : Theme.chip); Capsule().fill(Theme.chip).padding(1) } }
        .contentShape(.capsule).onTapGesture { poke += 1 }
        .padding(.horizontal, 12).padding(.bottom, 8)
    }

    private func list(_ chats: [ChatGroup], _ x: ChatListLogic.Input) -> some View {
        let selected = app.store.selected, drafts = app.store.drafts, folder = app.ui.folder
        // 滚动、记位置全用 SwiftUI 自己的接口：从外面去改系统滚动区的位置，在现在的系统上不生效
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(chats.enumerated()), id: \.element.id) { i, g in
                        // 选中的那一行是实底：它自己和它上面那一行不画分隔线
                        ChatListRow(group: g, unread: x.unread[g.id] ?? 0, mention: x.mentions.contains(g.id), on: g.id == selected, draft: g.id == selected ? "" : (drafts[g.id] ?? ""),
                                    divider: i < chats.count - 1 && g.id != selected && chats[i + 1].id != selected).id(g.id)
                    }
                }
                .padding(.horizontal, 6).padding(.bottom, 4)
                // 量出滚到哪了，记在页面外面：换页回来接着用
                .background(GeometryReader { g in Color.clear.onChange(of: g.frame(in: .named("chatlist")).minY) { _, y in state.offset = max(0, -y) } })
                // 在上次滚到的位置放一个看不见的记号：换页回来滚到它，就回到原处（见下面的 onAppear）
                .overlay(alignment: .top) { Color.clear.frame(width: 1, height: 1).id(Self.memo).padding(.top, state.offset).allowsHitTesting(false) }
            }
            .coordinateSpace(name: "chatlist")
            // 底下浮着标签栏：这一截算成安全区，内容照样从它后面滚过去，但滚到某一行时不会让那一行停在它后面
            .safeAreaPadding(.bottom, Self.tabBarRoom)
            .scrollIndicators(.never)
            // 换了分组：整个滚动区换一个新的，从头看起（内容刚换的那一下让它滚回顶上不可靠，会停在原来的位置）
            .id(folder)
            .onAppear {
                if state.offsetFolder == folder, state.offset > 1 { proxy.scrollTo(Self.memo, anchor: .top) } else { state.offsetFolder = folder; state.offset = 0 }
            }
            // 上下键、菜单换了会话：选中的那一行要在看得见的地方。不给位置，本来就看得见时不动，看不见时滚最少的距离
            .onChange(of: selected) { _, id in
                guard let id, chats.contains(where: { $0.id == id }) else { return }
                // 不带动画：带了动画的 scrollTo 在这个懒加载的列表里不滚（实测）
                proxy.scrollTo(id)
            }
        }
    }

    @ViewBuilder private var empty: some View {
        let folder = app.ui.folder
        Group {
            switch folder {
            case "unread": EmptyNote(icon: "checkmark.circle", title: "没有未读的会话")
            case "mentions": EmptyNote(icon: "at", title: "没有人 @你")
            case "direct": EmptyNote(icon: "person", title: "还没有私聊", detail: "私聊是演示功能：接口现在只有群")
            case "archived": EmptyNote(icon: "archivebox", title: "没有归档的会话", detail: "在会话上点右键可以归档（仅本机）")
            case "all", "groups":
                // 有群、但全归档了：别说成「还没有加入任何群」
                if app.store.groups.contains(where: { !$0.isDirect || folder == "all" }) { EmptyNote(icon: "archivebox", title: "这里没有会话", detail: "会话都归档了，在左边的「归档」里") }
                else { EmptyNote(icon: "bubble.left.and.bubble.right", title: "还没有会话", detail: "你的 App 账号加入群以后，会显示在这里") }
            default:
                VStack(spacing: 4) {
                    EmptyNote(icon: "folder", title: "这个分组里还没有会话", detail: "在会话上点右键「加到分组」，或者点下面的按钮").frame(maxHeight: 150)
                    Button("编辑分组") { ChatListState.shared.editing = folder; app.ui.sheet = .folders }.controlSize(.small)
                    Spacer()
                }.padding(.top, 60)
            }
        }.padding(.bottom, 60)
    }
}

/// 一行会话：头像、名字、时间、两行预览、右下角的小标记
struct ChatListRow: View {
    @Environment(AppModel.self) private var app
    let group: ChatGroup
    let unread: Int, mention: Bool
    /// 选没选中、草稿都由列表传进来：行自己去读的话，每切一次会话、每打一个字，看得见的行会全部重算
    let on: Bool, draft: String
    var divider = true
    @State private var hover = false

    var body: some View {
        let store = app.store, local = app.local, id = group.id
        let compact = app.settings.compactList
        let muted = local.isMuted(id), pinned = local.isPinned(id), marked = local.data.unreadMarks.contains(id)
        // 正在看的会话不显示草稿：字就在右边的输入框里，列表跟着每个字跳没有意义
        let draft = on ? "" : draft.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
        let size: CGFloat = compact ? 42 : 48
        Button { app.openFromList(id) } label: {
            HStack(spacing: 11) {
                Avatar(name: group.name, key: id, path: store.mediaPath(group.avatarURL), size: size)
                VStack(alignment: .leading, spacing: compact ? 2 : 3) {
                    HStack(spacing: 5) {
                        Text(group.name).font(.system(size: 14.5, weight: .semibold)).foregroundStyle(on ? .white : Theme.text).lineLimit(1).truncationMode(.tail)
                        // 私聊现在只有演示数据里有（接口只有群）
                        if group.isDirect { Tag(text: "演示", tone: on ? .white : Theme.warn, fill: on ? .white.opacity(0.22) : Theme.warnSoft) }
                        if muted { Image(systemName: "speaker.slash.fill").font(.system(size: 10)).foregroundStyle(on ? .white.opacity(0.75) : Theme.faint).accessibilityLabel("免打扰") }
                        Spacer(minLength: 4)
                        Text(Timeline().shortTime(group.lastMessageAt)).font(.system(size: 11.5).monospacedDigit()).foregroundStyle(on ? .white.opacity(0.8) : Theme.muted).layoutPriority(1)
                    }
                    HStack(alignment: .bottom, spacing: 6) {
                        preview(on: on, draft: draft).font(.system(size: 13)).lineLimit(compact ? 1 : 2).lineSpacing(0.5)
                            .frame(maxWidth: .infinity, minHeight: compact ? 16 : 33, alignment: .topLeading)
                        marks(on: on, muted: muted, pinned: pinned, marked: marked)
                    }
                }
            }
            .padding(.horizontal, 10).frame(height: compact ? 60 : 76)
            .background(on ? ChatListStyle.solid : hover ? Theme.hover : .clear, in: .rect(cornerRadius: 12))
            .overlay(alignment: .bottom) { if divider, !hover { Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, 10 + size + 11).padding(.trailing, 4) } }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { hover = $0 }
        .contextMenu { menu(muted: muted, pinned: pinned, marked: marked) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(group.name)\(unread > 0 ? "，\(unread) 条未读" : "")\(mention ? "，有人 @你" : "")")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    private func preview(on: Bool, draft: String) -> Text {
        let soft: Color = on ? .white.opacity(0.85) : Theme.muted
        if !draft.isEmpty { return Text("[草稿] ").foregroundStyle(on ? .white : Theme.crit) + Text(draft).foregroundStyle(soft) }
        if group.lastText.isEmpty { return Text("还没有消息").foregroundStyle(soft) }
        let p = ChatListLogic.preview(group.lastText, direct: group.isDirect)
        if p.who.isEmpty { return Text(p.text).foregroundStyle(soft) }
        return Text(p.who + "：").foregroundStyle(on ? .white : Theme.text2) + Text(p.text).foregroundStyle(soft)
    }

    /// 右下角：图钉、@、未读数
    @ViewBuilder private func marks(on: Bool, muted: Bool, pinned: Bool, marked: Bool) -> some View {
        let tone: Color = muted ? Theme.faint : Theme.accent
        HStack(spacing: 4) {
            if pinned { Image(systemName: "pin.fill").font(.system(size: 10.5)).rotationEffect(.degrees(45)).foregroundStyle(on ? .white.opacity(0.8) : Theme.faint).frame(width: 14, height: 19).accessibilityLabel("已置顶") }
            if mention { Text("@").font(.system(size: 12, weight: .bold)).foregroundStyle(on ? Theme.accent : .white).offset(y: -0.5).frame(width: 19, height: 19).background(on ? .white : ChatListStyle.solid, in: .circle).accessibilityLabel("有人 @你") }
            if unread > 0 { Badge(count: unread, muted: muted, onAccent: on) }
            // 手动标的未读没有数：画一个圆点
            else if marked { Circle().fill(on ? .white : tone).frame(width: 11, height: 11).frame(width: 19, height: 19).accessibilityLabel("标为未读") }
        }
    }

    /// 右键菜单。不拆成单独的 View：系统菜单里拿不到环境里的 app
    @ViewBuilder private func menu(muted: Bool, pinned: Bool, marked: Bool) -> some View {
        let id = group.id, local = app.local, store = app.store
        Button { local.togglePin(id); app.localOnly(pinned ? "取消置顶" : "置顶") } label: { Label(pinned ? "取消置顶" : "置顶", systemImage: pinned ? "pin.slash" : "pin") }
        Button { local.toggleMute(id); app.localOnly(muted ? "取消免打扰" : "免打扰") } label: { Label(muted ? "取消免打扰" : "免打扰", systemImage: muted ? "speaker.wave.2" : "speaker.slash") }
        if unread > 0 || marked {
            Button {
                local.data.unreadMarks.remove(id)
                if unread > 0 {
                    Task { await store.markRead(id) }
                    if !store.canMarkRead { app.toast("已在这台电脑上标为已读（没开「同步已读」，App 里的未读数不变）") }
                }
            } label: { Label("标为已读", systemImage: "checkmark.message") }
        } else {
            Button { local.data.unreadMarks.insert(id); app.localOnly("标为未读") } label: { Label("标为未读", systemImage: "message.badge") }
        }
        let archived = local.isArchived(id)
        Button { local.toggleArchive(id); app.localOnly(archived ? "取消归档" : "归档") } label: { Label(archived ? "取消归档" : "归档", systemImage: archived ? "tray.and.arrow.up" : "archivebox") }
        Menu {
            ForEach(local.data.folders) { f in
                Toggle(f.name, isOn: Binding(get: { f.chats.contains(id) }, set: { inFolder in
                    ChatListLogic.toggle(id, in: f.id, &local.data.folders)
                    app.localOnly(inFolder ? "加到「\(f.name)」" : "从「\(f.name)」移出")
                }))
            }
            if !local.data.folders.isEmpty { Divider() }
            Button("新建分组…") {
                let f = LocalData.Folder(name: ChatListLogic.newFolderName(local.data.folders), chats: [id])
                local.data.folders.append(f); ChatListState.shared.editing = f.id; app.ui.sheet = .folders
            }
        } label: { Label("加到分组", systemImage: "folder.badge.plus") }
        Divider()
        Button { app.open(id); app.ui.inspector = true } label: { Label(group.isDirect ? "查看资料" : "查看群资料", systemImage: "info.circle") }
        Divider()
        // 系统菜单里不能点的一行小字：说明上面哪些是只存在这台电脑上的
        Text("置顶、免打扰、标为未读、归档、分组：仅本机")
    }
}
