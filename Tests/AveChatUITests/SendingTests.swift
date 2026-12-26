import AppKit
import Foundation
import Testing
@testable import ChatCore
@testable import AveChatUI

// 转发到一半断了、全部重发点两次、还没发完就退出。请求都交给进程里的假服务器，不联网

/// 发消息的请求记下来，过一会儿才回；别的接口照样子回
private final class SlowStub: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var log: [String] = [], going = 0, top = 0
    /// 真 = 先扣着不回，改成假才回。用它卡住时机，不靠掐时间：几百条界面测试一起跑时主线程会忙好几秒
    nonisolated(unsafe) static var held = false
    /// 第几次发（从 1 数）、发的字 → 回什么
    nonisolated(unsafe) static var answer: (Int, String) -> (Int, String) = { _, _ in (200, #"{"ok":true,"data":{"msg_seq":9}}"#) }
    static var texts: [String] { lock.withLock { log } }
    /// 同时在路上的最多有几条
    static var most: Int { lock.withLock { top } }
    static func reset() { lock.withLock { log = []; going = 0; top = 0 }; held = false; answer = { _, _ in (200, #"{"ok":true,"data":{"msg_seq":9}}"#) } }
    override class func canInit(with r: URLRequest) -> Bool { true }
    override class func canonicalRequest(for r: URLRequest) -> URLRequest { r }
    override func stopLoading() {}
    override func startLoading() {
        let p = request.url!.path
        if request.httpMethod == "POST", p.hasSuffix("/messages") || p.hasSuffix("/image") {
            var body = Data(); if let s = request.httpBodyStream { s.open(); var b = [UInt8](repeating: 0, count: 65536); while true { let n = s.read(&b, maxLength: b.count); if n <= 0 { break }; body.append(b, count: n) }; s.close() }
            let t = p.hasSuffix("/image") ? "（图）" : ((try? JSONValue(data: body))?["text"].text ?? "")
            let n = Self.lock.withLock { Self.log.append(t); Self.going += 1; Self.top = max(Self.top, Self.going); return Self.log.count }
            return later(n, t)
        }
        if p.hasSuffix("/chat/groups") { return reply(200, #"{"ok":true,"connected":true,"mapped":true,"imUserId":"me","mediaHosts":[],"groups":[{"group_id":"g1","name":"示例甲","last_message_at":5,"unread_count":0},{"group_id":"g2","name":"示例乙","last_message_at":4,"unread_count":0}]}"#) }
        reply(200, #"{"messages":[],"hasMore":false}"#)
    }
    private func later(_ n: Int, _ t: String) {
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.03) { [self] in
            if Self.held { return later(n, t) }
            Self.lock.withLock { Self.going -= 1 }; let r = Self.answer(n, t); reply(r.0, r.1)
        }
    }
    /// 0 = 断了，不知道收没收到
    private func reply(_ status: Int, _ s: String) {
        if status == 0 { client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost)); return }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(s.utf8)); client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor @Suite(.serialized) struct 一条接一条地发 {
    private func store() async -> ChatStore {
        SlowStub.reset()
        let api = ChatAPI(base: .production, protocols: [SlowStub.self]); api.setToken("tok")
        let s = ChatStore(api: api, vault: MemoryVault("tok"), canWrite: true); s.afterSend = []; await s.start(); s.stop(); return s
    }
    private func until(_ ok: () -> Bool) async { for _ in 0..<2000 where !ok() { try? await Task.sleep(for: .milliseconds(10)) } }
    private let three: [MenuActions.Sending] = [.text("第一段"), .text("第二段"), .text("第三段")]

    @Test func 转发到一半关了发送_算没发成() async {
        let s = await store(); SlowStub.held = true; let job = Task { await MenuActions.forward(three, to: ["g1"], store: s) }
        await until { SlowStub.texts.count == 1 }; s.allowSend = false; SlowStub.held = false
        let r = await job.value; #expect(SlowStub.texts == ["第一段"] && r.sent == 0 && r.failed == 1)
        #expect(ForwardLogic.result(r) == "「示例甲」只发出去 1 段（共 3 段）。没发的要重新转发" && s.sending == 0)
    }
    @Test func 转发到一半登录过期_算没发成() async {
        let s = await store(); SlowStub.answer = { n, _ in n == 2 ? (401, "{}") : (200, #"{"ok":true,"data":{"msg_seq":9}}"#) }
        let r = await MenuActions.forward(three, to: ["g1"], store: s)
        #expect(SlowStub.texts == ["第一段", "第二段"] && s.conversations.isEmpty && r.sent == 0 && r.failed == 1)
        #expect(ForwardLogic.result(r).contains("「示例甲」只发出去 1 段") && s.sending == 0)
    }
    @Test func 转发不等补取消息() async {
        let s = await store(); s.afterSend = [30]
        let from = Date(), r = await MenuActions.forward(three, to: ["g1", "g2"], store: s)
        #expect(r.sent == 2 && Date().timeIntervalSince(from) < 30, "三段用了 \(Date().timeIntervalSince(from)) 秒")
        #expect(SlowStub.texts.filter { $0 == "第三段" }.count == 2)
    }
    @Test func 全部重发点两次_还是一条一条来() async {
        let app = await ComposerStand.ready(), s = await store(); app.store = s
        SlowStub.answer = { _, _ in (403, #"{"ok":false,"error":"没有网络"}"#) }
        for t in ["一", "二", "三", "四"] { await s.post(t, to: "g1") }
        #expect(MenuActions.failed("g1", app).count == 4)
        SlowStub.reset(); SlowStub.held = true
        let a = MenuActions.resendAll("g1", app); await until { SlowStub.texts.count == 1 }; let b = MenuActions.resendAll("g1", app)
        try? await Task.sleep(for: .milliseconds(200)); #expect(SlowStub.texts == ["一"], "第一条还没有结果，第二次点不另起一轮"); SlowStub.held = false
        await a.value; await b.value
        #expect(SlowStub.texts == ["一", "二", "三", "四"] && SlowStub.most == 1, "收到 \(SlowStub.texts)，同时最多 \(SlowStub.most)")
    }
    @Test func 半路停下的提示() {
        typealias F = MenuActions.Forwarded
        #expect(ForwardLogic.result(F(sent: 2, parts: 3)) == "已转发到 2 个会话" && ForwardLogic.result(F(sent: 1, failed: 1, parts: 3)).contains("重发"))
        #expect(ForwardLogic.result(F(failed: 1, parts: 3, cut: [.init(name: "甲", done: 0)])).hasPrefix("没有转发出去：登录过期了"))
        #expect(ForwardLogic.result(F(sent: 1, failed: 3, parts: 3, cut: [.init(name: "甲", done: 2), .init(name: "乙", done: 0), .init(name: "丙", done: 1)])) == "1 个会话转发出去了；「甲」只发出去 2 段（共 3 段），「乙」一段都没发出去，另有 1 个会话也没发完。没发的要重新转发")
    }
    @Test func 中间一段被拒_后面的照发_留着能重发() async {
        let s = await store(); SlowStub.answer = { _, t in t == "第二段" ? (403, #"{"ok":false,"error":"内容不合规"}"#) : (200, #"{"ok":true,"data":{"msg_seq":9}}"#) }
        let r = await MenuActions.forward(three, to: ["g1"], store: s)
        #expect(SlowStub.texts == ["第一段", "第二段", "第三段"] && r.failed == 1 && r.cut.isEmpty)
        #expect(s.conversations["g1"]?.outgoing.map(\.state) == [.sent, .failed("内容不合规"), .sent])
    }
    @Test func 没发完就退出_先问一句_发完了直接退() async {
        let app = await ComposerStand.ready(), s = await store(); app.store = s; SlowStub.held = true
        let line = SendLine(), ask = ConfirmCenter(); var quit = 0
        #expect(QuitAsk.pass(app, line: line, confirm: ask) { quit += 1 } && ask.current == nil, "没有在发的：不问")
        let job = Task { _ = await s.post("在路上", to: "g1") }; await until { SlowStub.texts.count == 1 }
        let h = line.hold(3); h.take(); app.ui.sheet = .about
        #expect(!QuitAsk.pass(app, line: line, confirm: ask) { quit += 1 } && ask.current?.title == "还有 3 条没发完" && app.ui.sheet == nil && quit == 0)
        ask.cancel(); #expect(quit == 0); h.close(); #expect(line.left == 0)
        #expect(!QuitAsk.pass(app, line: line, confirm: ask) { quit += 1 } && ask.current?.title == "还有 1 条没发完"); ask.accept(); #expect(quit == 1); SlowStub.held = false
        await job.value; #expect(QuitAsk.pass(app, line: line, confirm: ask) { quit += 1 } && quit == 1)
    }
    @Test func 转发时排着队的都算没发完() async {
        let s = await store(); SlowStub.held = true; let line = SendLine()
        let job = Task { await MenuActions.forward(three, to: ["g1"], store: s, line: line) }; await until { SlowStub.texts.count == 1 }
        #expect(line.left == 2 && s.sending == 1); SlowStub.held = false; _ = await job.value; #expect(line.left == 0 && s.sending == 0)
    }
    @Test func 正在发的再点重发_不再发一遍() async throws {
        let s = await store(); SlowStub.held = true
        let job = Task { await s.post("一条", to: "g1") }; await until { SlowStub.texts.count == 1 }
        await s.retry(try #require(s.conversations["g1"]?.outgoing.first).id); SlowStub.held = false; _ = await job.value; #expect(SlowStub.texts == ["一条"])
    }

    private func pics(_ n: Int) -> [PendingImage] { (0..<n).map { PendingImage.make(ProbeArt.png(seed: $0, width: 60, height: 40), name: "\($0)")! } }
    private let words = ImageSend.Tail(text: "@小周 看图", quote: Quote(seq: 3, name: "甲", summary: "原话"), at: ["u1"], atAll: false, mentions: .init(picks: [.init(name: "小周", id: "u1")]))
    @Test func 几张图发到一半关了发送_剩下的和正文放回输入框() async {
        let app = await ComposerStand.ready(), s = await store(); app.store = s; SlowStub.held = true
        let all = pics(3), d = ComposerMemory.draft("g1", store: s), late = pics(1)
        let job = Task { await ImageSend.run(all, to: "g1", app, tail: words) }
        await until { SlowStub.texts.count == 1 }; s.allowSend = false; s.drafts["g1"] = "后来写的"; d.images = late; SlowStub.held = false; await job.value
        #expect(SlowStub.texts == ["（图）"] && d.images == Array(all[1...]) + late && s.drafts["g1"] == "@小周 看图\n后来写的")
        #expect(s.quotes["g1"]?.seq == 3 && d.mentions.resolve("@小周 看图").ids == ["u1"])
        #expect(app.ui.toast == "「允许发送」关了，2 张图片和后面的文字没有发出去，已放回输入框" && SendLine.shared.left == 0)
    }
    @Test func 几张图发到一半登录过期_正文记在原来那个账号的草稿里() async {
        let app = await ComposerStand.ready(), s = await store(), box = DraftBox(file: nil); s.draftBox = box; box.belongs(to: "me"); app.store = s
        SlowStub.answer = { n, _ in n == 2 ? (401, "{}") : (200, #"{"ok":true,"data":{"msg_seq":9}}"#) }
        let all = pics(3), d = ComposerMemory.draft("g1", store: s); await ImageSend.run(all, to: "g1", app, tail: words)
        #expect(SlowStub.texts == ["（图）", "（图）"] && d.images == Array(all[1...]) && s.me.isEmpty && s.drafts.isEmpty && s.draftMentions.isEmpty)
        let kept = box.drafts("me")["g1"]; #expect(kept?.text == "@小周 看图" && kept?.quote?.seq == 3 && kept?.mentions?.picks.map(\.id) == ["u1"])
        #expect(app.ui.toast?.hasPrefix("登录过期了，2 张图片和后面的文字没有发出去") == true)
        // 再登录：话还在，@ 的人也还在
        SlowStub.reset(); await s.signedIn(token: "tok2"); s.stop(); #expect(s.drafts["g1"] == "@小周 看图" && s.draftMentions["g1"]?.picks.map(\.id) == ["u1"])
    }
    @Test func 几张图和字一起出现_一张一张按顺序发() async {
        let app = await ComposerStand.ready(), s = await store(); app.store = s; SlowStub.held = true; let all = pics(3)
        let job = Task { await ImageSend.run(all, to: "g1", app, tail: words) }; await until { SlowStub.texts.count == 1 }
        let o = s.conversations["g1"]!.outgoing
        #expect(o.map { $0.image == nil ? $0.text : "图" } == ["图", "图", "图", "@小周 看图"] && o.map(\.waiting) == [false, true, true, true] && o.allSatisfy { $0.state == .sending })
        #expect(o.dropFirst().allSatisfy { s.canCancel($0.id) && s.upload($0.id).share == 0 })
        #expect(s.sending == 4 && SendLine.shared.left == 0, "退出时问的条数只算一遍")
        let ask = ConfirmCenter(); #expect(!QuitAsk.pass(app, line: .shared, confirm: ask) {} && ask.current?.title == "还有 4 条没发完"); ask.cancel()
        SlowStub.held = false; await job.value
        #expect(SlowStub.texts == ["（图）", "（图）", "（图）", "@小周 看图"] && SlowStub.most == 1 && s.conversations["g1"]!.outgoing.map(\.id) == o.map(\.id) && s.sending == 0 && app.ui.toast == nil)
    }
    @Test func 取消一张没轮到的_别的照发_取消的不放回输入框() async {
        let app = await ComposerStand.ready(), s = await store(); app.store = s; SlowStub.held = true; let all = pics(4), d = ComposerMemory.draft("g1", store: s)
        let job = Task { await ImageSend.run(all, to: "g1", app, tail: words) }; await until { SlowStub.texts.count == 1 }
        let o = s.conversations["g1"]!.outgoing; #expect(s.cancel(o[1].id)); #expect(s.conversations["g1"]!.outgoing.count == 4 && s.sending == 4)
        s.discard(o[4].id); SlowStub.held = false; await job.value
        #expect(SlowStub.texts == ["（图）", "（图）", "（图）"] && s.conversations["g1"]!.outgoing.map(\.id) == [o[0].id, o[2].id, o[3].id] && d.images.isEmpty && s.drafts["g1"] == nil && app.ui.toast == nil)
        // 取消了一张、又半路停下：放回去的只有没取消的
        SlowStub.reset(); SlowStub.held = true
        let two = Task { await ImageSend.run(all, to: "g1", app, tail: words) }; await until { SlowStub.texts.count == 1 }
        let q = s.conversations["g1"]!.outgoing.suffix(5).map(\.id); s.cancel(q[2]); s.cancel(q[4]); s.allowSend = false; SlowStub.held = false; await two.value
        #expect(SlowStub.texts == ["（图）"] && d.images == [all[1], all[3]] && s.drafts["g1"] == nil && app.ui.toast == "「允许发送」关了，2 张图片没有发出去，已放回输入框" && s.sending == 0, "\(app.ui.toast ?? "")")
    }
    @Test func 正在传的那张取消了_后面的接着发() async {
        let app = await ComposerStand.ready(); defer { DemoBackend.uploadSeconds = 0 }; let tail = ImageSend.Tail(text: "看图", quote: nil, at: [], atAll: false, mentions: .init())
        let demo = ChatStore(api: ChatAPI(base: DemoBackend.sandbox().base, protocols: [DemoBackend.self]), vault: MemoryVault("demo")); demo.afterSend = []; await demo.start(); demo.stop(); app.store = demo
        let g = demo.selected!, had = demo.conversations[g]?.outgoing.count ?? 0; DemoBackend.uploadSeconds = 0.6
        let job = Task { await ImageSend.run(pics(2), to: g, app, tail: tail) }; await until { demo.conversations[g]?.outgoing.first.map { demo.upload($0.id).share > 0.1 } == true }
        #expect(had == 0); let o = demo.conversations[g]!.outgoing; #expect(demo.cancel(o[0].id)); await job.value
        #expect(demo.conversations[g]!.outgoing.map(\.id) == [o[1].id, o[2].id] && demo.conversations[g]!.outgoing.allSatisfy { $0.state == .sent }, "\(demo.conversations[g]!.outgoing.map(\.state))")
    }
    @Test func 重发时取消_上一次说不准的照旧说不准() async throws {
        let s = await store(); SlowStub.answer = { _, _ in (0, "") }; await s.sendImage(ProbeArt.png(seed: 1, width: 60, height: 40), to: "g1")
        let id = try #require(s.conversations["g1"]?.outgoing.first).id; #expect(s.conversations["g1"]?.outgoing.first?.state == .unknown)
        // 第二次还没交出去就取消：上一次到底进没进群还是不知道，不能悄悄拿掉
        let job = Task { await s.retry(id) }; await until { s.sending == 1 }
        if s.cancel(id) { #expect(await job.value == .unsure) } else { _ = await job.value }
        #expect(s.conversations["g1"]?.outgoing.first?.state == .unknown)
    }
    @Test func 只发文字时登录过期_话也还在_自己退出的不留() async {
        for own in [false, true] {
            let s = await store(), box = DraftBox(file: nil); s.draftBox = box; box.belongs(to: "me"); await s.open("g1")
            SlowStub.answer = { _, _ in (401, "{}") }; SlowStub.held = true; s.drafts["g1"] = "说了一句"
            let job = Task { await s.send() }; await until { SlowStub.texts.count == 1 }
            if own { await s.signOut() }; SlowStub.held = false; await job.value
            #expect(box.drafts("me")["g1"]?.text == (own ? nil : "说了一句"))
        }
    }
}
