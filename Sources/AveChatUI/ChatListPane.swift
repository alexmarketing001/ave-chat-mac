import SwiftUI
import ChatCore

/// 中间一栏（聊天页）：标题、搜索、会话列表 / 搜索结果
struct ChatListPane: View {
    @Environment(AppModel.self) private var app
    @State private var keys = ChatListKeys()
    @State private var motion = ListMotion()
    @State private var grip = CarryGrip()
    /// 列表刚从头像列展开，搜索框一出来就要把焦点给它
    @State private var wants = false
    /// 点放大镜、点空白处也能让搜索框拿到焦点
    @State private var poke = 0
    /// 只剩一列头像
    @Environment(\.listSlim) private var slim
    private var state: ChatListState { .shared }
    /// 列表栏底部浮着的标签栏占的高度（AppShell 里：离底 12 + 自身 50）
    static let tabBarRoom: CGFloat = 66
    /// 列表里那个「上次滚到这」的记号
    private static let memo = "chatlist-memo"

    var body: some View {
        let store = app.store, x = app.chatListInput
        let chats = ChatListLogic.arrange(store.groups, folder: app.listFolder, x)
        let found = state.searching ? app.chatSearchResults(state.query) : nil
        // 点了搜索框就算进了搜索那一页，还没打字时里面是最近打开的、最近搜过的
        let seeking = state.seeking, kind = state.kind
        ZStack {
            if seeking {
                // 进出的动画挂在外面这一层：打字时里面怎么换都不重播
                ZStack { if kind != .chats { SearchKindResults(kind: kind, query: ChatListLogic.normalized(state.query)) } else if let found { ChatListSearchResults(all: found, query: ChatListLogic.normalized(state.query)) } else { ChatListSearchHome() } }
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.card).transition(.searchPage).zIndex(1)
            } else {
                ZStack { if chats.isEmpty { empty } else { list(chats, x) } }.transition(.searchUnder)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeOut(duration: Motion.reduced ? Motion.Time.fade : SearchPop.move), value: seeking)
        .floatingTop(Theme.card, scrolls: found.map { !$0.isEmpty } ?? (seeking || !chats.isEmpty), reach: 14, over: 0) {
            VStack(spacing: 0) {
                if slim { SlimHead(search: reveal) } else {
                    ChatListHeader()
                    searchBar.onAppear { if wants { wants = false; DispatchQueue.main.async { poke += 1 } } }
                    if seeking { SearchKindTabs() }
                    if app.settings.foldersOnTop, !seeking { FolderTabs() }
                    if app.listFolder == "mentions", !seeking { mentionsNote }
                }
            }
        }
        .onAppear {
            state.adopt(store); keys.start(app); ChatListSeed.run(app)
            // 人在通讯录 / 设置页时按了 ⌘K：这一页是刚建出来的，没赶上那一下，这里补上
            if app.ui.searchTick != state.seenSearchTick { state.seenSearchTick = app.ui.searchTick; if slim { reveal() } else { poke += 1 } }
            // 整页重建（锁上又打开、换主色）时没在搜：展开的样子不留着
            else if !seeking { app.ui.frame.fold() }
        }
        .onDisappear { keys.stop(); state.focused = false }
        .onChange(of: app.ui.searchTick) { _, t in state.seenSearchTick = t; if slim { reveal() } }
        // 搜完了：展开的列表收回成一列头像
        .onChange(of: seeking) { _, on in if !on { app.ui.frame.fold() } }
        // 反过来，列表先收了（点了外面）：搜索也算完了
        .onChange(of: app.ui.frame.slim) { _, on in if on { wants = false; state.clear(); state.focused = false; state.blurTick += 1 } }
        // 从别处打开会话（搜索结果、通讯录、转发后跳转）也要把手动标的「未读」去掉
        .onChange(of: store.selected) { _, id in if let id, app.local.data.unreadMarks.contains(id) { app.local.data.unreadMarks.remove(id) } }
    }

    /// 只剩一列头像时要搜索：列表先展开，搜索框出来以后再把焦点给它
    private func reveal() {
        withAnimation(ListFrame.snap) { app.ui.frame.peek = true }
        wants = true
    }

    /// 「@我」只认得出一部分：常驻写明，不只在空的时候说
    private var mentionsNote: some View {
        Text("只统计每个会话最近取到的消息里的 @").font(.system(size: 11.5)).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.9)
            .frame(maxWidth: .infinity).padding(.horizontal, 12).padding(.bottom, 8)
    }

    private var searchBar: some View {
        @Bindable var state = state
        let typing = state.focused
        return HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(typing ? Theme.accent : Theme.muted)
            ChatListSearchField(text: $state.query, placeholder: "搜索（⌘K）", focusTick: app.ui.searchTick + poke, blurTick: state.blurTick,
                                onMove: { d in if state.searching, state.kind == .chats { state.move(d, count: app.chatSearchShown(state.query).items.count) } },
                                onSubmit: { guard state.searching, state.kind == .chats else { return }; let l = app.chatSearchShown(state.query).items; if l.indices.contains(state.cursor) { app.activate(l[state.cursor]) } },
                                onEscape: { state.clear(); state.blurTick += 1 },
                                onFocus: { state.focused = $0 }, onField: { state.field = $0 })
                .frame(height: 20)
            if state.searching { Button { state.query = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 13)).foregroundStyle(Theme.faint) }.buttonStyle(.plain).help("清空").accessibilityLabel("清空搜索") }
        }
        .padding(.horizontal, 12).frame(height: 32)
        // 有焦点时外面一圈主色。用两层实心胶囊叠出来，不用描边：描边在胶囊两头会多画出一小根竖线
        // （那根线是离屏截图画连续圆角时才有的，真窗口里没有；这样写两边都干净，就不改回描边了）
        .background { ZStack { Capsule().fill(typing ? Theme.accent.opacity(0.6) : Theme.chip); Capsule().fill(Theme.chip).padding(1) } }
        .contentShape(.capsule).onTapGesture { poke += 1 }
        .padding(.horizontal, 12).padding(.bottom, 8)
    }

    private func list(_ chats: [ChatGroup], _ x: ChatListLogic.Input) -> some View {
        let store = app.store, selected = store.selected, drafts = store.listDrafts, folder = app.listFolder
        let tags = app.settings.folderTags ? ChatListLogic.tags(x.data.folders) : [:]
        let ids = chats.map(\.id), pins = Array(ids.prefix { x.data.pinnedChats.contains($0) }), high = ChatListRow.height(app.settings.compactList)
        // 归档了的都收在「全部」最上面那一行里
        let kept = folder == "all" && !x.data.archivedChats.isEmpty ? ArchiveRow.chats(store.groups, x.data) : []
        // 换了先后、多了少了才有动画；刚出来、换了分组、一下子变太多都直接到位（见 ListMotion）
        let plan = motion.next(ids, folder: folder)
        // 滚动、记位置全用 SwiftUI 自己的接口：从外面去改系统滚动区的位置，在现在的系统上不生效
        return ScrollViewReader { proxy in
            ScrollView {
                if !kept.isEmpty { ArchiveRow(chats: kept, unread: kept.count { x.isUnread($0.id) }).padding(.horizontal, 6) }
                LazyVStack(spacing: 0) {
                    ForEach(Array(chats.enumerated()), id: \.element.id) { i, g in
                        // 选中的那一行是实底：它自己和它上面那一行不画分隔线
                        let c = store.conversations[g.id]
                        ChatListRow(group: g, unread: x.unread[g.id] ?? 0, mention: x.mentions.contains(g.id), on: g.id == selected, draft: g.id == selected ? "" : (drafts[g.id] ?? ""),
                                    divider: i < chats.count - 1 && g.id != selected && chats[i + 1].id != selected, above: i > 0 && g.id != selected && chats[i - 1].id != selected, tags: tags[g.id] ?? [],
                                    tail: ChatListLogic.tail(g, messages: c?.newest ?? [], outgoing: c?.outgoing ?? [], me: store.me))
                            .modifier(DragSort(drag: .pins, id: g.id, index: i, count: pins.count, row: high, slides: true) { to in motion.dropped = true; app.local.data.pinnedChats = ChatListLogic.placePin(g.id, at: to, shown: pins, app.local.data.pinnedChats) })
                            .transition(plan == nil ? .identity : ListMotion.row).id(g.id)
                    }
                }
                .animation(plan, value: ids)
                .modifier(ChatRowDrop(ids: ids, row: high))
                .background(alignment: .top) { RevealUnder(ids: ids, row: high) }
                .overlay(alignment: .top) { CarryFade(ids: ids, row: high) }
                .background { RevealListener(ids: ids, row: high, on: !slim, app: app, grip: grip) }
                .modifier(CarryRows(ids: ids, row: high, pins: pins.count, app: app, grip: grip))
                .padding(.horizontal, 6).padding(.bottom, 4)
                .background { ListScrollGrip() }
                // macOS 14：量出滚到哪了，记在页面外面；再在上次滚到的位置放一个看不见的记号，换页回来滚到它，就回到原处（见下面的 onAppear）。15 起用 ScrollMark
                .background { if !ScrollMark.works { GeometryReader { g in Color.clear.onChange(of: g.frame(in: .named("chatlist")).minY) { _, y in state.offset = max(0, -y) } } } }
                .overlay(alignment: .top) { if !ScrollMark.works { Color.clear.frame(width: 1, height: 1).id(Self.memo).padding(.top, state.offset).allowsHitTesting(false) } }
            }
            .coordinateSpace(name: "chatlist").modifier(ScrollMark(start: state.start(folder, app.store)) { state.offset = $0 })
            // 底下浮着标签栏：这一截算成安全区，内容照样从它后面滚过去，但滚到某一行时不会让那一行停在它后面
            .safeAreaPadding(.bottom, slim ? TabBar.slimRoom : Self.tabBarRoom)
            .scrollIndicators(.never)
            // 换了分组：整个滚动区换一个新的，从头看起（内容刚换的那一下让它滚回顶上不可靠，会停在原来的位置）
            .id(folder)
            .onAppear {
                if state.offsetFolder != folder || state.offset <= 1 { state.offsetFolder = folder; state.offset = 0 }
                else if !ScrollMark.works { proxy.scrollTo(Self.memo, anchor: .top) }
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
        let folder = app.listFolder
        Group {
            switch folder {
            case "mentions": EmptyNote(icon: "at", title: "没有人 @你")
            case "direct": EmptyNote(icon: "person", title: "还没有私聊", detail: "私聊是演示功能：接口现在只有群")
            case "archived": EmptyNote(icon: "archivebox", title: "没有归档的会话", detail: "在会话上点右键可以归档（仅本机）")
            case "all", "groups":
                // 有群、但全归档了：别说成「还没有加入任何群」
                if app.store.groups.contains(where: { !$0.isDirect || folder == "all" }) { EmptyNote(icon: "archivebox", title: "这里没有会话", detail: "会话都归档了，在\(app.settings.foldersOnTop ? "上面" : "左边")的「归档」里") }
                else { EmptyNote(icon: "bubble.left.and.bubble.right", title: "还没有会话", detail: "你的 App 账号加入群以后，会显示在这里") }
            case _ where app.local.data.folders.contains { $0.id == folder && $0.kind == .unread }: EmptyNote(icon: "checkmark.circle", title: "没有未读的会话")
            default:
                if slim { EmptyNote(icon: "folder", title: "这个分组里还没有会话") } else { VStack(spacing: 4) {
                    EmptyNote(icon: "folder", title: "这个分组里还没有会话", detail: "在会话上点右键「加到分组」，或者点下面的按钮").frame(maxHeight: 150)
                    Button("编辑分组") { app.ui.openFolders(folder) }.controlSize(.small)
                    Spacer()
                }.padding(.top, 60) }
            }
        }.padding(.bottom, 60)
    }
}

/// 记下滚到哪了，列表重新出来时回到原处（start）。macOS 15 起才有这套接口。
/// 头浮在列表上面时，列表开头让开头的那一截不算，停在最上面是 0；那时也不能用「滚到记号」的办法：列表刚出来，还不知道要让开多少，会滚过头一个头的高度
private struct ScrollMark: ViewModifier {
    static var works: Bool { if #available(macOS 15, *) { true } else { false } }
    let start: CGFloat, moved: (CGFloat) -> Void
    func body(content: Content) -> some View {
        if #available(macOS 15, *) { content.modifier(Native(at: ScrollPosition(y: start), moved: moved)) } else { content }
    }
    @available(macOS 15, *) struct Native: ViewModifier {
        @State var at: ScrollPosition
        let moved: (CGFloat) -> Void
        func body(content: Content) -> some View {
            content.scrollPosition($at).onScrollGeometryChange(for: CGFloat.self) { max(0, $0.contentOffset.y + $0.contentInsets.top) } action: { moved($1) }
        }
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
    /// 上面那一行底下画着分隔线：鼠标停在这一行时把它也盖掉
    var above = false
    /// 它在哪几个自定义分组里（开了「显示分组标签」才有）
    var tags: [String] = []
    /// 发送状态、预览里的小图，见 RowTail
    var tail = RowTail()
    @State private var hover = false
    /// 只剩一列头像
    @Environment(\.listSlim) private var slim
    static func height(_ compact: Bool) -> CGFloat { compact ? 60 : 76 }

    var body: some View {
        let store = app.store, local = app.local, id = group.id
        let compact = app.settings.compactList
        let muted = local.isMuted(id), pinned = local.isPinned(id), marked = local.data.unreadMarks.contains(id)
        // 正在看的会话不显示草稿：字就在右边的输入框里，列表跟着每个字跳没有意义
        let draft = on ? "" : draft.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
        let size: CGFloat = compact ? 42 : 48
        Button { if !ChatCarry.shared.swallowsClick { app.openFromList(id) } } label: {
            if slim { SlimFace(group: group, unread: unread, mention: mention, marked: marked, muted: muted, bad: tail.mark == .bang, on: on, compact: compact) } else { HStack(spacing: 11) {
                Avatar(name: group.name, key: id, path: store.mediaPath(group.avatarURL), size: size)
                VStack(alignment: .leading, spacing: compact ? 2 : 3) {
                    HStack(spacing: 5) {
                        Text(group.name).font(.system(size: 14.5, weight: .medium)).foregroundStyle(on ? .white : Theme.text).lineLimit(1).truncationMode(.tail).layoutPriority(tags.isEmpty ? 0 : 1)
                        // 私聊现在只有演示数据里有（接口只有群）
                        if group.isDirect { Tag(text: "演示", tone: on ? .white : Theme.warn, fill: on ? .white.opacity(0.22) : Theme.warnSoft) }
                        if compact, !tags.isEmpty { FolderTagLine(names: tags, on: on, spare: true) }
                        if muted { Image(systemName: "speaker.slash.fill").font(.system(size: 10)).foregroundStyle(on ? .white.opacity(0.75) : Theme.faint).help(MuteFor.label(local.muteEnd(id))).accessibilityLabel(MuteFor.label(local.muteEnd(id))) }
                        Spacer(minLength: 4)
                        HStack(spacing: 4) {
                            // 草稿盖住了预览：时间还是最新一条的，状态不说，免得以为草稿发出去了
                            if let m = tail.mark, draft.isEmpty || m == .bang { SendMarkIcon(mark: m, on: on) }
                            Text(Timeline().shortTime(tail.at ?? group.lastMessageAt)).font(.system(size: 11.5).monospacedDigit()).foregroundStyle(on ? .white.opacity(0.8) : Theme.muted)
                        }.layoutPriority(1)
                    }
                    HStack(alignment: .bottom, spacing: 6) {
                        // 标签占预览的第二行：行高不变，也不去挤名字
                        let below = !compact && !tags.isEmpty
                        VStack(alignment: .leading, spacing: 2) {
                            preview(on: on, draft: draft, split: !compact && !below).font(.system(size: 13)).lineSpacing(0.5)
                            if below { FolderTagLine(names: tags, on: on) }
                        }.frame(maxWidth: .infinity, minHeight: compact ? 16 : 33, alignment: .topLeading)
                        marks(on: on, muted: muted, pinned: pinned, marked: marked)
                    }
                }
            }
            .padding(.horizontal, 10).frame(height: Self.height(compact))
            .overlay(alignment: .bottom) { if divider { line(Theme.line, size).opacity(hover ? 0 : 1) } }
            .contentShape(.rect) }
        }
        .buttonStyle(ChatRowStyle(on: on, hover: hover, slim: slim)).onHover { hover = $0 }
        // 鼠标在这一行时才有的两样，合成一层：每行多垫一层，滚动时每出来一行都要多建一次
        .overlay {
            if hover, !on {
                ZStack(alignment: slim ? .center : .leading) {
                    // 上面那条线画在上一行里：用底色盖住它
                    if above, !slim { line(Theme.card, size).offset(y: -1).frame(maxHeight: .infinity, alignment: .top).allowsHitTesting(false) }
                    // 正开着的这个不用预览
                    PeekEye(id: id).offset(x: slim ? 20 : 10 + size - 19, y: slim ? 18 : size / 2 - 10)
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: slim ? .center : .leading)
            }
        }
        .contextMenu { menu(muted: muted, pinned: pinned, marked: marked) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(group.name)\(unread > 0 ? "，\(unread) 条未读" : "")\(mention ? "，有人 @你" : "")")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    private func line(_ c: Color, _ avatar: CGFloat) -> some View { Rectangle().fill(c).frame(height: 1).padding(.leading, 10 + avatar + 11).padding(.trailing, 4) }

    /// split：地方够，群里谁说的单独占一行，说了什么在下一行；紧凑列表、第二行让给分组标签时还是挤在一行里
    @ViewBuilder private func preview(on: Bool, draft: String, split: Bool) -> some View {
        let soft: Color = on ? .white.opacity(0.85) : Theme.muted, name: Color = on ? .white : Theme.text
        if !draft.isEmpty { (Text("[草稿] ").foregroundStyle(on ? .white : Theme.crit) + Text(draft).foregroundStyle(soft)).lineLimit(split ? 2 : 1) }
        else if tail.text == nil, group.lastText.isEmpty { Text("还没有消息").foregroundStyle(soft).lineLimit(1) }
        else {
            let p = tail.text.map { (who: group.isDirect ? "" : "我", text: $0) } ?? ChatListLogic.preview(group.lastText, direct: group.isDirect)
            if p.who.isEmpty { words(Text(p.text).foregroundStyle(soft)).lineLimit(split ? 2 : 1) }
            else if split {
                VStack(alignment: .leading, spacing: 1) {
                    Text(p.who).foregroundStyle(name).lineLimit(1)
                    words(Text(p.text).foregroundStyle(soft)).lineLimit(1)
                }
            } else { words(Text(p.who + "：").foregroundStyle(on ? .white : Theme.text2) + Text(p.text).foregroundStyle(soft)).lineLimit(1) }
        }
    }

    /// 没有小图的行（绝大多数）就是一段字，不带取图那一套：滚动时每出来一行都要建一次
    @ViewBuilder private func words(_ t: Text) -> some View { if tail.thumbs.isEmpty { t } else { RowPreviewText(text: t, thumbs: tail.thumbs) } }

    /// 右下角：图钉、@、未读数
    @ViewBuilder private func marks(on: Bool, muted: Bool, pinned: Bool, marked: Bool) -> some View {
        let tone: Color = muted ? Theme.faint : Theme.accent
        // 没发出去的感叹号最要紧：有它就先不画未读数。图钉在什么未读都没有时才画
        let bad = tail.mark == .bang, count = bad ? 0 : unread
        HStack(spacing: 4) {
            if pinned, unread == 0, !marked, !mention, !bad { Image(systemName: "pin.fill").font(.system(size: 10.5)).rotationEffect(.degrees(45)).foregroundStyle(on ? .white.opacity(0.8) : Theme.faint).frame(width: 14, height: 19).accessibilityLabel("已置顶") }
            if mention { Text("@").font(.system(size: 12, weight: .bold)).foregroundStyle(on ? Theme.accent : .white).offset(y: -0.5).frame(width: 19, height: 19).background(on ? .white : ChatListStyle.solid, in: .circle).accessibilityLabel("有人 @你") }
            if count > 0 { Badge(count: count, muted: muted, onAccent: on).badgePops() }
            // 手动标的未读没有数：画一个圆点
            else if marked, !bad { Circle().fill(on ? .white : tone).frame(width: 11, height: 11).frame(width: 19, height: 19).accessibilityLabel("标为未读") }
        }.frame(minHeight: 19).animation(Motion.small, value: count > 0)
    }

    /// 右键菜单。不拆成单独的 View：系统菜单里拿不到环境里的 app
    @ViewBuilder private func menu(muted: Bool, pinned: Bool, marked: Bool) -> some View {
        let id = group.id, local = app.local
        Button { ListActions.pin(id, app) } label: { Label(pinned ? "取消置顶" : "置顶", systemImage: pinned ? "pin.slash" : "pin") }
        if muted {
            Button { local.toggleMute(id); app.localOnly("取消免打扰") } label: { Label("取消免打扰", systemImage: "speaker.wave.2") }
            if let end = local.muteEnd(id) { Text(MuteFor.label(end)) }
        } else {
            Menu {
                ForEach(MuteFor.allCases) { f in Button(f.name) { let end = f.end(from: Date()); local.mute(id, until: end); app.localOnly(MuteFor.label(end)) } }
            } label: { Label("免打扰", systemImage: "speaker.slash") }
        }
        if unread > 0 || marked || mention {
            Button { ListActions.read(id, app) } label: { Label("标为已读", systemImage: "checkmark.message") }
        } else {
            Button { ListActions.unread(id, app) } label: { Label("标为未读", systemImage: "message.badge") }
        }
        if !on { Button { ChatPeek.shared.open(id, app, from: RevealListener.V.middle(of: id)) } label: { Label("预览", systemImage: "eye") } }
        let archived = local.isArchived(id)
        Button { ListActions.archive(id, app) } label: { Label(archived ? "取消归档" : "归档", systemImage: archived ? "tray.and.arrow.up" : "archivebox") }
        // 正看着一个手选的分组：直接从它里面拿掉，不用去子菜单里找
        if let f = local.data.folders.first(where: { $0.id == app.listFolder && $0.kind == .chats && $0.chats.contains(id) }) {
            Button { ListActions.takeOut(id, from: f.id, app) } label: { Label("移出「\(ChatListLogic.tidyName(f.name))」", systemImage: "folder.badge.minus") }
        }
        Menu {
            // 按规则算的分组（未读）不能手动加
            let folders = local.data.folders.filter { $0.kind == .chats }
            ForEach(folders) { f in
                Toggle(f.name, isOn: Binding(get: { f.chats.contains(id) }, set: { inFolder in
                    if !inFolder { ListActions.takeOut(id, from: f.id, app); return }
                    ChatListLogic.toggle(id, in: f.id, &local.data.folders)
                    app.localOnly("加到「\(f.name)」")
                }))
            }
            if !folders.isEmpty { Divider() }
            Button("新建分组…") { FolderActions.create(app, chats: [id]) }
        } label: { Label("加到分组", systemImage: "folder.badge.plus") }
        Divider()
        Button { app.open(id); app.ui.openInfo(id) } label: { Label(group.isDirect ? "查看资料" : "查看群资料", systemImage: "info.circle") }
        Divider()
        // 系统菜单里不能点的一行小字：说明上面哪些是只存在这台电脑上的
        Text("置顶、免打扰、标为未读、归档、分组：仅本机")
    }
}
