import Foundation
import Testing
@testable import ChatCore

// 跳到某一天：按序号二分着找。数据全是编的

private func said(_ seq: Int, _ at: Int, text: String = "x") -> ChatMessage {
    ChatMessage(try! JSONValue(data: Data(#"{"msg_seq":\#(seq),"sender_user_id":"b","sent_at":\#(at),"body":[{"MsgType":"TIMTextElem","MsgContent":{"Text":"\#(text)"}}]}"#.utf8)))
}
/// 一个假的群：第 n 条发在 at(n)；gone 里的序号没有（被清掉的）
@MainActor private final class Hall {
    let count: Int, at: (Int) -> Int, gone: Set<Int>
    var asked = 0
    init(_ n: Int, gone: Set<Int> = [], _ at: @escaping (Int) -> Int) { count = n; self.at = at; self.gone = gone }
    func page(_ before: Int) async throws -> MessagePage {
        asked += 1
        let l = (1...count).filter { $0 < before && !gone.contains($0) }.suffix(50)
        return MessagePage(messages: l.map { said($0, at($0)) }, hasMore: (l.first ?? 1) > 1)
    }
    func find(_ day: Range<Int>, from: Int? = nil) async throws -> DayFind.Hit? {
        let n = from ?? count
        return try await DayFind.run(day, newest: (n, at(n)), rest: 0) { try await self.page($0) }
    }
}

@MainActor @Suite struct 按天找消息 {
    @Test func 找到的就是那天的头一条_次数不多() async throws {
        // 每条隔 60 秒
        let h = Hall(20000) { 1000 + $0 * 60 }
        for want in [3, 51, 777, 9999, 19_950] {
            h.asked = 0
            let t = 1000 + want * 60, r = try #require(try await h.find(t - 59..<t + 86_400))
            #expect(r.seq == want && r.exact && r.at == t, "要第 \(want) 条，得到 \(r.seq)")
            #expect(h.asked <= 12 && r.asked == h.asked, "问了 \(h.asked) 次")
        }
    }
    @Test func 说话忽多忽少也找得到() async throws {
        // 大半条都挤在一天里，别的天很稀
        let h = Hall(3000) { n in n < 200 ? n * 5000 : n < 2800 ? 1_000_000 + n : 2_000_000 + n * 3000 }
        for want in [120, 200, 2800, 2999] { let r = try #require(try await h.find(h.at(want)..<h.at(want) + 1)); #expect(r.seq == want) }
    }
    @Test func 那天没有消息给之后最近的一条() async throws {
        let h = Hall(500) { $0 < 300 ? $0 * 10 : 900_000 + $0 * 10 }
        let r = try #require(try await h.find(100_000..<200_000)); #expect(r.seq == 300 && !r.exact)
    }
    @Test func 比第一条还早就给第一条() async throws {
        let h = Hall(400) { 50_000 + $0 * 10 }, r = try #require(try await h.find(0..<100)); #expect(r.seq == 1 && !r.exact)
    }
    @Test func 前面被清掉的一大段不会卡住() async throws {
        let h = Hall(5000, gone: Set(1...3900)) { 1000 + $0 * 60 }
        let r = try #require(try await h.find(0..<500)); #expect(r.seq == 3901, "还在的最早一条")
        let m = try #require(try await h.find(1000 + 4321 * 60..<1000 + 4321 * 60 + 60)); #expect(m.seq == 4321)
        let x = Hall(600, gone: Set(200...420)) { $0 * 60 }, y = try #require(try await x.find(300 * 60..<301 * 60)); #expect(y.seq == 421 && !y.exact, "中间缺一段")
    }
    @Test func 能取消() async {
        let h = Hall(100_000) { $0 * 60 }
        // 歇得很久：几百条测试挤着用主线程时，取消来得再晚也还在歇着
        let t = Task { try await DayFind.run(60..<120, newest: (100_000, 6_000_000), rest: 600) { try await h.page($0) } }
        try? await Task.sleep(for: .milliseconds(50)); t.cancel()
        await #expect(throws: CancellationError.self) { _ = try await t.value }
        #expect(h.asked <= 1, "歇着的时候取消，不再问下去")
    }
}

/// 走真的 ChatStore。用自己的假网络：Stub 是整个测试里共用的，别的套件同时在换它
private final class Yard: URLProtocol, @unchecked Sendable {
    /// 一共几条；第 n 条发在哪（秒）
    static let count = 1200
    static func at(_ n: Int) -> Int { 1_700_000_000 + n * 3600 }
    override class func canInit(with r: URLRequest) -> Bool { true }
    override class func canonicalRequest(for r: URLRequest) -> URLRequest { r }
    override func stopLoading() {}
    override func startLoading() {
        var body = "{}"
        if request.httpMethod == "POST" { body = #"{"ok":true,"data":{"msg_seq":1201}}"# }
        else if request.url!.path.hasSuffix("/chat/groups") { body = #"{"ok":true,"connected":true,"mapped":true,"imUserId":"me","groups":[{"group_id":"g1","name":"示例","last_message_at":5,"unread_count":0,"last_message":{"msg_seq":1200,"sender_user_id":"b","sent_at":5}}]}"# }
        else if request.url!.path.hasSuffix("messages") {
            let q = Dictionary((URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, Int($0.value ?? "") ?? 0) }, uniquingKeysWith: { a, _ in a })
            let all = 1...Self.count
            let l: [Int] = q["before"].map { b in Array(all.filter { $0 < b }.suffix(50)) } ?? q["after"].map { a in Array(all.filter { $0 > a }.prefix(50)) } ?? Array(all.suffix(50))
            let more = q["after"] != nil ? (l.last ?? Self.count) < Self.count : (l.first ?? 1) > 1
            body = #"{"messages":[\#(l.map { #"{"msg_seq":\#($0),"sender_user_id":"b","sent_at":\#(Self.at($0)),"body":[{"MsgType":"TIMTextElem","MsgContent":{"Text":"第 \#($0) 条"}}]}"# }.joined(separator: ","))],"hasMore":\#(more)}"#
        }
        let res = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: [:])!
        client?.urlProtocol(self, didReceive: res, cacheStoragePolicy: .notAllowed); client?.urlProtocol(self, didLoad: Data(body.utf8)); client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor @Suite(.serialized) struct 单独摆出来的一段历史 {
    private func make() async -> ChatStore {
        let a = ChatAPI(base: .production, protocols: [Yard.self]); a.setToken("tok")
        let s = ChatStore(api: a, vault: MemoryVault("tok"), canWrite: true); s.afterSend = []; await s.start(); return s
    }
    private func day(_ n: Int) -> Range<Int> { Yard.at(n)..<Yard.at(n + 24) }
    private func seqs(_ s: ChatStore) -> [Int] { s.conversations["g1"]?.messages.map(\.seq) ?? [] }

    @Test func 很早以前的只取那一段_不轮询也不算看过() async {
        let s = await make(); #expect(seqs(s) == Array(1151...1200))
        let r = await s.find(day: day(300), in: "g1")
        guard case let .hit(h) = r else { Issue.record("没找到：\(r)"); return }
        #expect(h.seq == 300 && h.exact)
        let c = s.conversations["g1"]!
        #expect(c.aside && c.hasOlder && seqs(s).contains(300) && seqs(s).count <= 50, "只有那一段")
        #expect(seqs(s).first! < 300 && seqs(s).last! > 300, "前后都看得到一点")
        await s.poll(); #expect(seqs(s).last! < 1151, "轮询不会把最新的拼在后面")
        s.backToNewest("g1"); #expect(seqs(s) == Array(1151...1200) && s.conversations["g1"]?.aside == false)
        await s.signOut()
    }
    @Test func 往后一直取_和最新的接上() async {
        let s = await make(); _ = await s.find(day: day(980), in: "g1"); #expect(s.conversations["g1"]?.aside == true)
        for _ in 0..<12 where s.conversations["g1"]?.aside == true { await s.loadNewer("g1") }
        let l = seqs(s); #expect(s.conversations["g1"]?.aside == false && l.last == 1200 && l == Array(l.first!...1200), "一条不缺、不重")
        await s.signOut()
    }
    @Test func 离得近的照常往上取() async {
        let s = await make(); let r = await s.find(day: day(1080), in: "g1")
        guard case let .hit(h) = r else { Issue.record("\(r)"); return }
        #expect(h.seq == 1080 && s.conversations["g1"]?.aside == false && seqs(s).last == 1200)
        await s.signOut()
    }
    @Test func 手里就有的不问网络_以后的说没有() async {
        let s = await make()
        #expect(await s.find(day: day(1170), in: "g1") == .hit(.init(seq: 1170, at: Yard.at(1170), exact: true, asked: 0)))
        #expect(await s.find(day: Yard.at(1300)..<Yard.at(1400), in: "g1") == .later)
        await s.signOut()
    }
    @Test func 看历史时发一条_先回到最新() async {
        let s = await make(); _ = await s.find(day: day(300), in: "g1"); #expect(s.conversations["g1"]?.aside == true)
        await s.post("示例", to: "g1")
        #expect(s.conversations["g1"]?.aside == false && seqs(s).contains(1200) && s.conversations["g1"]?.outgoing.first?.text == "示例")
        await s.signOut()
    }
}
