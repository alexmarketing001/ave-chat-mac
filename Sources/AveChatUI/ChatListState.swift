import SwiftUI
import AppKit
import ChatCore

/// 列表栏自己要记的东西：搜索词、结果里的光标、滚到哪了。
/// 列表在切到通讯录 / 设置时会被整个换掉，所以放在页面外面；只放内存，不存盘
@MainActor @Observable final class ChatListState {
    static let shared = ChatListState()
    /// 已经敲定的搜索词（输入法拼到一半的不算）
    var query = "" { didSet { if query != oldValue { cursor = 0; expanded = [] } } }
    /// 搜索结果里点了「显示全部」的那几段（chats / people）
    var expanded: Set<String> = []
    /// 搜索结果里上下键走到第几个
    var cursor = 0
    /// 加一次，搜索框丢一次焦点
    var blurTick = 0
    /// 搜索框拿着焦点（还没打字也算）
    var focused = false
    /// 列表上面那个搜索框：没选会话时直接打字，要当场把焦点给它
    @ObservationIgnored weak var field: ChatListSearchField.Field?
    /// 从分组的右键菜单里点了「添加会话」：编辑页一出来就停在选会话那里，用过就清掉
    var addTo: String?
    /// 会话列表滚到的位置：换页回来接着用（ChatListPane 量出来交过来）；是在哪个分组里量的也记着，换了分组就不算数
    @ObservationIgnored var offset: CGFloat = 0
    @ObservationIgnored var offsetFolder = "all"
    /// 已经处理过的 app.ui.searchTick：页面重建以后靠它知道「⌘K 是不是刚按的」
    @ObservationIgnored var seenSearchTick = 0
    /// 上面这些是跟着哪个数据源、哪个账号记的（见 adopt）
    @ObservationIgnored private weak var owner: ChatStore?
    @ObservationIgnored private var ownerMe = ""
    /// 上一次的搜索结果（见 AppModel.chatSearchResults）
    @ObservationIgnored var cache: (key: Int, value: ChatListLogic.Results)?
    /// 搜索时停在哪一类（见 SearchKinds.swift）
    var kind = SearchKind.chats
    /// 列表被搜索那一页盖着：正在搜、光标在搜索框里、或者停在图片链接这些类别上
    var seeking: Bool { searching || focused || kind != .chats }
    var searching: Bool { !ChatListLogic.normalized(query).isEmpty }

    /// 换了数据源（演示 ↔ 正式）或换了账号登录：搜索词、滚动位置、搜索结果都从头来，不把上一边的带过去
    func adopt(_ store: ChatStore) {
        guard owner !== store || ownerMe != store.me else { return }
        owner = store; ownerMe = store.me
        clear(); offset = 0; cache = nil
    }
    /// 列表刚建出来时从哪开始滚。那时 adopt 还没跑（它在页面的 onAppear 里），先认一遍是不是同一个数据源、同一个账号
    func start(_ folder: String, _ store: ChatStore) -> CGFloat { owner === store && ownerMe == store.me && offsetFolder == folder ? offset : 0 }
    func clear() { query = ""; cursor = 0; expanded = []; if kind != .chats { kind = .chats } }
    /// 上下键在搜索结果里走一步
    func move(_ d: Int, count n: Int) { if n > 0 { cursor = min(max(cursor + d, 0), n - 1) } }
}

/// 把 store / local 里的状态交给 ChatListLogic，别的页面（比如菜单里的「上一个 / 下一个会话」）也可以直接用
extension AppModel {
    var chatListInput: ChatListLogic.Input {
        var x = ChatListLogic.Input(data: local.data)
        for g in store.groups {
            let n = store.unread(g)
            x.unread[g.id] = n
            if ChatListLogic.mentioned(g, messages: store.conversations[g.id]?.newest ?? [], me: store.me, myName: store.myName, readSeq: store.readSeq[g.id] ?? 0, unread: n) { x.mentions.insert(g.id) }
        }
        // 打开过、但里面的 @ 还没看到的：未读数已经清了，标记接着亮，看到了才灭
        for id in store.mentions.keys where !unseenMentions(id).isEmpty { x.mentions.insert(id) }
        // 截图检查时硬摆出来的 @我；平时是空的。演示数据里有「有人 @我 且未读」的群，但没打开过的群只看得到最新一条的摘要，
        // 那几条 @ 不在最新一条上，所以不摆就看不到这个标记。这是有意的：不为了它去给每个群多取一遍消息
        x.mentions.formUnion(ChatListSeed.mentions.filter { (x.unread[$0] ?? 0) > 0 })
        return x
    }
    /// 列表现在停在哪个分组。界面一律用它，不直接用 ui.folder：那里记的分组可能已经没有了
    var listFolder: String { ChatListLogic.existing(ui.folder, local.data) }
    /// 当前分组里的会话，顺序和列表里看到的一样
    var listedChats: [ChatGroup] { ChatListLogic.arrange(store.groups, folder: listFolder, chatListInput) }

    /// 打开会话：手动标的「未读」顺手去掉
    func openFromList(_ id: String) {
        if local.data.unreadMarks.contains(id) { local.data.unreadMarks.remove(id) }
        open(id)
    }
    /// 上下键：在当前分组里换会话
    func stepChat(_ d: Int, loops: Bool = false) {
        if let id = ChatListLogic.step(listedChats.map(\.id), from: store.selected, by: d, loops: loops) { openFromList(id) }
    }
    /// 切到第 n 个分组（⌘1–9，按分组栏的先后），列表回到最上面
    func showFolder(_ n: Int) {
        let l = ChatListLogic.folderOrder(local.data)
        guard l.indices.contains(n - 1) else { return }
        showFolder(l[n - 1])
    }
    func showFolder(_ id: String) {
        // 光标在搜索框里、还没打字时，列表也被「最近打开」那一页盖着：和正在搜一样要先收掉
        let state = ChatListState.shared, seeking = state.seeking, same = ui.tab == .chats && listFolder == id && !seeking
        if seeking { state.clear(); state.blurTick += 1 }
        state.offset = 0
        ui.folder = id; ui.tab = .chats
        // 换了分组，滚动区整个是新的，本来就从头看起；还是这个分组就滚回去
        if same { ListScroll.shared.top() }
    }
    /// 在分组栏上点了一个。人在别的页、点的就是上次那个：只是回来，滚到哪还在哪
    func pickFolder(_ id: String) { if ui.tab != .chats, listFolder == id { ui.tab = .chats } else { showFolder(id) } }
    /// 打开当前分组里的第 n 个会话（⌥⌘1–9）
    func openListed(_ n: Int) { let l = listedChats; if l.indices.contains(n - 1) { openFromList(l[n - 1].id) } }
    /// 已经在聊天页，又点了一下「聊天」：先关搜索；没在最上面就滚上去；已经在最上面就回「全部」
    func tapChatsAgain() {
        let state = ChatListState.shared
        if state.seeking { state.clear(); state.blurTick += 1 }
        else if !ListScroll.shared.atTop { ListScroll.shared.top() }
        else if listFolder != "all" { ui.folder = "all" }
    }
    func chatSearchResults(_ query: String) -> ChatListLogic.Results {
        // 画一次、按一次上下键都要用到结果：数据没变就用上一次的，不重搜（手里的消息多的时候搜一遍要几十毫秒）
        var h = Hasher()
        h.combine(ChatListLogic.normalized(query)); h.combine(store.me); h.combine(local.data.pinnedChats); h.combine(local.data.remarks); h.combine(local.data.hiddenMessages)
        for g in store.groups { h.combine(g.id); h.combine(g.name); let c = store.conversations[g.id]; h.combine(c?.messages.count ?? 0); h.combine(c?.messages.first?.seq ?? 0); h.combine(c?.messages.last?.seq ?? 0); h.combine(c?.messages.reduce(0) { $0 + ($1.recalled ? 1 : 0) } ?? 0) }
        for p in store.people.values { h.combine(p.id); h.combine(p.name); h.combine(p.lastSeenAt) }
        let key = h.finalize(), state = ChatListState.shared
        if let c = state.cache, c.key == key { return c.value }
        let r = ChatListLogic.search(query, groups: ChatListLogic.sort(store.groups, pinned: local.data.pinnedChats), people: Array(store.people.values),
                                     conversations: store.conversations.mapValues(\.held), me: store.me, name: { [local] uid, nick in local.name(uid, nick) }, hidden: local.data.hiddenMessages)
        state.cache = (key, r)
        return r
    }
    /// 屏幕上实际显示的那些（没点「显示全部」的段只有前几个）：上下键、回车按这个走
    func chatSearchShown(_ query: String) -> ChatListLogic.Results { chatSearchResults(query).capped(expanded: ChatListState.shared.expanded) }
    /// 点了一条搜索结果
    func activate(_ item: ChatListLogic.Item) {
        if ChatListState.shared.searching { SearchHistory.add(ChatListState.shared.query, self) }
        switch item {
        case let .chat(id): ChatListState.shared.clear(); ChatListState.shared.blurTick += 1; openFromList(id)
        case let .person(uid): ui.profile = uid
        case let .message(chat, seq): if local.isHidden(chat, seq) { toast("这条消息已在本机删除，看不到了") } else { ui.tab = .chats; ui.closePages(); jump(to: seq, in: chat) }
        }
    }
    /// 有未读的会话数，手动标了「未读」的也算。标签栏红点、程序坞角标想和分组栏「全部」的角标对上，就用这个
    var unreadChatCount: Int { ChatListLogic.unreadChats(store.groups, unread: store.unread, marks: local.data.unreadMarks) }
    /// 「一键已读」按下去有没有事可做
    var hasUnreadToClear: Bool { !local.data.unreadMarks.isEmpty || !store.mentions.isEmpty || store.groups.contains { store.unread($0) > 0 || store.owes($0) } }
    /// 一键已读
    func markAllReadFromList() {
        let marks = !local.data.unreadMarks.isEmpty
        guard hasUnreadToClear else { toast("没有未读的会话"); return }
        if marks { local.data.unreadMarks = [] }
        Task {
            await store.markAllRead()
            // 没开「同步已读」时只在这台电脑上算：说清楚，免得以为 App 里也清掉了
            toast(store.canMarkRead ? "一键已读：所有会话都标为已读了" : "一键已读：只在这台电脑上生效（没开「同步已读」，App 里的未读数不变）")
        }
    }
}

/// 上下键换会话。不靠焦点：列表是一排按钮，点完焦点不在它身上。
/// 只在「没有在打字、没有弹层」的时候接手，别的情况原样放行
@MainActor final class ChatListKeys {
    private var token: Any?
    func start(_ app: AppModel) {
        stop()
        token = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak app] e in
            guard let app else { return e }
            // 没选会话时直接打字：焦点先挪进搜索框，这一下按键原样放过去。不能自己把字拼进去，输入法会丢第一个字母
            if Self.starts(e, app), let f = ChatListState.shared.field, f.window === e.window { f.refusesFirstResponder = false; f.window?.makeFirstResponder(f); return e }
            guard Self.wants(e, app) else { return e }
            let d = e.keyCode == 125 ? 1 : -1
            let state = ChatListState.shared
            if state.kind != .chats {} else if state.searching { state.move(d, count: app.chatSearchShown(state.query).items.count) }
            else { app.stepChat(d) }
            return nil
        }
    }
    func stop() { if let token { NSEvent.removeMonitor(token) }; token = nil }

    /// 这一下是不是「没选会话，直接打字」：打得出字的键，没带 ⌘、⌃
    static func starts(_ e: NSEvent, _ app: AppModel) -> Bool {
        guard app.store.phase == .ready, app.store.selected == nil, quiet(app), let w = e.window, w.canBecomeMain, w.attachedSheet == nil, !(w.firstResponder is NSText) else { return false }
        return types(e.characters ?? "", e.modifierFlags)
    }
    static func types(_ s: String, _ mods: NSEvent.ModifierFlags) -> Bool {
        guard mods.intersection([.command, .control]).isEmpty, let c = s.unicodeScalars.first else { return false }
        // 方向键、F1 这类是 U+F700 起的私用字；空格、回车、Tab、Esc 也不算开始打字
        return c.value > 0x20 && c.value != 0x7f && !(0xF700...0xF8FF).contains(c.value)
    }

    static func wants(_ e: NSEvent, _ app: AppModel) -> Bool {
        guard e.keyCode == 125 || e.keyCode == 126, e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return false }
        guard quiet(app), app.store.phase == .ready else { return false }
        guard let w = e.window, w.canBecomeMain, w.attachedSheet == nil else { return false }
        return free(w.firstResponder)
    }
    /// 上面没有盖着别的东西、也没在多选，上下键才归会话列表。
    /// 合并转发 / 刷屏折叠的面板、确认框、置顶列表开着时人是在看它们；多选时把会话切走，选中的消息就全丢了
    /// 后三个不传就用各自全应用共用的那一份（测试里传自己建的，不去动共用的）
    static func quiet(_ app: AppModel, panel: RowPanelState? = nil, confirm: ConfirmCenter? = nil, menu: MenuCenter? = nil) -> Bool {
        let ui = app.ui
        return ui.tab == .chats && ui.menu == nil && ui.viewer == nil && ui.pages.isEmpty && ui.sheet == nil && !ui.selecting
            && (panel ?? .shared).stack.isEmpty && (confirm ?? .shared).current == nil && (menu ?? .shared).pinList == nil
    }
    /// 焦点在输入框、别的表格、滑块这类自己要用上下键的东西上时不接手
    static func free(_ r: NSResponder?) -> Bool {
        guard let r else { return true }
        // 焦点平时几乎都在右边的输入框里。框是空的（也没在拼字）时上下键在里面没有用处，拿来换会话；
        // 有字时是在移光标，不接手。搜索框这类单行框（field editor）有自己的上下键
        if let t = r as? NSTextView { return !t.isFieldEditor && t.string.isEmpty && !t.hasMarkedText() }
        if r is NSText { return false }
        if r is NSTableView { return r is MessageTableView }
        if r is NSControl || r is NSCollectionView { return false }
        return true
    }
}

/// 截图检查时摆「仅本机」状态用（置顶、免打扰、归档、分组没有别的办法从脚本里摆出来）。
/// 只在截图检查（app.probing：演示数据、状态只放内存）时读环境变量 AVE_CHAT_LIST，平时什么都不做。
/// 例：AVE_CHAT_LIST='pin=活动通知,新人问答;mute=交易讨论;archive=空群;mark=产品反馈;mention=交易讨论;folder=重点:star:交易讨论,新人问答'（名字写群名里的几个字）
@MainActor enum ChatListSeed {
    private static var done = false
    static var mentions: Set<String> = []
    static func run(_ app: AppModel) {
        guard app.probing, !done, let script = ProcessInfo.processInfo.environment["AVE_CHAT_LIST"], !app.store.groups.isEmpty else { return }
        done = true
        func ids(_ s: Substring) -> [String] { s.split(separator: ",").compactMap { n in app.store.groups.first { $0.name.contains(n.trimmingCharacters(in: .whitespaces)) }?.id } }
        for step in script.split(separator: ";") {
            let kv = step.split(separator: "=", maxSplits: 1); guard kv.count == 2 else { continue }
            switch kv[0].trimmingCharacters(in: .whitespaces) {
            case "pin": app.local.data.pinnedChats = ids(kv[1])
            case "mute": app.local.data.mutedChats = Set(ids(kv[1]))
            case "archive": app.local.data.archivedChats = Set(ids(kv[1]))
            case "mark": app.local.data.unreadMarks = Set(ids(kv[1]))
            case "mention": mentions = Set(ids(kv[1]))
            case "folder":
                let p = kv[1].split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false); guard p.count == 3 else { continue }
                app.local.data.folders.append(LocalData.Folder(id: "seed-\(app.local.data.folders.count + 1)", name: String(p[0]), icon: String(p[1]), chats: ids(p[2])))
            default: break
            }
        }
    }
}
