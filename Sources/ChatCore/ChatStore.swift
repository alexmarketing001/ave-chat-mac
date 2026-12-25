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
    public init() {}
}

public struct MemberList: Equatable {
    public var items: [Member] = []
    public var hasMore = false, page = 0, loading = false, loaded = false
    public var error: String?
    public init() {}
}

/// 见过的人：消息里出现过的、成员列表里取到的。通讯录和个人资料用（接口没有「好友」）
public struct Person: Identifiable, Equatable, Sendable {
    public var id: String, name: String, avatarURL: String
    /// 群 ID → 在那个群里的角色
    public var roles: [String: String]
    public var lastSeenAt: Int
}

@MainActor @Observable public final class ChatStore {
    public enum Phase: Equatable { case checking, loggedOut(String?), notice(title: String, detail: String), ready }
    public private(set) var phase: Phase = .checking
    public private(set) var groups: [ChatGroup] = []
    public private(set) var conversations: [String: Conversation] = [:]
    public private(set) var selected: String?
    public private(set) var me = ""
    public private(set) var myName = ""
    public private(set) var disconnected = false
    public private(set) var members: [String: MemberList] = [:]
    public private(set) var people: [String: Person] = [:]
    public private(set) var imageMax = 368_640
    public private(set) var readSeq: [String: Int] = [:]
    public var search = ""
    public var drafts: [String: String] = [:]
    public var quotes: [String: Quote] = [:]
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
    @ObservationIgnored public var window: PollPace.Window = .active { didSet { if window == .active, oldValue != .active { Task { if let id = selected { await noteRead(id) }; await poll(); await refreshGroups() } } } }
    /// 发完以后隔多久各补取一次（秒）：镜像回来要一点时间
    @ObservationIgnored public var afterSend: [Double] = [0.6, 0.9, 1.5]

    public init(api: ChatAPI, vault: SessionVault, canWrite: Bool? = nil) { self.api = api; self.vault = vault; if let canWrite { allowSend = canWrite; allowRead = canWrite } }

    // ---- 登录 ----
    public func start() async {
        guard let t = vault.load() else { phase = .loggedOut(nil); return }
        api.setToken(t); await enter()
    }
    public func signedIn(token: String) async { vault.save(token); api.setToken(token); phase = .checking; await enter() }
    public func signOut() async { await api.logout(); drop(reason: nil) }
    /// 换数据源时停掉轮询（不动服务器上的会话）
    public func stop() { loops.forEach { $0.cancel() }; loops = [] }

    /// 进来以后先打开哪个会话（上次停在的那个）。没有、或者已经不在群列表里，就打开最上面的
    @ObservationIgnored public var startWith: String?
    private func enter() async {
        do {
            let p = try await api.groups()
            guard p.connected else { phase = .notice(title: "群聊接口未接入", detail: "服务器配好群聊接口后，这里显示所在的群"); return }
            guard p.mapped else { phase = .notice(title: "你的账号还没有对应的 App 账号", detail: "请找管理员把后台账号和 App 账号对应起来"); return }
            apply(p); phase = .ready
            myName = (try? await api.displayName()) ?? ""
            startLoops()
            if let id = startWith.flatMap({ group($0)?.id }) ?? visibleGroups.first?.id { await open(id) }
        } catch ChatError.unauthorized { drop(reason: "登录已失效，请重新登录") }
        catch let e as ChatError { phase = .notice(title: "没有连上", detail: e.text) }
        catch { phase = .notice(title: "没有连上", detail: "") }
    }
    public func retryEnter() async { phase = .checking; await enter() }

    /// 退出、过期、停用：会话和手里的消息都清掉
    private func drop(reason: String?) {
        stop()
        vault.clear(); api.setToken(nil)
        groups = []; conversations = [:]; selected = nil; me = ""; myName = ""; drafts = [:]; quotes = [:]; readSeq = [:]; failures = 0; disconnected = false; search = ""; members = [:]; people = [:]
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
        if g.id == selected, viewing, window == .active { return 0 }
        // 没开「同步已读」时服务器的未读数是累计的：本机看过的那部分要扣掉
        guard let read = readSeq[g.id], g.lastSeq > 0 else { return g.unread }
        return g.lastSeq <= read ? 0 : min(g.unread, g.lastSeq - read)
    }
    public func group(_ id: String?) -> ChatGroup? { groups.first { $0.id == id } }
    private func apply(_ p: GroupPage) { me = p.me; hosts = p.mediaHosts; imageMax = p.imageMax; arrange(p.groups) }
    /// 正在看的群来了新消息：左边的最新一条和排序跟着变，不等 30 秒后的群列表
    private func noteLatest(_ id: String) {
        guard let i = groups.firstIndex(where: { $0.id == id }), let m = conversations[id]?.messages.last(where: { !$0.hidden }), m.seq > groups[i].lastSeq else { return }
        var l = groups
        l[i].lastSeq = m.seq; l[i].lastMessageAt = max(l[i].lastMessageAt, m.sentAt)
        l[i].lastText = "\(m.senderID == me ? "我" : m.name)：\(m.summary.replacingOccurrences(of: "\n", with: " "))"
        arrange(l)
    }
    private func arrange(_ list: [ChatGroup]) {
        let sorted = list.enumerated().sorted { ($1.element.lastMessageAt, $0.offset) < ($0.element.lastMessageAt, $1.offset) }.map(\.element)
        if sorted != groups { groups = sorted }
    }
    public func refreshGroups() async {
        guard phase == .ready else { return }
        do { apply(try await api.groups()) } catch ChatError.unauthorized { drop(reason: "登录已失效，请重新登录") } catch {}
    }
    /// 标成看过。没开「同步已读」时只在这台电脑上算，不告诉服务器
    public func markRead(_ id: String) async {
        guard let g = group(id), g.lastSeq > (readSeq[id] ?? 0) else { return }
        readSeq[id] = g.lastSeq
        if canMarkRead { try? await api.markRead(id, seq: g.lastSeq) }
    }
    public func markAllRead() async { for g in groups where unread(g) > 0 { await markRead(g.id) } }

    // ---- 打开、轮询、往上翻 ----
    public func open(_ id: String) async {
        guard let g = group(id) else { return }
        let waiting = unread(g)
        selected = id
        // 真的留着上次的未读线才写：按下标写字典不管变没变都会通知，读它的界面（会话列表、分组栏、聊天区）会白白全部重算
        if conversations[id]?.unreadAfter != nil { conversations[id]?.unreadAfter = nil }
        if conversations[id]?.loaded == true { await poll() } else { await loadLatest(id) }
        guard selected == id, var now = conversations[id], now.loaded else { return }
        if waiting > 0 {
            // 从最新一条往回数 n 条别人发的；手里不够就从最早一条算
            let others = now.messages.filter { $0.senderID != me && !$0.hidden }
            if let first = others.suffix(waiting).first { now.unreadAfter = first.seq - 1; now.unreadUpTo = now.messages.last?.seq ?? 0; conversations[id] = now }
        }
        await noteRead(id)
    }
    /// 不看任何群（切到通讯录、设置时用不着调；窄窗口返回列表时用）
    public func close() { selected = nil }

    public func loadLatest(_ id: String) async {
        do {
            let p = try await api.messages(id, .latest(limit: 50))
            var c = conversations[id] ?? Conversation()
            c.messages = p.messages; c.hasOlder = p.hasMore; c.error = nil; c.loaded = true; c.lastNewAt = Date()
            c.outgoing = Sync.settle(c.outgoing, with: c.messages, me: me)
            conversations[id] = c; note(p.messages, in: id)
        } catch ChatError.unauthorized { drop(reason: "登录已失效，请重新登录") }
        catch let e as ChatError { conversations[id, default: Conversation()].error = e.text }
        catch {}
    }

    public func poll() async {
        guard phase == .ready, let id = selected, let c = conversations[id], c.loaded, c.error == nil, polling.insert(id).inserted else { return }
        defer { polling.remove(id) }
        let q = Sync.query(have: c.messages)
        do {
            let p = try await api.messages(id, q)
            failures = 0; disconnected = false
            guard var now = conversations[id] else { return }
            switch Sync.merge(now.messages, p, query: q) {
            case .unchanged: return
            case .gap: await loadLatest(id); toast = "离开期间新消息比较多，已经跳到最新"
            case let .merged(list, added):
                now.messages = list
                if added > 0 { now.lastNewAt = Date() }
                now.outgoing = Sync.settle(now.outgoing, with: list, me: me)
                conversations[id] = now; note(p.messages, in: id)
                if added > 0 { noteLatest(id) }
            }
            await noteRead(id)
        } catch ChatError.unauthorized { drop(reason: "登录已失效，请重新登录") }
        catch is CancellationError {}
        catch { failures += 1; if failures >= 3 { disconnected = true } }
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
        } catch ChatError.unauthorized { drop(reason: "登录已失效，请重新登录") }
        catch let e as ChatError { toast = e.text } catch {}
    }
    /// 跳到引用的原文、置顶的消息前用：不在手里就往上取，最多 12 页。回 false = 太早了没取到
    public func ensureLoaded(seq: Int, in id: String) async -> Bool {
        var pages = 0, waits = 0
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
        stop()
        // 两个任务都只弱拿着 store：没人用了（没调 stop 就丢掉的）下一次醒来自己停，不一直取到进程结束
        loops = [
            Task { [weak self] in while !Task.isCancelled { guard let wait = self?.pace() else { return }; try? await Task.sleep(for: .seconds(wait.messages ?? 5)); if Task.isCancelled { return }; if wait.messages != nil { await self?.poll() } } },
            Task { [weak self] in while !Task.isCancelled { guard let wait = self?.pace() else { return }; try? await Task.sleep(for: .seconds(wait.groups)); if Task.isCancelled { return }; await self?.refreshGroups() } },
        ]
    }
    private func pace() -> PollPace { PollPace.pace(window, quiet: Date().timeIntervalSince(selected.flatMap { conversations[$0]?.lastNewAt } ?? Date()), failures: failures) }

    /// 消息列表是不是真的在屏幕上（界面停在通讯录、设置页时为假）。为假时不把新消息算成看过
    @ObservationIgnored public var viewing = true { didSet { if viewing, !oldValue, let id = selected { Task { await noteRead(id) } } } }
    private func noteRead(_ id: String) async {
        guard window == .active, viewing, id == selected, let last = conversations[id]?.messages.last?.seq, last > (readSeq[id] ?? 0) else { return }
        readSeq[id] = last
        if canMarkRead { try? await api.markRead(id, seq: last) }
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
    /// 取群成员，一次一页（50 人）。more：接着取下一页
    public func loadMembers(_ gid: String, more: Bool = false) async {
        var l = members[gid] ?? MemberList()
        guard !l.loading, more ? l.hasMore : !l.loaded else { return }
        l.loading = true; members[gid] = l
        do {
            let r = try await api.members(gid, page: l.page + 1)
            l.items += r.members.filter { m in !l.items.contains { $0.id == m.id } }
            l.hasMore = r.hasMore; l.page += 1; l.loaded = true; l.error = nil
            note(r.members, in: gid)
        } catch ChatError.unauthorized { drop(reason: "登录已失效，请重新登录"); return }
        catch let e as ChatError { l.error = e.text } catch {}
        l.loading = false; members[gid] = l
    }
    /// 按昵称搜群成员（@ 人时用）。取不到回空
    public func searchMembers(_ gid: String, keyword: String) async -> [Member] { (try? await api.members(gid, keyword: keyword).members) ?? [] }

    // ---- 发送 ----
    public static let maxText = 1000
    /// 发当前群输入框里的内容
    public func send(at: [String] = [], atAll: Bool = false) async {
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
        let q = quotes[id]
        drafts[id] = ""; quotes[id] = nil
        await post(text, to: id, quote: q, at: at, atAll: atAll)
    }
    /// 往某个群发一段文字（转发、常用话术等）：不动输入框里的草稿
    public func post(_ text: String, to id: String, quote: Quote? = nil, at: [String] = [], atAll: Bool = false) async {
        guard canWrite, group(id) != nil, !text.isEmpty else { return }
        var item = Outgoing(id: UUID().uuidString.lowercased(), text: text, quote: quote, state: .sending, at: Date(), after: conversations[id]?.messages.last?.seq ?? 0)
        item.atIDs = at; item.atAll = atAll
        conversations[id, default: Conversation()].outgoing.append(item)
        await deliver(item, in: id)
    }
    /// 发一张图片。data 要先压到 imageMax 以内
    public func sendImage(_ data: Data, to id: String) async {
        guard canWrite, group(id) != nil else { return }
        guard data.count <= imageMax else { toast = "图片太大了，最多 \(imageMax / 1024) KB"; return }
        var item = Outgoing(id: UUID().uuidString.lowercased(), text: "", quote: nil, state: .sending, at: Date(), after: conversations[id]?.messages.last?.seq ?? 0)
        item.image = data
        conversations[id, default: Conversation()].outgoing.append(item)
        await deliver(item, in: id)
    }
    private func home(of itemID: String) -> String? { conversations.first { $0.value.outgoing.contains { $0.id == itemID } }?.key }
    public func retry(_ itemID: String) async {
        guard let id = home(of: itemID), let it = conversations[id]?.outgoing.first(where: { $0.id == itemID }) else { return }
        update(itemID, in: id) { $0.state = .sending }
        await deliver(it, in: id)
    }
    public func discard(_ itemID: String) { guard let id = home(of: itemID) else { return }; conversations[id]?.outgoing.removeAll { $0.id == itemID } }

    private func update(_ itemID: String, in id: String, _ f: (inout Outgoing) -> Void) {
        guard let i = conversations[id]?.outgoing.firstIndex(where: { $0.id == itemID }) else { return }
        f(&conversations[id]!.outgoing[i])
    }
    private func deliver(_ it: Outgoing, in id: String) async {
        // 所有发送只有这一个出口：只读时一律不发（包括失败消息的「重发」）
        guard canWrite else { update(it.id, in: id) { $0.state = .failed("现在是只读，没有发出去") }; toast = "现在是只读：到「设置 › 隐私与安全」打开「允许发送」后才能发"; return }
        do {
            let label = group(id)?.name ?? ""
            let seq = it.image == nil ? try await api.send(id, label: label, item: it) : try await api.sendImage(id, label: label, item: it)
            update(it.id, in: id) { $0.state = .sent; $0.seq = seq }
        } catch ChatError.unauthorized { drop(reason: "登录已失效，请重新登录"); return }
        catch let ChatError.failed(why) { update(it.id, in: id) { $0.state = $0.maybeSent ? .unknown : .failed(why) } }
        catch { update(it.id, in: id) { $0.maybeSent = true; $0.state = .unknown } }
        for wait in afterSend { try? await Task.sleep(for: .seconds(wait)); if selected == id { await poll() } }
    }
    /// 撤回自己发的一条（7 天内）。回 true = 撤回了
    @discardableResult public func recall(_ m: ChatMessage, in id: String) async -> Bool {
        guard canWrite else { toast = "现在是只读：到「设置 › 隐私与安全」打开「允许发送」后才能撤回"; return false }
        do {
            try await api.recall(id, seq: m.seq, text: m.summary)
            if let i = conversations[id]?.messages.firstIndex(where: { $0.seq == m.seq }) { conversations[id]!.messages[i].recalled = true; conversations[id]!.messages[i].pieces = [] }
            return true
        } catch ChatError.unauthorized { drop(reason: "登录已失效，请重新登录") }
        catch let e as ChatError { toast = e.text } catch {}
        return false
    }

    public func mediaPath(_ url: String, kind: ChatAPI.MediaKind = .image) -> String? { api.mediaPath(url, hosts: hosts, kind: kind) }
}
