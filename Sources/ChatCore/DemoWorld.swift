import Foundation
import ImageIO

struct DemoReply {
    var status: Int, type: String, data: Data
    var headers: [String: String] = [:]
    static func json(_ status: Int, _ o: [String: Any]) -> DemoReply { DemoReply(status: status, type: "application/json; charset=utf-8", data: (try? JSONSerialization.data(withJSONObject: o)) ?? Data()) }
}

/// 一条消息。5000 条的群也只存这点东西，要回给界面时才拼成接口的样子
struct DemoMessage {
    var seq: Int
    var who: Int
    var text: String?
    var elems: [DemoMsg.J]?
    var at: Int
    /// 引用的那条的序号
    var reply = 0
    var ats: [String] = []
    var atAll = false
    var recalled = false
    var body: [DemoMsg.J] { elems ?? (text.map { [DemoMsg.text($0)] } ?? []) }
    var summary: String { recalled ? "" : body.map(DemoMsg.summary).joined(separator: " ") }
}

struct DemoGroup {
    var id: String, name: String, avatar: String
    /// 群人数（成员列表也凑到这么多）
    var members: Int
    /// 我的角色
    var role = "Member"
    var owner = 0
    var admins: [Int] = []
    /// 在这个群里说话的人
    var people: [Int] = []
    /// 被移出群的：成员列表里没有
    var removed: Set<Int> = []
    var direct = false
    var peer = 0
    var msgs: [DemoMessage] = []
    var read = 0
    /// 没读的、别人发的有几条：跟着发消息、标已读改，群列表不用每次把几千条数一遍
    var unread = 0
    /// live 模式下接着聊的话（「A: …｜B: …」），空的 = 这个群不会自己冒消息
    var chatter: [String] = []
    var chatterAt = 0
    var weight = 1
    /// 正被禁言的人 → 到什么时候（秒；0 = 永久）
    var silenced: [Int: Int] = [:]

    func role(of who: Int) -> String { who == DemoCast.system ? "" : who == DemoCast.me ? role : who == owner ? "Owner" : admins.contains(who) ? "Admin" : "Member" }
    /// 排在前面的固定成员：群主、管理员、我、说过话的人
    var fixed: [Int] {
        var seen = Set<Int>(), out: [Int] = []
        let mine = role == "Owner" ? 0 : role == "Admin" ? 1 : 2
        for w in (mine == 0 ? [DemoCast.me] : [owner]) + (mine == 1 ? [DemoCast.me] : []) + admins + (mine == 2 ? [DemoCast.me] : []) + people where !removed.contains(w) && w != DemoCast.system && seen.insert(w).inserted { out.append(w) }
        return out
    }
    /// 凑人数的成员从第几个开始取（每个群错开，不然所有群都是同一批人）
    var fillerFrom: Int { Int(DemoRNG.hash(id) % 400) }
    func memberCount(fixed n: Int) -> Int { direct ? 2 : max(members, n) }
    func isMember(_ uid: String) -> Bool {
        if let w = DemoCast.byID[uid] { return fixed.contains(w) }
        guard uid.hasPrefix("demo-3"), let n = Int(uid.dropFirst(6)) else { return false }
        let f = fixed.count
        return n >= fillerFrom && n < fillerFrom + memberCount(fixed: f) - f
    }

    /// 加一条，回序号
    @discardableResult mutating func push(_ who: Int, text: String? = nil, elems: [DemoMsg.J]? = nil, at: Int, reply: Int = 0, ats: [String] = [], atAll: Bool = false, recalled: Bool = false) -> Int {
        let seq = msgs.count + 1
        msgs.append(DemoMessage(seq: seq, who: who, text: text, elems: elems, at: at, reply: reply > 0 && reply < seq ? reply : 0, ats: ats, atAll: atAll, recalled: recalled))
        if who != DemoCast.me, seq > read { unread += 1 }
        return seq
    }
    /// 读到第几条
    mutating func markRead(_ seq: Int) {
        let to = min(max(read, seq), msgs.count)
        if to > read { unread -= msgs[read..<to].reduce(0) { $0 + ($1.who == DemoCast.me ? 0 : 1) }; read = to }
    }
    /// 让最后 n 条别人发的算没读
    mutating func leaveUnread(_ n: Int) {
        var left = n, at = msgs.count
        while left > 0, at > 0 { if msgs[at - 1].who != DemoCast.me { left -= 1 }; at -= 1 }
        read = at; unread = n - left
    }

    func json(_ m: DemoMessage) -> DemoMsg.J {
        var r: Any = NSNull()
        if m.reply > 0, m.reply <= msgs.count { let q = msgs[m.reply - 1]; r = ["msg_seq": q.seq, "sender_user_id": DemoCast.id(q.who), "sender_nickname": DemoCast.nick(q.who), "summary": q.summary, "recalled": q.recalled] as DemoMsg.J }
        return ["msg_seq": m.seq, "msg_id": "demo-\(id.suffix(2))-\(m.seq)", "sender_user_id": DemoCast.id(m.who), "sender_nickname": DemoCast.nick(m.who), "sender_role": role(of: m.who), "sender_avatar_url": DemoCast.avatar(m.who),
                "body": m.recalled ? NSNull() : m.body as Any, "recalled": m.recalled, "sent_at": m.at, "at_user_ids": m.ats, "at_all": m.atAll, "reply": r]
    }
    func member(_ who: Int) -> DemoMsg.J { ["user_id": DemoCast.id(who), "nickname": DemoCast.nick(who), "role": role(of: who), "avatar_url": DemoCast.avatar(who), "muted": silenced[who] != nil, "muted_until": silenced[who].flatMap { $0 > 0 ? $0 : nil } ?? NSNull()] }
    func summaryJSON() -> DemoMsg.J {
        let last = msgs.last
        var o: DemoMsg.J = ["group_id": id, "name": name, "avatar_url": avatar, "member_count": memberCount(fixed: fixed.count), "role": role, "last_message_at": last?.at ?? 0, "unread_count": unread]
        if direct { o["type"] = "direct"; o["peer_id"] = DemoCast.id(peer) }
        o["last_message"] = last.map { ["msg_seq": $0.seq, "sender_user_id": DemoCast.id($0.who), "sender_nickname": DemoCast.nick($0.who), "msg_type": $0.body.first?["MsgType"] ?? "", "summary": $0.summary, "recalled": $0.recalled, "sent_at": $0.at] as DemoMsg.J } ?? NSNull()
        return o
    }
}

/// 过一会儿才冒出来的一条（有人接话、有人回我）
struct DemoEvent { var at: Double, group: Int, who: Int, text: String?, elems: [DemoMsg.J]? = nil, reply = 0 }

/// 一整份演示数据 + 假服务器的全部逻辑。接口的校验顺序、状态码、报错的话照真接口
struct DemoWorld {
    typealias J = [String: Any]
    static let imageMax = 360 * 1024, maxText = 1000, atMax = 30, recallWindow = 7 * 86400
    var groups: [DemoGroup] = []
    var index: [String: Int] = [:]
    /// 群 + 请求编号 → 已经发成的序号：同一个编号重发不会多出一条
    var done: [String: Int] = [:]
    var uploads: [String: (type: String, data: Data)] = [:]
    var reactions: [String: [Int: [String: Int]]] = [:]
    /// 生成演示数据时发现的问题（脚本里写错了人名之类），测试里查它是空的
    var problems: [String] = []
    /// live：有人自己说话、我发了消息有人回
    var live = false
    var rng = DemoRNG(20261225)
    var pending: [DemoEvent] = []
    var nextChatter = 0.0
    var chatterCount = 0
    var uploadCount = 0

    init(now: Int, live: Bool = false) {
        self.live = live
        DemoData.build(into: &self, now: now)
        // 量「会话有几百个时顺不顺」用：AVE_CHAT_MANY=400 再添这么多个只有一句话的群。平时不设
        for i in 0..<max(0, Int(ProcessInfo.processInfo.environment["AVE_CHAT_MANY"] ?? "") ?? 0) {
            guard var g = groups.filter({ !$0.direct && !$0.msgs.isEmpty }).min(by: { $0.msgs.count < $1.msgs.count }) else { break }
            g.id = "demo-many-\(i)"; g.name = "示例群 \(i + 1)"; g.msgs = [g.msgs[0]]; g.msgs[0].at = now - 90 * 86400 - i * 60; g.unread = 0; g.read = 1; g.chatter = []; groups.append(g)
        }
        for (i, g) in groups.enumerated() { index[g.id] = i }
        nextChatter = Double(now) + 5
    }

    // ---- 活起来 ----
    /// 把到点的都发出去。测试里直接给一个时间，所以是可复现的
    mutating func advance(to now: Double) {
        guard live else { return }
        // 电脑睡了一觉回来：不把攒下的一口气全补上
        if now - nextChatter > 90 { nextChatter = now }
        // 按时间先后一条条来：到点的接话、回复发出去；轮到下一段闲聊就排上
        for _ in 0..<500 {
            let due = pending.indices.filter { pending[$0].at <= now }.min { pending[$0].at < pending[$1].at }
            if nextChatter <= now, due.map({ nextChatter <= pending[$0].at }) ?? true { startChatter(at: nextChatter); continue }
            guard let due else { break }
            let e = pending.remove(at: due)
            groups[e.group].push(e.who, text: e.text, elems: e.elems, at: Int(e.at), reply: e.reply)
        }
    }
    /// 挑一个群，让几个人接着聊一小段；每隔几段有人发张图
    private mutating func startChatter(at t: Double) {
        let lively = groups.indices.filter { !groups[$0].chatter.isEmpty && groups[$0].people.count >= 3 }
        guard !lively.isEmpty else { nextChatter = t + 3600; return }
        let gi = rng.pick(lively.flatMap { Array(repeating: $0, count: groups[$0].weight) })
        chatterCount += 1
        var at = t
        if chatterCount % 5 == 0 {
            let who = rng.pick(groups[gi].people)
            let pic = rng.pick([("chart-live\(chatterCount)", 1200, 720, "刚截的图，你们看这个位置"), ("photo-live\(chatterCount)", 1280, 800, "随手拍一张"), ("shot-live\(chatterCount)", 720, 1280, "我这边显示是这样的")])
            pending.append(DemoEvent(at: at, group: gi, who: who, text: nil, elems: [DemoMsg.image(pic.0, pic.1, pic.2)]))
            at += rng.double(2...5)
            pending.append(DemoEvent(at: at, group: gi, who: who, text: pic.3))
        } else {
            let lines = groups[gi].chatter[groups[gi].chatterAt % groups[gi].chatter.count].components(separatedBy: "｜")
            groups[gi].chatterAt += 1
            var cast = rng.sample(groups[gi].people, 5)
            // 刚说完话的那个人不马上又起一个话头
            if cast.count > 1, cast[0] == groups[gi].msgs.last?.who { cast.swapAt(0, cast.count - 1) }
            for (i, line) in lines.enumerated() {
                guard let cut = line.range(of: ": "), let role = line[..<cut.lowerBound].unicodeScalars.first.map({ Int($0.value) - 65 }), role >= 0 else { continue }
                if i > 0 { at += rng.double(3...8) }
                pending.append(DemoEvent(at: at, group: gi, who: cast[role % cast.count], text: String(line[cut.upperBound...])))
            }
        }
        nextChatter = at + rng.double(9...26)
    }
    /// 我发了一条以后：隔 1–3 秒有人回一句。@ 了谁就由谁回，私聊由对方回
    private mutating func scheduleReply(_ gi: Int, to seq: Int, text: String = "", ats: [String], atAll: Bool, image: Bool, now: Double) {
        guard live else { return }
        let g = groups[gi]
        let others = g.fixed.filter { $0 != DemoCast.me }
        guard !others.isEmpty else { return }
        // 被 @ 的人：请求里带的账号；没带账号、只是字里写了「@昵称」的也算
        var named = ats.compactMap { DemoCast.byID[$0] }.filter { $0 != DemoCast.me && others.contains($0) }
        if named.isEmpty, text.contains("@") { named = others.filter { $0 <= DemoCast.people.count && text.contains("@" + DemoCast.nick($0)) } }
        let recent = g.msgs.suffix(12).map(\.who).filter { $0 > 0 && others.contains($0) }
        let english = g.msgs.suffix(8).contains { $0.who != DemoCast.me && ($0.text?.unicodeScalars.allSatisfy(\.isASCII) ?? false) && ($0.text?.count ?? 0) > 6 }
        let words = image ? (english ? ["nice one", "got it \u{1F44D}"] : ["图收到了", "\u{1F44D}", "看到了"]) : english ? ["got it", "ok \u{1F44D}", "sure", "noted, thanks"] : ["收到", "好的", "\u{1F44D}", "OK", "好，我看一下", "明白"]
        var who = g.direct ? [g.peer] : named.isEmpty ? [rng.pick(recent.isEmpty ? others : recent)] : Array(named.prefix(2))
        if atAll, named.isEmpty, others.count > 1 { who = rng.sample(others, 2) }
        var at = now
        for (i, w) in who.enumerated() {
            at += i == 0 ? rng.double(1.0...2.8) : rng.double(0.8...1.6)
            // 被 @ 的人引用着我那条回，别人就是顺口接一句
            pending.append(DemoEvent(at: at, group: gi, who: w, text: rng.pick(words), reply: named.contains(w) ? seq : 0))
        }
    }

    // ---- 接口 ----
    private static let socialID = try! NSRegularExpression(pattern: "^[A-Za-z0-9_@#-]{1,64}$")
    private static let uuid = try! NSRegularExpression(pattern: "^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", options: .caseInsensitive)
    private static let base64 = try! NSRegularExpression(pattern: "^[A-Za-z0-9+/]+={0,2}$")
    private static func ok(_ re: NSRegularExpression, _ s: String) -> Bool { re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil }
    /// 和服务端的 seqOf 一样：1 以上的整数才算，别的回 0
    private static func seqOf(_ v: Any?) -> Int {
        let n: Double? = (v as? NSNumber)?.doubleValue ?? (v as? String).flatMap { $0.isEmpty ? nil : Double($0) }
        guard let n, n >= 1, n == n.rounded(), n < 1e15 else { return 0 }
        return Int(n)
    }
    /// 图片是什么格式看文件头（服务端的 imageType）
    static func imageType(_ d: Data) -> String {
        guard d.count >= 12 else { return "" }
        let b = [UInt8](d.prefix(12))
        if b[0] == 0xff, b[1] == 0xd8, b[2] == 0xff { return "image/jpeg" }
        if Array(b[0..<8]) == [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a] { return "image/png" }
        if Array(b[0..<4]) == Array("GIF8".utf8), b[4] == 0x37 || b[4] == 0x39, b[5] == 0x61 { return "image/gif" }
        if Array(b[0..<4]) == Array("RIFF".utf8), Array(b[8..<12]) == Array("WEBP".utf8) { return "image/webp" }
        return ""
    }
    private static let noAccess = "没有权限：这个 App 账号不在允许名单里，或者不在这个群里"
    /// 上游接口拒了：本站回的时候带 connected
    private func failed(_ status: Int, _ why: String) -> DemoReply { .json(status, ["ok": false, "connected": true, "error": why]) }
    private func bad(_ why: String, _ status: Int = 400) -> DemoReply { .json(status, ["ok": false, "error": why]) }
    private let notFound = DemoReply.json(404, ["ok": false, "error": "没有这个接口"])

    mutating func handle(method: String, path p: String, query: [String: String], body: Data, now: Double) -> DemoReply {
        let get = method == "GET", time = Int(now)
        if p == "/api/login/options" { return .json(200, ["lark": true, "password": false]) }
        if p == "/api/logout" { return .json(200, ["ok": true]) }
        if p == "/api/session" { return .json(200, ["ok": true, "user": ["username": "demo", "role": "viewer", "owner": "", "name": DemoBackend.myName, "avatar": NSNull(), "systems": ["social"]] as J]) }
        guard p.hasPrefix("/social/api/chat/") else { return .json(404, ["error": "not found"]) }
        var seg: [String] = []
        for s in p.dropFirst("/social/api/chat/".count).split(separator: "/", omittingEmptySubsequences: false) { guard let d = s.removingPercentEncoding else { return bad("地址不对") }; seg.append(d) }
        let head: J = ["ok": true, "connected": true, "mapped": true]
        if get, seg == ["groups"] {
            return .json(200, head.merging(["imUserId": DemoBackend.me, "mediaHosts": ["my-imcloud.com", "ave.family", "iconaves.com"], "imageMax": Self.imageMax, "speech": false, "govern": true, "groups": groups.map { $0.summaryJSON() }]) { $1 })
        }
        let act = seg.first != "groups" ? "" : seg.count == 3 ? seg[2] : seg.count == 5 && seg[2] == "messages" && seg[4] == "recall" ? "recall" : seg.count == 5 && seg[2] == "members" && ["mute", "unmute"].contains(seg[4]) ? seg[4] : ""
        let methods = ["messages": ["GET", "POST"], "members": ["GET"], "read": ["POST"], "speech": ["POST"], "image": ["POST"], "recall": ["POST"], "mute": ["POST"], "unmute": ["POST"]]
        guard methods[act]?.contains(method) == true else { return notFound }
        guard Self.ok(Self.socialID, seg[1]) else { return bad("ID 格式不对") }
        let gi = index[seg[1]]

        if act == "members" {
            let kw = String((query["keyword"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(64)).lowercased()
            let page = max(1, Self.seqOf(query["page"])), limit = min(Self.seqOf(query["limit"]) > 0 ? Self.seqOf(query["limit"]) : 50, 100)
            guard let gi else { return failed(403, Self.noAccess) }
            groups[gi].silenced = groups[gi].silenced.filter { $0.value == 0 || $0.value > time }
            let r = members(groups[gi], keyword: kw, from: (page - 1) * limit, limit: limit)
            return .json(200, head.merging(["members": r.0, "hasMore": r.1]) { $1 })
        }
        if get {
            let before = Self.seqOf(query["before"]), after = Self.seqOf(query["after"])
            if (!(query["before"] ?? "").isEmpty && before == 0) || (!(query["after"] ?? "").isEmpty && after == 0) || (before > 0 && after > 0) { return bad("翻页参数不对") }
            let n = Self.seqOf(query["limit"]), limit = n > 0 ? min(n, 100) : 50
            guard let gi else { return failed(403, Self.noAccess) }
            let g = groups[gi], all = g.msgs
            // 序号就是下标 + 1，直接切，不用把几千条扫一遍
            if after > 0 { let from = min(after, all.count), to = min(from + limit, all.count); return .json(200, head.merging(["messages": all[from..<to].map(g.json), "hasMore": all.count > to]) { $1 }) }
            let end = before > 0 ? min(before - 1, all.count) : all.count, from = max(0, end - limit)
            return .json(200, head.merging(["messages": all[from..<end].reversed().map(g.json), "hasMore": from > 0]) { $1 })
        }

        // 写：请求体最多 256 KB，发图片放宽到图片上限的 4/3（base64）再多一点
        if body.count > (act == "image" ? (Self.imageMax * 4 + 2) / 3 + 4096 : 256 * 1024) { return bad("请求体过大", 413) }
        let parsed: Any? = body.isEmpty ? [String: Any]() : try? JSONSerialization.jsonObject(with: body, options: .fragmentsAllowed)
        if parsed == nil { return bad("请求体不是 JSON") }
        guard let b = parsed as? J else { return bad("请求内容不对") }

        if act == "read" {
            let zero = (b["seq"] as? NSNumber)?.doubleValue == 0, seq = Self.seqOf(b["seq"])
            if !zero, seq == 0 { return bad("消息序号不对") }
            guard let gi else { return failed(403, Self.noAccess) }
            groups[gi].markRead(seq)
            return .json(200, ["ok": true, "lastReadSeq": groups[gi].read])
        }
        if act == "speech" {
            let url = b["url"] as? String ?? ""
            guard Self.seqOf(b["seq"]) > 0, url.hasPrefix("http://") || url.hasPrefix("https://"), url.count <= 4096 else { return bad("语音消息不对") }
            guard gi != nil else { return failed(403, Self.noAccess) }
            return .json(200, ["ok": true, "text": "这是演示数据里的一段语音，转出来的字也是编的"])
        }
        if act == "mute" || act == "unmute" || (act == "recall" && b["requestId"] != nil) { return govern(act, seg[3], b, gi, time) }
        if act == "recall" {
            let seq = Self.seqOf(seg[3])
            if seq == 0 { return bad("消息序号不对") }
            guard let gi else { return failed(403, Self.noAccess) }
            guard seq <= groups[gi].msgs.count else { return failed(404, "找不到这条消息：可能已经撤回，或者刚发出还没同步过来，过几秒再试") }
            let m = groups[gi].msgs[seq - 1]
            guard m.who == DemoCast.me else { return failed(403, "只能撤回自己发的消息") }
            // 重复撤回也算成功
            if m.recalled { return .json(200, ["ok": true]) }
            guard time - m.at <= Self.recallWindow else { return failed(409, "发出超过 7 天，不能撤回了") }
            groups[gi].msgs[seq - 1].recalled = true
            return .json(200, ["ok": true])
        }
        let rid = b["requestId"] as? String ?? "", uuidOK = Self.ok(Self.uuid, rid), key = "\(seg[1])|\(rid.lowercased())"
        if act == "image" {
            let raw = b["data"] as? String ?? ""
            let data = Self.ok(Self.base64, raw) ? Data(base64Encoded: raw) ?? Data() : Data(), type = Self.imageType(data)
            let invalid = "没有发出去：图片打不开或者格式不对，支持 JPG、PNG、GIF、WebP"
            if type.isEmpty { return bad(invalid) }
            if data.count > Self.imageMax { return bad("没有发出去：图片太大了") }
            if !uuidOK { return bad("请求编号不对") }
            // 发消息、发图片被上游拒了：原样回，不带 connected（和看消息、撤回不一样，照真接口）
            guard let gi else { return bad(Self.noAccess, 403) }
            if let seq = done[key] { return .json(200, ["ok": true, "data": ["msg_seq": seq, "sent_at": groups[gi].msgs[seq - 1].at]]) }
            // 文件头对、里面却是坏的：上游一样说图片打不开
            guard let src = CGImageSourceCreateWithData(data as CFData, nil), let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
                  let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0 else { return bad(invalid) }
            uploadCount += 1
            let name = "upload-\(uploadCount)", elem = DemoMsg.image(name, w, h)
            // 三个尺寸的地址回的都是传上来的那一张
            for one in (elem["MsgContent"] as? J)?["ImageInfoArray"] as? [J] ?? [] { if let u = (one["URL"] as? String).flatMap(URL.init(string:)) { uploads[u.path] = (type, data) } }
            let seq = groups[gi].push(DemoCast.me, elems: [elem], at: time)
            done[key] = seq
            scheduleReply(gi, to: seq, ats: [], atAll: false, image: true, now: now)
            return .json(200, ["ok": true, "data": ["msg_seq": seq, "sent_at": time]])
        }
        // 发文字
        let text = (b["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return bad("请填写回复内容") }
        if text.unicodeScalars.count > Self.maxText { return bad("回复内容最多 \(Self.maxText) 个字") }
        if !uuidOK { return bad("请求编号不对") }
        var ids: [String] = []
        if let raw = b["atUserIds"] {
            guard let a = raw as? [Any], case let s = a.compactMap({ $0 as? String }), s.count == a.count, s.allSatisfy({ Self.ok(Self.socialID, $0) }) else { return bad("要 @ 的人不对，一条最多 @ \(Self.atMax) 个人") }
            for x in s where !ids.contains(x) { ids.append(x) }
            if ids.count > Self.atMax { return bad("要 @ 的人不对，一条最多 @ \(Self.atMax) 个人") }
        }
        let replySeq = Self.seqOf(b["replySeq"])
        if b["replySeq"] != nil, replySeq == 0 { return bad("要引用的消息不对") }
        guard let gi else { return bad(Self.noAccess, 403) }
        // 测试用的口子：按开头的字回各种失败
        if text.hasPrefix("失败") { return bad("没有发出去：这个 App 账号被禁言了", 403) }
        if text.hasPrefix("网关") { return DemoReply(status: 502, type: "text/html; charset=utf-8", data: Data("<!doctype html><title>502 Bad Gateway</title><h1>502 Bad Gateway</h1>".utf8)) }
        if done[key] == nil {
            if replySeq > 0, replySeq > groups[gi].msgs.count || groups[gi].msgs[replySeq - 1].recalled { return bad("没有发出去：要引用的消息找不到了，可能已经撤回", 404) }
            if !ids.allSatisfy(groups[gi].isMember) { return bad("没有发出去：要 @ 的人已经不在群里了") }
            let atAll = b["atAll"] as? Bool == true
            let seq = groups[gi].push(DemoCast.me, text: text, at: time, reply: replySeq, ats: ids, atAll: atAll)
            done[key] = seq
            if !text.hasPrefix("超时") { scheduleReply(gi, to: seq, text: text, ats: ids, atAll: atAll, image: false, now: now) }
        }
        // 「超时」：消息其实进群了，只是回来的路上断了
        if text.hasPrefix("超时") { return .json(504, ["ok": false, "unknown": true, "error": "结果未知（超时或返回异常），请刷新确认"]) }
        let seq = done[key] ?? 0
        return .json(200, ["ok": true, "data": ["msg_seq": seq, "sent_at": groups[gi].msgs[seq - 1].at]])
    }

    /// 撤回别人的、禁言、解除禁言。演示账号当成 App 管理员：每个群里都能用。
    /// 测试用的口子：原因以「处理中」开头的，第一次回还没有结果，追问才做
    private mutating func govern(_ act: String, _ target: String, _ b: J, _ gi: Int?, _ time: Int) -> DemoReply {
        let numbered = Self.ok(Self.uuid, b["requestId"] as? String ?? "")
        let protected = "不能对这个人操作：对方是群主、群管理员、App 管理员或受保护的账号"
        if act == "recall" {
            let seq = Self.seqOf(target)
            if seq == 0 { return bad("消息序号不对") }
            guard numbered else { return bad("请求编号不对") }
            guard let gi else { return failed(403, Self.noAccess) }
            guard seq <= groups[gi].msgs.count else { return failed(404, "找不到这条消息：可能已经撤回，或者刚发出还没同步过来，过几秒再试") }
            let m = groups[gi].msgs[seq - 1]
            if m.recalled { return .json(200, ["ok": true]) }
            guard m.who != DemoCast.system, groups[gi].role(of: m.who) == "Member" else { return failed(403, protected) }
            guard time - m.at <= Self.recallWindow else { return failed(409, "发出超过 7 天，不能撤回了") }
            groups[gi].msgs[seq - 1].recalled = true
            return .json(200, ["ok": true])
        }
        guard Self.ok(Self.socialID, target) else { return bad("用户 ID 格式不对") }
        let span = b["duration"] as? String ?? "", reason = (b["reason"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if act == "mute" {
            guard let s = SilenceSpan(rawValue: span) else { return bad("禁言时长只能选 1 天、7 天、30 天或永久") }
            if s == .forever, reason.isEmpty { return bad("永久禁言要写原因") }
        }
        guard numbered else { return bad("请求编号不对") }
        guard let gi else { return failed(403, Self.noAccess) }
        guard let who = DemoCast.who(target), groups[gi].isMember(target) else { return failed(404, "对方已经不在这个群里了") }
        guard groups[gi].role(of: who) == "Member", who != DemoCast.me else { return failed(403, protected) }
        if reason.hasPrefix("处理中"), b["again"] as? Bool != true { return .json(200, ["ok": true, "pending": true]) }
        if act == "mute", let s = SilenceSpan(rawValue: span) {
            groups[gi].silenced[who] = s.seconds.map { time + $0 } ?? 0
            // 原因只进操作记录，群里的提示不带
            groups[gi].push(DemoCast.system, elems: [DemoMsg.governance("mute", who, duration: s == .forever ? "" : span)], at: time)
        } else if groups[gi].silenced.removeValue(forKey: who) != nil {
            groups[gi].push(DemoCast.system, elems: [DemoMsg.governance("unmute", who)], at: time)
        }
        return .json(200, ["ok": true])
    }

    /// 群成员：群主、管理员在前；关键词对昵称（包含就算，不分大小写），或者整个账号。几千人的群也只拼要回的这一页
    private func members(_ g: DemoGroup, keyword kw: String, from: Int, limit: Int) -> ([J], Bool) {
        let fixed = g.direct ? [DemoCast.me, g.peer] : g.fixed
        let total = g.memberCount(fixed: fixed.count), start = g.fillerFrom
        func who(_ i: Int) -> Int { i < fixed.count ? fixed[i] : DemoCast.fillerBase + start + i - fixed.count }
        if kw.isEmpty { let to = min(from + limit, total); return (from < to ? (from..<to).map { g.member(who($0)) } : [], total > to) }
        var out: [J] = [], hit = 0
        for i in 0..<total {
            let w = who(i)
            guard DemoCast.nick(w).lowercased().contains(kw) || DemoCast.id(w).lowercased() == kw else { continue }
            if hit >= from + limit { return (out, true) }
            if hit >= from { out.append(g.member(w)) }
            hit += 1
        }
        return (out, false)
    }
}
