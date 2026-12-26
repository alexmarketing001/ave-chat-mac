import Foundation
import Testing
@testable import ChatCore

/// 假的网络：说有就有，说没有就没有
@MainActor private final class FakeLink: LinkSource {
    private var tell: (Bool) -> Void = { _ in }
    func listen(_ t: @escaping @MainActor (Bool) -> Void) { tell = t }
    func say(_ yes: Bool) { tell(yes) }
}

extension 接口 {
    /// net：接口通不通。seen：取消息、取群列表各几次
    @MainActor private final class Net { nonisolated(unsafe) static var up = true, slow = 0.0 }
    private var asked: (messages: Int, groups: Int) { (Stub.seen.filter { $0.url!.path.contains("/messages") }.count, Stub.seen.filter { $0.url!.path.hasSuffix("/chat/groups") }.count) }
    @MainActor private func make(up: Bool = true, vault: SessionVault = MemoryVault("tok"), patience: Double = 0.05) -> (ChatStore, FakeLink) {
        Stub.seen = []; Net.up = up; Net.slow = 0
        Stub.handler = { r in
            if Net.slow > 0 { Thread.sleep(forTimeInterval: Net.slow) }
            if !Net.up { throw URLError(.notConnectedToInternet) }
            return r.url!.path.hasSuffix("/chat/groups") ? (200, #"{"ok":true,"connected":true,"mapped":true,"imUserId":"me","mediaHosts":[],"groups":[{"group_id":"g1","name":"甲","last_message_at":5,"unread_count":0}]}"#, [:])
                : (200, #"{"messages":[{"msg_seq":1,"sender_id":"a","sent_at":5,"text":"x"}],"hasMore":false}"#, [:])
        }
        let f = FakeLink(), w = LinkWatch(f); w.patience = patience
        let s = ChatStore(api: ChatAPI(base: .production, protocols: [Stub.self]), vault: vault, canWrite: false, link: w); s.afterSend = []; return (s, f)
    }
    @MainActor private func until(_ ok: () -> Bool) async { for _ in 0..<400 where !ok() { try? await Task.sleep(for: .milliseconds(5)) } }
    private func nap(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }

    @MainActor @Test func 没网满一会儿才算断_有网立刻收() async {
        let (s, f) = make(patience: 0.12); defer { s.stop() }
        #expect(LinkWatch().patience == 1 && s.linkState == .fine)
        f.say(true); f.say(false); #expect(!s.link.online && s.linkState == .fine, "刚断：先不说")
        f.say(true); await nap(0.2); #expect(s.linkState == .fine, "抖一下不闪")
        f.say(false); await until { s.disconnected }; #expect(s.linkState == .waiting && s.disconnected)
        f.say(true); #expect(!s.disconnected && s.linkState == .fine)
        // 不给来源：一直当有网
        let quiet = LinkWatch(); #expect(quiet.online && !quiet.down)
    }
    @MainActor @Test func 网一回来_叫醒正在歇的_消息和群列表各补一次() async {
        let (s, f) = make(); defer { s.stop() }
        var back = 0; s.onBack = { back += 1 }
        await s.start(); #expect(s.phase == .ready); await nap(0.05)
        f.say(false); await until { s.disconnected }
        Net.up = false; for _ in 0..<4 { await s.poll() }; #expect(s.linkState == .waiting, "没网排在服务器不通前面")
        Net.up = true; Net.slow = 0.05; Stub.seen = []
        f.say(true); #expect(s.linkState == .updating && back == 0, "还没真取到东西，图先不补")
        await until { s.linkState == .fine }; #expect(back == 1); await until { asked.groups == 1 }
        #expect(asked == (1, 1)); await nap(0.4); #expect(asked == (1, 1), "只补一次，后面照平常的节奏（3 秒）")
    }
    @MainActor @Test func 网来回抖_不多取() async {
        let (s, f) = make(); defer { s.stop() }
        await s.start(); await nap(0.05); Stub.seen = []
        for _ in 0..<20 { f.say(false); f.say(true) }
        await nap(0.1); #expect(asked == (0, 0), "断得很短、什么都没耽误：不用补")
        // 每次都断够了：一段时间里只补一次，剩下的攒着
        s.calm = 0.5
        for _ in 0..<4 { f.say(false); await until { s.disconnected }; f.say(true); await nap(0.02) }
        #expect(asked == (1, 1)); await until { asked.groups == 2 }; await nap(0.1); #expect(asked == (2, 2), "攒着的那次到点补上")
        await nap(0.5); #expect(asked == (2, 2))
    }
    @MainActor @Test func 攒着的时候又断了_等网回来再说() async {
        let (s, f) = make(); defer { s.stop() }
        await s.start(); await nap(0.05); s.calm = 0.2
        f.say(false); await until { s.disconnected }; f.say(true); await until { asked == (2, 2) }
        f.say(false); await until { s.disconnected }; f.say(true); f.say(false)
        Stub.seen = []; await nap(0.35); #expect(asked == (0, 0), "没网时到点了也不取")
        f.say(true); await until { asked == (1, 1) }; #expect(asked == (1, 1))
    }
    @MainActor @Test func 有网但服务器不通_还是三次才算() async {
        let (s, _) = make(); defer { s.stop() }
        var back = 0; s.onBack = { back += 1 }
        await s.start(); Net.up = false
        await s.poll(); await s.poll(); #expect(s.linkState == .fine)
        await s.poll(); #expect(s.linkState == .connecting && s.disconnected)
        Net.up = true; await s.poll(); #expect(s.linkState == .fine && back == 1)
        await s.poll(); #expect(back == 1)
    }
    @MainActor @Test func 系统说没网但取得到_信取到的() async {
        let (s, f) = make(); defer { s.stop() }
        await s.start(); f.say(false); await until { s.disconnected }
        await s.poll(); #expect(!s.disconnected)
    }
    @MainActor @Test func 在后台_网回来只看群列表() async {
        let (s, f) = make(); defer { s.stop() }
        await s.start(); await nap(0.05); s.window = .hidden
        f.say(false); await until { s.disconnected }; Stub.seen = []
        f.say(true); await until { asked.groups == 1 }; await nap(0.1); #expect(asked == (0, 1) && s.linkState == .fine)
    }
    @MainActor @Test func 会话没取成的_网回来重取() async {
        let (s, f) = make(); defer { s.stop() }
        await s.start(); Net.up = false; s.conversations["g1"] = nil; await s.loadLatest("g1"); #expect(s.conversations["g1"]?.error != nil)
        f.say(false); await until { s.disconnected }; Net.up = true; f.say(true)
        await until { s.conversations["g1"]?.loaded == true }; #expect(s.conversations["g1"]?.error == nil); await until { s.linkState == .fine }; #expect(s.linkState == .fine)
    }
    @MainActor @Test func 启动时没网_网一回来自己进去() async {
        let (s, f) = make(up: false); defer { s.stop() }
        #expect(!s.known); f.say(false); await s.start()
        #expect(s.phase == .notice(title: "没有连上", detail: "连不上服务器，请检查网络") && s.waitsLink)
        Net.up = true; f.say(true); #expect(!s.waitsLink); await until { s.phase == .ready }; #expect(s.phase == .ready)
    }
    @MainActor @Test func 有网而服务器不通_不说会自动继续_也不自己反复试() async {
        let (s, f) = make(up: false); defer { s.stop() }
        await s.start(); #expect(!s.waitsLink); let n = Stub.seen.count
        await nap(0.2); #expect(Stub.seen.count == n)
        // 网断了又好：再试一次；还是不通就停在那儿
        f.say(false); #expect(s.waitsLink); f.say(true); await until { Stub.seen.count > n }; await until { s.phase != .checking }
        let m = Stub.seen.count; await nap(0.2); #expect(Stub.seen.count == m); guard case .notice = s.phase else { Issue.record("应该还停在没有连上"); return }
    }
    @MainActor @Test func 正在进去的时候网断了又好_没进成也会再来一次() async {
        let (s, f) = make(up: false); defer { s.stop() }
        Net.slow = 0.08; let t = Task { await s.start() }
        await nap(0.02); f.say(false); f.say(true); Net.up = false
        await until { if case .notice = s.phase { true } else { Stub.seen.count > 2 } }; Net.up = true
        await t.value; await until { s.phase == .ready }; #expect(s.phase == .ready)
    }
    @MainActor @Test func 网回来时代理还没通_隔一会儿再试_会话和启动页都不停在错误上() async {
        let (s, f) = make(); defer { s.stop() }
        var back = 0; s.onBack = { back += 1 }; #expect(s.steps == [5, 15, 30]); s.steps = [0.1, 0.1, 0.1]
        await s.start(); await nap(0.05); Net.up = false; s.conversations["g1"] = nil; await s.loadLatest("g1")
        f.say(false); await until { s.disconnected }; f.say(true); await until { s.linkState == .connecting }
        #expect(s.linkState == .connecting && back == 0, "补的那次没成，照实说还没连上")
        Net.up = true; await until { s.conversations["g1"]?.loaded == true }; #expect(s.conversations["g1"]?.error == nil && s.linkState == .fine && back == 1)
        let (b, g) = make(up: false); defer { b.stop() }; b.steps = [0.1, 0.1]
        g.say(false); await b.start(); g.say(true); await until { Stub.seen.count > 2 }; Net.up = true; await until { b.phase == .ready }; #expect(b.phase == .ready)
    }
    @MainActor @Test func 一直不通_试几次就停() async {
        let (s, f) = make(up: false); defer { s.stop() }; s.steps = [0.03, 0.03]
        f.say(false); await s.start(); Stub.seen = []; f.say(true); await nap(0.5); #expect(asked.groups == 3); guard case .notice = s.phase else { Issue.record("应该停在没有连上"); return }
    }
    @MainActor @Test func 窗口被挡着时网回来_切回来就补上() async {
        let (s, f) = make(); defer { s.stop() }
        await s.start(); await nap(0.05); Net.up = false; s.conversations["g1"] = nil; await s.loadLatest("g1"); s.window = .hidden
        f.say(false); await until { s.disconnected }; Net.up = true; f.say(true); await nap(0.1); #expect(s.conversations["g1"]?.error != nil, "看不见时不取消息")
        s.window = .visible; await until { s.conversations["g1"]?.loaded == true }; #expect(s.conversations["g1"]?.error == nil)
    }
    @MainActor @Test func 只是服务器断过_群列表一通就收掉_正在看的也补上() async {
        let (s, _) = make(); defer { s.stop() }
        await s.start(); await nap(0.05); Net.up = false; for _ in 0..<3 { await s.poll() }; #expect(s.linkState == .connecting)
        s.conversations["g1"] = nil; await s.loadLatest("g1"); #expect(s.conversations["g1"]?.error != nil)
        Net.up = true; await s.refreshGroups(); #expect(s.linkState == .fine); await until { s.conversations["g1"]?.loaded == true }; #expect(s.conversations["g1"]?.error == nil)
    }
    @MainActor @Test func 补取没成_不装作一切正常() async {
        let (s, f) = make(); defer { s.stop() }
        await s.start(); await nap(0.05); f.say(false); await until { s.disconnected }; Net.up = false
        f.say(true); #expect(s.linkState == .updating); await until { s.linkState != .updating }; #expect(s.linkState == .connecting)
        Net.up = true; await s.poll(); #expect(s.linkState == .fine)
    }

    // ---- 发出去的和群里的对账 ----
    @MainActor private func chat(last: Int = 0, _ body: @escaping (URLRequest) throws -> Stub.Reply) -> ChatStore {
        Stub.seen = []
        Stub.handler = { r in
            if r.httpMethod != "POST", r.url!.path.hasSuffix("/chat/groups") { return (200, #"{"ok":true,"connected":true,"mapped":true,"imUserId":"me","mediaHosts":[],"groups":[{"group_id":"g1","name":"甲","last_message_at":5,"unread_count":0},{"group_id":"g2","name":"乙","last_message_at":1,"unread_count":0,"last_message":{"msg_seq":\#(last),"summary":"x","sender_user_id":"me"}}]}"#, [:]) }
            return try body(r)
        }
        let s = ChatStore(api: ChatAPI(base: .production, protocols: [Stub.self]), vault: MemoryVault("tok"), canWrite: true); s.afterSend = []; return s
    }
    private final class Flag { nonisolated(unsafe) static var on = false }
    @MainActor @Test func 往没打开过的群发_不确定_不和很早以前一样的话对上() async {
        let old = #"{"messages":[{"msg_seq":7,"sender_user_id":"me","sent_at":5,"body":[{"MsgType":"TIMTextElem","MsgContent":{"Text":"收到"}}]}],"hasMore":false}"#
        Flag.on = false
        let s = chat(last: 50) { r in if r.httpMethod == "POST" { throw URLError(.networkConnectionLost) }; return r.url!.path.contains("g2") && !Flag.on ? (500, "{}", [:]) : (200, old, [:]) }
        defer { s.stop() }
        await s.start(); await nap(0.1); #expect(await s.post("收到", to: "g2") == .unsure)
        Flag.on = true; await s.open("g2"); await until { s.conversations["g2"]?.loaded == true }
        #expect(s.conversations["g2"]?.messages.first?.plainText == "收到" && s.conversations["g2"]?.messages.first?.senderID == "me" && s.conversations["g2"]?.outgoing.map(\.state) == [.unknown], "还在，等人自己看")
    }
    @MainActor @Test func 消息已经在手里_回话丢了_不挂两份() async throws {
        let s = chat { r in
            if r.httpMethod == "POST" { Thread.sleep(forTimeInterval: 0.2); return (504, #"{"ok":false,"unknown":true,"error":"x"}"#, [:]) }
            return (200, #"{"messages":[{"msg_seq":1,"sender_id":"a","sent_at":5,"text":"x"}],"hasMore":false}"#, [:])
        }
        defer { s.stop() }
        await s.start(); await nap(0.05); let job = Task { await s.post("在的", to: "g1") }; await until { s.sending == 1 }
        // 等回话的时候，正式消息先到了手里
        s.conversations["g1"]?.messages.append(ChatMessage(try JSONValue(data: Data(#"{"msg_seq":2,"sender_user_id":"me","sent_at":6,"body":[{"MsgType":"TIMTextElem","MsgContent":{"Text":"在的"}}]}"#.utf8))))
        #expect(await job.value == .sent); #expect(s.conversations["g1"]?.outgoing.isEmpty == true)
    }
    @MainActor @Test func 正在进去的时候_攒着的补取到点了也不掐断() async {
        let (s, f) = make(up: false); defer { s.stop() }; s.steps = [0.15, 0.6]; s.calm = 0.3
        f.say(false); await s.start(); f.say(true); await until { if case .notice = s.phase { true } else { false } }
        f.say(false); f.say(true); Net.slow = 0.35; Net.up = true
        await until { s.phase == .ready }; #expect(s.phase == .ready)
    }
    @MainActor @Test func 自动重进的时候退出登录_停在登录页() async {
        let (s, f) = make(up: false); defer { s.stop() }; s.steps = [0.05, 0.05, 0.05]
        f.say(false); await s.start(); f.say(true); Net.slow = 0.1; await until { s.phase == .checking }
        await s.signOut(); #expect(s.phase == .loggedOut(nil)); await nap(0.4); #expect(s.phase == .loggedOut(nil) && !s.known)
    }
    @MainActor @Test func 没发成的重发_不和中间别处发的对上() async {
        Flag.on = false
        let s = chat { r in
            if r.httpMethod == "POST" { throw URLError(Flag.on ? .networkConnectionLost : .notConnectedToInternet) }
            return (200, #"{"messages":[{"msg_seq":1,"sender_id":"a","sent_at":5,"text":"x"}\#(Flag.on ? #",{"msg_seq":2,"sender_user_id":"me","sent_at":6,"body":[{"MsgType":"TIMTextElem","MsgContent":{"Text":"早"}}]}"# : "")],"hasMore":false}"#, [:])
        }
        defer { s.stop() }
        await s.start(); await nap(0.05); #expect(await s.post("早", to: "g1") == .failed)
        Flag.on = true; await s.poll(); #expect(s.conversations["g1"]?.messages.count == 2)
        let id = s.conversations["g1"]?.outgoing.first?.id ?? ""; #expect(await s.retry(id) == .unsure); #expect(s.conversations["g1"]?.outgoing.map(\.state) == [.unknown])
    }
    @MainActor @Test func 两张说不准_删掉进了群的那张_另一张还在() async {
        Flag.on = false
        let pic = #"{"MsgType":"TIMImageElem","MsgContent":{"ImageInfoArray":[{"Type":1,"Width":4,"Height":4,"URL":"https://a/1"}]}}"#, more = Flag2()
        let s = chat { r in
            if r.httpMethod == "POST" { throw URLError(.networkConnectionLost) }
            return (200, #"{"messages":[{"msg_seq":1,"sender_id":"a","sent_at":5,"text":"x"}\#(Flag.on ? #",{"msg_seq":2,"sender_user_id":"me","sent_at":6,"body":[\#(pic)]}"# : "")\#(more.on ? #",{"msg_seq":3,"sender_id":"a","sent_at":7,"text":"y"}"# : "")],"hasMore":false}"#, [:])
        }
        defer { s.stop() }
        await s.start(); await nap(0.05); for _ in 0..<2 { #expect(await s.sendImage(Data([1]), to: "g1") == .unsure) }
        Flag.on = true; await s.poll(); #expect(s.conversations["g1"]?.outgoing.count == 2, "分不清是哪张，都留着")
        s.discard(s.conversations["g1"]?.outgoing.first?.id ?? ""); more.on = true; await s.poll()
        #expect(s.conversations["g1"]?.messages.count == 3 && s.conversations["g1"]?.outgoing.map(\.state) == [.unknown])
    }
    private final class Flag2: @unchecked Sendable { var on = false }
    @MainActor @Test func 发到一半登录没了_不说成发成了() async {
        let s = chat { r in if r.httpMethod == "POST" { Thread.sleep(forTimeInterval: 0.2); throw URLError(.networkConnectionLost) }; return (200, #"{"messages":[],"hasMore":false}"#, [:]) }
        await s.start(); await nap(0.05); let job = Task { await s.post("嗨", to: "g1") }; await until { s.sending == 1 }; s.drop(reason: nil); #expect(await job.value != .sent)
    }
    @MainActor @Test func 手里有登录信息才算known() async {
        let (a, _) = make(vault: MemoryVault()); defer { a.stop() }
        await a.start(); #expect(a.phase == .loggedOut(nil) && !a.known)
        let (b, _) = make(); defer { b.stop() }
        Net.slow = 0.08; let t = Task { await b.start() }; await until { b.known }; #expect(b.phase == .checking); await t.value; #expect(b.phase == .ready && b.known)
        await b.signOut(); #expect(!b.known)
    }
}
