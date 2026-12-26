import Foundation

// 群管理的三件事：撤回别人的消息、禁言、解除禁言。都是真的写到群里，受「允许发送」那个开关管。
// 应用里「静音」「免打扰」是只在本机不提醒，和这里的禁言是两回事，所以这边一律叫 silence

/// 禁言多久：接口只有这四档
public enum SilenceSpan: String, CaseIterable, Sendable {
    case day = "1d", week = "7d", month = "30d", forever = "permanent"
    public var title: String { switch self { case .day: "1 天"; case .week: "7 天"; case .month: "30 天"; case .forever: "永久" } }
    /// 空 = 永久
    public var seconds: Int? { switch self { case .day: 86400; case .week: 7 * 86400; case .month: 30 * 86400; case .forever: nil } }
}

/// 正被禁言。until：到什么时候（秒）；空 = 永久
public struct Silence: Equatable, Sendable {
    public var until: Int?
    public init(until: Int?) { self.until = until }
    /// 到点了的不算
    public func on(at now: Int) -> Bool { until.map { $0 > now } ?? true }
}

/// 知道的禁言状态，和什么时候知道的
public struct SilenceNote: Equatable, Sendable {
    public var silence: Silence?
    public var at: Date
    /// 别人也能禁言、解除：隔得久了只能当参考，菜单里两个都放着
    public static let fresh: TimeInterval = 300
}

public enum GovernResult: Equatable, Sendable {
    case done
    case failed(String)
    /// 服务器收下了、还没有最终结果。再点一次还是同一个编号，不会做两遍
    case waiting
    /// 要说给用户听的话；成了的由界面自己说
    public var text: String? {
        switch self {
        case .done: nil
        case let .failed(s): s
        case .waiting: "还没有最终结果，过一会儿再点一次，不会重复执行"
        }
    }
}

extension ChatAPI {
    /// 三个接口的回法一样。回 true = 还没有最终结果，隔两秒带 again 用同一个编号再问
    private func govern(_ gid: String, _ tail: String, _ body: [String: Any], _ ask: GovernAsk) async throws -> Bool {
        var b = body
        b["requestId"] = ask.id; b["userName"] = ask.name; b["label"] = ask.label
        if ask.again { b["again"] = true }
        return try await call(inGroup(gid, tail), body: b, sending: true)["pending"].bool
    }
    /// 撤回别人的（7 天内）：带了编号就是撤回别人的，不带是撤回自己的。text 只进操作记录
    public func recallOther(_ gid: String, seq: Int, text: String, ask: GovernAsk) async throws -> Bool { try await govern(gid, "messages/\(seq)/recall", ["text": String(text.prefix(200))], ask) }
    /// reason 只进操作记录，永久的必填
    public func silence(_ gid: String, uid: String, span: SilenceSpan, reason: String, ask: GovernAsk) async throws -> Bool {
        try await govern(gid, "members/\(Self.encode(uid))/mute", reason.isEmpty ? ["duration": span.rawValue] : ["duration": span.rawValue, "reason": String(reason.prefix(200))], ask)
    }
    public func unsilence(_ gid: String, uid: String, ask: GovernAsk) async throws -> Bool { try await govern(gid, "members/\(Self.encode(uid))/unmute", [:], ask) }
}

/// 一次操作的编号、对方的昵称、群名（后两样只进操作记录）
public struct GovernAsk: Equatable, Sendable {
    public var id: String, name: String, label: String, again = false
    public init(id: String, name: String, label: String, again: Bool = false) { self.id = id; self.name = name; self.label = label; self.again = again }
}

extension ChatStore {
    static let readOnlyGovern = "现在是只读：到「设置 › 隐私与安全」打开「允许发送」后才能用"
    /// 问几次还没有结果就先放下
    static let governTries = 4

    /// 这个群里有没有群管理的入口：服务端开着，而且是群。自己有没有权限服务器说了算（App 管理员这一层客户端看不出来）
    public func governs(_ gid: String) -> Bool { govern && group(gid)?.isDirect == false }
    /// 能不能禁言这个人：自己、系统账号、群主、群管理员都不行
    public func canSilence(_ uid: String, in gid: String, role: String? = nil) -> Bool {
        guard governs(gid), !uid.isEmpty, uid != me, uid != "administrator" else { return false }
        let r = role.flatMap { $0.isEmpty ? nil : $0 } ?? people[uid]?.roles[gid] ?? "Member"
        return r != "Owner" && r != "Admin"
    }

    static func silenceKey(_ gid: String, _ uid: String) -> String { gid + "|" + uid }
    /// 正被禁言的话回禁言；没有、到点了、不知道都回空
    public func silence(of uid: String, in gid: String, now: Date = Date()) -> Silence? {
        guard let s = silences[Self.silenceKey(gid, uid)]?.silence, s.on(at: Int(now.timeIntervalSince1970)) else { return nil }
        return s
    }
    /// 是不是刚知道的
    public func knowsSilence(of uid: String, in gid: String, now: Date = Date()) -> Bool { silences[Self.silenceKey(gid, uid)].map { now.timeIntervalSince($0.at) < SilenceNote.fresh } ?? false }

    /// 成员列表里带着谁正被禁言。没带的（服务端还没上）不记
    /// asked：什么时候问的。问了以后才做的禁言、解除不能被晚到的旧结果盖掉
    func noteSilences(_ ms: [Member], in gid: String, asked: Date = Date()) {
        guard govern else { return }
        var all = silences.count > 8000 ? [:] : silences
        for m in ms {
            let key = Self.silenceKey(gid, m.id)
            if let on = m.muted, (all[key]?.at ?? .distantPast) <= asked { all[key] = SilenceNote(silence: on ? Silence(until: m.mutedUntil) : nil, at: asked) }
        }
        silences = all
    }
    /// 当成不知道：两个菜单项都放着，下次打开面板再问
    func forgetSilences(_ uids: [String], in gid: String, before: Date = .distantFuture) {
        let keys = uids.map { Self.silenceKey(gid, $0) }.filter { silences[$0].map { $0.at < before } ?? false }
        guard !keys.isEmpty else { return }
        var all = silences; for k in keys { all[k] = nil }; silences = all
    }
    /// 去问一下这个人现在有没有被禁言（按账号搜成员）。问不到就当不知道
    public func askSilence(of uid: String, in gid: String) async {
        guard governs(gid), !knowsSilence(of: uid, in: gid) else { return }
        _ = await searchMembers(gid, keyword: uid)
    }

    /// 撤回别人的一条。成了马上把手里那条换成撤回的样子，不等下一次轮询
    @discardableResult public func recallOther(_ m: ChatMessage, name: String, in gid: String) async -> GovernResult {
        let r = await run(gid, "m\(m.seq)", "recall", name) { [api] in try await api.recallOther(gid, seq: m.seq, text: m.summary, ask: $0) }
        if r == .done { markRecalled(m.seq, in: gid) }
        return r
    }
    @discardableResult public func silence(_ uid: String, name: String, in gid: String, span: SilenceSpan, reason: String = "") async -> GovernResult {
        let why = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        if span == .forever, why.isEmpty { return .failed("永久禁言要写原因") }
        let r = await run(gid, "u" + uid, "mute|" + span.rawValue, name) { [api] in try await api.silence(gid, uid: uid, span: span, reason: why, ask: $0) }
        if r == .waiting { forgetSilences([uid], in: gid) } // 可能已经成了，原来知道的不算数了
        if r == .done { silences[Self.silenceKey(gid, uid)] = SilenceNote(silence: Silence(until: span.seconds.map { Int(Date().timeIntervalSince1970) + $0 }), at: Date()) }
        return r
    }
    @discardableResult public func unsilence(_ uid: String, name: String, in gid: String) async -> GovernResult {
        let r = await run(gid, "u" + uid, "unmute", name) { [api] in try await api.unsilence(gid, uid: uid, ask: $0) }
        if r == .waiting { forgetSilences([uid], in: gid) }
        if r == .done { silences[Self.silenceKey(gid, uid)] = SilenceNote(silence: nil, at: Date()) }
        return r
    }

    /// 发一次，没有最终结果就隔两秒用同一个编号再问，最多问 4 次。
    /// 编号记 5 分钟：没等到结果再点同样的操作，用的还是它，服务器不会做两遍；中间做过别的就换新的
    private func run(_ gid: String, _ target: String, _ what: String, _ name: String, _ send: (GovernAsk) async throws -> Bool) async -> GovernResult {
        guard canWrite else { return .failed(Self.readOnlyGovern) }
        guard governs(gid) else { return .failed("这个群现在不能用群管理") }
        let key = gid + "|" + target, who = me
        guard governing.insert(key).inserted else { return .failed("上一次操作还在处理，稍等几秒") }
        defer { governing.remove(key) }
        let had = governIDs[key].flatMap { $0.what == what && Date().timeIntervalSince($0.at) < SilenceNote.fresh ? $0.id : nil }
        var ask = GovernAsk(id: had ?? UUID().uuidString.lowercased(), name: name, label: group(gid)?.name ?? "")
        governIDs[key] = (what, ask.id, Date())
        var maybe = false // 有一次可能已经做了：之后就算断网，也不能说成没连上
        for i in 0..<Self.governTries {
            if i > 0 {
                if i == 1 { toast = "处理中，正在等结果…" }
                try? await Task.sleep(for: .seconds(governWait))
                ask.again = true
            }
            guard me == who else { return .failed("登录的账号已经换了") }
            guard canWrite else { return .waiting } // 等的时候关了「允许发送」：一个请求也不再发
            do {
                let pending = try await send(ask)
                guard me == who else { return .failed("登录的账号已经换了") }
                if !pending { governIDs[key] = nil; return .done }
                maybe = true
            } catch ChatError.unauthorized {
                if me == who { drop(reason: "登录已失效，请重新登录") }
                return .failed(ChatError.unauthorized.text)
            } catch ChatError.unknownOutcome { maybe = true // 断在半路：可能已经做了，用同一个编号再问
            } catch let e as ChatError {
                if e == .offline, maybe { continue }
                // 根本没连上的不算有了结果，编号留着
                if e != .offline { governIDs[key] = nil }
                return .failed(e.text)
            } catch { return .waiting }
        }
        return .waiting
    }
}
