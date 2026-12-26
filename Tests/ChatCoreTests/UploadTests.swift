import Foundation
import Testing
@testable import ChatCore

// 真的走一遍网络层：本机起一个收得很慢的小服务器（只听 127.0.0.1），看传了多少报不报、传到一半能不能停、传完了还给不给停

/// 收图片那个请求时，先只收一点，放行了才往下收；收完了扣着不回，再放行才回
private final class SlowServer: @unchecked Sendable {
    private let lock = NSLock(), fd: Int32
    let port: UInt16
    private var room = 0, answers = false, full = 0, broken = 0, ids: [String] = []
    /// 整个收到的、收到一半对方就断了的发图请求各有几个；收全了的编号
    var whole: Int { lock.withLock { full } }
    var cut: Int { lock.withLock { broken } }
    var seen: [String] { lock.withLock { ids } }
    /// 一共可以收多少字节
    func allow(_ n: Int) { lock.withLock { room = n } }
    func answer() { lock.withLock { answers = true } }
    init() {
        let s = socket(AF_INET, SOCK_STREAM, 0); fd = s
        // 收的缓冲设小：不然几百 KB 一下就被系统接走了，看不出「传到一半」
        var small: Int32 = 8192; setsockopt(s, SOL_SOCKET, SO_RCVBUF, &small, 4)
        var a = sockaddr_in(); a.sin_family = sa_family_t(AF_INET); a.sin_addr.s_addr = inet_addr("127.0.0.1")
        var n = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { p in _ = bind(s, p, n); _ = listen(s, 16); return getsockname(s, p, &n) } }
        port = UInt16(bigEndian: a.sin_port)
        Thread.detachNewThread { [weak self] in while true { let c = accept(s, nil, nil); if c < 0 { return }; var one: Int32 = 1; setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &one, 4); Thread.detachNewThread { self?.serve(c); close(c) } } }
    }
    func stop() { close(fd) }
    private func serve(_ c: Int32) {
        var got = Data(), b = [UInt8](repeating: 0, count: 4096)
        while got.range(of: Data("\r\n\r\n".utf8)) == nil { let n = read(c, &b, b.count); if n <= 0 { return }; got.append(b, count: n) }
        let cut = got.range(of: Data("\r\n\r\n".utf8))!, head = String(decoding: got[..<cut.lowerBound], as: UTF8.self), image = head.hasPrefix("POST") && head.contains("/image ")
        let size = head.split(separator: "\r\n").first { $0.lowercased().hasPrefix("content-length:") }.flatMap { Int($0.split(separator: ":")[1].trimmingCharacters(in: .whitespaces)) } ?? 0
        var body = Data(got[cut.upperBound...])
        while body.count < size {
            if image, lock.withLock({ body.count >= room }) { usleep(3000); continue }
            let n = read(c, &b, min(b.count, size - body.count)); if n <= 0 { if image { lock.withLock { broken += 1 } }; return }
            body.append(b, count: n)
        }
        var reply = #"{"messages":[],"hasMore":false}"#
        if head.contains("/chat/groups ") { reply = #"{"connected":true,"mapped":true,"imUserId":"me","imageMax":8000000,"groups":[{"group_id":"g1","name":"示例甲","last_message_at":5}]}"# }
        if image {
            let id = (try? JSONValue(data: body))?["requestId"].text ?? ""
            lock.withLock { full += 1; ids.append(id) }
            while lock.withLock({ !answers }) { usleep(3000) }
            reply = #"{"ok":true,"data":{"msg_seq":9}}"#
        }
        let out = Data("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(reply.utf8.count)\r\nConnection: close\r\n\r\n\(reply)".utf8)
        _ = out.withUnsafeBytes { write(c, $0.baseAddress, out.count) }
    }
}

@MainActor @Suite(.serialized) struct 发图的上传进度和取消 {
    private func until(_ ok: () -> Bool) async { for _ in 0..<1500 where !ok() { try? await Task.sleep(for: .milliseconds(5)) } }
    private func store(_ s: SlowServer) async -> ChatStore {
        let store = ChatStore(api: ChatAPI(base: ServerBase("http://127.0.0.1:\(s.port)")!), vault: MemoryVault("tok")); store.afterSend = []
        await store.start(); store.stop(); return store
    }
    /// 特意用很大的一张（转成 base64 约 6 MB）：系统一口气能收下一两兆，几百 KB 的一交就算传完，看不出「传到一半」
    private let picture = Data(count: 4_500_000)

    @Test func 传多少报多少_传到一半取消_服务器收不到完整的() async throws {
        let server = SlowServer(), s = await store(server); defer { server.stop() }
        let job = Task { await s.sendImage(picture, to: "g1") }
        await until { s.sending == 1 }; let id = try #require(s.conversations["g1"]?.outgoing.first).id, up = s.upload(id)
        server.allow(1_200_000); await until { up.share > 0 }; let early = up.share
        server.allow(3_000_000); await until { up.share > early + 0.1 }
        #expect(early > 0 && up.share > early && up.share < 1 && !up.gone && up.shown < 0.85, "先 \(early) 后 \(up.share)")
        #expect(s.canCancel(id) && s.cancel(id)); #expect(await job.value == .cancelled)
        #expect(s.conversations["g1"]?.outgoing.isEmpty == true && s.sending == 0 && !s.canCancel(id), "拿掉，不是「不确定」")
        // 放开了收，也只收得到半截
        server.allow(.max); server.answer(); await until { server.cut == 1 }
        #expect(server.cut == 1 && server.whole == 0)
    }
    @Test func 传完了就不给取消_有了结果才算完() async throws {
        let server = SlowServer(), s = await store(server); defer { server.stop() }; server.allow(.max)
        let job = Task { await s.sendImage(picture, to: "g1") }
        await until { server.whole == 1 }; let id = try #require(s.conversations["g1"]?.outgoing.first).id
        await until { s.upload(id).gone }; #expect(s.upload(id).gone, "不用等人来点，叉自己收掉")
        #expect(!s.cancel(id) && s.upload(id).gone && s.upload(id).shown == 0.85 && !s.canCancel(id)); s.discard(id)
        #expect(s.conversations["g1"]?.outgoing.map(\.state) == [.sending], "请求已经出去了，这一条还得留着等结果")
        server.answer(); #expect(await job.value == .sent); #expect(s.conversations["g1"]?.outgoing.map(\.state) == [.sent] && server.seen == [id])
    }
    @Test func 刚点发送就取消_也停得住() async throws {
        let server = SlowServer(), s = await store(server); defer { server.stop() }
        let job = Task { await s.sendImage(picture, to: "g1") }; await until { s.sending == 1 }
        #expect(s.cancel(try #require(s.conversations["g1"]?.outgoing.first).id)); #expect(await job.value == .cancelled)
        server.allow(.max); server.answer(); try await Task.sleep(for: .milliseconds(100)); #expect(server.whole == 0 && s.conversations["g1"]?.outgoing.isEmpty == true)
    }
    /// 平常的图只有几百 KB：系统一口气就收下了，只报一声。那一声也得算数
    @Test func 小图只报一声_也认得出传完了() async throws {
        let server = SlowServer(), s = await store(server); defer { server.stop() }; server.allow(.max)
        let job = Task { await s.sendImage(Data(count: 300_000), to: "g1") }; await until { server.whole == 1 }
        let id = try #require(s.conversations["g1"]?.outgoing.first).id; await until { s.upload(id).gone }; #expect(s.upload(id).gone && !s.canCancel(id))
        server.answer(); #expect(await job.value == .sent)
    }
    @Test func 停下时先看网络层交出去多少() {
        let w = TransferWatch(.up) { _ in }; w.note(40, 100); #expect(!w.gone && w.stop() && w.halted)
        let x = TransferWatch(.up) { _ in }; x.note(100, 100); x.note(3, 100); #expect(x.gone && !x.stop() && !x.halted, "传完过一次就一直算传完：断线重传时数会从头来")
        let u = UploadState(); u.note(0.5); u.note(0.3); #expect(u.share == 0.5 && abs(u.shown - 0.425) < 0.001 && !u.gone); u.note(1); #expect(u.gone && u.shown == 0.85); u.restart(); #expect(u.share == 0 && !u.gone)
    }
    @Test func 演示数据里装着传_不装时一步到位() async throws {
        let box = DemoBackend.sandbox(); defer { box.close(); DemoBackend.uploadSeconds = 0 }
        let s = ChatStore(api: ChatAPI(base: box.base, protocols: [DemoBackend.self]), vault: MemoryVault("demo")); s.afterSend = []; await s.start(); s.stop()
        let g = try #require(s.selected), png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!
        DemoBackend.uploadSeconds = 0.5
        let job = Task { await s.sendImage(png, to: g) }; await until { s.sending == 1 }
        let id = try #require(s.conversations[g]?.outgoing.last).id, up = s.upload(id)
        await until { up.share > 0.15 }; #expect(up.share < 1 && s.cancel(id)); #expect(await job.value == .cancelled); #expect(s.conversations[g]?.outgoing.isEmpty == true)
        let again = Task { await s.sendImage(png, to: g) }; await until { s.sending == 1 }; #expect(await again.value == .sent)
        DemoBackend.uploadSeconds = 0; #expect(await s.sendImage(png, to: g) == .sent)
    }
}

@MainActor @Suite struct 先摆着没轮到的 {
    private func out(_ id: String, _ text: String, waiting: Bool = false) -> Outgoing { var o = Outgoing(id: id, text: text, quote: nil, state: waiting ? .sending : .unknown, at: Date(), after: 1); o.waiting = waiting; return o }
    @Test func 对账不碰没轮到的() throws {
        let m = ChatMessage(try JSONValue(data: Data(#"{"msg_seq":5,"sender_user_id":"me","sent_at":9,"body":[{"MsgType":"TIMTextElem","MsgContent":{"Text":"看图"}}]}"#.utf8)))
        #expect(Sync.settle([out("a", "看图", waiting: true)], with: [m], me: "me").map(\.id) == ["a"], "群里正好有一句一样的，也不能当成它")
        #expect(Sync.settle([out("b", "看图")], with: [m], me: "me").isEmpty)
    }
    @Test func 说不准的那张图_不会把后面的图当成自己() throws {
        func pic(_ id: String, _ s: Outgoing.State = .unknown, after: Int = 100, seq: Int? = nil) -> Outgoing { var o = Outgoing(id: id, text: "", quote: nil, state: s, at: Date(), after: after, seq: seq); o.image = Data([1]); return o }
        func got(_ seq: Int, _ body: String) throws -> ChatMessage { ChatMessage(try JSONValue(data: Data(#"{"msg_seq":\#(seq),"sender_user_id":"me","sent_at":9,"body":[\#(body)]}"#.utf8))) }
        let image = #"{"MsgType":"TIMImageElem","MsgContent":{"ImageInfoArray":[{"Type":1,"Width":4,"Height":4,"URL":"https://a/1"}]}}"#, voice = #"{"MsgType":"TIMSoundElem","MsgContent":{"Url":"https://a/v","Second":3}}"#
        let b = try got(101, image), c = try got(102, image); var used = Set<Int>()
        // A 说不准，B、C 先后进群：A 还在
        var left = Sync.settle([pic("A"), pic("B", .sent, seq: 101), pic("C", .sending)], with: [b], me: "me", claimed: &used); #expect(left.map(\.id) == ["A", "C"])
        left = Sync.settle([pic("A"), pic("C", .sent, seq: 102)], with: [b, c], me: "me", claimed: &used); #expect(left.map(\.id) == ["A"] && used == [101, 102])
        // B 的正式消息比回话先到：先不猜
        used = []; #expect(Sync.settle([pic("A"), pic("B", .sending)], with: [b], me: "me", claimed: &used).count == 2)
        // 在手机上发的语音没有字，不是它；真的是图才收
        #expect(Sync.settle([pic("A")], with: [try got(103, voice)], me: "me").count == 1 && Sync.settle([pic("A")], with: [b], me: "me").isEmpty)
        // 两张都说不准：只到了一张，分不清，都留着；两张都到了才收
        #expect(Sync.settle([pic("A"), pic("B")], with: [b], me: "me").count == 2 && Sync.settle([pic("A"), pic("B")], with: [b, c], me: "me").isEmpty)
    }
    @Test func 一条只发得了一次() async throws {
        let box = DemoBackend.sandbox(); defer { box.close() }
        let s = ChatStore(api: ChatAPI(base: box.base, protocols: [DemoBackend.self]), vault: MemoryVault("demo")); s.afterSend = []; await s.start(); s.stop()
        let g = try #require(s.selected), ids = s.lineUp([.text("一", quote: nil, at: [], atAll: false), .text("二", quote: nil, at: [], atAll: false), .text("三", quote: nil, at: [], atAll: false)], to: g)
        #expect(ids.count == 3 && s.sending == 3 && s.conversations[g]!.outgoing.allSatisfy(\.waiting))
        #expect(await s.retry(ids[0]) == .none, "没轮到的点不了重发")
        #expect(await s.takeTurn(ids[0], image: Data([1])) == .none, "字和图对不上：不发")
        #expect(await s.takeTurn(ids[0]) == .sent); #expect(await s.takeTurn(ids[0]) == .none, "发过的不再发")
        #expect(s.cancel(ids[1]) && s.calledOff(ids[1])); #expect(await s.takeTurn(ids[1]) == .cancelled)
        s.withdraw(ids); #expect(s.conversations[g]!.outgoing.map(\.id) == [ids[0]] && !s.calledOff(ids[2]), "收回只收没轮到的")
        #expect(await s.takeTurn(ids[2]) == .none); #expect(s.lineUp([.text("四", quote: nil, at: [], atAll: false)], to: "没有这个群").isEmpty)
    }
    @Test func 正式消息比回话先到_不挂两份() async throws {
        let box = DemoBackend.sandbox(); defer { box.close(); DemoBackend.uploadSeconds = 0 }
        let s = ChatStore(api: ChatAPI(base: box.base, protocols: [DemoBackend.self]), vault: MemoryVault("demo")); s.afterSend = []; await s.start(); s.stop()
        let g = try #require(s.selected), next = s.conversations[g]!.messages.last!.seq + 1; var landed: [Int] = []; s.onLanded = { _, m in landed.append(m.seq) }
        // 先把它将来的那个序号塞进手里
        s.conversations[g]!.messages.append(ChatMessage(try JSONValue(data: Data(#"{"msg_seq":\#(next),"sender_user_id":"demo-1001","sent_at":9,"body":[]}"#.utf8))))
        #expect(await s.sendImage(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!, to: g) == .sent)
        #expect(s.conversations[g]!.outgoing.isEmpty && landed == [next])
    }
}
