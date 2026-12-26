import Testing
import AppKit
import Foundation
@testable import ChatCore
@testable import AveChatUI

/// 发出去的都记下来，马上回成功。只给这个文件用，不和别的测试共一份
private final class NoteStub: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var log: [String] = []
    static var texts: [String] { lock.withLock { log } }
    static func reset() { lock.withLock { log = [] } }
    override class func canInit(with r: URLRequest) -> Bool { true }
    override class func canonicalRequest(for r: URLRequest) -> URLRequest { r }
    override func stopLoading() {}
    override func startLoading() {
        let p = request.url!.path; var out = #"{"messages":[],"hasMore":false}"#
        if request.httpMethod == "POST", p.hasSuffix("/messages") {
            var body = Data(); if let s = request.httpBodyStream { s.open(); var b = [UInt8](repeating: 0, count: 65536); while true { let n = s.read(&b, maxLength: b.count); if n <= 0 { break }; body.append(b, count: n) } } else { body = request.httpBody ?? Data() }
            let t = (try? JSONValue(data: body))?["text"].text ?? ""; Self.lock.withLock { Self.log.append(t) }
            out = #"{"ok":true,"data":{"msg_seq":9}}"#
        } else if p.hasSuffix("/chat/groups") {
            out = #"{"ok":true,"connected":true,"mapped":true,"imUserId":"me","mediaHosts":[],"groups":[{"group_id":"g1","name":"示例甲","last_message_at":5,"unread_count":0},{"group_id":"g2","name":"示例乙","last_message_at":4,"unread_count":0}]}"#
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(out.utf8)); client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor @Suite(.serialized) struct 转发先等三秒 {
    private let line = SendLine(), confirm = ConfirmCenter()
    private func store() async -> ChatStore {
        let api = ChatAPI(base: .production, protocols: [NoteStub.self]); api.setToken("tok")
        let s = ChatStore(api: api, vault: MemoryVault("tok"), canWrite: true); s.afterSend = []; await s.start(); s.stop(); return s
    }
    private func app() async -> AppModel { NoteStub.reset(); let a = await ComposerStand.ready(); a.store = await store(); return a }
    private func until(_ ok: () -> Bool) async { for _ in 0..<1500 where !ok() { try? await Task.sleep(for: .milliseconds(10)) } }
    private func later() -> ForwardLater { ForwardLater(line: line, confirm: confirm) }
    /// 等得再久也不该发的：不靠掐时间，直接看还有没有排着的
    private let long = 600.0

    @Test func 到点才发_发完清掉() async {
        let a = await app(), l = later()
        #expect(l.start([.text("甲")], count: 1, to: ["g2"], a, wait: 0.2))
        #expect(l.item?.text == "1 条消息将转发到「示例乙」" && line.left == 1 && NoteStub.texts.isEmpty)
        await until { NoteStub.texts.count == 1 && line.left == 0 }
        #expect(NoteStub.texts == ["甲"] && l.item == nil && line.left == 0)
        #expect(ForwardLater.stay == 3 && ForwardLater.text(2, to: ["甲", "乙"]) == "2 条消息将转发到 2 个会话")
    }
    @Test func 撤销了就什么都没发() async {
        let a = await app(), l = later()
        l.start([.text("甲")], count: 1, to: ["g2"], a, wait: long); l.undo(a)
        #expect(l.item == nil && line.left == 0 && NoteStub.texts.isEmpty && a.ui.toast == "已撤销，没有转发出去")
        // 撤完再撤不会多说一句
        a.ui.toast = nil; l.undo(a); #expect(a.ui.toast == nil)
    }
    @Test func 又转发一次_前一批马上发_后一批接着等() async {
        let a = await app(), l = later()
        l.start([.text("甲")], count: 1, to: ["g1"], a, wait: long); l.start([.text("乙")], count: 1, to: ["g2"], a, wait: long)
        await until { NoteStub.texts.count == 1 && line.left == 1 }
        #expect(NoteStub.texts == ["甲"] && l.item?.text.contains("示例乙") == true && line.left == 1)
        l.undo(a)
    }
    @Test func 关了允许发送_到点不发_说清楚() async {
        let a = await app(), l = later()
        l.start([.text("甲")], count: 1, to: ["g2"], a, wait: 0.1); a.store.allowSend = false
        await until { l.item == nil }
        #expect(NoteStub.texts.isEmpty && line.left == 0 && a.ui.toast == "「允许发送」关了，刚才的转发没有发出去")
        // 只读时一开始就不排
        #expect(!l.start([.text("乙")], count: 1, to: ["g2"], a) && l.item == nil && a.ui.toast?.contains("只读") == true)
    }
    @Test func 换了数据源_退出登录_不发也不悄悄丢() async {
        let a = await app(), l = later()
        l.start([.text("甲")], count: 1, to: ["g2"], a, wait: long)
        a.store = await store(); l.left(a)
        #expect(l.item == nil && line.left == 0 && a.ui.toast == "换了数据源，刚才的转发没有发出去")
        l.start([.text("乙")], count: 1, to: ["g2"], a, wait: long); await a.store.signOut(); l.left(a)
        #expect(line.left == 0 && a.ui.toast == "已经退出登录，刚才的转发没有发出去" && NoteStub.texts.isEmpty)
    }
    @Test func 等着的时候退出应用_先问_问着的时候不发() async {
        let a = await app(), l = later(); var quit = false
        #expect(QuitAsk.pass(a, line: line, confirm: confirm) { quit = true })
        l.start([.text("甲")], count: 1, to: ["g2"], a, wait: 0.05)
        #expect(!QuitAsk.pass(a, line: line, confirm: confirm) { quit = true } && confirm.current?.title == "还有 1 条没发完")
        try? await Task.sleep(for: .seconds(0.5)); #expect(NoteStub.texts.isEmpty && l.item != nil, "问题还开着：不替人做主")
        confirm.cancel(); await until { NoteStub.texts.count == 1 }; #expect(NoteStub.texts == ["甲"] && !quit)
    }
    @Test func 只读时预览窗的发送也走同一道检查() async throws {
        let a = await app(), id = try #require(a.store.selected), d = ComposerMemory.draft(id, store: a.store)
        a.store.drafts[id] = "甲"; a.store.allowSend = false
        #expect(!ComposerSend.go(id, d, a) && a.store.drafts[id] == "甲" && NoteStub.texts.isEmpty)
        a.store.allowSend = true; #expect(ComposerSend.go(id, d, a)); await until { NoteStub.texts == ["甲"] }; #expect(NoteStub.texts == ["甲"])
    }
    @Test func 一条发到几个会话_算几条没发完() async {
        let a = await app(), l = later()
        l.start([.text("甲"), .text("乙")], count: 2, to: ["g1", "g2"], a, wait: long); #expect(line.left == 4); l.undo(a); #expect(line.left == 0)
    }
}

@MainActor @Suite(.serialized) struct 转发的子菜单 {
    private func g(_ id: String, direct: Bool = false) -> ChatGroup {
        let s = "{\"group_id\":\"\(id)\",\"name\":\"\(id)\",\"type\":\"\(direct ? "direct" : "group")\"}"
        return try! ChatGroup(JSONValue(data: Data(s.utf8)), me: "")
    }
    @Test func 分成三段_不重复_不列正在看的() {
        let all = (1...12).map { g("g\($0)") }
        let l = ForwardTargets.sections(all, recent: ["g3", "没了的", "g1", "g5"], pinned: ["g5", "g7"], current: "g1")
        #expect(l.map(\.title) == ["最近转发", "已置顶", "群"] && l[0].chats == ["g3", "g5"] && l[1].chats == ["g7"])
        #expect(l.flatMap(\.chats).count == ForwardTargets.most && Set(l.flatMap(\.chats)).count == ForwardTargets.most && !l.flatMap(\.chats).contains("g1"))
        #expect(ForwardTargets.sections([g("g1")], recent: [], pinned: [], current: "g1").isEmpty)
        // 最近的最多 5 个
        #expect(ForwardTargets.sections(all, recent: (2...9).map { "g\($0)" }, pinned: [], current: "g1")[0].chats.count == 5)
    }
    @Test func 最近转发_新的在前_换了账号不拿来用() async {
        let a = await ComposerStand.ready(), me = a.store.me
        for c in ["a", "b", "c", "a", "d", "e", "f"] { ForwardTargets.used([c], a) }
        #expect(ForwardTargets.recent(a.settings, me: me) == ["f", "e", "d", "a", "c"])
        #expect(ForwardTargets.recent(a.settings, me: "别人").isEmpty && ForwardTargets.recent(a.settings, me: "").isEmpty)
    }
    @Test func 摆在右边_放不下到左边_不出窗口() {
        let win = CGSize(width: 1000, height: 700), size = SubmenuMetrics.size(rows: 9, sections: 3)
        let r = SubmenuMetrics.place(CGRect(x: 300, y: 200, width: 200, height: 32), size: size, in: win)
        #expect(!r.left && r.rect.minX == 505 && r.rect.minY == 200 - MenuMetrics.pad)
        let l = SubmenuMetrics.place(CGRect(x: 760, y: 650, width: 200, height: 32), size: size, in: win)
        #expect(l.left && l.rect.maxX == 755 && l.rect.maxY <= 700)
    }
    @Test func 停一会儿才展开_划走就不展开_离开了等一下才收() async {
        // 自己放行，不掐时间
        let gate = Gate(), s = SubmenuState { await gate.wait($0) }
        s.sync([.init(title: "群", chats: ["a", "b"])])
        s.hovered(forward: true); #expect(!s.open); await gate.pass(); #expect(s.open && gate.asked == [0.2])
        // 斜着划过别的项：还没收，进了子菜单就不收了
        s.hovered(forward: false); s.over("a"); await gate.pass(); #expect(s.open && s.hot == "a")
        s.hovered(forward: false); await gate.pass(); #expect(!s.open && s.hot == nil)
        s.hovered(forward: true); s.hovered(forward: false); await gate.pass(); #expect(!s.open, "一晃而过")
        // 不能展开的
        s.sync(nil); s.show(); #expect(!s.open)
    }
    @Test func 键盘上下绕圈_最后是更多() {
        let s = SubmenuState(); s.sync([.init(title: "群", chats: ["a", "b"])]); s.show(first: true); #expect(s.open && s.hot == "a")
        s.move(-1); #expect(s.hot == SubmenuState.more); s.move(1); s.move(1); #expect(s.hot == "b"); s.close(); #expect(!s.open && s.hot == nil)
    }
}

/// 一道门：等着的都停在这里，放行一次过一批
@MainActor private final class Gate {
    private var held: [CheckedContinuation<Void, Never>] = []
    private(set) var asked: [Double] = []
    func wait(_ s: Double) async { asked.append(s); await withCheckedContinuation { held.append($0) } }
    func pass() async { for _ in 0..<40 { await Task.yield() }; let l = held; held = []; l.forEach { $0.resume() }; for _ in 0..<40 { await Task.yield() } }
}
