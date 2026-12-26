import Foundation
import Observation

public struct Conversation: Equatable {
    public var messages: [ChatMessage] = []
    public var hasOlder = false
    public var outgoing: [Outgoing] = []
    public var error: String?
    public var loaded = false
    public var loadingOlder = false
    /// 未读分界线：进群那一刻算一次，看着的时候新来的不算
    public var unreadAfter: Int?
    public var unreadUpTo = 0
    public var lastNewAt = Date()
    /// 现在摆着的是很早以前单独取来的一段，不是最新的（见 HistoryJump）。这时不轮询、不算看过；最新的那些收在 kept 里
    public internal(set) var aside = false
    struct Kept: Equatable { var messages: [ChatMessage], hasOlder: Bool }
    var kept: Kept?
    /// 手里最新的那些：正看着很早以前的一段时是收起来的那份。列表里那一行的状态、@、预览都看它
    public var newest: [ChatMessage] { aside ? kept?.messages ?? [] : messages }
    /// 手里全部的消息，旧到新：搜索、资料页的图片和文件用。看着很早以前的一段时，收起来的最新那些也算
    public var held: [ChatMessage] { guard aside, let kept else { return messages }; let end = messages.last?.seq ?? 0; return messages + kept.messages.filter { $0.seq > end } }
    public init() {}
}

public struct MemberList: Equatable {
    public var items: [Member] = []
    public var hasMore = false, page = 0, loading = false, loaded = false
    /// 第一页什么时候取的
    public var at = Date.distantPast
    /// 取过几次（成没成都算）：列表最底下「正在取」那一行靠它换 id，换了才会再触发
    public var turn = 0
    public var error: String?
    public init() {}
}

/// 见过的人：消息里出现过的、成员列表里取到的。通讯录和个人资料用（接口没有「好友」）
public struct Person: Identifiable, Equatable, Sendable {
    public var id: String, name: String, avatarURL: String
    /// 群 ID → 在那个群里的角色
    public var roles: [String: String]
    public var lastSeenAt: Int
    public init(id: String, name: String, avatarURL: String, roles: [String: String], lastSeenAt: Int) { self.id = id; self.name = name; self.avatarURL = avatarURL; self.roles = roles; self.lastSeenAt = lastSeenAt }
}

@MainActor @Observable public final class ChatStore {
    public enum Phase: Equatable { case checking, loggedOut(String?), notice(title: String, detail: String), ready }
    public private(set) var phase: Phase = .checking
    public internal(set) var groups: [ChatGroup] = []
    public internal(set) var conversations: [String: Conversation] = [:]
    /// 看历史时正在往后取（见 HistoryJump）
    @ObservationIgnored var fetchingNewer = false
    public private(set) var selected: String? { didSet { if selected != oldValue { syncListDrafts(); draftBox?.flush() } } }
    public private(set) var me = ""
    public private(set) var myName = ""
    /// 电脑有没有网（见 LinkWatch）
    @ObservationIgnored public let link: LinkWatch
    /// 有网，但服务器连着 3 次没取到
    private var refused = false
    /// 网回来了，断着时漏下的还没补完
    private var catching = false
    public enum LinkState: Equatable, Sendable { case fine, waiting, connecting, updating }
    /// 顶栏第二行、左下角的小圆钮都看这一个：等网络、连不上服务器、正在补
    public var linkState: LinkState { link.down ? .waiting : refused ? .connecting : catching ? .updating : .fine }
    public var disconnected: Bool { link.down || refused }
    /// 手里有登录信息、正拿着它进去。钥匙串还没读到时是假的：没登录的人不该看到主界面的架子
    public private(set) var known = false
    /// 停在「没有连上」那一页
    private var shutOut = false
    /// 停在那一页是因为电脑没网：网一回来自己进去
    public var waitsLink: Bool { shutOut && !link.online }
    /// 连上了（网回来了、服务器又通了）：没取到的图可以再取了
    @ObservationIgnored public var onBack: (() -> Void)?
    public internal(set) var members: [String: MemberList] = [:]
    public private(set) var people: [String: Person] = [:]
    public private(set) var imageMax = 368_640
    /// 群管理（撤回别人的消息、禁言、解除禁言）：服务端开着没有；谁正被禁言，键是「群|人」。见 Govern.swift
    public private(set) var govern = false
    public internal(set) var silences: [String: SilenceNote] = [:]
    @ObservationIgnored var governing = Set<String>()
    @ObservationIgnored var governIDs: [String: (what: String, id: String, at: Date)] = [:]
    /// 没有最终结果时隔几秒再问
    @ObservationIgnored public var governWait: Double = 2
    public private(set) var readSeq: [String: Int] = [:] { didSet { for (id, n) in readSeq where oldValue[id] != n { keep(id) } } }
    /// 看到哪一条记在本机，重启后接着算（见 ReadBook）。空的 = 只放内存
    @ObservationIgnored public var readBook: ReadBook?
    /// 没发出去的草稿记在本机，重启后还在（见 DraftBox）。空的 = 只放内存
    @ObservationIgnored public var draftBox: DraftBox? { didSet { draftBox?.source = { [weak self] in self?.draftPage ?? ("", [:]) } } }
    /// 每条草稿里 @ 过谁。名单由界面管（见 MentionBook），这里只跟着草稿一起记到本机、重启后还回去
    @ObservationIgnored public var draftMentions: [String: DraftBox.Mentions] = [:] { didSet { draftBox?.touch() } }
    /// 一条消息真的发出去了（服务器收下了）。发送成功的提示音听这个
    @ObservationIgnored public var onSent: (() -> Void)?
    /// 我发的图回到群里了，而且序号对得上：要赶在界面换行之前告诉它，手里的图直接给正式那一条用，不重新下载
    @ObservationIgnored public var onLanded: ((Outgoing, ChatMessage) -> Void)?
    /// 没看过的 @：会话 → 序号，从早到晚（见 UnseenMentions）
    public internal(set) var mentions: [String: [Int]] = [:] { didSet { for id in Set(mentions.keys).union(oldValue.keys) where mentions[id] != oldValue[id] { keep(id) } } }
    @ObservationIgnored var book = UnseenMentions()
    /// 哪个会话的消息列表正摆在屏幕上：由聊天区写。它会报告看见了哪些消息
    @ObservationIgnored public var listShown: String?
    /// 已经在分界线处停过的：会话 → 那条分界线。换页再回来（列表重建）不再停一次
    @ObservationIgnored public private(set) var lineUsed: [String: Int] = [:]
    /// 没看完就离开的：会话 → 还没看到的第一条。打开时整个会话已经记成已读了，这些得单独记着，回来从它接着看。
    /// 只放内存。留到全看到了、或者下一次离开时再改写：回来了不等于看到了
    @ObservationIgnored private var unseen: [String: Int] = [:]
    /// 消息列表正摆着的那个会话，现在还没看到的从哪条开始。比 unseen 新：滚着看的时候一直在变
    @ObservationIgnored private var looking: (id: String, from: Int?)?
    /// 未读比取到的一页还多：更早、还没取到的那些从哪条开始。只影响重启后算几条未读。看到最底下、或者标为已读才去掉：往上取到了不等于看到了
    @ObservationIgnored private var gap: [String: Int] = [:]
    /// 告诉过服务器读到第几条。和「本机看到哪」分开：平时只读、后来才打开「同步已读」的，本机早就看过了，服务器还不知道
    public private(set) var told: [String: Int] = [:]
    /// 手动标为已读时到了第几条：那之前的，离开时不再记成没看到
    public private(set) var forgotten: [String: Int] = [:]
    public var search = ""
    public var drafts: [String: String] = [:] { didSet { syncListDrafts(); draftBox?.touch() } }
    /// 会话列表上显示的草稿：不含正开着的那个会话（那一行本来就不显示草稿）。列表读 drafts 的话，每敲一个字整列都要重算
    public private(set) var listDrafts: [String: String] = [:]
    private func syncListDrafts() { let x = drafts.filter { $0.key != selected && !$0.value.isEmpty }; if x != listDrafts { listDrafts = x } }
    public var quotes: [String: Quote] = [:] { didSet { draftBox?.touch() } }
    private var draftPage: (me: String, drafts: [String: DraftBox.Draft]) {
        var all: [String: DraftBox.Draft] = [:]
        for (id, t) in drafts where !t.isEmpty { all[id, default: .init()].text = t }
        for (id, q) in quotes where !q.recalled { all[id, default: .init()].quote = .init(seq: q.seq, name: q.name, summary: q.summary) }
        for (id, m) in draftMentions where !m.isEmpty && all[id]?.text.isEmpty == false { all[id]!.mentions = m }
        return (me, all)
    }
    /// 上次没发出去的还给输入框。手里已经有的（登录过期前后重进）不动
    private func restoreDrafts() {
        draftBox?.belongs(to: me)
        guard let old = draftBox?.drafts(me), !old.isEmpty else { return }
        var texts = drafts, quoted = quotes, at = draftMentions
        for (id, d) in old where texts[id]?.isEmpty != false && quoted[id] == nil {
            if !d.text.isEmpty { texts[id] = d.text }
            if let q = d.quote { quoted[id] = Quote(seq: q.seq, name: q.name, summary: q.summary) }
            if let m = d.mentions { at[id] = m }
        }
        draftMentions = at; drafts = texts; quotes = quoted
    }
    /// 一次性提示
    public var toast: String?
    /// 连正式站时默认只读。两个开关由设置页控制、由用户自己打开；本机演示数据不受限
    public var allowSend = false
    public var allowRead = false
    public var canWrite: Bool { api.base.isLocal || allowSend }
    public var canMarkRead: Bool { api.base.isLocal || allowRead }

    @ObservationIgnored public let api: ChatAPI
    @ObservationIgnored private let vault: SessionVault
    @ObservationIgnored private var hosts: [String] = []
    @ObservationIgnored private var loops: [Task<Void, Never>] = []
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var polling = Set<String>()
    /// 回到前台：在后台期间取到的消息这时才算看过，先补记一次（poll 没有新内容时走不到 noteRead），再取新的
    @ObservationIgnored public var window: PollPace.Window = .active { didSet { if window == .active, oldValue != .active { Task { mend(); if let id = selected { await noteRead(id) }; await poll(); await refreshGroups() } } else if window == .visible, oldValue == .hidden { mend() } } }
    /// 发完以后隔多久各补取一次（秒）：镜像回来要一点时间
    @ObservationIgnored public var afterSend: [Double] = [0.6, 0.9, 1.5]

    public init(api: ChatAPI, vault: SessionVault, canWrite: Bool? = nil, link: LinkWatch? = nil) {
        self.api = api; self.vault = vault; self.link = link ?? LinkWatch(); if let canWrite { allowSend = canWrite; allowRead = canWrite }
        self.link.back = { [weak self] in self?.linked($0) }
    }

    // ---- 断网、网回来 ----
    /// 两次补取之间至少隔多久（秒）。信号不好时网几秒钟断一次、好一次，每次都马上补的话，比平时取得还勤，服务端有限额
    @ObservationIgnored var calm = 15.0
    @ObservationIgnored private var missed = false
    @ObservationIgnored private var caughtAt: Date?
    @ObservationIgnored private var later: Task<Void, Never>?
    @ObservationIgnored private var naps = Naps()
    /// 正看着的会话还没取到，或者没取成
    private var broken: Bool { guard phase == .ready, let id = selected else { return false }; let c = conversations[id]; return c?.error != nil || c?.loaded != true && loading[id] == nil }
    /// 正看着的会话没取成：再取一次。轮询不碰没取成的会话，只有这里会自己再来
    private func mend() { if broken, window != .hidden, let id = selected, loading[id] == nil { Task { await loadLatest(id) } } }
    /// 真的取到东西了：断线的说法都收掉，欠着的图这时才去补（网刚回来那一下，代理往往还没通，补了也白补）
    private func through() {
        failures = 0; link.proved(); if catching { catching = false }
        let was = refused; if was { refused = false }
        if was || owesImages { owesImages = false; onBack?() }
    }
    /// 网回来了，图还没补
    @ObservationIgnored private var owesImages = false
    /// 补的那一次没成：不等数满三次，马上照实说还没连上
    private func fellShort() { if catching { catching = false; if !refused { refused = true } } }
    /// 补的那一次没成，隔多久（秒）再试。网回来以后代理、VPN 常要晚几秒才通。只在网刚回来以后用，次数有限
    @ObservationIgnored var steps = [5.0, 15, 30]
    @ObservationIgnored private var chase: Task<Void, Never>?
    private func linked(_ was: Bool) {
        // 断了一下、什么都没耽误：照平常的节奏走，不多取
        missed = missed || was || failures > 0 || shutOut || broken
        let bad = was || refused; failures = 0; if refused { refused = false }
        // 正在进去：这一次没成的话，enter 自己会再来一次
        guard missed, phase != .checking else { return }
        owesImages = true; if bad, phase == .ready { catching = true }
        later?.cancel(); later = nil
        let rest = caughtAt.map { calm - Date().timeIntervalSince($0) } ?? 0
        if rest <= 0 { catchUp() } else { later = Task { [weak self] in try? await Task.sleep(for: .seconds(rest)); if !Task.isCancelled, let self, self.link.online { self.catchUp() } } }
    }
    /// 补一次：没进来的进来；进来了的，叫醒两个循环，各取一次。后台时照样不取消息
    private func catchUp() {
        // 正在进去：不掐断它。没成的话，原来那一串会接着试
        guard phase != .checking else { return }
        missed = false; caughtAt = Date(); chase?.cancel()
        if !shutOut { naps.wake(); guard broken else { return } }
        chase = Task { [weak self] in
            var waits = self?.steps ?? []
            while let self, !Task.isCancelled, self.link.online, self.shutOut || self.broken {
                if self.shutOut { await self.enterAgain() } else if self.window != .hidden, let id = self.selected { await self.loadLatest(id); if self.broken { self.fellShort() } }
                guard !waits.isEmpty else { return }
                try? await Task.sleep(for: .seconds(waits.removeFirst()))
            }
        }
    }
    /// 轮询取得动消息：不在后台、开着会话、那个会话取到过
    private var polls: Bool { guard window != .hidden, let c = selected.flatMap({ conversations[$0] }) else { return false }; return c.loaded && !c.aside && c.error == nil }

    // ---- 登录 ----
    public func start() async {
        known = false; shutOut = false
        switch vault.read() {
        case let .token(t): vaultShut = false; known = true; api.setToken(t); await enter()
        case .none: vaultShut = false; phase = .loggedOut(nil)
        case let .blocked(locked):
            vaultShut = true; resumes = locked
            phase = .notice(title: "还没读到登录信息", detail: "登录还在，只是系统钥匙串没有放行。" + (locked ? "电脑解锁后会自己接着登录" : "点「再试一次」") + "，系统问起时输入电脑的登录密码，选「始终允许」。")
        }
    }
    /// 钥匙串没让读，停在说明页上。resumes：是因为锁着屏，解锁后自己再读一次就行
    @ObservationIgnored private var vaultShut = false
    @ObservationIgnored private var resumes = false
    /// 电脑解锁了、窗口回到前面：因为锁屏没读到登录信息的，这时再读一次。问过没放行的不反复弹
    public func resume() async { guard vaultShut, resumes else { return }; resumes = false; phase = .checking; await start() }
    public func signedIn(token: String) async { vault.save(token); api.setToken(token); vaultShut = false; known = true; draftBox?.belongs(to: ""); phase = .checking; await enter() }
    public func signOut() async {
        // 先记下是谁：等服务器回话的工夫里，轮询可能先收到「登录过期」把账号清掉，那时再问就不知道该删谁的草稿了。
        // 停在「没有连上」那一页时这里是空的：由 DraftBox 照上次进来的那个账号删
        let who = me
        await api.logout(); draftBox?.forget(who); drop(reason: nil)
    }
    /// 换数据源时停掉轮询（不动服务器上的会话）。网回来了也不再管
    public func stop() { halt(); later?.cancel(); later = nil; chase?.cancel(); chase = nil; link.back = { _ in } }
    private func halt() { loops.forEach { $0.cancel() }; loops = []; warming?.cancel(); warming = nil }

    /// 进来以后先打开哪个会话（上次停在的那个）。没有、或者已经不在群列表里，就打开最上面的
    @ObservationIgnored public var startWith: String?
    private func enter() async {
        let turn = link.turn, mine = login; shutOut = false
        do {
            // 群列表、上次那个会话的消息、自己的名字一起去取：排着队取的话，刚打开要等三个来回才看得到消息
            let last = startWith
            async let head = firstPage(last)
            async let name = try? api.displayName()
            let p = try await api.groups()
            guard mine == login else { return }
            guard p.connected else { phase = .notice(title: "群聊接口未接入", detail: "服务器配好群聊接口后，这里显示所在的群"); return }
            guard p.mapped else { phase = .notice(title: "你的账号还没有对应的 App 账号", detail: "请找管理员把后台账号和 App 账号对应起来"); return }
            recall(p)
            apply(p); restoreDrafts(); phase = .ready
            startLoops()
            if let g = last.flatMap({ group($0) }) {
                // 未读数要在选中之前算：选中以后就按「正在看」算成 0 了
                let waiting = unread(g); selected = g.id
                var fresh = false
                if let page = await head, mine == login, conversations[g.id]?.loaded != true {
                    adopt(page, in: g.id)
                    // 两个请求同时发的：消息这页可能比群列表早一步，缺了最新的就照常再取一次
                    fresh = (page.messages.last?.seq ?? 0) >= g.lastSeq
                }
                if mine == login, selected == g.id { await show(g.id, waiting: waiting, fresh: fresh) }
            } else if let id = visibleGroups.first?.id { await open(id) }
            let called = await name ?? ""
            guard mine == login, phase == .ready else { return }
            if !called.isEmpty { myName = called }
            warmUp()
        } catch ChatError.unauthorized { drop(reason: "登录已失效，请重新登录") }
        catch {
            // 这一次被人换掉了（退出了登录、又点了一次）：不能再把页面改回「没有连上」
            guard mine == login, !Task.isCancelled else { return }
            shutOut = true; phase = .notice(title: "没有连上", detail: (error as? ChatError)?.text ?? "")
            // 就在取的这一会儿里网又有了：那一下没人接着，这里补上
            if link.turn != turn, link.online { linked(false) }
        }
    }
    private func firstPage(_ id: String?) async -> MessagePage? { guard let id else { return nil }; return try? await api.messages(id, .latest(limit: Self.page)) }
    public func retryEnter() async { later?.cancel(); later = nil; chase?.cancel(); chase = nil; await enterAgain() }
    private func enterAgain() async { phase = .checking; if vaultShut { await start() } else { await enter() } }

    /// 退出、过期、停用：会话和手里的消息都清掉
    func drop(reason: String?) {
        // 登录过期不是自己要退的：没写完的草稿先存好，再登录还在
        draftBox?.flush()
        // 还在路上的结果是上一个账号的，回来了也不要
        // 账号先清：后面清掉的是手里的，不能当成「都看完了」记进本机
        me = ""; looking = nil; gap = [:]; told = [:]
        halt(); later?.cancel(); later = nil; chase?.cancel(); chase = nil; owesImages = false; claimed = [:]; missed = false; catching = false; known = false; shutOut = false; login += 1; loading = [:]; warmed = [:]; owed = nil; book = UnseenMentions(); mentions = [:]; listShown = nil; lineUsed = [:]; unseen = [:]; forgotten = [:]; away = nil
        vault.clear(); api.setToken(nil)
        groups = []; conversations = [:]; selected = nil; myName = ""; drafts = [:]; quotes = [:]; draftMentions = [:]; readSeq = [:]; failures = 0; refused = false; search = ""; members = [:]; people = [:]
        govern = false; silences = [:]; governIDs = [:]
        phase = .loggedOut(reason)
    }

    // ---- 群列表 ----
    public var visibleGroups: [ChatGroup] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        return groups.filter { q.isEmpty || $0.name.lowercased().contains(q) }
    }
    public var unreadGroups: Int { groups.filter { unread($0) > 0 }.count }
    public func unread(_ g: ChatGroup) -> Int {
        // 开着的群只有真的在看（应用在前台、停在聊天页）才不算未读：没在看时来的新消息照样亮角标
        if g.id == selected, viewing, !covered, window == .active { return 0 }
        // 没开「同步已读」时服务器的未读数是累计的：本机看过的那部分要扣掉
        guard let read = readSeq[g.id], g.lastSeq > 0 else { return g.unread }
        return g.lastSeq <= read ? 0 : min(g.unread, g.lastSeq - read)
    }
    public func group(_ id: String?) -> ChatGroup? { groups.first { $0.id == id } }
    private func apply(_ p: GroupPage) { me = p.me; hosts = p.mediaHosts; imageMax = p.imageMax; if govern != p.govern { govern = p.govern }; arrange(p.groups) }
    /// 正在看的群来了新消息：左边的最新一条和排序跟着变，不等 30 秒后的群列表
    private func noteLatest(_ id: String) {
        guard let i = groups.firstIndex(where: { $0.id == id }), let m = conversations[id]?.messages.last(where: { !$0.hidden }), m.seq > groups[i].lastSeq else { return }
        var l = groups
        l[i].lastSeq = m.seq; l[i].lastMessageAt = max(l[i].lastMessageAt, m.sentAt); l[i].lastText = line(of: m)
        arrange(l)
    }
    private func line(of m: ChatMessage) -> String {
        let what = m.summary.replacingOccurrences(of: "\n", with: " ")
        return m.senderID == "administrator" ? what : "\(m.senderID == me ? "我" : m.name)：\(what)"
    }
    /// 群列表自带的摘要有的只写「[消息]」（用户自己添加的表情就是这样）：手里已经有这一条时，换成自己认出来的
    private func clearer(_ g: ChatGroup) -> ChatGroup {
        guard g.lastText.hasSuffix("[消息]"), let m = conversations[g.id]?.messages.last(where: { $0.seq == g.lastSeq }), !m.hidden else { return g }
        var g = g; g.lastText = line(of: m); return g
    }
    private func arrange(_ list: [ChatGroup]) {
        let sorted = list.map(clearer).enumerated().sorted { ($1.element.lastMessageAt, $0.offset) < ($0.element.lastMessageAt, $1.offset) }.map(\.element)
        if sorted != groups { groups = sorted }
    }
    public func refreshGroups() async {
        guard phase == .ready else { return }
        // 轮询跑得动时由它说了算：群列表通、消息不通的话，两边一起管，顶栏会来回跳
        do { apply(try await api.groups()); if phase == .ready { if !polls { through() }; mend(); warmUp() } } catch ChatError.unauthorized { drop(reason: "登录已失效，请重新登录") } catch { if !polls { fellShort() } }
    }
    /// 标成看过。没开「同步已读」时只在这台电脑上算，不告诉服务器
    public func markRead(_ id: String) async {
        clearMentions(id)
        guard let g = group(id) else { return }
        let new = g.lastSeq > (readSeq[id] ?? 0)
        if new { readSeq[id] = g.lastSeq }
        if new || owes(g) { await tell(id, g.lastSeq) }
    }
    /// 本机看过了、服务器还当没读：打开「同步已读」之前看的，或者上次没发成功
    public func owes(_ g: ChatGroup) -> Bool { canMarkRead && g.unread > 0 && g.lastSeq > (told[g.id] ?? 0) }
    private func tell(_ id: String, _ seq: Int) async {
        let before = told[id]
        guard canMarkRead, seq > (before ?? 0) else { return }
        // 先记上再发：同一条不会因为几处同时走到这里而发几遍。没发成功就退回去，下次再补
        told[id] = seq
        do { try await api.markRead(id, seq: seq) } catch { if told[id] == seq { told[id] = before } }
    }
    /// 没看到的不再追着提示（不碰已读）
    func forget(_ id: String) {
        unseen[id] = nil; gap[id] = nil
        // 消息还没取到、分界线还欠着：说了都看过，就不用再画了
        if owed?.id == id { owed = nil }
        let to = max(group(id)?.lastSeq ?? 0, conversations[id]?.messages.last?.seq ?? 0)
        if forgotten[id] != to { forgotten[id] = to }
        keep(id)
    }
    public func markAllRead() async { book.clearAll(); shareMentions(); for g in groups { forget(g.id) }; for g in groups where g.lastSeq > (readSeq[g.id] ?? 0) || unread(g) > 0 || owes(g) { await markRead(g.id) } }

    // ---- 打开、轮询、往上翻 ----
    public func open(_ id: String) async {
        guard let g = group(id) else { return }
        await show(id, waiting: unread(g), fresh: false)
    }
    /// waiting：打开时有几条未读。fresh：手里的这页刚取来，不用马上再取一次
    private func show(_ id: String, waiting: Int, fresh: Bool) async {
        backToNewest(id); selected = id
        if away != id { away = nil }
        lineUsed[id] = nil
        // 上次的未读线不要了；上次没看完的，画在还没看到的那条上面。
        // 真的变了才写：按下标写字典不管变没变都会通知，读它的界面（会话列表、分组栏、聊天区）会白白全部重算
        if var c = conversations[id] {
            let had = c.unreadAfter; c.unreadAfter = nil
            if let from = unseen[id] { mark(&c, id, from: from) }
            if c.unreadAfter != had { conversations[id] = c }
        }
        let upTo = group(id)?.lastSeq ?? 0
        owed = waiting > 0 ? (id, waiting, upTo, readSeq[id] ?? 0) : nil
        if waiting == 0 { book.upToDate(id, max(upTo, conversations[id]?.messages.last?.seq ?? 0)) }
        var toMark: Int?
        if conversations[id]?.loaded == true {
            // 未读的都已经在手里：分界线和内容一起出来，也马上算看过（等请求回来再算的话，中途切走，看过的又会亮起未读）
            if (conversations[id]?.messages.last?.seq ?? 0) >= upTo { settleLine(id); toMark = seen(id) }
            // 正好在后台更新这一页：等它放好再接着取
            if let t = loading[id] { await t.value }
            if !fresh { await poll() }
        } else { await loadLatest(id) }
        if let toMark { await tell(id, toMark) }
        guard selected == id, conversations[id]?.loaded == true else { return }
        await noteRead(id)
    }
    /// 还没画上的「以下是新消息」：哪个会话、打开时有几条未读、当时群列表里最新一条的序号。
    /// read：打开那一刻本机看到哪了。手里缺最新几条时先欠着，取到以后和消息一起放进去；画上之前不算看过
    @ObservationIgnored private var owed: (id: String, count: Int, upTo: Int, read: Int)?
    /// 从打开时的最新一条往回数 n 条别人发的；手里不够就从最早一条算
    private func line(_ c: inout Conversation, _ id: String) {
        guard let o = owed, o.id == id else { return }
        owed = nil
        book.opened(id, c.messages, count: o.count, upTo: o.upTo, me: me, hold: held(id)); shareMentions()
        // 未读数是按序号差算的，会把自己发的也数进去：不往回越过本机看到的地方
        if let top = c.messages.first?.seq, c.hasOlder {
            let from = o.read > 0 ? o.read + 1 : o.upTo - o.count + 1
            if from < top { gap[id] = from }
        }
        guard let first = c.messages.filter({ $0.senderID != me && !$0.hidden && $0.seq > o.read && (o.upTo == 0 || $0.seq <= o.upTo) }).suffix(o.count).first else { return }
        mark(&c, id, from: first.seq)
    }
    /// 正看着的会话消息变了：新来的里面有没有 @ 我的，记着的有没有被撤回
    private func noteMentions(_ id: String, _ ms: [ChatMessage]) {
        // 别的会话在后台先取的不算：点进去时按那时的未读数来
        if id == selected { book.grew(id, ms, me: me, hold: held(id)) }
        book.drop(recalledIn: ms, id); shareMentions()
    }
    private func settleLine(_ id: String) { if owed?.id == id, var c = conversations[id] { line(&c, id); conversations[id] = c } }

    /// 聊天区离开了这个会话（换会话、换页）。unseenFrom：还没看到的新消息从哪条开始，都看完了就是空
    public func left(_ id: String, unseenFrom seq: Int?) {
        if looking?.id == id { looking = nil }
        backToNewest(id)
        // 已经退出登录、手里清空了：晚到的这一句不能记到下一个账号头上
        guard conversations[id] != nil else { return }
        defer { keep(id) }
        lineUsed[id] = conversations[id]?.unreadAfter
        unseen[id] = seq.map { max($0, (forgotten[id] ?? 0) + 1) }
    }
    /// 分界线画在第 from 条起、第一条别人发的上面，没有就不画。已经画着、还没停过的那条更早就不动它
    private func mark(_ c: inout Conversation, _ id: String, from: Int) {
        guard let first = c.messages.reversed().prefix(while: { $0.seq >= from }).last(where: { $0.senderID != me && !$0.hidden }) else { return }
        let old = lineUsed[id] == c.unreadAfter ? nil : c.unreadAfter
        lineUsed[id] = nil
        c.unreadAfter = min(old ?? .max, first.seq - 1); c.unreadUpTo = c.messages.last?.seq ?? 0
        // 列表还没摆出来就换走、或者就退出了：这些也没看到
        unseen[id] = min(unseen[id] ?? .max, first.seq)
        if let l = looking, l.id == id { looking = (id, min(l.from ?? .max, first.seq)) }
    }
    /// 换到通讯录、设置页时开着的会话。这期间又打开了别的，就由 show 去画分界线
    @ObservationIgnored private var away: String?
    /// 又回到聊天页：离开前没看到的、离开期间来的，和重新打开一样从分界线接着看。要赶在标成已读之前算
    private func comeBack(_ id: String) {
        let new = away == id ? readSeq[id].map { $0 + 1 } : nil; away = nil
        guard let from = [unseen[id], new].compactMap({ $0 }).min(), var c = conversations[id], c.loaded else { return }
        let had = c.unreadAfter, used = lineUsed[id]
        mark(&c, id, from: from)
        guard c.unreadAfter != had || lineUsed[id] != used else { return }
        // 记下来：可能马上又换到别的会话，这个列表还没摆出来
        unseen[id] = min(from, unseen[id] ?? .max); conversations[id] = c
    }
    /// 有的群，群列表说的最新一条在消息接口里取不到，或者整个群取回来是空的：看到最底下了未读也不会清。
    /// 隔了几秒再取还是没有更新的，就当看到那一条了。不能凭一次就算：消息可能只是比群列表慢一拍
    private func settleEnd(_ id: String, _ upTo: Int) {
        guard let c = conversations[id], id == selected, window == .active, viewing, !covered, upTo > max(readSeq[id] ?? 0, c.messages.last?.seq ?? 0),
              c.messages.isEmpty || (looking?.id == id && looking?.from == nil) else { stuck = nil; return }
        if let s = stuck, s.id == id, s.upTo == upTo { if Date().timeIntervalSince(s.since) >= endWait { stuck = nil; readSeq[id] = upTo } } else { stuck = (id, upTo, Date()) }
    }
    @ObservationIgnored private var stuck: (id: String, upTo: Int, since: Date)?
    @ObservationIgnored var endWait: Double = 5
    /// 开着的这个会话全看到了：上次离开时记的那条不再作数，之后又来新的就从新的那条算
    public func caughtUp(_ id: String) { if unseen[id] != nil || gap[id] != nil { unseen[id] = nil; gap[id] = nil; keep(id) } }
    /// 正摆着的消息列表报告：还没看到的从哪条开始，都看到了就是空。随时可能退出应用，所以不等离开会话才记
    public func watch(_ id: String, unseenFrom seq: Int?) {
        if let l = looking, l.id == id, l.from == seq { return }
        looking = (id, seq); keep(id)
    }

    // ---- 重启后接着看 ----
    private func keep(_ id: String) {
        // 分界线还没画上：现在说不准哪些没看到，记着的先不动
        guard let readBook, !me.isEmpty, owed?.id != id, let read = readSeq[id] else { return }
        // 刚重启、还没点进去时，手里的已读退到了没看到的那条前面：不能拿它当「读到这里为止」
        let seq = max(read, readBook.spots(me)[id]?.seq ?? 0)
        // 比已读还新的不用单独记：重启后本来就算未读
        let from = (looking?.id == id ? looking?.from : unseen[id]).map { max(min($0, gap[id] ?? $0), (forgotten[id] ?? 0) + 1) }.flatMap { $0 <= seq ? $0 : nil }
        readBook.note(me, id, .init(seq: seq, from: from, at: mentions[id]))
    }
    /// 上次看到哪了。不超过群列表里最新的一条：记着的比它还新（群重建过）时，不能把以后的新消息都当成看过。
    /// 没看完的从没看到的那条起照样算未读，列表上看得出来
    private func recall(_ p: GroupPage) {
        guard let old = readBook?.spots(p.me), !old.isEmpty else { return }
        me = p.me
        var read: [String: Int] = [:]
        for g in p.groups where g.lastSeq > 0 {
            guard let s = old[g.id] else { continue }
            let seq = min(s.seq, g.lastSeq), from = s.from.flatMap { $0 <= seq ? $0 : nil }
            let at = (s.at ?? []).filter { $0 <= seq }
            // 群重建过、序号变小了：记着的也压下来，不然每次重启都拿那个大的去比
            if seq != s.seq { readBook?.note(me, g.id, .init(seq: seq, from: from, at: at.isEmpty ? nil : at)) }
            unseen[g.id] = from; book.recall(g.id, at, seq)
            read[g.id] = from.map { $0 - 1 } ?? seq
        }
        shareMentions(); readSeq = read
    }

    /// 不看任何群（切到通讯录、设置时用不着调；窄窗口返回列表时用）
    public func close() { selected = nil }

    static let page = 50
    /// 正在取最新一页的会话。后台先取着的时候点进去，等的是同一次，不再发一遍
    @ObservationIgnored private var loading: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var warming: Task<Void, Never>?

    /// 第几次登录：换了账号就加一
    @ObservationIgnored private var login = 0

    private func adopt(_ p: MessagePage, in id: String) {
        backToNewest(id)
        var c = conversations[id] ?? Conversation()
        let first = !c.loaded
        if c.loaded, let last = c.messages.last?.seq, (p.messages.first?.seq ?? 0) <= last + 1 {
            // 和手里的接得上：合进去，往上翻出来的历史、已经撤回的都留着
            if case let .merged(list, _) = Sync.merge(c.messages, MessagePage(messages: p.messages, hasMore: false), query: .latest(limit: Self.page)) { c.messages = list }
        } else {
            // 开着的时候断了一大截：中间那段没取到，也没看过
            if c.loaded, let last = c.messages.last?.seq, let top = p.messages.first?.seq, top > last + 1 { gap[id] = min(gap[id] ?? .max, last + 1) }
            c.messages = p.messages; c.hasOlder = p.hasMore
        }
        c.error = nil; c.loaded = true; c.lastNewAt = Date()
        c.outgoing = settled(c.outgoing, c.messages, in: id)
        line(&c, id)
        // 上次退出前没看完的，服务器那边可能已经没有未读了（开着「同步已读」）：分界线照样画在没看到的那条上面
        if first, id == selected, c.unreadAfter == nil, let from = unseen[id] {
            if c.hasOlder, let top = c.messages.first?.seq, from < top { gap[id] = from }
            mark(&c, id, from: from)
        }
        noteMentions(id, c.messages)
        conversations[id] = c; note(p.messages, in: id); letGo(id)
    }
    public func loadLatest(_ id: String) async {
        if let t = loading[id] { await t.value; if conversations[id]?.loaded == true { return } }
        await fetchLatest(id, quiet: false)
    }
    /// quiet：后台先取的。取不到不留错误，点进去时照常再取一次。回取到没有
    @discardableResult private func fetchLatest(_ id: String, quiet: Bool) async -> Bool {
        let mine = login
        final class Box { var ok = false }
        let box = Box()
        let t = Task { [weak self] in
            guard let self else { return }
            do { let p = try await self.api.messages(id, .latest(limit: Self.page)); if self.login == mine { self.adopt(p, in: id); self.arrange(self.groups); box.ok = true; if !quiet { self.through() } } }
            catch _ where self.login != mine {}
            catch ChatError.unauthorized { self.drop(reason: "登录已失效，请重新登录") }
            catch { if !quiet { self.conversations[id, default: Conversation()].error = (error as? ChatError)?.text ?? "没有取到，请重试" } }
        }
        loading[id] = t; await t.value
        if loading[id] == t { loading[id] = nil }
        return box.ok
    }

    /// 一次最多先取几个会话；取不到的隔多久再试（秒）
    static let warmLimit = 20, retryAfter: TimeInterval = 300
    /// 后台取过的：当时群列表里最新一条的序号；没取到的记时间
    @ObservationIgnored private var warmed: [String: (seq: Int, failedAt: Date?)] = [:]
    private func needsWarm(_ id: String) -> Bool {
        guard id != selected, loading[id] == nil, let g = group(id), g.lastSeq > 0 else { return false }
        if let w = warmed[id] {
            if let f = w.failedAt { if Date().timeIntervalSince(f) < Self.retryAfter { return false } }
            // 群列表没有新消息就不重取：有的群取回来是空的，或者两边序号一直对不上，不能每次都去取
            else if w.seq == g.lastSeq { return false }
        }
        guard let c = conversations[id], c.loaded else { return true }
        // 取过的只有落下很多条时才重取：落得太多，点进去就接不上了
        return g.lastSeq - (c.messages.last?.seq ?? 0) >= Sync.overlap / 2
    }
    /// 后台先把别的会话最近一页取好，点进去马上有内容。只是取，不标已读。一个接一个取，不挤占正在看的那个
    func warmUp() {
        guard warming == nil, window != .hidden else { return }
        let ids = groups.filter { needsWarm($0.id) }.prefix(Self.warmLimit).map(\.id)
        guard !ids.isEmpty else { return }
        warming = Task { [weak self] in
            var misses = 0
            for id in ids {
                // 每取一个之前再看一眼：这期间可能已经点进去取过了
                guard let self, !Task.isCancelled else { return }
                guard self.needsWarm(id), let seq = self.group(id)?.lastSeq else { continue }
                let ok = await self.fetchLatest(id, quiet: true)
                if Task.isCancelled { return }
                self.warmed[id] = (seq, ok ? nil : Date())
                misses = ok ? 0 : misses + 1
                // 连着两个都取不到，多半是断网或服务器忙：先停手，等下次刷新群列表
                if misses >= 2 { break }
            }
            self?.warming = nil
        }
    }

    public func poll() async {
        guard phase == .ready, let id = selected, let c = conversations[id], c.loaded, !c.aside, c.error == nil, polling.insert(id).inserted else { return }
        defer { polling.remove(id) }
        let turn = link.turn, q = Sync.query(have: c.messages), upTo = group(id)?.lastSeq ?? 0
        do {
            let p = try await api.messages(id, q)
            through()
            guard var now = conversations[id], !now.aside else { return }
            switch Sync.merge(now.messages, p, query: q) {
            case .unchanged: settleLine(id); settleEnd(id, upTo); await noteRead(id); return
            case .gap: await loadLatest(id); toast = "离开期间新消息比较多，先取了最近的一页"
            case let .merged(list, added):
                now.messages = list
                if added > 0 { now.lastNewAt = Date() }
                now.outgoing = settled(now.outgoing, list, in: id)
                line(&now, id); noteMentions(id, now.messages)
                conversations[id] = now; note(p.messages, in: id); letGo(id)
                if added > 0 { noteLatest(id) }
            }
            await noteRead(id)
        } catch ChatError.unauthorized { drop(reason: "登录已失效，请重新登录") }
        catch is CancellationError {}
        // 断网之前就在路上的那次，不算补取没成
        catch { failures += 1; if turn == link.turn { fellShort() }; if failures >= 3, !refused { refused = true } }
    }

    public func loadOlder(_ gid: String? = nil) async {
        guard let id = gid ?? selected, let c = conversations[id], c.hasOlder, !c.loadingOlder, let first = c.messages.first?.seq else { return }
        conversations[id]?.loadingOlder = true
        defer { conversations[id]?.loadingOlder = false }
        do {
            let p = try await api.messages(id, .before(first))
            // 取的期间换成了最新一页：接不上，丢掉这次的结果
            guard var now = conversations[id], now.messages.first?.seq == first else { return }
            now.messages = p.messages.filter { $0.seq < first } + now.messages; now.hasOlder = p.hasMore
            conversations[id] = now; note(p.messages, in: id)
            book.older(id, p.messages.filter { $0.seq < first }, me: me); shareMentions()
        } catch ChatError.unauthorized { drop(reason: "登录已失效，请重新登录") }
        catch let e as ChatError { toast = e.text } catch {}
    }
    /// 跳到引用的原文、置顶的消息前用：不在手里就往上取，最多 12 页。回 false = 太早了没取到
    public func ensureLoaded(seq: Int, in id: String) async -> Bool {
        var pages = 0, waits = 0
        // 正看着很早以前的一段，要去的在它后面：先回到最新的那些
        if let c = conversations[id], c.aside, seq > (c.messages.last?.seq ?? 0) { backToNewest(id) }
        while pages < 12 {
            guard let c = conversations[id] else { return false }
            if c.messages.contains(where: { $0.seq == seq }) { return true }
            guard c.hasOlder, (c.messages.first?.seq ?? 0) > seq else { return false }
            // 别处正在往上取（滚到顶、搜索条、上一次跳转）：loadOlder 这时会直接返回，等它取完再看，不算进 12 页；最多等 10 秒左右
            if c.loadingOlder { waits += 1; guard waits <= 200, !Task.isCancelled else { return false }; try? await Task.sleep(for: .milliseconds(50)); continue }
            await loadOlder(id); pages += 1
        }
        return conversations[id]?.messages.contains { $0.seq == seq } ?? false
    }

    private func startLoops() {
        halt(); let naps = Naps(); self.naps = naps
        // 两个任务都只弱拿着 store：没人用了（没调 stop 就丢掉的）下一次醒来自己停，不一直取到进程结束
        loops = [
            Task { [weak self] in while !Task.isCancelled { guard let wait = self?.pace() else { return }; await naps.rest(0, wait.messages ?? 5); if Task.isCancelled { return }; if self?.pace().messages != nil { await self?.poll() } } },
            Task { [weak self] in while !Task.isCancelled { guard let wait = self?.pace() else { return }; await naps.rest(1, wait.groups); if Task.isCancelled { return }; await self?.refreshGroups() } },
        ]
    }
    private func pace() -> PollPace { PollPace.pace(window, quiet: Date().timeIntervalSince(selected.flatMap { conversations[$0]?.lastNewAt } ?? Date()), failures: failures) }

    /// 消息列表是不是真的在屏幕上（界面停在通讯录、设置页时为假）。为假时不把新消息算成看过
    @ObservationIgnored public var viewing = true { didSet {
        if !viewing, oldValue { away = selected }
        if viewing, !oldValue, let id = selected { comeBack(id); Task { await noteRead(id) } }
    } }
    /// 消息列表上面盖着整页（资料、聊天分组）或大图：看不见，这期间来的不算看过。
    /// 和 viewing 分开：列表没有拆掉，收起来不用重画分界线
    @ObservationIgnored public var covered = false { didSet { if !covered, oldValue, let id = selected { Task { await noteRead(id) } } } }
    private func noteRead(_ id: String) async { if let n = seen(id) { await tell(id, n) } }
    /// 真的在看的话，把手里最新一条记成看过，回要告诉服务器的序号；没在看、已经记过，回空
    private func seen(_ id: String) -> Int? {
        guard window == .active, viewing, !covered, id == selected, owed?.id != id, conversations[id]?.aside != true, let last = conversations[id]?.messages.last?.seq else { return nil }
        if last > (readSeq[id] ?? 0) { readSeq[id] = last; return last }
        return group(id).map(owes) == true ? last : nil
    }

    // ---- 人和成员 ----
    private func note(_ ms: [ChatMessage], in gid: String) {
        var p = people, changed = false
        for m in ms where !m.senderID.isEmpty && m.senderID != "administrator" {
            var x = p[m.senderID] ?? Person(id: m.senderID, name: "", avatarURL: "", roles: [:], lastSeenAt: 0); let before = x
            if !m.nickname.isEmpty { x.name = m.nickname }
            if !m.avatarURL.isEmpty { x.avatarURL = m.avatarURL }
            x.roles[gid] = m.role.isEmpty ? (x.roles[gid] ?? "Member") : m.role; x.lastSeenAt = max(x.lastSeenAt, m.sentAt)
            if x != before { p[m.senderID] = x; changed = true }
        }
        if changed { people = p }
    }
    private func note(_ ms: [Member], in gid: String) {
        var p = people
        for m in ms {
            var x = p[m.id] ?? Person(id: m.id, name: "", avatarURL: "", roles: [:], lastSeenAt: 0)
            if !m.nickname.isEmpty { x.name = m.nickname }
            if !m.avatarURL.isEmpty { x.avatarURL = m.avatarURL }
            x.roles[gid] = m.role; p[m.id] = x
        }
        if p != people { people = p }
    }
    /// 隔久了从头再取时，最多连着取几页；再往后的等滚到底再取
    static let refreshPages = 10
    /// 取群成员，一次一页（50 人）。more：接着取下一页。
    /// 开着群管理时，隔了 5 分钟再打开，把取过的几页重取一遍：谁被禁言会变。手里的先照样摆着，取回来一个个换
    public func loadMembers(_ gid: String, more: Bool = false) async {
        var l = members[gid] ?? MemberList()
        let again = !more && l.loaded && govern && Date().timeIntervalSince(l.at) > SilenceNote.fresh
        guard !l.loading, more ? l.hasMore : !l.loaded || again else { return }
        let old = l, who = me, began = Date(), first = again ? 1 : l.page + 1, last = again ? min(max(l.page, 1), Self.refreshPages) : first
        var got = Set<String>(), whole = false
        l.loading = true; members[gid] = l
        do {
            for page in first...last {
                let asked = Date(), r = try await api.members(gid, page: page)
                guard me == who else { return }
                let have = Dictionary(l.items.enumerated().map { ($1.id, $0) }) { a, _ in a }
                for m in r.members { got.insert(m.id); if let i = have[m.id] { l.items[i] = m } }
                l.items += r.members.filter { have[$0.id] == nil }
                l.hasMore = r.hasMore; l.page = page; l.loaded = true; l.error = nil
                if page == 1 { l.at = asked }
                note(r.members, in: gid); noteSilences(r.members, in: gid, asked: asked)
                members[gid] = l
                if !r.hasMore { break }
            }
            whole = true
        } catch ChatError.unauthorized { if me == who { drop(reason: "登录已失效，请重新登录") }; return }
        catch let e as ChatError { if !again { l.error = e.text } } catch {}
        guard me == who else { return }
        if again {
            // 这一趟没取到的人，5 分钟以前记的禁言不算数了：宁可不写，不能写错
            forgetSilences(l.items.map(\.id).filter { !got.contains($0) }, in: gid, before: began.addingTimeInterval(-SilenceNote.fresh))
            // 取到一半断了（切走了、断网）：下次打开从头再来
            if !whole { l.page = old.page; l.hasMore = old.hasMore; l.at = .distantPast }
        }
        l.loading = false; l.turn += 1; members[gid] = l
    }
    /// 测试用：当成很久以前取的
    func ageMembers(_ gid: String) { members[gid]?.at = .distantPast }
    /// 按昵称搜群成员（@ 人时用）。取不到回空
    public func searchMembers(_ gid: String, keyword: String) async -> [Member] {
        let who = me, asked = Date(), r = (try? await api.members(gid, keyword: keyword).members) ?? []
        if me == who { noteSilences(r, in: gid, asked: asked) }
        return r
    }

    // ---- 发送 ----
    public static let maxText = 1000
    /// 发当前群输入框里的内容
    public func send(at: [String] = [], atAll: Bool = false, mentions: DraftBox.Mentions? = nil) async {
        guard let id = selected, canWrite else { return }
        let text = (drafts[id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard text.unicodeScalars.count <= Self.maxText else { toast = "回复内容最多 \(Self.maxText) 个字"; return }
        // 同样的字还挂在下面没发成：重发那一条（同一个编号），不另起一条
        if let old = conversations[id]?.outgoing.first(where: { $0.image == nil && $0.text == text && $0.quote == quotes[id] && $0.state != .sent }) {
            drafts[id] = ""; quotes[id] = nil
            if old.state != .sending { await retry(old.id) }
            return
        }
        let q = quotes[id], who = me
        drafts[id] = ""; quotes[id] = nil; draftBox?.flush()
        if await post(text, to: id, quote: q, at: at, atAll: atAll) == .none { putBack(text, quote: q, mentions: mentions, to: id, of: who) }
    }
    /// 没发出去、会话里也没留下记录的话（见 SendResult.none）放回输入框，不能就这么没了。后来又写了别的就接在它前面。
    /// who：发的时候是哪个账号。登录已经过期的话记到那个账号的草稿里，再登录还在
    public func putBack(_ text: String, quote: Quote?, mentions: DraftBox.Mentions?, to id: String, of who: String) {
        guard !text.isEmpty, !who.isEmpty else { return }
        guard me == who else { draftBox?.putBack(text, quote: quote, mentions: mentions, to: id, of: who); return }
        let now = drafts[id] ?? ""
        drafts[id] = now.isEmpty ? text : text + "\n" + now
        if quotes[id] == nil { quotes[id] = quote }
        draftBox?.flush()
    }
    /// 一条发完是什么结果。none：没有留下记录，会话里看不到、也没法重发（只读、群不在手里、登录过期）；cancelled：没发出去就被人取消了，那一条已经拿掉
    public enum SendResult: Equatable, Sendable { case sent, failed, unsure, none, cancelled }
    /// 还没有结果的有几条：正在路上的，和一次发好几样时还没轮到的
    public var sending: Int { conversations.values.reduce(0) { $0 + $1.outgoing.count { $0.state == .sending } } }
    /// 往某个群发一段文字（转发、常用话术等）：不动输入框里的草稿。
    /// wait：发完以后还要等几秒补取消息，要不要等它。接着还要发下一条的不等
    @discardableResult public func post(_ text: String, to id: String, quote: Quote? = nil, at: [String] = [], atAll: Bool = false, wait: Bool = true) async -> SendResult {
        guard canWrite, group(id) != nil, !text.isEmpty else { return .none }
        backToNewest(id)
        var item = Outgoing(id: UUID().uuidString.lowercased(), text: text, quote: quote, state: .sending, at: Date(), after: reached(id))
        item.atIDs = at; item.atAll = atAll
        conversations[id, default: Conversation()].outgoing.append(item)
        return await deliver(item, in: id, wait: wait)
    }
    /// 发一张图片。data 要先压到 imageMax 以内
    @discardableResult public func sendImage(_ data: Data, to id: String, wait: Bool = true) async -> SendResult {
        guard canWrite, group(id) != nil else { return .none }
        backToNewest(id)
        guard data.count <= imageMax else { toast = "图片太大了，最多 \(imageMax / 1024) KB"; return .none }
        var item = Outgoing(id: UUID().uuidString.lowercased(), text: "", quote: nil, state: .sending, at: Date(), after: reached(id))
        item.image = data
        conversations[id, default: Conversation()].outgoing.append(item)
        return await deliver(item, in: id, wait: wait)
    }

    // ---- 一次发好几样 ----
    /// 一次点发送里的一样东西：一张图（还没压），或者跟在后面的一段字
    public enum Parcel { case image(Data), text(String, quote: Quote?, at: [String], atAll: Bool) }
    /// 先一起摆进会话，都标成还没轮到；真的发还是由 takeTurn 按顺序一条一条来，群里的先后才不会乱。
    /// 回各自的发送编号。空的 = 现在发不了，什么都没摆
    public func lineUp(_ list: [Parcel], to id: String) -> [String] {
        guard canWrite, group(id) != nil, !list.isEmpty else { return [] }
        backToNewest(id)
        let now = Date(), last = reached(id)
        let items = list.map { x -> Outgoing in
            var o = Outgoing(id: UUID().uuidString.lowercased(), text: "", quote: nil, state: .sending, at: now, after: last); o.waiting = true
            switch x { case let .image(d): o.image = d; case let .text(t, q, at, all): o.text = t; o.quote = q; o.atIDs = at; o.atAll = all }
            return o
        }
        conversations[id, default: Conversation()].outgoing += items
        return items.map(\.id)
    }
    /// 轮到这一条了，发出去。image：压好的图。一条只发得了一次：发过、取消了的不再发。
    /// 回 .none：没有发（只读、群不在手里、登录过期），那一条原样摆着，由排队的那一边用 withdraw 收回去
    public func takeTurn(_ itemID: String, image: Data? = nil, wait: Bool = true) async -> SendResult {
        if calledOff(itemID) { return .cancelled }
        guard canWrite, let id = home(of: itemID), group(id) != nil, var it = conversations[id]?.outgoing.first(where: { $0.id == itemID }), it.waiting, (it.image == nil) == (image == nil) else { return .none }
        // 从这一刻起才可能进群：摆着等的时候来的消息都不是它
        it.waiting = false; it.after = max(it.after, reached(id)); if let image { it.image = image }
        update(itemID, in: id) { $0 = it }
        guard (image?.count ?? 0) <= imageMax else { update(itemID, in: id) { $0.state = .failed("图片太大了，最多 \(imageMax / 1024) KB") }; return .failed }
        return await deliver(it, in: id, wait: wait)
    }
    /// 把还没轮到的收回来（要放回输入框）。已经在发的、发完的不动
    public func withdraw(_ ids: [String]) { for x in ids { if let id = home(of: x) { conversations[id]?.outgoing.removeAll { $0.id == x && $0.waiting } } } }
    /// 还没轮到就被人取消掉的。排队的那一边靠它分清：是不要了，还是登录过期整个清掉了、得放回输入框
    @ObservationIgnored private var off: Set<String> = []
    public func calledOff(_ itemID: String) -> Bool { off.contains(itemID) }

    /// 正在传的图各走到哪了，和盯着它的那一个
    @ObservationIgnored private var uploads: [String: UploadState] = [:]
    @ObservationIgnored private var watches: [String: TransferWatch] = [:]
    public func upload(_ itemID: String) -> UploadState {
        if let u = uploads[itemID] { return u }
        if uploads.count > 60 { let live = Set(conversations.values.flatMap { $0.outgoing.map(\.id) }); uploads = uploads.filter { live.contains($0.key) } }
        let u = UploadState(); uploads[itemID] = u; return u
    }
    private func watched(_ itemID: String) -> TransferWatch {
        let u = upload(itemID); u.restart()
        let w = TransferWatch(.up) { p in Task { @MainActor in u.note(p) } }
        watches[itemID] = w; return w
    }
    /// 现在还能不能取消：还没轮到的，或者图还没传完的
    public func canCancel(_ itemID: String) -> Bool {
        guard let id = home(of: itemID), let it = conversations[id]?.outgoing.first(where: { $0.id == itemID }), it.state == .sending else { return false }
        return it.waiting || (watches[itemID] != nil && !upload(itemID).gone)
    }
    /// 不发了：停下，并且拿掉这一条。回 false：已经整个传出去了，服务器可能已经发进群，取消不了
    @discardableResult public func cancel(_ itemID: String) -> Bool {
        guard let id = home(of: itemID), let it = conversations[id]?.outgoing.first(where: { $0.id == itemID }), it.state == .sending else { return false }
        if it.waiting { off.insert(itemID); conversations[id]?.outgoing.removeAll { $0.id == itemID }; return true }
        guard let w = watches[itemID] else { return false }
        // 停下以后由 deliver 收尾、拿掉这一条：是不是真的停住了，要等网络层回话才算数
        guard w.stop() else { upload(itemID).note(1); return false }
        return true
    }

    private func home(of itemID: String) -> String? { conversations.first { $0.value.outgoing.contains { $0.id == itemID } }?.key }
    /// 已经在发的不再发一遍
    @discardableResult public func retry(_ itemID: String, wait: Bool = true) async -> SendResult {
        guard let id = home(of: itemID), var it = conversations[id]?.outgoing.first(where: { $0.id == itemID }), it.state != .sending else { return .none }
        // 上一次肯定没进群的：从现在起才可能是它。上一次就说不准的不改，它可能早就进群了
        if !it.maybeSent { it.after = max(it.after, reached(id)) }
        it.state = .sending; update(itemID, in: id) { $0 = it }
        return await deliver(it, in: id, wait: wait)
    }
    /// 拿掉这一条。还在发的不能就这么拿掉（请求出去了，群里照样会有）：能取消就取消，不能就留着
    public func discard(_ itemID: String) {
        guard let id = home(of: itemID) else { return }
        if conversations[id]?.outgoing.first(where: { $0.id == itemID })?.state == .sending { cancel(itemID); return }
        // 说不准的图，看到群里有了才删的：把那一张记成有主了。不记的话，另一张说不准的会把它当成自己，悄悄收掉
        if let c = conversations[id], let it = c.outgoing.first(where: { $0.id == itemID }), it.state == .unknown, it.image != nil,
           let m = c.newest.first(where: { $0.seq > it.after && $0.senderID == me && !$0.recalled && Sync.photo($0) && claimed[id]?.contains($0.seq) != true }) { claimed[id, default: []].insert(m.seq) }
        conversations[id]?.outgoing.removeAll { $0.id == itemID }
    }

    private func update(_ itemID: String, in id: String, _ f: (inout Outgoing) -> Void) {
        guard let i = conversations[id]?.outgoing.firstIndex(where: { $0.id == itemID }) else { return }
        f(&conversations[id]!.outgoing[i])
    }
    /// 和手里的正式消息对一遍，对上的收起。图片先把手里那张交出去（只认序号，靠文字猜的不算）
    private func settled(_ out: [Outgoing], _ ms: [ChatMessage], in id: String) -> [Outgoing] {
        if let onLanded { for it in out where it.image != nil { if let s = it.seq, let m = ms.last(where: { $0.seq == s }), !m.recalled { onLanded(it, m) } } }
        return Sync.settle(out, with: ms, me: me, claimed: &claimed[id, default: []])
    }
    /// 各会话里已经认过主的序号（发成功时服务器给的，和对账猜中的）
    @ObservationIgnored private var claimed: [String: Set<Int>] = [:]
    private func tally(_ id: String) { if let c = conversations[id], !c.outgoing.isEmpty { let out = settled(c.outgoing, c.newest, in: id); if out != c.outgoing { conversations[id]?.outgoing = out } } }
    /// 发之前群里已经到第几条了：比它早的不可能是这次发的。手里还没取过这个群的消息时，看群列表里写的
    private func reached(_ id: String) -> Int { max(conversations[id]?.newest.last?.seq ?? 0, group(id)?.lastSeq ?? 0) }
    private func deliver(_ it: Outgoing, in id: String, wait: Bool) async -> SendResult {
        // 所有发送只有这一个出口：只读时一律不发（包括失败消息的「重发」）
        guard canWrite else { update(it.id, in: id) { $0.state = .failed("现在是只读，没有发出去") }; toast = "现在是只读：到「设置 › 隐私与安全」打开「允许发送」后才能发"; return .failed }
        let mine = login; var got: SendResult; let watch = it.image == nil ? nil : watched(it.id)
        do {
            let label = group(id)?.name ?? ""
            let seq = it.image == nil ? try await api.send(id, label: label, item: it) : try await api.sendImage(id, label: label, item: it, watch: watch)
            watches[it.id] = nil
            update(it.id, in: id) { $0.state = .sent; $0.seq = seq }
            if let seq { claimed[id, default: []].insert(seq) }
            onSent?(); got = .sent
        } catch ChatError.unauthorized { watches[it.id] = nil; drop(reason: "登录已失效，请重新登录"); return .none }
        catch where watch?.halted == true {
            watches[it.id] = nil
            // 平常都停在半路：服务器没收到完整的请求，拿掉就是了。
            // 两种要照实说不确定：点的那一下正好传完了；或者是重发，上一次就说不准进没进群
            guard watch?.gone == true || it.maybeSent else { conversations[id]?.outgoing.removeAll { $0.id == it.id }; tally(id); return .cancelled }
            update(it.id, in: id) { $0.maybeSent = true; $0.state = .unknown }; got = .unsure
        }
        catch let ChatError.failed(why) { watches[it.id] = nil; update(it.id, in: id) { $0.state = $0.maybeSent ? .unknown : .failed(why) }; letGo(id); got = it.maybeSent ? .unsure : .failed }
        catch { watches[it.id] = nil; update(it.id, in: id) { $0.maybeSent = true; $0.state = .unknown }; got = .unsure }
        // 传得慢时，正式消息可能比回话先到：之后没有新消息的话再也对不上，那一条会一直挂两份。不管哪种结果都再对一遍
        // 登录过期、退出时会话整个清掉了，那不算对上
        tally(id); if got == .unsure, mine == login, conversations[id] != nil, home(of: it.id) == nil { got = .sent }
        if wait { await lookBack(id) } else { Task { await lookBack(id) } }
        return got
    }
    /// 发完以后补取几次：镜像回来要一点时间
    private func lookBack(_ id: String) async { for s in afterSend { try? await Task.sleep(for: .seconds(s)); if selected == id { await poll() } } }
    /// 手里那条换成撤回的样子，不等下一次轮询
    func markRecalled(_ seq: Int, in id: String) {
        guard var c = conversations[id] else { return }
        func wipe(_ l: inout [ChatMessage]) {
            for i in l.indices {
                if l[i].seq == seq { l[i].recalled = true; l[i].pieces = [] }
                // 别处引用它的那一小块也不能再露出原文
                if l[i].quote?.seq == seq { l[i].quote!.recalled = true }
            }
        }
        wipe(&c.messages); if c.kept != nil { wipe(&c.kept!.messages) }
        if c != conversations[id] { conversations[id] = c }
        letGo(id)
        // 正好是最新一条：左边那一行也换掉，不等下次刷新群列表
        if let i = groups.firstIndex(where: { $0.id == id }), groups[i].lastSeq == seq, let m = c.newest.last(where: { $0.seq == seq }) { groups[i].lastText = line(of: m) }
    }
    /// 正引用着的那条被撤回了：放掉引用，不然发出去一定被拒。没发成的、还没轮到的那几条也一样，不然发不出去
    private func letGo(_ id: String) {
        guard let c = conversations[id] else { return }
        func gone(_ q: Quote?) -> Bool { q.map { q in q.recalled || c.held.contains { $0.seq == q.seq && $0.recalled } } ?? false }
        if gone(quotes[id]) { quotes[id] = nil }
        for (i, o) in c.outgoing.enumerated() where gone(o.quote) { if case .failed = o.state, !o.maybeSent { conversations[id]!.outgoing[i].quote = nil } else if o.waiting { conversations[id]!.outgoing[i].quote = nil } }
    }
    /// 撤回自己发的一条（7 天内）。回 true = 撤回了
    @discardableResult public func recall(_ m: ChatMessage, in id: String) async -> Bool {
        guard canWrite else { toast = "现在是只读：到「设置 › 隐私与安全」打开「允许发送」后才能撤回"; return false }
        do {
            try await api.recall(id, seq: m.seq, text: m.summary)
            markRecalled(m.seq, in: id)
            return true
        } catch ChatError.unauthorized { drop(reason: "登录已失效，请重新登录") }
        catch let e as ChatError { toast = e.text } catch {}
        return false
    }

    public func mediaPath(_ url: String, kind: ChatAPI.MediaKind = .image) -> String? { api.mediaPath(url, hosts: hosts, kind: kind) }
}
