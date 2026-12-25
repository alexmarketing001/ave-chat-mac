import SwiftUI
import AppKit
import ChatCore

/// 设置。平时存在 UserDefaults；截图检查（AVE_CHAT_DO）时只放内存，不碰用户自己的设置
@MainActor @Observable public final class AppSettings {
    @ObservationIgnored private let d: UserDefaults?
    private func put(_ k: String, _ v: Any) { d?.set(v, forKey: "set." + k) }
    /// auto / light / dark
    public var appearance: String { didSet { put("appearance", appearance) } }
    /// 主色：indigo / blue / green / orange / pink
    public var accent: String { didSet { put("accent", accent) } }
    /// 聊天背景：pattern / gradient / plain
    public var wallpaper: String { didSet { put("wallpaper", wallpaper) } }
    /// 消息字号（13–18）
    public var textSize: Double { didSet { put("textSize", textSize) } }
    public var compactList: Bool { didSet { put("compactList", compactList) } }
    /// true：回车发送、Shift+回车换行；false：⌘回车发送
    public var sendWithEnter: Bool { didSet { put("sendWithEnter", sendWithEnter) } }
    /// 连正式站时能不能发消息、撤回。默认关，只能由用户在设置页自己打开
    public var allowSend: Bool { didSet { put("allowSend", allowSend) } }
    /// 连正式站时看过的消息要不要告诉服务器（会改掉 App 里的未读数）。默认关
    public var allowRead: Bool { didSet { put("allowRead", allowRead) } }
    public var menuBarIcon: Bool { didSet { put("menuBarIcon", menuBarIcon) } }
    public var largeEmoji: Bool { didSet { put("largeEmoji", largeEmoji) } }
    /// 别的群来新消息时，窗口里弹一条提示（不是系统通知）
    public var inAppBanner: Bool { didSet { put("inAppBanner", inAppBanner) } }
    /// 各页自己要记的零碎开关放这里，不用改这个类
    public var extra: [String: String] { didSet { put("extra", extra) } }
    public func flag(_ k: String, _ fallback: Bool = false) -> Bool { extra[k].map { $0 == "1" } ?? fallback }
    public func setFlag(_ k: String, _ v: Bool) { extra[k] = v ? "1" : "0" }
    /// 分组放在会话列表上面（一排标签），不放最左边一栏
    public var foldersOnTop: Bool { get { flag("foldersOnTop") } set { setFlag("foldersOnTop", newValue) } }
    /// 会话列表每一行带上它所在的分组名
    public var folderTags: Bool { get { flag("folderTags") } set { setFlag("folderTags", newValue) } }

    public init(_ d: UserDefaults?) {
        self.d = d
        func g<T>(_ k: String, _ v: T) -> T { d?.object(forKey: "set." + k) as? T ?? v }
        appearance = g("appearance", "auto"); accent = g("accent", "indigo"); wallpaper = g("wallpaper", "pattern"); textSize = g("textSize", 14.0)
        compactList = g("compactList", false); sendWithEnter = g("sendWithEnter", true); allowSend = g("allowSend", false); allowRead = g("allowRead", false)
        menuBarIcon = g("menuBarIcon", false); largeEmoji = g("largeEmoji", true); inAppBanner = g("inAppBanner", true); extra = g("extra", [:])
    }
}

public enum Tab: String, CaseIterable { case contacts, chats, settings }
/// 右键菜单要对着的那条消息。point：窗口里的位置，左上角为原点
public struct MenuTarget: Equatable { public var chat: String, message: ChatMessage, mine: Bool, point: CGPoint }
public struct Viewing: Equatable { public var thumb: String?; public var full: String; public var title: String }
public struct Jump: Equatable { public var chat: String, seq: Int, tick: Int }
public enum SheetKind: Identifiable, Equatable {
    case forward(chat: String, seqs: [Int]), newChat, shortcuts, reactions(chat: String, seq: Int), about
    public var id: String { "\(self)" }
}

/// 盖满右边内容区的一页
public enum CoverPage: Hashable, Sendable {
    /// 一个人的资料、聊天分组、某个分组的编辑页
    case person(String), folders, folder(String)
    /// 滑动那一层（SlideView）只认名字，不管是什么页
    var key: String {
        switch self {
        case let .person(uid): "person:" + uid
        case .folders: "folders"
        case let .folder(id): "folder:" + id
        }
    }
    init(key: String) {
        if key.hasPrefix("person:") { self = .person(String(key.dropFirst(7))) } else if key.hasPrefix("folder:") { self = .folder(String(key.dropFirst(7))) } else { self = .folders }
    }
}

/// 界面上「现在停在哪」：所有页共用，截图检查也靠它摆画面（见 apply）
@MainActor @Observable public final class UIState {
    /// 换页时盖在内容区上的几层一起收：这里直接收，接着打开新的一页就不会被晚到的「换页了」再收掉
    public var tab: Tab = .chats { didSet { if tab != oldValue { closePages() } } }
    /// 左边的分组：all / unread / mentions / groups / direct / archived / 自定义分组的 id
    public var folder = "all"
    /// 通讯录里选中的：人的账号，或 "new"、"groups"、"saved" 这些固定项
    public var contact: String?
    /// 设置里选中的那一页：general / notifications / privacy / data / appearance / shortcuts / about / account
    public var settingsPage = "general"
    /// 群资料侧栏开着没有，停在哪一栏（members / media / files / links）
    public var inspector = false
    public var inspectorTab = "members"
    /// 盖满右边内容区的整页，从下往上叠：某个人的资料、聊天分组、一个分组的编辑页。怎么滑见 PageSlide.swift
    public private(set) var pages: [CoverPage] = []
    /// 开着的消息右键菜单
    public var menu: MenuTarget?
    /// 多选
    public var selecting = false
    public var selection: Set<Int> = []
    /// 群内搜索：nil = 没开
    public var chatSearch: String?
    public var sheet: SheetKind?
    public var viewer: Viewing?
    /// 让消息列表滚到某一条并闪一下
    public var jump: Jump?
    /// 正在闪的那条
    public var flash: Int?
    /// 加一次，输入框拿一次焦点
    public var focusTick = 0
    public var searchTick = 0
    public var toast: String?
    /// 聊天页底部那一块（输入区、待发图片、引用条、多选条）现在有多高：提示条要让开它
    public var composerHeight: CGFloat = 58

    public func stopSelecting() { selecting = false; selection = [] }
    /// 回到刚进来的样子时，不归界面状态管、但也是上一套数据的东西跟着清（见 AppModel.init）
    @ObservationIgnored var onReset: () -> Void = {}
    /// 回到刚进来的样子：换数据源、退出登录后调
    public func reset() {
        onReset()
        tab = .chats; folder = "all"; contact = nil; closePages(); newFolder = nil; menu = nil; sheet = nil; viewer = nil
        chatSearch = nil; jump = nil; flash = nil; inspector = false; inspectorTab = "members"; stopSelecting()
    }
    // ---- 盖在内容区上的整页 ----
    /// 正在看谁的资料：账号。设成 nil 只收资料页自己，不碰别的页
    public var profile: String? {
        get { if case let .person(uid)? = pages.last { uid } else { nil } }
        set {
            guard newValue != profile else { return }
            if profile != nil { pages.removeLast() }
            if let newValue { pages.append(.person(newValue)) }
        }
    }
    /// 退一层：Esc
    public func back() { if !pages.isEmpty { pages.removeLast() } }
    /// 分组编辑页里的搜索词。放在这里而不是页面里：Esc 先清掉它，再按才退一层
    var folderQuery = ""
    /// 刚建的分组：它的编辑页一停稳就选中名字，直接能改。用过就清掉
    @ObservationIgnored var newFolder: String?
    /// Esc 退一层
    func escape() { if case .folder? = pages.last, !folderQuery.isEmpty { folderQuery = "" } else { back() } }
    /// 设置里点了一项：聊天分组是整页滑进来的，别的在原地换
    func openSettings(_ id: String) { if id == "folders" { openFolders() } else { settingsPage = SettingsCatalog.normalized(id); closePages() } }
    /// 通讯录里点了一项。点的就是现在这一项时选中没变，等不到「换人了」的通知，所以盖着的整页在这里就收
    func openContact(_ id: String) { closePages(); contact = id }
    /// 只留下面 n 层。返回钮、触控板松手时用：那一刻盖着的可能已经不是原来那一页了
    func keepPages(_ n: Int) { if n < pages.count { pages.removeLast(pages.count - max(0, n)) } }
    /// 全收掉，露出聊天 / 通讯录 / 设置
    public func closePages() { if !pages.isEmpty { pages = [] } }
    /// 分组页开着没有（上面盖没盖编辑页都算）
    public var foldersOpen: Bool { pages.contains(.folders) }
    /// 打开聊天分组页；给了 id 就直接停在那个分组的编辑页上。已经开着时退回到它，不会叠出两层
    public func openFolders(_ id: String? = nil) {
        var l = pages
        if let i = l.firstIndex(of: .folders) { l.removeSubrange((i + 1)...) } else { l.append(.folders) }
        if let id { l.append(.folder(id)) }
        if l != pages { pages = l }
    }
    /// 分组栏最下面的按钮：没开就打开，正看着就收起来；被别人的资料盖住时先露出来
    public func toggleFolders() {
        guard let i = pages.firstIndex(of: .folders) else { openFolders(); return }
        if case .person? = pages.last { keepPages(i + 1) } else { keepPages(i) }
    }
    public func toggle(_ seq: Int) { selection.formSymmetricDifference([seq]); selecting = true }

    /// 截图检查用：按名字改一项。新加的状态想被脚本摆出来，就在这里加一行
    public func apply(_ key: String, _ v: String) {
        switch key {
        case "tab": tab = Tab(rawValue: v) ?? .chats
        case "folder": folder = v
        case "contact": contact = v.isEmpty ? nil : v
        case "settings": tab = .settings; openSettings(v)
        // folders:（分组页）、folders:分组的 id（直接进编辑页）、folders:off
        case "folders": if v == "off" { closePages() } else { openFolders(v.isEmpty || v == "on" ? nil : v) }
        case "inspector": inspector = v != "off"; if v != "off", v != "on" { inspectorTab = v }
        case "profile": profile = v.isEmpty ? nil : v
        case "selecting": selecting = v != "off"; selection = Set(v.split(separator: ",").compactMap { Int($0) })
        case "chatsearch": chatSearch = v == "off" ? nil : v
        case "sheet": sheet = ["newChat": .newChat, "shortcuts": .shortcuts, "about": .about][v]
        default: break
        }
    }
}

@MainActor @Observable public final class AppModel {
    public private(set) var store: ChatStore
    public private(set) var local: LocalState
    private(set) var loader: ImageLoader
    /// 链接预览（合约地址、推文、网页的卡片）的结果
    let previews: PreviewStore
    /// 现在用的是演示数据
    public private(set) var demo: Bool
    public let settings: AppSettings
    public let ui = UIState()
    /// 截图检查中：设置和本机状态都只放内存
    public let probing: Bool
    /// 截图检查连的是正式站（本人账号的真实画面）：只看不写，发送、已读、退出登录一律不放行
    public let realShots: Bool
    /// 发过几次跳转。单独数：ui.jump 用完会清掉，不能再靠它接着往上加（号码重了消息列表会当成同一次、不动）
    @ObservationIgnored private var jumps = 0

    public init() {
        let env = ProcessInfo.processInfo.environment
        probing = env["AVE_CHAT_DO"] != nil
        settings = AppSettings(probing ? nil : .standard)
        // 截图检查默认只用演示数据。AVE_CHAT_REAL=1 是给「用本人账号的真实画面出截图」用的：连正式站，但写开关锁死为关、不能退出登录
        var real = probing && env["AVE_CHAT_REAL"] == "1"
        var demo = (probing && !real) || env["AVE_CHAT_DEMO"] == "1"
        #if DEBUG
        // 调试编译默认用演示数据：开发、测试时不碰正式站
        // 没设、或者写得不合规（漏了 http://、带了路径……）都回演示数据，不能悄悄落到正式站
        if env["AVE_CHAT_BASE"].flatMap(ServerBase.init) == nil { demo = true }
        #endif
        if demo { real = false }
        realShots = real
        // 出截图时设置页照「已经打开发送」的样子显示（只在内存里）；数据层在 sync() 里仍然锁着，什么都发不出去
        if real { settings.allowSend = true }
        let made = Self.make(demo: demo, memoryOnly: probing)
        store = made.0; local = made.1; loader = made.2; self.demo = demo
        previews = PreviewStore(source: PreviewSources.make(demo: demo), settings: settings, hasKey: PreviewSources.hasKey(demo: demo))
        if !probing {
            previews.watch()
            // 看到哪了是晚一秒才写的：退出时把没写的补上
            NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.store.readBook?.flush() } }
        }
        // 换数据源、退出登录、登录过期都会走 ui.reset：取到的预览是上一套的，一起清掉，key 也重新读一次
        ui.onReset = { [weak self] in if let self { self.previews.reset(PreviewSources.make(demo: self.demo), hasKey: PreviewSources.hasKey(demo: self.demo)) } }
        sync()
        #if DEBUG
        // 写了但不合规：说清楚现在用的是演示数据，免得以为连的是本机的 mock/server.mjs
        if let raw = env["AVE_CHAT_BASE"], ServerBase(raw) == nil { ui.toast = "AVE_CHAT_BASE 不合规，已改用演示数据"; FileHandle.standardError.write(Data("AVE_CHAT_BASE 不合规（只认 http://127.0.0.1:端口 或 http://localhost:端口，不带路径），已改用演示数据\n".utf8)) }
        #endif
    }

    private static func make(demo: Bool, memoryOnly: Bool) -> (ChatStore, LocalState, ImageLoader) {
        let env = ProcessInfo.processInfo.environment
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("AveChat")
        if demo {
            DemoBackend.reset(live: env["AVE_CHAT_LIVE"] != "0")
            let api = ChatAPI(base: DemoBackend.base, protocols: [DemoBackend.self])
            let local = LocalState(file: memoryOnly ? nil : dir.appendingPathComponent("local-demo.json"))
            local.othersReactions = DemoBackend.demoReactions
            return (ChatStore(api: api, vault: MemoryVault("demo")), local, ImageLoader(api: api))
        }
        // 默认连正式站（默认只读）；AVE_CHAT_BASE 只认本机地址，给 mock/server.mjs 用
        let base = env["AVE_CHAT_BASE"].flatMap(ServerBase.init) ?? .production
        let api = ChatAPI(base: base)
        let preset = base.isLocal ? env["AVE_CHAT_SESSION"].flatMap { $0.isEmpty ? nil : $0 } : nil
        let store = ChatStore(api: api, vault: base.isLocal ? MemoryVault(preset) : KeychainVault(account: base.url.host ?? ""))
        if !memoryOnly, !base.isLocal { store.readBook = ReadBook(file: dir.appendingPathComponent("read-\(base.url.host ?? "x").json")) }
        return (store, LocalState(file: memoryOnly || base.isLocal ? nil : dir.appendingPathComponent("local-\(base.url.host ?? "x").json")), ImageLoader(api: api))
    }

    /// 在演示数据和正式站之间切换：整套状态换新的
    public func switchMode(demo: Bool) {
        guard demo != self.demo else { return }
        // 连正式站一律从只读开始：演示里打开过的两个写开关不带过去，要用得到正式站后自己再开
        if !demo { settings.allowSend = false; settings.allowRead = false }
        store.stop(); store.readBook?.flush()
        let made = Self.make(demo: demo, memoryOnly: probing)
        store = made.0; local = made.1; loader = made.2; self.demo = demo
        ui.reset()
        // 各页放在页面外面的零碎状态也是上一套数据的：列表搜索词、刚在本机删了什么、置顶条停在第几条、开着的合并转发面板
        ChatListState.shared.clear()
        MenuCenter.shared.undo = nil; MenuCenter.shared.pinIndex = [:]; MenuCenter.shared.pinList = nil
        RowPanelState.shared.close()
        RowHeightCache.clear()
        sync()
    }
    /// 把设置里的两个开关交给数据层
    public func sync() {
        store.allowSend = settings.allowSend && !realShots; store.allowRead = settings.allowRead && !realShots
        store.startWith = settings.flag("reopenLast", true) ? settings.extra[demo ? "lastChat.demo" : "lastChat"] : nil
    }

    // ---- 各页共用的小动作 ----
    public func toast(_ s: String) { ui.toast = s }
    /// 接口里没有、只存在这台电脑上的功能：做完提示一句
    public func localOnly(_ what: String) { ui.toast = "\(what)：只保存在这台电脑上，别人看不到" }
    /// 纯演示、还没有接口的功能
    public func demoOnly(_ what: String) { ui.toast = "\(what)：演示功能，要有接口后才能真的用" }
    public func reply(to m: ChatMessage, in chat: String) {
        guard store.canWrite || realShots else { toast("现在是只读：到「设置 › 隐私与安全」打开「允许发送」后才能回复"); return }
        store.quotes[chat] = Quote(seq: m.seq, name: m.name, summary: m.summary); ui.focusTick += 1
    }
    /// 截图检查时不动系统剪贴板（各处的提示照常显示）
    public func copy(_ s: String) { guard !probing else { return }; NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string) }
    /// 现在这一下是双击里的第几下；不是鼠标点的回 0（键盘按的也会触发按钮，对键盘事件读 clickCount 会直接崩）
    static func clicks(_ e: NSEvent?) -> Int {
        guard let e, [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp].contains(e.type) else { return 0 }
        return e.clickCount
    }
    /// 点了推文、网页卡片：打开原网页；双击的第二下改成回复（和双击消息别处一样）
    func openCard(_ url: URL, _ onDouble: () -> Void) { if Self.clicks(NSApp.currentEvent) == 2 { onDouble() } else { openExternal(url) } }
    /// 用浏览器打开一个地址。双击只打开一次；截图检查时不真的打开
    public func openExternal(_ url: URL) { if Self.clicks(NSApp.currentEvent) >= 2 { return }; if probing { toast("打开链接：\(url.host ?? "")（截图检查中，不真的打开）") } else { NSWorkspace.shared.open(url) } }
    /// 打开一个会话并回到聊天页
    public func open(_ chat: String) { ui.tab = .chats; ui.closePages(); ui.stopSelecting(); ui.chatSearch = nil; ui.jump = nil; Task { await store.open(chat) } }
    /// 跳到某条消息：不在手里先往上取。跳不了的（本机删了、撤回了、太早）说一句，不会点了没反应
    public func jump(to seq: Int, in chat: String) {
        // 本机删掉的那条列表里没有：不用换会话、不用去取
        guard !local.isHidden(chat, seq) else { toast("这条消息已在本机删除，看不到了"); return }
        Task {
            // 换到别的群：多选和群内搜索是上一个群的，不带过去（和 open 一致），否则残留的搜索会把跳转抢走
            if store.selected != chat { ui.stopSelecting(); ui.chatSearch = nil; await store.open(chat) }
            guard await store.ensureLoaded(seq: seq, in: chat) else { toast("这条消息太早了，没有取到"); return }
            // 撤回的只剩一行「撤回了一条消息」，没有原来那一行可跳
            if store.conversations[chat]?.messages.first(where: { $0.seq == seq })?.recalled == true { toast("这条消息已被撤回"); return }
            jumps += 1
            // 被刷屏折叠收起来的没有自己那一行：跳到同一段话还画着的那一条
            let j = Jump(chat: chat, seq: RowGroups.shared.shown(seq, chat: chat, app: self), tick: jumps)
            ui.jump = j
            // 跳转是一次性的：过一会儿清掉，之后重建聊天区（换页回来、换主色）不会又跳回这一条
            try? await Task.sleep(for: .seconds(2))
            if ui.jump == j { ui.jump = nil }
        }
    }
    /// 显示名：备注 > 昵称 > 账号
    public func name(of uid: String, fallback: String = "") -> String {
        let nick = store.people[uid]?.name ?? ""
        return local.name(uid, nick.isEmpty ? (fallback.isEmpty ? uid : fallback) : nick)
    }
}
