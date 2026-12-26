import Foundation
import Testing
import AVFoundation
import ImageIO
@testable import ChatCore

// 每个测试用自己的一份演示数据（DemoBackend.sandbox）：别的测试重置共用的那份也碰不到它；时钟是假的，往前拨多少由测试说了算
private let NOW = 1_797_000_000
private struct Box {
    let sand: DemoSandbox, api: ChatAPI
    init(live: Bool = false) { sand = DemoBackend.sandbox(now: NOW, live: live); api = ChatAPI(base: sand.base, protocols: [DemoBackend.self]) }
    func group(_ part: String) async throws -> ChatGroup { try #require(try await api.groups().groups.first { $0.name.contains(part) }, "没有名字里带「\(part)」的会话") }
    /// 直接发一个请求，看状态码和返回的 JSON（ChatAPI 把错误都翻成了 ChatError，核对接口细节要看原样的）
    func raw(_ path: String, body: [String: Any]? = nil, bytes: Data? = nil, range: String? = nil) async throws -> (status: Int, json: JSONValue, data: Data, headers: [String: String]) {
        var r = try api.request(path, body: body)
        if let bytes { r.httpMethod = "POST"; r.httpBody = bytes }
        if let range { r.setValue(range, forHTTPHeaderField: "Range") }
        let c = URLSessionConfiguration.ephemeral; c.protocolClasses = [DemoBackend.self]
        let (d, res) = try await URLSession(configuration: c).data(for: r)
        let h = res as! HTTPURLResponse
        return (h.statusCode, (try? JSONValue(data: d)) ?? .null, d, Dictionary(uniqueKeysWithValues: h.allHeaderFields.map { ("\($0.key)".lowercased(), "\($0.value)") }))
    }
    func path(_ g: ChatGroup, _ tail: String) -> String { "/social/api/chat/groups/\(ChatAPI.encode(g.id))/\(tail)" }
    func all(_ g: ChatGroup) async throws -> [ChatMessage] {
        var out = try await api.messages(g.id, .latest(limit: 100)).messages
        while let first = out.first?.seq, first > 1 { out = try await api.messages(g.id, .before(first)).messages + out }
        return out
    }
}
private func item(_ text: String, at: [String] = [], atAll: Bool = false, quote: Quote? = nil, image: Data? = nil) -> Outgoing {
    var o = Outgoing(id: UUID().uuidString.lowercased(), text: text, quote: quote, state: .sending, at: Date(), after: 0)
    o.atIDs = at; o.atAll = atAll; o.image = image
    return o
}
private func png(_ w: Int = 40, _ h: Int = 30) -> Data { DemoMedia.png("test", w, h) }
private func failure(_ f: () async throws -> Void) async -> ChatError? { do { try await f(); return nil } catch { return error as? ChatError } }

@Suite struct 演示数据 {
    @Test func 群和私聊的样子() async throws {
        let b = Box(); defer { b.sand.close() }
        let p = try await b.api.groups()
        #expect(p.connected && p.mapped && p.me == DemoBackend.me && p.imageMax == 360 * 1024 && p.mediaHosts.contains("my-imcloud.com"))
        let groups = p.groups.filter { !$0.isDirect }, direct = p.groups.filter(\.isDirect)
        #expect((12...16).contains(groups.count) && direct.count >= 3)
        // 别的同事的截图脚本按这些字找群：每个片段正好对上一个会话
        for part in ["新人问答", "压力测试", "活动通知", "交易讨论", "产品反馈", "空群", "名字特别长"] { #expect(p.groups.filter { $0.name.contains(part) }.count == 1, "\(part)") }
        #expect(Set(groups.map(\.role)) == ["Owner", "Admin", "Member"])
        #expect(groups.contains { $0.avatarURL.isEmpty } && groups.contains { !$0.avatarURL.isEmpty })
        #expect(groups.map(\.memberCount).min()! < 20 && groups.map(\.memberCount).max()! >= 3000)
        #expect(Set(p.groups.map(\.id)).count == p.groups.count)
        for d in direct { #expect(d.memberCount == 2 && d.peerID.hasPrefix("demo-2") && !d.avatarURL.isEmpty || !d.peerID.isEmpty) }
        // 未读：有 0 的、个位数的、过 99 的
        let unread = p.groups.map(\.unread)
        #expect(unread.contains(0) && unread.contains { (1...9).contains($0) } && unread.contains { $0 > 99 })
        let empty = try #require(p.groups.first { $0.name.contains("空群") })
        #expect(empty.lastSeq == 0 && empty.lastText.isEmpty && empty.lastMessageAt == 0)
    }
    @Test func 脚本没有写错的地方() {
        let w = DemoWorld(now: NOW)
        #expect(w.problems.isEmpty, "\(w.problems)")
        #expect(DemoCast.people.count >= 30 && Set(DemoCast.people.map(\.id)).count == DemoCast.people.count && Set(DemoCast.people.map(\.key)).count == DemoCast.people.count)
        #expect(DemoCast.people.filter(\.face).count > DemoCast.people.count * 3 / 4, "大部分人有头像")
        for g in w.groups {
            // 序号连着、时间不倒着走、没读的数和实际对得上
            #expect(g.msgs.enumerated().allSatisfy { $1.seq == $0 + 1 }, "\(g.name)")
            #expect(zip(g.msgs, g.msgs.dropFirst()).allSatisfy { $0.at <= $1.at }, "\(g.name)")
            #expect(g.msgs.allSatisfy { $0.at <= NOW })
            #expect(g.unread == g.msgs.filter { $0.seq > g.read && $0.who != DemoCast.me }.count, "\(g.name)")
            #expect(g.msgs.allSatisfy { $0.reply < $0.seq })
        }
        // 自定义消息的 Data 都是能解开的 JSON
        var custom = 0
        func walk(_ body: [DemoMsg.J]) {
            for e in body {
                let c = e["MsgContent"] as? DemoMsg.J ?? [:]
                if e["MsgType"] as? String == "TIMCustomElem" { custom += 1; #expect((try? JSONValue(data: Data((c["Data"] as? String ?? "").utf8)))?.isObject == true, "\(c["Desc"] ?? "")") }
                for it in c["MsgList"] as? [DemoMsg.J] ?? [] { walk(it["MsgBody"] as? [DemoMsg.J] ?? []) }
            }
        }
        for g in w.groups { for m in g.msgs where m.elems != nil { walk(m.body) } }
        #expect(custom >= 20)
    }
    @Test func 新人问答每种消息都有() async throws {
        let b = Box(); defer { b.sand.close() }
        let g = try await b.group("新人问答"), ms = try await b.all(g)
        let pieces = ms.flatMap(\.pieces)
        func has(_ what: String, _ f: (Piece) -> Bool) { let found = pieces.contains(where: f); #expect(found, "缺：\(what)") }
        has("横图") { if case let .image(_, _, w, h, _) = $0 { return w > h * 1.3 }; return false }
        has("竖图") { if case let .image(_, _, w, h, _) = $0 { return h > w * 1.3 && h > 1000 }; return false }
        has("小图") { if case let .image(_, _, w, h, _) = $0 { return w <= 200 && h <= 200 }; return false }
        has("视频") { if case let .video(c, u, _, _, s, _) = $0 { return s == 16 && u.hasSuffix("_16s.mp4") && c.hasSuffix(".png") }; return false }
        has("语音") { if case let .voice(u, s) = $0 { return s == 7 && u.hasSuffix("_7s.wav") }; return false }
        has("文件") { if case let .file(n, s, _) = $0 { return n.hasSuffix(".pdf") && s > 0 }; return false }
        // 各类卡片现在各有各的类型（合并 messages 之后），不再是通用的 .card
        has("红包") { if case let .redPacket(c) = $0 { return !c.greeting.isEmpty }; return false }
        has("代币") { if case let .token(c) = $0 { return !c.stock && !c.name.isEmpty }; return false }
        has("股票") { if case let .token(c) = $0 { return c.stock && !c.name.isEmpty }; return false }
        has("直播") { if case let .live(c) = $0 { return !c.title.isEmpty }; return false }
        has("社群") { if case let .group(c) = $0 { return !c.name.isEmpty }; return false }
        has("DApp") { if case let .dapp(c) = $0 { return !c.name.isEmpty }; return false }
        has("位置") { if case let .location(t, _, _) = $0 { return !t.isEmpty }; return false }
        has("聊天记录") { if case .relay = $0 { return true }; return false }
        for tip in ["领取了红包", "已被禁言", "已被解除禁言", "已被移出群", "本群已限制群成员发送链接"] { has(tip) { if case let .tip(s) = $0 { return s.contains(tip) }; return false } }
        #expect(ms.contains(where: \.recalled) && ms.contains { $0.quote != nil } && ms.contains(where: \.atAll))
        #expect(ms.contains { $0.atIDs.contains(DemoBackend.me) && $0.plainText.contains("@\(DemoBackend.myName)") }, "@我")
        #expect(ms.contains { $0.plainText.range(of: "0x[0-9a-fA-F]{40}", options: .regularExpression) != nil }, "合约地址样式")
        #expect(ms.contains { $0.plainText.contains("https://example.com/") })
        // 连着刷的同一段话：同一个人、5 条、16 个字以上
        let spam = Dictionary(grouping: ms.filter { $0.plainText.count >= 16 }, by: \.plainText).values.first { $0.count == 5 }
        #expect(spam.map { Set($0.map(\.senderID)).count == 1 && $0.last!.seq - $0.first!.seq == 4 } == true)
        // 合并转发里再套一层
        let raw = try await b.raw(b.path(g, "messages?limit=100"))
        let relay = raw.json["messages"].list.flatMap { $0["body"].list }.first { $0["MsgType"].text == "TIMRelayElem" }
        let inner = relay?["MsgContent"]["MsgList"].list.flatMap { $0["MsgBody"].list } ?? []
        #expect(inner.contains { $0["MsgType"].text == "TIMRelayElem" && !$0["MsgContent"]["MsgList"].list.isEmpty } && inner.contains { $0["MsgType"].text == "TIMImageElem" })
        // 表情包、[表情]、被移出群的不在成员里
        #expect(raw.json["messages"].list.contains { $0["body"].list.contains { $0["MsgContent"]["Data"].text.contains("ave_sticker") } })
        #expect(try await b.api.members(g.id, keyword: "空投").members.isEmpty)
        // 最后一条不是我发的、带别人点的表情
        #expect(ms.last?.senderID != DemoBackend.me && b.sand.reactions[g.id]?[ms.last!.seq]?.isEmpty == false)
    }
    @Test func 聊天像真的() async throws {
        let b = Box(); defer { b.sand.close() }
        let all = try await b.api.groups().groups
        // 有一个群最后几条 @ 了我
        let team = try #require(all.first { $0.name.contains("运营小组") })
        let tail = try await b.api.messages(team.id, .latest(limit: 4)).messages
        #expect(team.unread == 4 && tail.filter { $0.atIDs.contains(DemoBackend.me) }.count >= 3)
        // 跨天、有人连发、有引用、长短不一
        let trade = try await b.all(try await b.group("交易讨论"))
        #expect(trade.count > 150 && trade.last!.sentAt - trade.first!.sentAt > 86400)
        #expect(zip(trade, trade.dropFirst()).contains { $0.senderID == $1.senderID } && trade.contains { $0.quote != nil })
        #expect(Set(trade.map(\.senderID)).count >= 10 && trade.map(\.plainText.count).max()! > 25 && trade.contains { $0.plainText.count <= 3 })
        // 私聊里只有两个人
        let dm = try #require(all.first { $0.isDirect })
        #expect(Set(try await b.all(dm).map(\.senderID)).isSubset(of: [DemoBackend.me, dm.peerID]))
        #expect(try await b.api.members(dm.id).members.map(\.id) == [DemoBackend.me, dm.peerID])
        // 多个群有别人点的表情
        #expect(b.sand.reactions.count >= 5 && b.sand.reactions.values.allSatisfy { $0.values.allSatisfy { $0.values.allSatisfy { $0 > 0 } } })
        // 最新一条的摘要不是空的
        for g in all where g.lastSeq > 0 { #expect(!g.lastText.isEmpty && g.lastMessageAt <= NOW, "\(g.name)") }
    }
    @Test func 共用的那一份() async throws {
        DemoBackend.reset(live: false)
        #expect(!DemoBackend.demoReactions.isEmpty)
        #expect(try await ChatAPI(base: DemoBackend.base, protocols: [DemoBackend.self]).groups().groups.count >= 16)
    }
    @Test func 重新生成很快() {
        // 5000 条的群不能拖慢启动：取三次里最快的一次，免得别的测试正占着处理器
        let cost = (0..<3).map { _ in let t = Date(); _ = DemoWorld(now: NOW); return Date().timeIntervalSince(t) }.min()!
        #expect(cost < 0.15, "生成一份演示数据用了 \(Int(cost * 1000)) 毫秒")
    }
}

@Suite struct 演示接口 {
    @Test func 消息翻页() async throws {
        let b = Box(); defer { b.sand.close() }
        let g = try await b.group("压力测试")
        #expect(g.lastSeq == 5000)
        let latest = try await b.raw(b.path(g, "messages"))
        #expect(latest.json["messages"].list.map { $0["msg_seq"].int } == Array((4951...5000).reversed()) && latest.json["hasMore"].bool, "不带参数：最新 50 条，新到旧")
        let before = try await b.raw(b.path(g, "messages?before=11&limit=100"))
        #expect(before.json["messages"].list.map { $0["msg_seq"].int } == Array((1...10).reversed()) && !before.json["hasMore"].bool)
        let older = try await b.raw(b.path(g, "messages?before=4951&limit=50"))
        #expect(older.json["messages"].list.first?["msg_seq"].int == 4950 && older.json["hasMore"].bool)
        let after = try await b.raw(b.path(g, "messages?after=4990&limit=5"))
        #expect(after.json["messages"].list.map { $0["msg_seq"].int } == [4991, 4992, 4993, 4994, 4995] && after.json["hasMore"].bool, "after：旧到新")
        #expect(try await b.raw(b.path(g, "messages?after=4990&limit=100")).json["hasMore"].bool == false)
        #expect(try await b.raw(b.path(g, "messages?after=5000")).json["messages"].list.isEmpty)
        #expect(try await b.raw(b.path(g, "messages?limit=999")).json["messages"].list.count == 100, "最多 100")
        #expect(try await b.raw(b.path(g, "messages?limit=abc")).json["messages"].list.count == 50)
        for bad in ["before=3&after=2", "before=0", "after=-1", "before=1.5", "after=x"] {
            let r = try await b.raw(b.path(g, "messages?\(bad)"))
            #expect(r.status == 400 && r.json["error"].text == "翻页参数不对", "\(bad)")
        }
        // 字段齐全
        let m = try #require(latest.json["messages"].list.first)
        for k in ["msg_seq", "msg_id", "sender_user_id", "sender_nickname", "sender_role", "sender_avatar_url", "body", "recalled", "sent_at", "at_user_ids", "at_all", "reply"] { #expect(m[k] != .null || k == "reply", "\(k)") }
    }
    @Test func 没有的群没有的路径() async throws {
        let b = Box(); defer { b.sand.close() }
        let gone = "/social/api/chat/groups/\(ChatAPI.encode("@TGS#2NOPE"))"
        for tail in ["messages", "members"] {
            let r = try await b.raw("\(gone)/\(tail)")
            #expect(r.status == 403 && r.json["connected"].bool && r.json["error"].text.hasPrefix("没有权限"), "\(tail)")
        }
        #expect(try await b.raw("\(gone)/read", body: ["seq": 1]).status == 403)
        // 发消息、发图片被拒时不带 connected（真接口就是这样，mock/contract.mjs 核对过）
        let send = try await b.raw("\(gone)/messages", body: ["text": "x", "requestId": UUID().uuidString])
        #expect(send.status == 403 && send.json["connected"] == .null && send.json["error"].text.hasPrefix("没有权限"))
        #expect(try await b.raw("\(gone)/image", body: ["data": png().base64EncodedString(), "requestId": UUID().uuidString]).status == 403)
        #expect(try await b.raw("\(gone)/messages/3/recall", body: [:]).status == 403)
        #expect(await failure { _ = try await b.api.messages("@TGS#2NOPE", .latest(limit: 50)) } == .failed("没有权限：这个 App 账号不在允许名单里，或者不在这个群里"))
        let g = try await b.group("新人问答")
        for (p, body) in [("/social/api/chat/nothing", nil), (b.path(g, "nope"), nil), (b.path(g, "members"), [:]), (b.path(g, "read"), nil), (b.path(g, "messages/3/recall"), nil), (b.path(g, "messages/3/else"), [:]), ("/social/api/chat/groups/a/b/c/d/e/f", nil)] as [(String, [String: Any]?)] {
            let r = try await b.raw(p, body: body)
            #expect(r.status == 404 && r.json["error"].text == "没有这个接口" && r.json["ok"] == .bool(false), "\(p)")
        }
        #expect(try await b.raw("/api/nothing").status == 404)
        let badID = try await b.raw("/social/api/chat/groups/\(ChatAPI.encode("a b!"))/messages")
        #expect(badID.status == 400 && badID.json["error"].text == "ID 格式不对")
        #expect(try await b.raw(b.path(g, "messages"), bytes: Data("{不是 JSON".utf8)).json["error"].text == "请求体不是 JSON")
        #expect(try await b.raw(b.path(g, "messages"), bytes: Data("[1]".utf8)).json["error"].text == "请求内容不对")
    }
    @Test func 成员分页关键词角色排序() async throws {
        let b = Box(); defer { b.sand.close() }
        let g = try await b.group("新人问答")
        let first = try await b.api.members(g.id)
        #expect(first.members.count == 50 && first.hasMore)
        // 群主在最前，管理员其次（我是这个群的管理员），后面才是普通成员
        #expect(first.members[0].role == "Owner" && first.members.filter { $0.role == "Owner" }.count == 1)
        let admins = first.members.prefix { $0.role != "Member" }.dropFirst()
        #expect(admins.count >= 2 && admins.allSatisfy { $0.role == "Admin" } && admins.contains { $0.id == DemoBackend.me })
        #expect(first.members.drop { $0.role != "Member" }.allSatisfy { $0.role == "Member" })
        // 一页页取完：人数对得上群人数，没有重复
        var all: [Member] = [], page = 0, more = true
        while more { page += 1; let r = try await b.api.members(g.id, page: page, limit: 100); all += r.members; more = r.hasMore }
        #expect(Array(all.prefix(50)) == first.members)
        #expect(all.count == g.memberCount && Set(all.map(\.id)).count == all.count)
        #expect(try await b.api.members(g.id, page: 99).members.isEmpty)
        #expect(try await b.raw(b.path(g, "members?limit=999")).json["members"].list.count == 100, "一页最多 100")
        #expect(try await b.raw(b.path(g, "members?limit=3&page=2")).json["members"].list.map { $0["user_id"].text } == all[3..<6].map(\.id))
        // 关键词：昵称里有就算，不分大小写；也能翻页
        let mia = try await b.api.members(g.id, keyword: "mia")
        #expect(mia.members.count == 1 && mia.members[0].nickname.hasPrefix("Mia") && !mia.hasMore)
        let wide = all.filter { $0.nickname.lowercased().contains("o") }
        let p1 = try await b.api.members(g.id, keyword: "O", page: 1, limit: 5), p2 = try await b.api.members(g.id, keyword: "O", page: 2, limit: 5)
        #expect(wide.count > 10 && p1.members == Array(wide.prefix(5)) && p2.members == Array(wide[5..<10]) && p1.hasMore)
        #expect(try await b.api.members(g.id, keyword: "没有这个人").members.isEmpty)
        #expect(try await b.api.members(g.id, keyword: "  林小满 ").members.map(\.nickname) == ["林小满"], "关键词两头的空格不算")
        // 几千人的群照样翻得动；我是群主的群我排第一
        let big = try await b.group("活动通知")
        let far = try await b.api.members(big.id, page: 30, limit: 100)
        #expect(big.memberCount > 3000 && far.members.count == 100)
        let mine = try await b.group("产品反馈")
        #expect(try await b.api.members(mine.id).members.first.map { $0.id == DemoBackend.me && $0.role == "Owner" } == true)
        // 消息里的角色和成员列表里的一样
        let roles = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0.role) })
        for m in try await b.all(g) where roles[m.senderID] != nil { #expect(m.role == roles[m.senderID], "\(m.name)") }
    }
    @Test func 撤回() async throws {
        let b = Box(); defer { b.sand.close() }
        let g = try await b.group("产品反馈"), ms = try await b.all(g)
        let mine = ms.filter { $0.senderID == DemoBackend.me }
        let old = try #require(mine.first { NOW - $0.sentAt > 8 * 86400 }, "要有一条 8 天前自己发的"), fresh = try #require(mine.last { NOW - $0.sentAt < 7 * 86400 })
        let others = try #require(ms.last { $0.senderID != DemoBackend.me })
        func recall(_ seq: Any) async throws -> (Int, String) { let r = try await b.raw(b.path(g, "messages/\(seq)/recall"), body: ["text": "x"]); return (r.status, r.json["error"].text) }
        #expect(try await recall(others.seq) == (403, "只能撤回自己发的消息"))
        #expect(try await recall(old.seq) == (409, "发出超过 7 天，不能撤回了"))
        #expect(try await recall(9999).0 == 404)
        for bad in ["0", "abc", "1.5"] { #expect(try await recall(bad) == (400, "消息序号不对"), "\(bad)") }
        #expect(await failure { try await b.api.recall(g.id, seq: old.seq, text: "") } == .failed("发出超过 7 天，不能撤回了"))
        try await b.api.recall(g.id, seq: fresh.seq, text: fresh.summary)
        let after = try await b.api.messages(g.id, .after(fresh.seq - 1)).messages.first
        #expect(after?.seq == fresh.seq && after?.recalled == true && after?.pieces.isEmpty == true)
        #expect(try await recall(fresh.seq).0 == 200, "重复撤回也算成功")
        #expect(try await b.all(g).first { $0.seq == old.seq }?.recalled == false, "没撤成的原样在")
        // 引用着它的那条：引用里也标成撤回了
        let quoted = try await b.api.send(g.id, label: "", item: item("引用一条", quote: Quote(seq: others.seq, name: "", summary: "")))
        #expect(try await b.all(g).last?.quote?.seq == others.seq && quoted == ms.count + 1)
    }
    @Test func 已读() async throws {
        let b = Box(); defer { b.sand.close() }
        let g = try await b.group("交易讨论")
        #expect(g.unread == 128)
        func read(_ seq: Any) async throws -> (Int, Int) { let r = try await b.raw(b.path(g, "read"), body: ["seq": seq]); return (r.status, r.json["lastReadSeq"].int) }
        let mark = g.lastSeq - 10
        #expect(try await read(mark) == (200, mark))
        let tail = try await b.api.messages(g.id, .after(mark)).messages
        #expect(try await b.group("交易讨论").unread == tail.filter { $0.senderID != DemoBackend.me }.count)
        #expect(try await read(5) == (200, mark), "不会往回退")
        #expect(try await read(0) == (200, mark))
        #expect(try await read(g.lastSeq + 500) == (200, g.lastSeq), "不会超过最新一条")
        #expect(try await b.group("交易讨论").unread == 0)
        for bad in [-1, 1.5, "x"] as [Any] { #expect(try await read(bad).0 == 400, "\(bad)") }
        #expect(try await b.raw(b.path(g, "read"), body: [:]).json["error"].text == "消息序号不对")
        try await b.api.markRead(g.id, seq: g.lastSeq)
        // 读完以后别人再说话才算新的；自己发的不算
        _ = try await b.api.send(g.id, label: "", item: item("我自己说一句"))
        #expect(try await b.group("交易讨论").unread == 0)
    }
    @Test func 发文字() async throws {
        let b = Box(); defer { b.sand.close() }
        let g = try await b.group("新人问答")
        let one = item("你好 @林小满", at: ["demo-2001"], quote: Quote(seq: g.lastSeq, name: "", summary: ""))
        let seq = try #require(try await b.api.send(g.id, label: g.name, item: one))
        #expect(seq == g.lastSeq + 1)
        #expect(try await b.api.send(g.id, label: g.name, item: one) == seq, "同一个编号重发不会多出一条")
        let m = try #require(try await b.api.messages(g.id, .latest(limit: 5)).messages.last)
        #expect(m.seq == seq && m.senderID == DemoBackend.me && m.plainText == "你好 @林小满" && m.atIDs == ["demo-2001"] && m.quote?.seq == g.lastSeq && m.role == "Admin" && m.sentAt == NOW)
        let now = try await b.group("新人问答")
        #expect(now.lastSeq == seq && now.lastText == "我：你好 @林小满" && now.unread == 0)
        _ = try await b.api.send(g.id, label: "", item: item("大家注意", atAll: true))
        #expect(try await b.api.messages(g.id, .latest(limit: 1)).messages.last?.atAll == true)
        // 各种不收的
        func post(_ body: [String: Any]) async throws -> (Int, String) { let r = try await b.raw(b.path(g, "messages"), body: body); return (r.status, r.json["error"].text) }
        let rid = UUID().uuidString
        #expect(try await post(["text": "   ", "requestId": rid]) == (400, "请填写回复内容"))
        #expect(try await post(["text": String(repeating: "字", count: 1001), "requestId": rid]) == (400, "回复内容最多 1000 个字"))
        #expect(try await post(["text": String(repeating: "字", count: 1000), "requestId": UUID().uuidString]).0 == 200)
        #expect(try await post(["text": "x", "requestId": "不是编号"]) == (400, "请求编号不对"))
        #expect(try await post(["text": "x"]) == (400, "请求编号不对"))
        #expect(try await post(["text": "x", "requestId": rid, "atUserIds": "demo-2001"]).0 == 400)
        #expect(try await post(["text": "x", "requestId": rid, "atUserIds": ["a b"]]).0 == 400)
        #expect(try await post(["text": "x", "requestId": rid, "atUserIds": (0..<31).map { "u\($0)" }]) == (400, "要 @ 的人不对，一条最多 @ 30 个人"))
        #expect(try await post(["text": "x", "requestId": rid, "atUserIds": ["demo-9999"]]) == (400, "没有发出去：要 @ 的人已经不在群里了"))
        #expect(try await post(["text": "x", "requestId": rid, "atUserIds": ["demo-2031"]]).0 == 400, "被移出群的人 @ 不到")
        #expect(try await post(["text": "x", "requestId": rid, "replySeq": 0]) == (400, "要引用的消息不对"))
        #expect(try await post(["text": "x", "requestId": rid, "replySeq": 99999]) == (404, "没有发出去：要引用的消息找不到了，可能已经撤回"))
        #expect(try await b.api.messages(g.id, .latest(limit: 1)).messages.last?.seq == seq + 2, "被拒的都没进群")
    }
    @Test func 测试用的口子() async throws {
        let b = Box(); defer { b.sand.close() }
        let g = try await b.group("活动通知")
        #expect(await failure { _ = try await b.api.send(g.id, label: "", item: item("失败：被禁言")) } == .failed("没有发出去：这个 App 账号被禁言了"))
        #expect(await failure { _ = try await b.api.send(g.id, label: "", item: item("网关坏了")) } == .unknownOutcome)
        let gateway = try await b.raw(b.path(g, "messages"), body: ["text": "网关", "requestId": UUID().uuidString])
        #expect(gateway.status == 502 && gateway.headers["content-type"]?.hasPrefix("text/html") == true && gateway.json == .null)
        #expect(try await b.group("活动通知").lastSeq == g.lastSeq, "失败、网关都没有进群")
        // 超时：回 504 unknown，但消息其实进群了；同一个编号再发一次还是那一条
        let slow = item("超时了吗")
        #expect(await failure { _ = try await b.api.send(g.id, label: "", item: slow) } == .unknownOutcome)
        let r = try await b.raw(b.path(g, "messages"), body: ["text": "超时了吗", "requestId": slow.id])
        #expect(r.status == 504 && r.json["unknown"].bool)
        let last = try await b.api.messages(g.id, .latest(limit: 2)).messages
        #expect(last.last?.plainText == "超时了吗" && last.last?.seq == g.lastSeq + 1)
    }
    @Test func 发图片() async throws {
        let b = Box(); defer { b.sand.close() }
        let g = try await b.group("产品反馈"), pic = png(64, 48), one = item("", image: pic)
        let seq = try #require(try await b.api.sendImage(g.id, label: g.name, item: one))
        #expect(seq == g.lastSeq + 1)
        #expect(try await b.api.sendImage(g.id, label: g.name, item: one) == seq, "重发不重复")
        let m = try #require(try await b.api.messages(g.id, .latest(limit: 1)).messages.last)
        guard case let .image(thumb, full, w, h, _) = try #require(m.pieces.first) else { Issue.record("该是图片"); return }
        #expect(m.seq == seq && m.senderID == DemoBackend.me && w == 64 && h == 48)
        #expect(try await b.group("产品反馈").lastText == "我：[图片]")
        // 传上去的能原样取回来（原图和缩略图地址都行）
        for u in [full, thumb] {
            let path = try #require(b.api.mediaPath(u, hosts: ["my-imcloud.com"]))
            #expect(try await b.api.media(path: path) == pic)
        }
        // 另一份演示数据里没有这张
        let other = Box(); defer { other.sand.close() }
        #expect(try await other.api.media(path: try #require(other.api.mediaPath(full, hosts: ["my-imcloud.com"]))) != pic)
        // 校验：格式看文件头，大小有上限，编号要对
        func post(_ data: Data, rid: String = UUID().uuidString) async throws -> (Int, String) { let r = try await b.raw(b.path(g, "image"), body: ["data": data.base64EncodedString(), "requestId": rid]); return (r.status, r.json["error"].text) }
        let invalid = "没有发出去：图片打不开或者格式不对，支持 JPG、PNG、GIF、WebP"
        #expect(try await post(Data("这不是图片这不是图片".utf8)) == (400, invalid))
        #expect(try await post(Data()) == (400, invalid))
        #expect(try await post(Data([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 1, 2, 3, 4, 5, 6])) == (400, invalid), "文件头对、里面是坏的")
        #expect(try await b.raw(b.path(g, "image"), body: ["data": "不是 base64!", "requestId": UUID().uuidString]).json["error"].text == invalid)
        #expect(try await post(pic, rid: "x") == (400, "请求编号不对"))
        var big = pic; big.append(Data(count: 360 * 1024 + 1 - pic.count))
        #expect(try await post(big) == (400, "没有发出去：图片太大了"))
        var huge = pic; huge.append(Data(count: 600 * 1024))
        #expect(try await post(huge).0 == 413, "比请求体上限还大")
        #expect(await failure { _ = try await b.api.sendImage(g.id, label: "", item: item("", image: big)) } == .failed("没有发出去：图片太大了"))
        for type in ["image/jpeg": [0xff, 0xd8, 0xff, 0xe0], "image/gif": Array("GIF89a".utf8), "image/webp": Array("RIFF0000WEBP".utf8)] as [String: [UInt8]] { #expect(DemoWorld.imageType(Data(type.value + [UInt8](repeating: 0, count: 12))) == type.key) }
        #expect(try await b.api.messages(g.id, .latest(limit: 1)).messages.last?.seq == seq, "被拒的都没进群")
    }
    @Test func 登录和别的接口() async throws {
        let b = Box(); defer { b.sand.close() }
        #expect(try await b.api.loginOptions() == (true, false))
        #expect(try await b.api.displayName() == DemoBackend.myName)
        await b.api.logout()
        let g = try await b.group("新人问答")
        #expect(try await b.raw(b.path(g, "speech"), body: ["seq": 1, "url": "https://x/y.wav"]).json["text"].text.isEmpty == false)
        #expect(try await b.raw(b.path(g, "speech"), body: ["seq": 1, "url": "ftp://x"]).status == 400)
    }
}

@Suite struct 演示活起来 {
    @Test func 不开就没人说话() async throws {
        let b = Box(); defer { b.sand.close() }
        let before = try await b.api.groups().groups.map(\.lastSeq)
        let g = try await b.group("新人问答")
        _ = try await b.api.send(g.id, label: "", item: item("有人吗"))
        b.sand.advance(by: 600)
        var after = try await b.api.groups().groups.map(\.lastSeq)
        after[after.firstIndex(of: g.lastSeq + 1)!] -= 1
        #expect(after.sorted() == before.sorted())
    }
    @Test func 不定时有人说话而且每次都一样() async throws {
        func run() async throws -> [String] {
            let b = Box(live: true); defer { b.sand.close() }
            let start = try await b.api.groups().groups
            for _ in 0..<120 { b.sand.advance(by: 2.5) }
            var out: [String] = []
            for g in try await b.api.groups().groups {
                let old = start.first { $0.id == g.id }!.lastSeq
                guard g.lastSeq > old else { continue }
                #expect(!g.isDirect && !g.name.contains("空群"))
                for m in try await b.api.messages(g.id, .after(old)).messages { out.append("\(m.sentAt - NOW) \(g.name) \(m.name)：\(m.summary)") }
            }
            return out.sorted { Int($0.split(separator: " ")[0])! < Int($1.split(separator: " ")[0])! }
        }
        let a = try await run(), b = try await run()
        #expect(a == b, "同样的时间走两遍，冒出来的消息一模一样")
        // 五分钟里：十几到几十条，分在好几个群，间隔不是固定的，偶尔有图
        let times = a.map { Int($0.split(separator: " ")[0])! }
        #expect((15...120).contains(a.count), "\(a.count) 条") 
        #expect(Set(a.map { $0.split(separator: " ")[1] }).count >= 3 && a.contains { $0.hasSuffix("[图片]") })
        #expect(Set(zip(times, times.dropFirst()).map { $1 - $0 }).count >= 6 && times.allSatisfy { $0 > 0 && $0 <= 300 })
        #expect(!a.contains { $0.contains(DemoBackend.myName + "：") }, "不会替我说话")
    }
    @Test func 我发了以后有人回() async throws {
        let b = Box(live: true); defer { b.sand.close() }
        // 冷清的群里发一句：1–3 秒后有人回，早了没有
        let g = try await b.group("产品反馈")
        let seq = try #require(try await b.api.send(g.id, label: "", item: item("大家看一下新版")))
        b.sand.advance(by: 0.9)
        #expect(try await b.api.messages(g.id, .after(seq)).messages.isEmpty)
        b.sand.advance(by: 2.2)
        let reply = try await b.api.messages(g.id, .after(seq)).messages
        #expect(reply.count == 1 && reply[0].senderID != DemoBackend.me && (1...3).contains(reply[0].sentAt - NOW) && !reply[0].plainText.isEmpty)
        #expect(try await b.api.members(g.id, keyword: reply[0].senderID).members.count == 1, "回的人是这个群里的")
        #expect(try await b.group("产品反馈").unread == 1)
        // @ 了谁就由谁回，而且引用着我那条
        let at = try #require(try await b.api.send(g.id, label: "", item: item("@山竹 麻烦再截一张", at: ["demo-2015"])))
        b.sand.advance(by: 3.1)
        let named = try await b.api.messages(g.id, .after(at)).messages
        #expect(named.map(\.senderID) == ["demo-2015"] && named[0].quote?.seq == at)
        // 没带账号、只在字里写了 @昵称：也是那个人回
        let typed = try #require(try await b.api.send(g.id, label: "", item: item("@阿布 排序那个你再试试")))
        b.sand.advance(by: 3.1)
        #expect(try await b.api.messages(g.id, .after(typed)).messages.map(\.name) == ["阿布"])
        // @所有人：有两个人应一声
        let everyone = try #require(try await b.api.send(g.id, label: "", item: item("@所有人 下午三点开会", atAll: true)))
        b.sand.advance(by: 5)
        let both = try await b.api.messages(g.id, .after(everyone)).messages
        #expect(both.count == 2 && Set(both.map(\.senderID)).count == 2)
        // 私聊：对方回
        let dms = try await b.api.groups().groups.filter(\.isDirect)
        let dm = try #require(dms.first)
        let mine = try #require(try await b.api.send(dm.id, label: "", item: item("在吗")))
        b.sand.advance(by: 3.1)
        #expect(try await b.api.messages(dm.id, .after(mine)).messages.map(\.senderID) == [dm.peerID])
        // 英文群用英文回；发图也有人回；重发同一条不会再招来一个回复
        let en = try await b.group("English"), hi = item("morning all")
        let s1 = try #require(try await b.api.send(en.id, label: "", item: hi)); _ = try await b.api.send(en.id, label: "", item: hi)
        b.sand.advance(by: 3.1)
        // 这个群自己也会冒消息：只看我发出去以后 3 秒内的
        let since = try await b.api.messages(en.id, .after(s1 - 1)).messages, sentAt = since[0].sentAt
        let enReply = since.dropFirst().filter { $0.sentAt - sentAt <= 3 }
        #expect(enReply.count == 1 && enReply.first?.plainText.unicodeScalars.contains { $0.isASCII && $0.properties.isAlphabetic } == true && since[0].seq == s1)
        let pic = try #require(try await b.api.sendImage(g.id, label: "", item: item("", image: png())))
        b.sand.advance(by: 3.1)
        #expect(try await b.api.messages(g.id, .after(pic)).messages.count == 1)
        // 没发成的不回
        let last = try await b.group("产品反馈").lastSeq
        _ = await failure { _ = try await b.api.send(g.id, label: "", item: item("失败")) }
        b.sand.advance(by: 3.1)
        #expect(try await b.group("产品反馈").lastSeq == last)
    }
}

@Suite struct 演示媒体 {
    private func media(_ b: Box, _ url: String, _ kind: ChatAPI.MediaKind = .image) throws -> String { try #require(b.api.mediaPath(url, hosts: ["my-imcloud.com", "ave.family"], kind: kind)) }
    private func size(_ d: Data) -> (Int, Int)? {
        guard let src = CGImageSourceCreateWithData(d as CFData, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        return (img.width, img.height)
    }
    @Test func 图片现画() async throws {
        let b = Box(); defer { b.sand.close() }
        for (name, w, h) in [("shot-points", 640, 400), ("poster-ama", 360, 640), ("chart-4h", 600, 360), ("photo-sunset", 320, 200), ("sticker-happy", 240, 240), ("clip-tour", 360, 640), ("face-demo-2001-u6797", 96, 96), ("avatar-A1-u65b0", 96, 96), ("token-DEMO-u0044", 64, 64), ("anything", 45, 30)] {
            let d = try await b.api.media(path: try media(b, "\(DemoMsg.media)/\(name)_\(w)x\(h).png"))
            #expect(size(d).map { $0 == (w, h) } == true, "\(name)")
            #expect(d == DemoMedia.png(name, w, h), "同一个地址每次画出来一样")
        }
        #expect(DemoMedia.png("face-demo-2001-u6797", 96, 96) != DemoMedia.png("face-demo-2003-u004d", 96, 96))
        // 特别大的图不照着画几千像素
        let huge = try await b.api.media(path: try media(b, "\(DemoMsg.media)/photo-big_8000x4000.png"))
        #expect(size(huge).map { $0 == (1600, 800) } == true)
        // 画一张大图要快
        let t = Date(); _ = DemoMedia.png("chart-speed", 1200, 720)
        #expect(Date().timeIntervalSince(t) < 0.5)
        // 演示数据里每个人的头像、每个群的头像、每张图都取得到
        let p = try await b.api.groups()
        for g in p.groups where !g.avatarURL.isEmpty { #expect(size(try await b.api.media(path: try media(b, g.avatarURL))) != nil, "\(g.name)") }
        let g = try #require(p.groups.first { $0.name.contains("新人问答") })
        for m in try await b.all(g) {
            if !m.avatarURL.isEmpty, m.seq % 7 == 0 { #expect(size(try await b.api.media(path: try media(b, m.avatarURL))) != nil) }
            for case let .image(thumb, _, _, _, _) in m.pieces { #expect(size(try await b.api.media(path: try media(b, thumb))) != nil, "\(thumb)") }
        }
    }
    @Test func 地址不对的不给() async throws {
        let b = Box(); defer { b.sand.close() }
        func get(_ u: String, t: String = "") async throws -> (Int, String) { let r = try await b.raw("/social/api/chat/media?u=\(ChatAPI.encode(u))\(t)"); return (r.status, r.json["error"].text) }
        #expect(try await get("https://evil.example.test/a_10x10.png") == (403, "这个图片地址不在允许的范围里"))
        #expect(try await get("http://\(DemoMsg.mediaHost)/fake/a_10x10.png").0 == 403)
        #expect(try await get("https://evil-my-imcloud.com/a_10x10.png").0 == 403)
        #expect(try await get("") == (400, "缺少图片地址"))
        #expect(try await get("https://other.my-imcloud.com/a_10x10.png") == (502, "图片取不到（HTTP 404）"))
        #expect(try await get("\(DemoMsg.media)/没有尺寸.png").0 == 502)
        #expect(try await get("\(DemoMsg.media)/clip_10x10.mp4", t: "&t=video") == (502, "视频取不到（HTTP 404）"))
        #expect(try await get("\(DemoMsg.media)/voice.m4a", t: "&t=audio") == (502, "语音取不到（HTTP 404）"))
        #expect(try await b.raw("/social/api/chat/media?u=x", body: [:]).status == 404)
    }
    @Test func 语音真的能播() async throws {
        let b = Box(); defer { b.sand.close() }
        let g = try await b.group("新人问答")
        let voice = try #require(try await b.all(g).flatMap(\.pieces).compactMap { p -> (String, Int)? in if case let .voice(u, s) = p { return (u, s) }; return nil }.first)
        let r = try await b.api.mediaData(path: try media(b, voice.0, .audio))
        #expect(r.mime == "audio/wav" && String(decoding: r.data.prefix(4), as: UTF8.self) == "RIFF" && r.data.count == 44 + voice.1 * DemoMedia.sampleRate * 2)
        let player = try AVAudioPlayer(data: r.data)
        #expect(abs(player.duration - Double(voice.1)) < 0.05, "时长和消息里写的对得上")
        // 不是一段静音，也没有削顶
        let pcm = r.data.dropFirst(44).withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
        #expect(pcm.map { abs(Int($0)) }.max()! > 4000 && pcm.map { abs(Int($0)) }.max()! < 32000 && Set(pcm.prefix(4000)).count > 50)
        #expect(DemoMedia.wav("a", seconds: 3) == DemoMedia.wav("a", seconds: 3) && DemoMedia.wav("a", seconds: 3) != DemoMedia.wav("b", seconds: 3))
        // 带 Range 取一段
        let part = try await b.raw(try media(b, voice.0, .audio), range: "bytes=0-43")
        #expect(part.status == 206 && part.data.count == 44 && part.headers["content-range"] == "bytes 0-43/\(r.data.count)")
        #expect(try await b.raw(try media(b, voice.0, .audio), range: "bytes=99999999-").status == 416)
    }
    @Test func 视频真的能播() async throws {
        let b = Box(); defer { b.sand.close() }
        // 做一段短的（2 秒），省时间；演示数据里那段 16 秒的只核对地址
        let url = (DemoMsg.video("clip-test", 180, 320, seconds: 2)["MsgContent"] as! DemoMsg.J)["VideoUrl"] as! String
        let r = try await b.api.mediaData(path: try media(b, url, .video))
        #expect(r.mime == "video/mp4" && r.data.count > 2000)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("demo-test-\(UUID().uuidString).mp4")
        try r.data.write(to: file); defer { try? FileManager.default.removeItem(at: file) }
        let asset = AVURLAsset(url: file)
        #expect(abs(try await asset.load(.duration).seconds - 2) < 0.15, "时长和 VideoSecond 对得上")
        let track = try #require(try await asset.loadTracks(withMediaType: .video).first)
        let dims = try await track.load(.naturalSize)
        #expect(dims == CGSize(width: 180, height: 320))
        // 真能解出画面
        let gen = AVAssetImageGenerator(asset: asset)
        let frame = try await gen.image(at: CMTime(value: 1, timescale: 1)).image
        #expect(frame.width == 180 && frame.height == 320)
        #expect(try await b.api.mediaData(path: try media(b, url, .video)).data == r.data, "第二次直接拿现成的")
        let part = try await b.raw(try media(b, url, .video), range: "bytes=10-19")
        #expect(part.status == 206 && part.data == r.data.subdata(in: 10..<20))
        // 封面也取得到
        let cover = (DemoMsg.video("clip-test", 180, 320, seconds: 2)["MsgContent"] as! DemoMsg.J)["ThumbUrl"] as! String
        #expect(size(try await b.api.media(path: try media(b, cover))).map { $0 == (180, 320) } == true)
    }
    @Test func 视频能取成文件再播() async throws {
        // 播放器用的那条路：ChatAPI 自己的会话边收边写（演示数据和正式站同一条）
        let b = Box(); defer { b.sand.close() }
        let j = DemoMsg.video("clip-test", 180, 320, seconds: 2)["MsgContent"] as! DemoMsg.J
        let path = try media(b, j["VideoUrl"] as! String, .video)
        let got = try await b.api.mediaFile(path: path)
        let file = got.file.appendingPathExtension("mp4"); try FileManager.default.moveItem(at: got.file, to: file); defer { try? FileManager.default.removeItem(at: file) }
        let whole = try await b.api.mediaData(path: path).data, saved = try Data(contentsOf: file)
        #expect(got.mime == "video/mp4" && saved == whole, "和整段取的一字不差")
        #expect(abs(try await AVURLAsset(url: file).load(.duration).seconds - 2) < 0.15)
        // 封面是图片：不当视频交出去
        #expect(await failure { _ = try await b.api.mediaFile(path: try media(b, j["ThumbUrl"] as! String)) } == .failed("内容取不到"))
        #expect(await failure { _ = try await b.api.mediaFile(path: try media(b, "\(DemoMsg.media)/clip_10x10.mp4", .video)) } == .failed("内容取不到"), "中转回 502")
    }
    @Test func 文件回一小段() async throws {
        let b = Box(); defer { b.sand.close() }
        let g = try await b.group("新人问答")
        let url = try #require(try await b.all(g).flatMap(\.pieces).compactMap { p -> String? in if case let .file(_, _, u) = p { return u }; return nil }.first)
        let r = try await b.api.mediaData(path: try media(b, url))
        #expect(r.mime == "application/pdf" && String(decoding: r.data.prefix(5), as: UTF8.self) == "%PDF-" && r.data.count < 4096)
        #expect(try await b.api.mediaData(path: try media(b, "\(DemoMsg.media)/files/a.xlsx")).data.isEmpty == false)
    }
}
