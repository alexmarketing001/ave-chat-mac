import Foundation
import Testing
@testable import ChatCore

// 撤回别人的消息、禁言、解除禁言。接口的样子用假网络核对，走一整遍用内置的演示数据

private let PAGE = #"{"ok":true,"connected":true,"mapped":true,"imUserId":"me","govern":true,"groups":[{"group_id":"g","name":"示例群","last_message_at":5,"unread_count":0,"last_message":{"msg_seq":3,"summary":"x","sender_user_id":"b"}}]}"#

extension 接口 {
    private static func json(_ r: URLRequest) -> JSONValue {
        var d = r.httpBody ?? Data()
        if d.isEmpty, let s = r.httpBodyStream { s.open(); defer { s.close() }; var b = [UInt8](repeating: 0, count: 4096); while case let n = s.read(&b, maxLength: b.count), n > 0 { d.append(contentsOf: b[0..<n]) } }
        return (try? JSONValue(data: d)) ?? .null
    }
    private static var asks: [(path: String, body: JSONValue)] { Stub.seen.filter { $0.httpMethod == "POST" }.map { ($0.url!.absoluteString.components(separatedBy: "/groups/").last ?? "", json($0)) } }
    /// answers：群管理的请求按先后回什么；用完了一直回最后一个
    @MainActor private func store(_ answers: [Stub.Reply], groups: String = PAGE, write: Bool = true) async -> ChatStore {
        nonisolated(unsafe) var left = answers
        Stub.seen = []
        Stub.handler = { r in
            if r.httpMethod == "POST" { return left.count > 1 ? left.removeFirst() : left[0] }
            return (200, r.url!.path.hasSuffix("/groups") ? groups : #"{"messages":[],"members":[],"hasMore":false}"#, [:])
        }
        let a = ChatAPI(base: .production, protocols: [Stub.self]); a.setToken("tok")
        let s = ChatStore(api: a, vault: MemoryVault("tok"), canWrite: write); s.afterSend = []; s.governWait = 0.01; await s.start(); s.stop()
        Stub.seen = []
        return s
    }
    private static let yes: Stub.Reply = (200, #"{"ok":true}"#, [:]), later: Stub.Reply = (200, #"{"ok":true,"pending":true}"#, [:])

    @MainActor @Test func 群管理三个请求的样子() async throws {
        let s = await store([Self.yes])
        #expect(await s.silence("u#1", name: "甲", in: "g", span: .week, reason: " 发广告 ") == .done)
        #expect(await s.unsilence("u#1", name: "甲", in: "g") == .done)
        var m = ChatMessage(try JSONValue(data: Data(#"{"msg_seq":3,"sender_user_id":"b","sent_at":5,"body":[]}"#.utf8))); m.pieces = [.text(String(repeating: "长", count: 300))]
        #expect(await s.recallOther(m, name: "乙", in: "g") == .done)
        let a = Self.asks; try #require(a.count == 3)
        #expect(a.map(\.path) == ["g/members/u%231/mute", "g/members/u%231/unmute", "g/messages/3/recall"])
        #expect(a[0].body["duration"].text == "7d" && a[0].body["reason"].text == "发广告" && a[0].body["userName"].text == "甲" && a[0].body["label"].text == "示例群" && a[0].body["again"].isNull)
        #expect(a[1].body["duration"].isNull && a[1].body["reason"].isNull && a[2].body["text"].text.count == 200, "记录里的原文最多 200 个字")
        #expect(a.allSatisfy { UUID(uuidString: $0.body["requestId"].text) != nil } && Set(a.map { $0.body["requestId"].text }).count == 3, "带编号的撤回才是撤回别人的")
    }
    @MainActor @Test func 没有结果的用同一个编号再问() async throws {
        let s = await store([Self.later, (504, "<html>", [:]), Self.yes])
        #expect(await s.silence("b", name: "乙", in: "g", span: .day) == .done)
        let a = Self.asks
        #expect(a.count == 3 && Set(a.map { $0.body["requestId"].text }).count == 1 && a.map { $0.body["again"].bool } == [false, true, true], "断在半路的也接着问")
        #expect(s.silence(of: "b", in: "g") != nil)
    }
    @MainActor @Test func 问了四次还没有_再点还是那个编号() async throws {
        let s = await store([Self.later])
        #expect(await s.silence("b", name: "乙", in: "g", span: .day) == .waiting && s.silence(of: "b", in: "g") == nil && Self.asks.count == ChatStore.governTries)
        #expect(await s.silence("b", name: "乙", in: "g", span: .day) == .waiting)
        #expect(Set(Self.asks.map { $0.body["requestId"].text }).count == 1)
        #expect(await s.silence("b", name: "乙", in: "g", span: .week) == .waiting)
        #expect(Set(Self.asks.map { $0.body["requestId"].text }).count == 2, "换了时长就是另一次操作")
    }
    @MainActor @Test func 被拒了说原因_下次是新编号() async throws {
        let s = await store([(403, #"{"ok":false,"error":"不能对这个人操作"}"#, [:]), Self.yes])
        #expect(await s.silence("b", name: "乙", in: "g", span: .day) == .failed("不能对这个人操作") && s.silence(of: "b", in: "g") == nil)
        #expect(await s.silence("b", name: "乙", in: "g", span: .day) == .done)
        #expect(Set(Self.asks.map { $0.body["requestId"].text }).count == 2)
    }
    @MainActor @Test func 没连上的编号留着() async throws {
        let s = await store([Self.yes]); let ok = Stub.handler
        Stub.handler = { _ in throw URLError(.notConnectedToInternet) }
        guard case .failed = await s.unsilence("b", name: "乙", in: "g") else { Issue.record("该说没连上"); return }
        Stub.handler = ok; #expect(await s.unsilence("b", name: "乙", in: "g") == .done)
        #expect(Set(Self.asks.map { $0.body["requestId"].text }).count == 1)
    }
    @MainActor @Test func 可能已经做了_后来断网不说成没连上() async throws {
        let s = await store([Self.yes])
        for first in [URLError.networkConnectionLost, nil] {
            nonisolated(unsafe) var n = 0
            Stub.seen = []
            Stub.handler = { _ in n += 1; if n > 1 { throw URLError(.notConnectedToInternet) }; if let first { throw URLError(first) }; return Self.later }
            s.silences[ChatStore.silenceKey("g", "b")] = SilenceNote(silence: nil, at: Date())
            #expect(await s.silence("b", name: "乙", in: "g", span: .day) == .waiting && n == ChatStore.governTries)
            #expect(!s.knowsSilence(of: "b", in: "g"), "不知道成没成，原来记的「没有」不算数了")
        }
    }
    @MainActor @Test func 等结果时锁上了就不再问() async throws {
        let s = await store([Self.later]); s.governWait = 0.2
        async let r = s.silence("b", name: "乙", in: "g", span: .day)
        try await Task.sleep(for: .seconds(0.08)); s.allowSend = false
        #expect(await r == .waiting && Self.asks.count == 1)
    }
    @MainActor @Test func 只读和没开着时一个请求也不发() async throws {
        let s = await store([Self.yes], write: false)
        guard case let .failed(why) = await s.silence("b", name: "乙", in: "g", span: .day) else { Issue.record("只读不该成"); return }
        #expect(why.hasPrefix("现在不能") && Self.asks.isEmpty)
        let off = await store([Self.yes], groups: PAGE.replacingOccurrences(of: #""govern":true,"#, with: ""))
        #expect(!off.governs("g") && !off.canSilence("b", in: "g"))
        guard case .failed = await off.unsilence("b", name: "乙", in: "g") else { Issue.record("没开着不该成"); return }
        #expect(Self.asks.isEmpty)
    }
    @MainActor @Test func 永久的要写原因() async throws {
        let s = await store([Self.yes])
        #expect(await s.silence("b", name: "乙", in: "g", span: .forever, reason: "  ") == .failed("永久禁言要写原因") && Self.asks.isEmpty)
        #expect(await s.silence("b", name: "乙", in: "g", span: .forever, reason: "骗子") == .done && s.silence(of: "b", in: "g") == Silence(until: nil))
    }
    @MainActor @Test func 登录过期回登录页() async throws {
        let s = await store([(401, "{}", [:])]); _ = await s.unsilence("b", name: "乙", in: "g")
        guard case .loggedOut = s.phase else { Issue.record("该回登录页"); return }
        #expect(!s.govern && s.silences.isEmpty)
    }
}

@MainActor @Suite struct 群管理 {
    private func ready() async throws -> (s: ChatStore, g: ChatGroup, box: DemoSandbox) {
        let box = DemoBackend.sandbox(), s = ChatStore(api: ChatAPI(base: box.base, protocols: [DemoBackend.self]), vault: MemoryVault("demo")); s.afterSend = []; s.governWait = 0.01
        await s.start(); s.stop()
        let g = try #require(s.groups.first { $0.name.contains("新人问答") }); await s.open(g.id)
        return (s, g, box)
    }
    private func other(_ s: ChatStore, _ g: ChatGroup) throws -> ChatMessage { try #require(s.conversations[g.id]?.messages.last { !$0.recalled && !$0.isTip && s.canSilence($0.senderID, in: g.id, role: $0.role) }) }

    @Test func 谁能禁言() async throws {
        let (s, g, box) = try await ready(); defer { box.close() }
        let dm = try #require(s.groups.first { $0.isDirect }); #expect(s.govern && s.governs(g.id) && !s.governs(dm.id), "私聊没有")
        for r in ["Owner", "Admin"] { #expect(!s.canSilence("x", in: g.id, role: r)) }
        #expect(!s.canSilence(s.me, in: g.id) && !s.canSilence("administrator", in: g.id) && !s.canSilence("", in: g.id) && s.canSilence("x", in: g.id, role: ""))
        await s.loadMembers(g.id); let boss = try #require(s.members[g.id]?.items.first { $0.role == "Owner" && $0.id != s.me })
        #expect(!s.canSilence(boss.id, in: g.id), "没给角色时看成员列表里的")
    }
    @Test func 禁言再解除_成员列表跟着变() async throws {
        let (s, g, box) = try await ready(); defer { box.close() }
        let m = try other(s, g); #expect(!s.knowsSilence(of: m.senderID, in: g.id))
        #expect(await s.silence(m.senderID, name: m.name, in: g.id, span: .week) == .done)
        let left = try #require(s.silence(of: m.senderID, in: g.id)?.until) - Int(Date().timeIntervalSince1970); #expect(abs(left - 7 * 86400) < 5)
        await s.poll(); #expect(s.conversations[g.id]?.messages.last?.summary == "\(m.name) 已被禁言 7 天")
        #expect(s.group(g.id)?.lastText == "\(m.name) 已被禁言 7 天"); await s.refreshGroups(); #expect(s.group(g.id)?.lastText.contains("administrator") == false, "会话列表里不写系统账号")
        s.silences = [:]; await s.askSilence(of: m.senderID, in: g.id); #expect(s.silence(of: m.senderID, in: g.id)?.until != nil, "重新问一次，服务器上也是")
        #expect(await s.unsilence(m.senderID, name: m.name, in: g.id) == .done && s.silence(of: m.senderID, in: g.id) == nil && s.knowsSilence(of: m.senderID, in: g.id))
        await s.poll(); #expect(s.conversations[g.id]?.messages.last?.summary == "\(m.name) 已被解除禁言")
        #expect(await s.silence(m.senderID, name: m.name, in: g.id, span: .forever, reason: "处理中：测试") == .done, "先回没有结果，再问就成了")
        s.silences = [:]; _ = await s.searchMembers(g.id, keyword: m.senderID); #expect(s.silence(of: m.senderID, in: g.id) == Silence(until: nil))
    }
    @Test func 撤回别人的_马上换成一行小字() async throws {
        let (s, g, box) = try await ready(); defer { box.close() }
        let m = try other(s, g); #expect(await s.recallOther(m, name: m.name, in: g.id) == .done)
        let now = try #require(s.conversations[g.id]?.messages.first { $0.seq == m.seq }); #expect(now.recalled && now.pieces.isEmpty)
        #expect(Timeline().rows([now], me: s.me, govern: true).contains(.tip(seq: m.seq, text: "\(m.name) 的消息已撤回", time: Timeline().clock(m.sentAt))))
        await s.poll(); #expect(s.conversations[g.id]?.messages.first { $0.seq == m.seq }?.recalled == true)
        let boss = try #require(s.conversations[g.id]?.messages.last { $0.role == "Owner" || $0.role == "Admin" && $0.senderID != s.me })
        if boss.senderID != s.me { guard case .failed = await s.recallOther(boss, name: boss.name, in: g.id) else { Issue.record("群主、管理员的撤不了"); return } }
    }
    @Test func 到点了不算() {
        #expect(!Silence(until: 100).on(at: 100) && Silence(until: 101).on(at: 100) && Silence(until: nil).on(at: .max))
        let j = { (s: String) in Member(try! JSONValue(data: Data(s.utf8))) }
        #expect(j(#"{"user_id":"a"}"#).muted == nil && j(#"{"user_id":"a","muted":false,"muted_until":null}"#).muted == false)
        let m = j(#"{"user_id":"a","muted":true,"muted_until":1797000000}"#); #expect(m.muted == true && m.mutedUntil == 1_797_000_000)
    }
    @Test func 连着撤回的合成一行() {
        func m(_ n: Int, _ who: String) -> ChatMessage { ChatMessage(try! JSONValue(data: Data(#"{"msg_seq":\#(n),"sender_user_id":"\#(who)","sender_nickname":"N\#(who)","sent_at":\#(1_797_000_000 + n),"recalled":true}"#.utf8))) }
        func said(_ ms: [ChatMessage], _ g: Bool) -> [String] { Timeline().rows(ms, me: "me", govern: g).compactMap { if case let .tip(_, t, _) = $0 { return t }; return nil } }
        #expect(said([m(1, "a"), m(2, "a"), m(3, "b"), m(4, "me")], true) == ["Na 的 2 条消息已撤回", "Nb 的消息已撤回", "你的消息已撤回"])
        #expect(said([m(4, "me"), m(5, "me")], true) == ["你的 2 条消息已撤回"], "也可能是管理员撤的，不说成自己撤的")
        #expect(said([m(1, "a"), m(2, "a"), m(3, "b"), m(4, "me"), m(5, "me")], false) == ["Na 撤回了 2 条消息", "Nb 撤回了一条消息", "你撤回了 2 条消息"], "没开着时还是原来的说法")
    }
    @Test func 撤回以后引用和草稿也跟着变() async throws {
        let (s, g, box) = try await ready(); defer { box.close() }
        let m = try other(s, g), ms = s.conversations[g.id]!.messages, i = try #require(ms.firstIndex { $0.seq != m.seq && !$0.recalled && !$0.isTip })
        let q = Quote(seq: m.seq, name: m.name, summary: m.summary); s.conversations[g.id]!.messages[i].quote = q; s.quotes[g.id] = q
        func out(_ id: String, _ st: Outgoing.State, maybe: Bool = false) -> Outgoing { var o = Outgoing(id: id, text: "x", quote: q, state: st, at: Date(), after: 1); o.maybeSent = maybe; return o }
        s.conversations[g.id]!.outgoing = [out("1", .failed("没发出去")), out("2", .unknown), out("3", .failed("没发出去"), maybe: true)]
        let k = try #require(s.groups.firstIndex { $0.id == g.id }); s.groups[k].lastSeq = m.seq; s.groups[k].lastText = "原文"
        #expect(await s.recallOther(m, name: m.name, in: g.id) == .done)
        #expect(s.conversations[g.id]!.messages[i].quote?.recalled == true && s.quotes[g.id] == nil, "引用框里不再露出原文，输入框上的引用放掉")
        #expect(s.conversations[g.id]!.outgoing.map { $0.quote == nil } == [true, false, false], "只改肯定没进群的：重发才发得出去")
        #expect(s.group(g.id)?.lastText.contains("原文") == false && s.group(g.id)?.lastText.contains("撤回") == true)
    }
    @Test func 别处撤回的_引用它的也跟着变() {
        func m(_ n: Int, quote: Int? = nil, recalled: Bool = false) -> ChatMessage { var x = ChatMessage(try! JSONValue(data: Data(#"{"msg_seq":\#(n),"sender_user_id":"a","sent_at":\#(n),"recalled":\#(recalled),"body":[]}"#.utf8))); if let quote { x.quote = Quote(seq: quote, name: "a", summary: "原文") }; return x }
        let have = [m(1), m(2, quote: 1), m(3)]
        guard case let .merged(l, added) = Sync.merge(have, MessagePage(messages: [m(1, recalled: true)], hasMore: false), query: .after(0)) else { Issue.record("该有变化"); return }
        #expect(added == 0 && l[1].quote?.recalled == true && l[2].quote == nil)
        #expect(Sync.merge(l, MessagePage(messages: [m(1), m(2, quote: 1)], hasMore: false), query: .after(0)) == .unchanged, "接口还没跟上的那几秒，不来回变")
    }
    @Test func 隔久了再打开_从头再取成员() async throws {
        let (s, g, box) = try await ready(); defer { box.close() }
        await s.loadMembers(g.id); await s.loadMembers(g.id, more: true); let n = try #require(s.members[g.id]?.items.count)
        await s.loadMembers(g.id); #expect(s.members[g.id]?.page == 2, "刚取过的不再取")
        let id = try other(s, g).senderID; #expect(await s.silence(id, name: "x", in: g.id, span: .day) == .done); s.silences = [:]
        s.ageMembers(g.id); await s.loadMembers(g.id)
        #expect(s.members[g.id]?.page == 2 && s.members[g.id]?.turn == 3 && s.members[g.id]?.items.count == n && Set(s.members[g.id]!.items.map(\.id)).count == n, "手里的不丢、不重")
        #expect(s.silence(of: id, in: g.id) != nil)
        // 第二页的人在别处被解除了，本机还记着；列表里多出来的、这次没取到的人，旧的记录也不算数
        let far = s.members[g.id]!.items[60].id; var ghost = s.members[g.id]!.items[60]; ghost.id = "ghost"; s.members[g.id]!.items.append(ghost)
        for u in [far, "ghost"] { s.silences[ChatStore.silenceKey(g.id, u)] = SilenceNote(silence: Silence(until: nil), at: .distantPast) }
        s.ageMembers(g.id); await s.loadMembers(g.id)
        #expect(s.silence(of: far, in: g.id) == nil && s.knowsSilence(of: far, in: g.id) && s.silence(of: "ghost", in: g.id) == nil && !s.knowsSilence(of: "ghost", in: g.id))
    }
    @Test func 重取到一半断了_刚做的还在_下次从头再取() async throws {
        let (s, g, box) = try await ready(); defer { box.close() }
        await s.loadMembers(g.id); await s.loadMembers(g.id, more: true)
        let far = s.members[g.id]!.items[60].id, near = s.members[g.id]!.items[61].id
        s.silences[ChatStore.silenceKey(g.id, far)] = SilenceNote(silence: Silence(until: nil), at: Date().addingTimeInterval(-60))
        s.silences[ChatStore.silenceKey(g.id, near)] = SilenceNote(silence: Silence(until: nil), at: Date().addingTimeInterval(-900))
        s.ageMembers(g.id); let t = Task { await s.loadMembers(g.id) }; t.cancel(); await t.value
        let l = s.members[g.id]!; #expect(!l.loading && l.page == 2 && l.at == .distantPast)
        #expect(s.silence(of: far, in: g.id) != nil && s.silence(of: near, in: g.id) == nil, "一分钟前知道的留着，一刻钟前的不算数")
        await s.loadMembers(g.id); #expect(s.members[g.id]!.at > .distantPast && s.members[g.id]!.page == 2)
    }
    @Test func 进群才发现引用的那条撤回了() async throws {
        let (s, g, box) = try await ready(); defer { box.close() }
        let m = try other(s, g); #expect(await s.recallOther(m, name: m.name, in: g.id) == .done)
        s.quotes[g.id] = Quote(seq: m.seq, name: m.name, summary: "原文"); await s.loadLatest(g.id)
        #expect(s.quotes[g.id] == nil, "上次的草稿带着引用，也放掉")
    }
    @Test func 晚到的旧结果不盖掉刚做的() async throws {
        let (s, g, box) = try await ready(); defer { box.close() }
        let m = try other(s, g), asked = Date(); #expect(await s.silence(m.senderID, name: m.name, in: g.id, span: .day) == .done)
        let old = Member(try JSONValue(data: Data(#"{"user_id":"\#(m.senderID)","muted":false}"#.utf8)))
        s.noteSilences([old], in: g.id, asked: asked); #expect(s.silence(of: m.senderID, in: g.id) != nil)
        s.noteSilences([old], in: g.id); #expect(s.silence(of: m.senderID, in: g.id) == nil)
    }
}
