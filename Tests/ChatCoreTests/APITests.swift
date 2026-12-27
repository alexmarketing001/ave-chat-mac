import Foundation
import Testing
import Observation
@testable import ChatCore

/// 假网络：按路径回内容，记下收到的请求
final class Stub: URLProtocol, @unchecked Sendable {
    typealias Reply = (Int, String, [String: String])
    nonisolated(unsafe) static var handler: (URLRequest) throws -> Reply = { _ in (200, "{}", [:]) }
    nonisolated(unsafe) static var seen: [URLRequest] = []
    override class func canInit(with r: URLRequest) -> Bool { true }
    override class func canonicalRequest(for r: URLRequest) -> URLRequest { r }
    override func stopLoading() {}
    override func startLoading() {
        Self.seen.append(request)
        do {
            let (s, b, h) = try Self.handler(request)
            let res = HTTPURLResponse(url: request.url!, statusCode: s, httpVersion: nil, headerFields: h)!
            if s == 302, let to = h["Location"] { client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: URL(string: to)!), redirectResponse: res) }
            client?.urlProtocol(self, didReceive: res, cacheStoragePolicy: .notAllowed); client?.urlProtocol(self, didLoad: Data(b.utf8)); client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
}
private let GROUPS = #"{"ok":true,"connected":true,"mapped":true,"imUserId":"me","mediaHosts":["my-imcloud.com"],"groups":[{"group_id":"@TGS#2ABC","name":"示例","last_message_at":5,"unread_count":2,"last_message":{"msg_seq":3,"summary":"x","sender_user_id":"me"}}]}"#
private let ITEM = Outgoing(id: "rid", text: "hi", quote: Quote(seq: 7, name: "a", summary: "b"), state: .sending, at: Date(), after: 0)
private func make(_ h: @escaping (URLRequest) throws -> Stub.Reply) -> ChatAPI { Stub.seen = []; Stub.handler = h; let a = ChatAPI(base: .production, protocols: [Stub.self]); a.setToken("tok"); return a }

@Suite(.serialized) struct 接口 {
    @Test func 地址只认正式站和本机() {
        for ok in ["https://mkt.ave.ai", "http://127.0.0.1:18790"] { #expect(ServerBase(ok) != nil) }
        for bad in ["http://mkt.ave.ai", "https://mkt.ave.ai.evil.test", "https://evil.test", "https://mkt.ave.ai@evil.test", "http://10.0.0.1", "https://mkt.ave.ai:444", "https://mkt.ave.ai/x"] { #expect(ServerBase(bad) == nil, "\(bad)") }
    }
    @Test func 请求带会话不带来源群号编好码() async throws {
        let a = make { _ in (200, #"{"messages":[],"hasMore":false}"#, [:]) }
        _ = try await a.messages("@TGS#2A+B", .latest(limit: 50))
        let r = try #require(Stub.seen.first)
        #expect(r.url?.absoluteString == "https://mkt.ave.ai/social/api/chat/groups/%40TGS%232A%2BB/messages?limit=50")
        #expect(r.value(forHTTPHeaderField: "Cookie") == "kol_session=tok" && r.value(forHTTPHeaderField: "Origin") == nil)
        let w = try a.request("/x", body: ["a": 1]); #expect(w.httpMethod == "POST" && w.value(forHTTPHeaderField: "Content-Type") == "application/json")
    }
    @Test func 不跟着跳转走() async {
        let a = make { r in r.url?.host == "mkt.ave.ai" ? (302, "", ["Location": "https://evil.test/x"]) : (200, "{}", [:]) }
        await #expect(throws: ChatError.self) { _ = try await a.groups() }
        #expect(!Stub.seen.contains { $0.url?.host == "evil.test" })
    }
    @Test func 发送结果分清失败和不确定() async {
        func result(_ h: @escaping (URLRequest) throws -> Stub.Reply) async -> ChatError? { let a = make(h); do { _ = try await a.send("g", label: "x", item: ITEM); return nil } catch { return error as? ChatError } }
        #expect(await result { _ in (200, #"{"ok":true,"data":{"msg_seq":9}}"#, [:]) } == nil)
        #expect(await result { _ in (403, #"{"ok":false,"error":"被禁言"}"#, [:]) } == .failed("被禁言"))
        #expect(await result { _ in (504, #"{"ok":false,"unknown":true,"error":"x"}"#, [:]) } == .unknownOutcome)
        #expect(await result { _ in (502, "<html>", [:]) } == .unknownOutcome, "网关页")
        #expect(await result { _ in (200, "<html>", [:]) } == .unknownOutcome)
        #expect(await result { _ in throw URLError(.networkConnectionLost) } == .unknownOutcome)
        #expect(await result { _ in throw URLError(.cannotConnectToHost) } == .failed("连不上服务器，请检查网络"))
        #expect(await result { _ in (401, #"{"error":"需要登录"}"#, [:]) } == .unauthorized)
    }
    @Test func 图片只中转白名单() {
        let a = make { _ in (200, "", [:]) }; let h = ["my-imcloud.com"]
        #expect(a.mediaPath("https://a.my-imcloud.com/x?s=1&t=2", hosts: h) == "/social/api/chat/media?u=https%3A%2F%2Fa.my-imcloud.com%2Fx%3Fs%3D1%26t%3D2")
        for bad in ["https://evil-my-imcloud.com/x", "http://a.my-imcloud.com/x", "https://u@a.my-imcloud.com/x", "https://a.my-imcloud.com:8443/x", "file:///etc/passwd", ""] { #expect(a.mediaPath(bad, hosts: h) == nil, "\(bad)") }
    }
    @MainActor @Test func 登录过期清掉会话和消息() async {
        var expired = false
        let a = make { r in expired ? (401, "{}", [:]) : (200, r.url!.path.hasSuffix("/chat/groups") ? GROUPS : r.url!.path.hasSuffix("messages") ? #"{"messages":[{"msg_seq":3,"sender_user_id":"b","sent_at":5,"body":[]}],"hasMore":false}"# : #"{"user":{"name":"示例"}}"#, [:]) }
        let v = MemoryVault("tok"); let s = ChatStore(api: a, vault: v)
        await s.start()
        #expect(s.phase == .ready && s.selected == "@TGS#2ABC" && s.myName == "示例")
        expired = true; await s.poll()
        #expect(s.phase == .loggedOut("登录已失效，请重新登录") && v.load() == nil && s.groups.isEmpty && s.conversations.isEmpty)
    }
    @MainActor @Test func 新消息马上更新左边的群列表() async {
        var more = false
        let a = make { r in (200, r.url!.path.hasSuffix("/chat/groups") ? GROUPS : r.url!.path.hasSuffix("messages") ? (more ? #"{"messages":[{"msg_seq":900001,"sender_user_id":"b","sender_nickname":"示例乙","sent_at":1999999999,"body":[{"type":"text","text":"刚来的"}]}],"hasMore":false}"# : #"{"messages":[{"msg_seq":900000,"sender_user_id":"b","sent_at":5,"body":[]}],"hasMore":false}"#) : #"{"user":{"name":"示例"}}"#, [:]) }
        let s = ChatStore(api: a, vault: MemoryVault("tok")); await s.start()
        more = true; await s.poll()
        let g = s.groups.first { $0.id == s.selected }
        #expect(g?.lastSeq == 900001 && g?.lastMessageAt == 1999999999 && g?.lastText.hasPrefix("示例乙：") == true)
        await s.signOut()
    }
    @MainActor @Test func 连正式站只读() async {
        let a = make { r in (200, r.url!.path.hasSuffix("/chat/groups") ? GROUPS : #"{"messages":[{"msg_seq":3,"sender_user_id":"b","sent_at":5,"body":[]}],"hasMore":false}"#, [:]) }
        let s = ChatStore(api: a, vault: MemoryVault("tok")); await s.start()
        s.drafts[s.selected!] = "不该发出去"; await s.send(); await s.poll()
        #expect(!s.canWrite && !Stub.seen.contains { $0.httpMethod == "POST" }, "不发消息、不标已读")
        await s.signOut()
    }
    @MainActor @Test func 重发沿用同一个编号() async {
        var ids: [String] = []
        let a = make { r in
            if r.httpMethod == "POST", r.url!.path.hasSuffix("messages") {
                let st = r.httpBodyStream!; st.open(); var b = [UInt8](repeating: 0, count: 4096); let n = st.read(&b, maxLength: 4096)
                ids.append(try! JSONValue(data: Data(b[0..<n]))["requestId"].text)
                return (403, #"{"ok":false,"error":"被禁言"}"#, [:])
            }
            return (200, r.url!.path.hasSuffix("/chat/groups") ? GROUPS : #"{"messages":[],"hasMore":false}"#, [:])
        }
        let s = ChatStore(api: a, vault: MemoryVault("tok"), canWrite: true); s.afterSend = []; await s.start()
        let g = s.selected!
        s.drafts[g] = "hi"; await s.send(); s.drafts[g] = "hi"; await s.send()
        #expect(ids.count == 2 && Set(ids).count == 1 && s.conversations[g]?.outgoing.count == 1)
        #expect(s.conversations[g]?.outgoing.first?.state == .failed("被禁言"))
        await s.signOut()
    }
    @Test func 同一个群回了两遍只留第一个() async throws {
        let a = make { _ in (200, #"{"connected":true,"mapped":true,"imUserId":"me","groups":[{"group_id":"g1","name":"甲"},{"group_id":"g2","name":"乙"},{"group_id":"g1","name":"丙"},{"group_id":""}]}"#, [:]) }
        #expect(try await a.groups().groups.map(\.name) == ["甲", "乙"])
    }
    /// 存不上的那种，顺便记下删的时候服务器问过没有
    private final class BadVault: SessionVault, @unchecked Sendable {
        var cleared = -1
        func load() -> String? { nil }
        func save(_ t: String) -> Bool { false }
        func clear() { if cleared < 0 { cleared = Stub.seen.filter { $0.url!.path.hasSuffix("logout") }.count } }
    }
    @MainActor @Test func 登录没存上要说_退出先删本机的() async {
        let a = make { r in (200, r.url!.path.hasSuffix("/chat/groups") ? GROUPS : #"{"messages":[],"hasMore":false}"#, [:]) }, v = BadVault()
        let s = ChatStore(api: a, vault: v); await s.signedIn(token: "tok")
        #expect(s.phase == .ready && s.toast?.contains("下次打开要重新登录") == true, "这次照样能用")
        await s.signOut(); #expect(v.cleared == 0 && Stub.seen.contains { $0.url!.path.hasSuffix("logout") }, "先删本机的，再告诉服务器")
    }
    @MainActor @Test func 锁上发送后重发也不发() async {
        let a = make { r in r.httpMethod == "POST" ? (403, #"{"ok":false,"error":"被禁言"}"#, [:]) : (200, r.url!.path.hasSuffix("/chat/groups") ? GROUPS : #"{"messages":[],"hasMore":false}"#, [:]) }
        let s = ChatStore(api: a, vault: MemoryVault("tok"), canWrite: true); s.afterSend = []; await s.start()
        let g = s.selected!
        s.drafts[g] = "hi"; await s.send()
        let item = s.conversations[g]!.outgoing[0], posts = Stub.seen.filter { $0.httpMethod == "POST" && $0.url!.path.hasSuffix("messages") }.count
        #expect(item.state == .failed("被禁言") && posts == 1)
        s.allowSend = false; s.toast = nil
        await s.retry(item.id)
        #expect(Stub.seen.filter { $0.httpMethod == "POST" && $0.url!.path.hasSuffix("messages") }.count == posts, "只读时重发不出站")
        #expect(s.conversations[g]?.outgoing.first?.state == .failed("没有发出去") && s.toast == "现在不能发", "不是静默失败")
        // 同样的字再按一次发送走的也是重发那条路：只读时在更前面就拦住了
        s.drafts[g] = "hi"; await s.send()
        #expect(Stub.seen.filter { $0.httpMethod == "POST" && $0.url!.path.hasSuffix("messages") }.count == posts)
        await s.signOut()
    }
    @MainActor @Test func 只读时未读数扣掉本机看过的() async {
        // 不能写已读：服务器的未读数一直是累计的（甲 37 条）
        var more = false
        func groups() -> String { #"{"connected":true,"mapped":true,"imUserId":"me","groups":[{"group_id":"ga","name":"甲","last_message_at":9,"unread_count":\#(more ? 38 : 37),"last_message":{"msg_seq":\#(more ? 101 : 100),"summary":"x"}},{"group_id":"gb","name":"乙","last_message_at":5,"unread_count":2,"last_message":{"msg_seq":3,"summary":"y"}}]}"# }
        let a = make { r in
            let p = r.url!.path
            return (200, p.hasSuffix("/chat/groups") ? groups() : p.contains("/ga/") ? #"{"messages":[{"msg_seq":100,"sender_user_id":"b","sent_at":9,"body":[]}],"hasMore":true}"# : #"{"messages":[{"msg_seq":3,"sender_user_id":"b","sent_at":5,"body":[]}],"hasMore":false}"#, [:])
        }
        let s = ChatStore(api: a, vault: MemoryVault("tok")); await s.start()
        #expect(s.selected == "ga" && !s.canMarkRead)
        #expect(s.unread(s.group("gb")!) == 2, "没在本机看过的：照服务器的数")
        await s.open("gb")
        #expect(s.unread(s.group("ga")!) == 0 && s.unreadGroups == 0, "本机看过了")
        more = true; await s.refreshGroups()
        #expect(s.group("ga")?.unread == 38 && s.unread(s.group("ga")!) == 1, "只来了 1 条新的，不是服务器累计的 38")
        await s.markRead("ga")
        #expect(s.unread(s.group("ga")!) == 0)
        #expect(!Stub.seen.contains { $0.httpMethod == "POST" }, "只读：已读只记在本机")
        await s.signOut()
    }
    // 三个群：g1 是上次停的，g2、g3 各有未读
    private static func threeGroups(_ r: URLRequest) -> (Int, String, [String: String]) {
        let p = r.url!.path
        if r.httpMethod == "POST" { return (200, #"{"ok":true}"#, [:]) }
        if p.hasSuffix("/chat/groups") { return (200, #"{"ok":true,"connected":true,"mapped":true,"imUserId":"me","groups":["# + ["g1", "g2", "g3"].map { #"{"group_id":"\#($0)","name":"\#($0)","unread_count":2,"last_message":{"msg_seq":9,"sent_at":5}}"# }.joined(separator: ",") + "]}", [:]) }
        if p.hasSuffix("messages") { return (200, #"{"messages":["# + (1...9).map { #"{"msg_seq":\#($0),"sender_user_id":"b","sent_at":5,"body":[{"type":"text","text":"x"}]}"# }.joined(separator: ",") + #"],"hasMore":false}"#, [:]) }
        return (200, #"{"user":{"name":"示例"}}"#, [:])
    }
    private static func asked(_ g: String) -> Int { Stub.seen.filter { $0.httpMethod != "POST" && $0.url!.path.contains("/groups/\(g)/messages") }.count }
    private static func posts() -> Int { Stub.seen.filter { $0.httpMethod == "POST" }.count }
    /// 等到 200 毫秒里没有新的请求（机器忙时请求会晚到，不能写死等多久）
    @MainActor private func settled(_ g: String) async {
        var n = -1
        while n != Self.asked(g) { n = Self.asked(g); try? await Task.sleep(for: .milliseconds(200)) }
    }
    @MainActor private func until(_ ok: () -> Bool) async { for _ in 0..<300 where !ok() { try? await Task.sleep(for: .milliseconds(10)) } }

    @MainActor @Test func 进来以后别的群后台先取好点进去不用等() async {
        let s = ChatStore(api: make { Self.threeGroups($0) }, vault: MemoryVault("tok"), canWrite: true)
        s.startWith = "g1"; await s.start(); defer { s.stop() }
        #expect(s.selected == "g1" && s.conversations["g1"]?.loaded == true && s.myName == "示例")
        #expect(Self.asked("g1") == 1, "刚取来的那页不马上再取一次")
        #expect(s.conversations["g1"]?.unreadAfter == 7, "未读线照样有")
        let marked = Self.posts()
        await until { s.conversations["g2"]?.loaded == true && s.conversations["g3"]?.loaded == true }
        #expect(s.conversations["g2"]?.messages.count == 9 && s.conversations["g3"]?.messages.count == 9)
        #expect(Self.posts() == marked && s.unread(s.group("g2")!) == 2, "只是取，不算看过")
        // 点进去：第一时间就有内容和未读线，不用等请求
        let t = Task { await s.open("g2") }; await Task.yield(); await until { s.selected == "g2" }
        #expect(s.conversations["g2"]?.loaded == true && s.conversations["g2"]?.unreadAfter == 7)
        await t.value
        // 都取过了，再刷新群列表不重复取
        let before = Self.asked("g3"); await s.refreshGroups(); try? await Task.sleep(for: .milliseconds(60))
        #expect(Self.asked("g3") == before)
    }
    @MainActor @Test func 列表摘要写着消息两个字时换成自己认出来的() async throws {
        let data = #"{"version":1,"type":"sticker","sticker_id":"x","url":"https://a.my-imcloud.com/x.webp","width":64,"height":64,"is_gif":false}"#
        let body = try String(data: JSONSerialization.data(withJSONObject: ["messages": [["msg_seq": 9, "sender_user_id": "b", "sender_nickname": "乙", "sent_at": 5, "body": [["MsgType": "TIMCustomElem", "MsgContent": ["Data": data, "Desc": ""]]]]], "hasMore": false]), encoding: .utf8)!
        let s = ChatStore(api: make { r in
            let p = r.url!.path
            if p.hasSuffix("/chat/groups") { return (200, #"{"ok":true,"connected":true,"mapped":true,"imUserId":"me","groups":[{"group_id":"g1","name":"g1","last_message":{"msg_seq":9,"sent_at":5,"summary":"[消息]","sender_user_id":"b","sender_nickname":"乙"}},{"group_id":"g2","name":"g2","last_message":{"msg_seq":12,"sent_at":5,"summary":"[消息]","sender_user_id":"b","sender_nickname":"乙"}}]}"#, [:]) }
            if p.hasSuffix("messages") { return (200, body, [:]) }
            return (200, #"{"user":{"name":"示例"}}"#, [:])
        }, vault: MemoryVault("tok"))
        s.startWith = "g1"; await s.start(); defer { s.stop() }
        await until { s.conversations["g2"]?.loaded == true }
        #expect(s.group("g1")?.lastText == "乙：[表情包]")
        #expect(s.group("g2")?.lastText == "乙：[消息]", "手里没有最新那一条就照原样")
        await s.refreshGroups(); #expect(s.group("g1")?.lastText == "乙：[表情包]", "再刷新群列表也不变回去")
    }
    @MainActor @Test func 后台取不到不留错误也不挡后面的群() async {
        nonisolated(unsafe) var broken = true
        let s = ChatStore(api: make { r in broken && r.url!.path.contains("/groups/g2/messages") ? (502, "x", [:]) : Self.threeGroups(r) }, vault: MemoryVault("tok"), canWrite: true)
        s.startWith = "g1"; await s.start(); defer { s.stop() }
        await until { s.conversations["g3"]?.loaded == true }
        #expect(s.conversations["g3"]?.loaded == true && s.conversations["g2"]?.error == nil && Self.asked("g2") == 1)
        await s.refreshGroups(); try? await Task.sleep(for: .milliseconds(60))
        #expect(Self.asked("g2") == 1, "刚失败过，先不反复试")
        broken = false; await s.open("g2")
        #expect(s.conversations["g2"]?.loaded == true, "点进去马上再取")
    }
    /// 可以改「群列表到第几条」「消息接口到第几条」的假服务器
    private final class Feed: @unchecked Sendable {
        var listed = 60, have = 60, unread = 2, fail = false
        func reply(_ r: URLRequest) -> (Int, String, [String: String]) {
            let p = r.url!.path, q = r.url!.query ?? ""
            if r.httpMethod == "POST" { return (200, #"{"ok":true}"#, [:]) }
            if p.hasSuffix("/chat/groups") { return (200, #"{"ok":true,"connected":true,"mapped":true,"imUserId":"me","groups":["# + ["g1", "g2"].map { #"{"group_id":"\#($0)","name":"\#($0)","unread_count":\#($0 == "g2" ? unread : 0),"last_message":{"msg_seq":\#($0 == "g2" ? listed : 60),"sent_at":5}}"# }.joined(separator: ",") + "]}", [:]) }
            guard p.hasSuffix("messages") else { return (200, #"{"user":{"name":"示例"}}"#, [:]) }
            if fail { return (502, "x", [:]) }
            let top = p.contains("/g2/") ? have : 60
            func num(_ k: String) -> Int? { q.split(separator: "&").first { $0.hasPrefix(k + "=") }.flatMap { Int($0.dropFirst(k.count + 1)) } }
            let hi = num("before").map { $0 - 1 } ?? top, lo = num("after").map { $0 + 1 } ?? max(1, hi - 49)
            return (200, #"{"messages":["# + (lo...max(lo, hi)).filter { $0 <= hi }.map { #"{"msg_seq":\#($0),"sender_user_id":"b","sent_at":5,"body":[{"type":"text","text":"x"}]}"# }.joined(separator: ",") + #"],"hasMore":\#(num("after") == nil && lo > 1)}"#, [:])
        }
    }
    @MainActor private func ready(_ f: Feed) async -> ChatStore {
        let s = ChatStore(api: make { f.reply($0) }, vault: MemoryVault("tok"), canWrite: true)
        s.startWith = "g1"; await s.start(); await until { s.conversations["g2"]?.loaded == true }; try? await Task.sleep(for: .milliseconds(30)); return s
    }
    @MainActor @Test func 后台更新不丢往上翻出来的历史() async {
        let f = Feed(), s = await ready(f); defer { s.stop() }
        await s.open("g2"); await s.loadOlder("g2"); #expect(s.conversations["g2"]?.messages.first?.seq == 1)
        await s.open("g1")
        f.listed = 90; f.have = 90; await s.refreshGroups(); await until { s.conversations["g2"]?.messages.last?.seq == 90 }
        #expect(s.conversations["g2"]?.messages.map(\.seq) == Array(1...90), "接得上就合进去")
        // 群列表没有更新的就不再取；一直对不上也不反复取
        let had = Self.asked("g2"); f.listed = 200; await s.refreshGroups(); await until { Self.asked("g2") > had }; await settled("g2"); let n = Self.asked("g2")
        await s.refreshGroups(); try? await Task.sleep(for: .milliseconds(80)); #expect(Self.asked("g2") == n)
    }
    @MainActor @Test func 手里缺最新几条时未读线等取到再画() async {
        let f = Feed(), s = await ready(f); defer { s.stop() }
        f.listed = 63; f.have = 63; f.unread = 3; await s.refreshGroups()
        f.fail = true; await s.open("g2")
        #expect(s.conversations["g2"]?.unreadAfter == nil, "没取到：先不画，免得画在看过的上面")
        f.fail = false; await s.poll()
        #expect(s.conversations["g2"]?.unreadAfter == 60 && s.conversations["g2"]?.messages.last?.seq == 63)
    }
    @MainActor @Test func 看到了就算看过不等请求回来() async {
        let f = Feed(), s = await ready(f); defer { s.stop() }
        let t = Task { await s.open("g2") }; await until { s.selected == "g2" }
        #expect(s.readSeq["g2"] == 60 && s.conversations["g2"]?.unreadAfter == 58)
        await s.open("g1"); await t.value
        #expect(s.unread(s.group("g2")!) == 0)
    }
    @MainActor @Test func 点进去正好在后台取着时不发两遍退出后回来的结果不要() async {
        let s = ChatStore(api: make { r in if r.url!.path.contains("/groups/g2/messages") { Thread.sleep(forTimeInterval: 0.25) }; return Self.threeGroups(r) }, vault: MemoryVault("tok"), canWrite: true)
        s.startWith = "g1"; await s.start(); defer { s.stop() }
        await until { Self.asked("g2") == 1 }
        await s.open("g2")
        #expect(s.conversations["g2"]?.loaded == true && Self.asked("g2") == 1)
        let u = ChatStore(api: make { r in if r.url!.path.contains("/groups/g2/messages") { Thread.sleep(forTimeInterval: 0.25) }; return Self.threeGroups(r) }, vault: MemoryVault("tok"), canWrite: true)
        u.startWith = "g1"; await u.start(); await until { Self.asked("g2") == 1 }
        await u.signOut(); try? await Task.sleep(for: .milliseconds(400))
        #expect(u.conversations.isEmpty && u.phase == .loggedOut(nil))
    }
    @MainActor @Test func 内容没变时再打开不惊动界面() async {
        let a = make { r in
            let p = r.url!.path
            if r.httpMethod == "POST" { return (200, #"{"ok":true}"#, [:]) }
            return (200, p.hasSuffix("/chat/groups") ? GROUPS : p.hasSuffix("messages") ? #"{"messages":[{"msg_seq":3,"sender_user_id":"b","sent_at":5,"body":[{"type":"text","text":"x"}]}],"hasMore":false}"# : #"{"user":{"name":"示例"}}"#, [:])
        }
        let s = ChatStore(api: a, vault: MemoryVault("tok"), canWrite: true); await s.start(); s.stop()
        let g = s.selected!; await s.open(g)
        final class Flag: @unchecked Sendable { var hit = false }
        let f = Flag(); withObservationTracking { _ = s.conversations } onChange: { f.hit = true }
        await s.open(g)
        #expect(!f.hit)
    }
    @MainActor @Test func 写草稿不惊动会话列表_切走才显示() async {
        let s = ChatStore(api: make(Self.threeGroups), vault: MemoryVault("tok"), canWrite: true); await s.start(); s.stop()
        await s.open("g1")
        final class Flag: @unchecked Sendable { var hit = false }
        func watch() -> Flag { let f = Flag(); withObservationTracking { _ = s.listDrafts } onChange: { f.hit = true }; return f }
        let typing = watch()
        for t in ["写", "写到", "写到一半"] { s.drafts["g1"] = t }
        #expect(!typing.hit && s.listDrafts.isEmpty)
        await s.open("g2"); #expect(typing.hit && s.listDrafts == ["g1": "写到一半"])
        // 别的会话的草稿变了照样看得到；清空的不留
        s.drafts["g3"] = "三"; #expect(s.listDrafts == ["g1": "写到一半", "g3": "三"])
        s.drafts["g3"] = ""; #expect(s.listDrafts == ["g1": "写到一半"])
        await s.open("g1"); #expect(s.listDrafts.isEmpty)
        await s.open("g2"); await s.signOut(); #expect(s.listDrafts.isEmpty)
    }
    @MainActor @Test func 没在看的时候不标已读回来再补() async {
        var last = 3
        let a = make { r in
            let p = r.url!.path
            if r.httpMethod == "POST" { return (200, #"{"ok":true}"#, [:]) }
            return (200, p.hasSuffix("/chat/groups") ? GROUPS : p.hasSuffix("messages") ? #"{"messages":[\#((3...last).map { #"{"msg_seq":\#($0),"sender_user_id":"b","sent_at":5,"body":[{"type":"text","text":"x"}]}"# }.joined(separator: ","))],"hasMore":false}"# : #"{"user":{"name":"示例"}}"#, [:])
        }
        func marked() -> [Int] { Stub.seen.filter { $0.httpMethod == "POST" && $0.url!.path.hasSuffix("/read") }.map { r in let st = r.httpBodyStream!; st.open(); defer { st.close() }; var b = [UInt8](repeating: 0, count: 256); let n = st.read(&b, maxLength: 256); return (try? JSONValue(data: Data(b[0..<max(0, n)])))?["seq"].int ?? -1 } }
        func until(_ ok: () -> Bool) async { for _ in 0..<200 where !ok() { try? await Task.sleep(for: .milliseconds(10)) } }
        let s = ChatStore(api: a, vault: MemoryVault("tok"), canWrite: true); await s.start()
        let g = s.selected!
        #expect(s.canMarkRead && s.readSeq[g] == 3 && marked() == [3], "正在看：打开就标")
        // 停在通讯录、设置页
        s.viewing = false; last = 4; await s.poll()
        #expect(s.conversations[g]?.messages.last?.seq == 4 && s.readSeq[g] == 3 && marked() == [3], "消息取到了，但没在看，不算看过")
        #expect(s.unread(s.group(g)!) == 1 && s.unreadGroups == 1, "开着的群没在看时照样算未读")
        s.viewing = true; await until { s.readSeq[g] == 4 && marked() == [3, 4] }   // 本机先记、请求后到：两样都等
        #expect(s.readSeq[g] == 4 && marked() == [3, 4] && s.unread(s.group(g)!) == 0, "切回聊天页补标")
        // 应用到了后台、窗口还看得见：照常取，不标
        s.window = .visible; last = 5; await s.poll()
        #expect(s.conversations[g]?.messages.last?.seq == 5 && s.readSeq[g] == 4 && s.unread(s.group(g)!) == 1)
        // 回到前台：这时没有更新的消息，poll 走「没变化」，也要把后台期间到的补标上
        s.window = .active; await until { s.readSeq[g] == 5 && marked() == [3, 4, 5] }
        #expect(s.readSeq[g] == 5 && marked() == [3, 4, 5])
        // 没在看的时候回到前台不补
        s.viewing = false; s.window = .hidden; last = 6; await s.poll(); s.window = .active
        await until { false == Stub.seen.isEmpty && s.conversations[g]?.messages.last?.seq == 6 }; try? await Task.sleep(for: .milliseconds(80))
        #expect(s.readSeq[g] == 5 && marked() == [3, 4, 5])
        await s.signOut()
    }
    @MainActor @Test func 别处正在往上取时跳转等它取完() async {
        func page(_ r: ClosedRange<Int>, more: Bool) -> String { #"{"messages":[\#(r.map { #"{"msg_seq":\#($0),"sender_user_id":"b","sent_at":5,"body":[{"type":"text","text":"x"}]}"# }.joined(separator: ","))],"hasMore":\#(more)}"# }
        let a = make { r in
            let p = r.url!.path, q = r.url!.query ?? ""
            if p.hasSuffix("/chat/groups") { return (200, GROUPS, [:]) }
            guard p.hasSuffix("messages") else { return (200, #"{"user":{"name":"示例"}}"#, [:]) }
            // 往上取的那一页回得慢（正式站一页要几百毫秒）
            if q.contains("before=101") { Thread.sleep(forTimeInterval: 0.3); return (200, page(51...100, more: true), [:]) }
            if q.contains("before=51") { return (200, page(1...50, more: false), [:]) }
            return (200, page(101...150, more: true), [:])
        }
        func older() -> Int { Stub.seen.filter { ($0.url?.query ?? "").contains("before=") }.count }
        let s = ChatStore(api: a, vault: MemoryVault("tok")); await s.start(); s.stop()
        let g = s.selected!
        let scrolling = Task { await s.loadOlder() }
        for _ in 0..<200 where s.conversations[g]?.loadingOlder != true { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(s.conversations[g]?.loadingOlder == true)
        #expect(await s.ensureLoaded(seq: 60, in: g), "就在正在取的那一页里：等它，不报「太早了」")
        #expect(older() == 1, "没有另外多取")
        await scrolling.value
        #expect(await s.ensureLoaded(seq: 10, in: g) && older() == 2)
        #expect(await s.ensureLoaded(seq: 0, in: g) == false, "真的没有的还是回 false")
        await s.signOut()
    }
    @MainActor @Test func 没停掉的也不会一直轮询() async {
        let a = make { r in (200, r.url!.path.hasSuffix("/chat/groups") ? GROUPS : #"{"messages":[],"hasMore":false}"#, [:]) }
        weak var w: ChatStore?
        do { let s = ChatStore(api: a, vault: MemoryVault("tok")); await s.start(); #expect(s.phase == .ready); w = s }
        await Task.yield()
        #expect(w == nil, "两个轮询任务只弱拿着它：没人用了就放掉，下一次醒来自己停")
    }
    @Test func 视频边收边写成文件不跟跳转只认视频() async throws {
        func result(_ h: @escaping (URLRequest) throws -> Stub.Reply) async -> (String, String)? { let a = make(h); guard let got = try? await a.mediaFile(path: "/social/api/chat/media?u=x&t=video") else { return nil }; defer { try? FileManager.default.removeItem(at: got.file) }; return ((try? String(contentsOf: got.file, encoding: .utf8)) ?? "", got.mime) }
        let ok = await result { _ in (200, "假装是视频", ["Content-Type": "video/mp4"]) }
        #expect(ok?.0 == "假装是视频" && ok?.1 == "video/mp4")
        let r = try #require(Stub.seen.first)
        #expect(r.url?.host == "mkt.ave.ai" && r.value(forHTTPHeaderField: "Cookie") == "kol_session=tok", "走的是自己的会话")
        #expect(await result { r in r.url?.host == "mkt.ave.ai" ? (302, "", ["Location": "https://evil.test/v.mp4"]) : (200, "x", ["Content-Type": "video/mp4"]) } == nil)
        #expect(!Stub.seen.contains { $0.url?.host == "evil.test" }, "跳转不跟：会话不会被带到别的主机")
        #expect(await result { _ in (200, "<html>", ["Content-Type": "text/html"]) } == nil, "不是视频")
        #expect(await result { _ in (502, #"{"error":"视频取不到"}"#, ["Content-Type": "application/json"]) } == nil)
        #expect(await result { _ in (206, "x", ["Content-Type": "video/mp4"]) } == nil, "没要分段，回分段的不认")
        #expect(await result { _ in (200, "", ["Content-Type": "video/mp4"]) } == nil, "空的")
        #expect(await result { _ in throw URLError(.notConnectedToInternet) } == nil)
        let left = (try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path))?.filter { $0.hasPrefix("AveChatDownload-") } ?? []
        #expect(left.isEmpty, "没成的不留临时文件")
    }
}
