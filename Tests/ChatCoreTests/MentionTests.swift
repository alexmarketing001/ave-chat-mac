import Foundation
import Testing
@testable import ChatCore

private func msg(_ n: Int, _ who: String = "b", at: Bool = false, all: Bool = false, recalled: Bool = false) -> ChatMessage {
    ChatMessage(try! JSONValue(data: JSONSerialization.data(withJSONObject: ["msg_seq": n, "sender_user_id": who, "sent_at": n, "recalled": recalled, "at_all": all, "at_user_ids": at ? ["me"] : [], "body": [["type": "text", "text": "x"]]] as [String: Any])))
}
private func run(_ r: ClosedRange<Int>, at: Set<Int> = []) -> [ChatMessage] { r.map { msg($0, at: at.contains($0)) } }

@Suite struct 没看过的艾特 {
    @Test func 只算未读范围里别人发的() {
        var b = UnseenMentions()
        // 未读 5 条（6–10，8 是我自己发的不占数，所以范围从 5 开始）
        let ms = [msg(4, at: true), msg(5, at: true), msg(6), msg(7, all: true), msg(8, "me", at: true), msg(9, at: true, recalled: true), msg(10)]
        b.opened("g", ms, count: 5, upTo: 10, me: "me")
        #expect(b.left["g"] == [5, 7], "4 早就读过；8 是自己发的；9 撤回了")
    }
    @Test func 看见一段就去掉一段_都看完了就没有这个会话() {
        var b = UnseenMentions(); b.opened("g", run(1...30, at: [12, 20, 29]), count: 20, upTo: 30, me: "me")
        #expect(b.left["g"] == [12, 20, 29])
        b.saw("g", 10...18); #expect(b.left["g"] == [20, 29])
        b.saw("g", 1...9); #expect(b.left["g"] == [20, 29])
        b.saw("g", 19...30); #expect(b.left["g"] == nil && !b.waits("g"))
    }
    @Test func 再打开时看过的不会又冒出来_新来的照样进() {
        var b = UnseenMentions(); b.opened("g", run(1...30, at: [12, 25]), count: 20, upTo: 30, me: "me"); b.saw("g", 20...30)
        // 未读数是按序号差算的，会把自己发的也算进去、数过头
        b.opened("g", run(1...33, at: [12, 25, 32]), count: 9, upTo: 33, me: "me")
        #expect(b.left["g"] == [12, 32], "12 还没看，25 看过了")
    }
    @Test func 没有未读时打开_之后来的才算() {
        var b = UnseenMentions(); b.upToDate("g", 10)
        b.grew("g", run(1...10, at: [9]), me: "me"); #expect(b.left["g"] == nil)
        b.grew("g", run(1...12, at: [9, 11]), me: "me"); #expect(b.left["g"] == [11])
        b.grew("g", run(1...12, at: [9, 11]), me: "me"); #expect(b.left["g"] == [11])
    }
    @Test func 正看着时先等界面说看没看见() {
        var b = UnseenMentions(); b.upToDate("g", 10)
        b.grew("g", run(1...13, at: [11, 13]), me: "me", hold: true)
        #expect(b.left["g"] == nil && b.waits("g"), "还没定，先不往外说")
        b.saw("g", 12...13); #expect(b.left["g"] == [11], "一下来了一屏多：上面那条没看见")
    }
    @Test func 未读比一页还多时往上翻到的也补进来_出了未读范围的不算() {
        var b = UnseenMentions()
        b.opened("g", run(51...100, at: [60]), count: 70, upTo: 100, me: "me")
        b.older("g", run(21...50, at: [25, 40, 31]), me: "me")
        #expect(b.left["g"] == [31, 40, 60], "未读是 31–100，25 早就读过")
        b.older("g", run(1...20, at: [5]), me: "me"); #expect(b.left["g"] == [31, 40, 60])
        // 一页就装得下的：往上翻到的都是旧的
        var c = UnseenMentions(); c.opened("g", run(51...100), count: 10, upTo: 100, me: "me"); c.older("g", run(1...50, at: [50]), me: "me"); #expect(c.left["g"] == nil)
    }
    @Test func 中间断了一截的_往上翻补到上次看过的地方为止() {
        var b = UnseenMentions(); b.upToDate("g", 100)
        b.grew("g", run(151...200, at: [160]), me: "me")
        b.older("g", run(81...150, at: [90, 120]), me: "me"); #expect(b.left["g"] == [120, 160])
        // 打开时才发现落下一大截的也一样
        var c = UnseenMentions(); c.upToDate("g", 100); c.opened("g", run(151...200, at: [160]), count: 100, upTo: 200, me: "me")
        c.older("g", run(81...150, at: [90, 120]), me: "me"); #expect(c.left["g"] == [120, 160])
    }
    @Test func 后来撤回的不算_标为已读全清() {
        var b = UnseenMentions(); b.opened("g", run(1...30, at: [12, 25]), count: 60, upTo: 30, me: "me")
        b.drop(recalledIn: run(1...24) + [msg(25, recalled: true)], "g"); #expect(b.left["g"] == [12])
        b.clear("g"); #expect(b.left["g"] == nil)
        b.older("g", run(-20...0, at: [-3]), me: "me"); #expect(b.left["g"] == nil, "标了已读，往上翻到的也不补")
    }
}

/// 和「接口」那一组共用假网络，所以挂在它下面一个个跑
extension 接口 {
    private final class Chat: @unchecked Sendable {
        var top = 60, unread = 0, at: Set<Int> = []
        func reply(_ r: URLRequest) -> Stub.Reply {
            let p = r.url!.path, q = r.url!.query ?? ""
            if r.httpMethod == "POST" { return (200, #"{"ok":true}"#, [:]) }
            if p.hasSuffix("/chat/groups") { return (200, #"{"ok":true,"connected":true,"mapped":true,"imUserId":"me","groups":["# + ["g1", "g2"].map { #"{"group_id":"\#($0)","name":"\#($0)","unread_count":\#($0 == "g2" ? unread : 0),"last_message":{"msg_seq":\#($0 == "g2" ? top : 60),"sent_at":5}}"# }.joined(separator: ",") + "]}", [:]) }
            guard p.hasSuffix("messages") else { return (200, #"{"user":{"name":"示例"}}"#, [:]) }
            func num(_ k: String) -> Int? { q.split(separator: "&").first { $0.hasPrefix(k + "=") }.flatMap { Int($0.dropFirst(k.count + 1)) } }
            let g2 = p.contains("/g2/"), hi = num("before").map { $0 - 1 } ?? (g2 ? top : 60), lo = num("after").map { $0 + 1 } ?? max(1, hi - 49)
            return (200, #"{"messages":["# + (lo...max(lo, hi)).filter { $0 <= hi }.map { #"{"msg_seq":\#($0),"sender_user_id":"b","sent_at":5,"at_user_ids":[\#(g2 && at.contains($0) ? #""me""# : "")],"body":[{"type":"text","text":"x"}]}"# }.joined(separator: ",") + #"],"hasMore":\#(num("after") == nil && lo > 1)}"#, [:])
        }
    }
    private static func reads() -> [String] { Stub.seen.filter { $0.httpMethod == "POST" }.map { $0.url!.path } }
    @MainActor private func enter(_ f: Chat, canWrite: Bool = true, book: ReadBook? = nil) async -> ChatStore {
        Stub.seen = []; Stub.handler = { f.reply($0) }
        let a = ChatAPI(base: .production, protocols: [Stub.self]); a.setToken("tok")
        let s = ChatStore(api: a, vault: MemoryVault("tok"), canWrite: canWrite); s.readBook = book
        s.startWith = "g1"; await s.start(); for _ in 0..<300 where s.conversations["g2"]?.loaded != true { try? await Task.sleep(for: .milliseconds(10)) }
        return s
    }
    @MainActor @Test func 打开就记成已读_没看过的艾特不跟着丢() async {
        let f = Chat(); f.unread = 20; f.at = [30, 45, 58]
        let s = await enter(f); defer { s.stop() }
        Stub.seen = []
        await s.open("g2")
        #expect(s.unread(s.group("g2")!) == 0 && s.mentions["g2"] == [45, 58], "30 不在未读里")
        #expect(Self.reads().count == 1 && Self.reads()[0].hasSuffix("/g2/read"), "已读和以前一样只告诉服务器一次")
        s.sawMentions("g2", in: 55...60); #expect(s.mentions["g2"] == [45])
        // 切走再回来还在
        await s.open("g1"); await s.open("g2"); #expect(s.mentions["g2"] == [45])
        // 又来了一条 @ 我的：没有列表在报告时直接算
        f.top = 63; f.at.insert(62); await s.poll(); #expect(s.mentions["g2"] == [45, 62])
        #expect(Self.reads().count == 2, "新来一次、标一次")
        // 看过、清掉、全部标为已读都不多发请求：没有未读了
        await s.markRead("g2"); #expect(s.mentions.isEmpty)
        s.clearMentions("g2"); await s.markAllRead(); #expect(Self.reads().count == 2)
    }
    @MainActor @Test func 全部标为已读时艾特也清掉_只读时一个写请求都没有() async {
        let f = Chat(); f.unread = 20; f.at = [45]
        let s = await enter(f, canWrite: false); defer { s.stop() }
        await s.open("g2"); await s.open("g1"); #expect(s.mentions["g2"] == [45])
        await s.markAllRead(); #expect(s.mentions.isEmpty)
        await s.open("g2"); #expect(s.mentions.isEmpty, "再打开也不会又冒出来")
        #expect(Self.reads().isEmpty)
    }
    @MainActor @Test func 未读多过一页_往上翻到的艾特补进来() async {
        let f = Chat(); f.top = 200; f.unread = 80; f.at = [110, 125, 190]
        let s = await enter(f); defer { s.stop() }
        await s.open("g2"); #expect(s.mentions["g2"] == [190])
        await s.loadOlder("g2"); #expect(s.mentions["g2"] == [125, 190])
    }
    @MainActor @Test func 界面正摆着时新来的艾特等它报告() async {
        let f = Chat(), s = await enter(f); defer { s.stop() }
        await s.open("g2"); s.listShown = "g2"
        f.top = 62; f.at = [61]; await s.poll()
        #expect(s.mentions["g2"] == nil && s.hasMentions("g2"))
        s.sawMentions("g2", in: 50...62); #expect(s.mentions["g2"] == nil && !s.hasMentions("g2"), "停在底部看见了：从头到尾没提示过")
        f.top = 63; f.at = [63]; await s.poll(); s.settleMentions("g2"); #expect(s.mentions["g2"] == [63], "没人在看")
        // 人不在（应用在后台）：不用等，直接算
        s.window = .visible; f.top = 64; f.at = [64]; await s.poll(); #expect(s.mentions["g2"] == [63, 64])
    }
    @MainActor @Test func 没看完就离开_回来分界线接着画在没看到的第一条上() async {
        let f = Chat(); f.unread = 20
        let s = await enter(f); defer { s.stop() }
        Stub.seen = []
        await s.open("g2"); #expect(s.conversations["g2"]?.unreadAfter == 40)
        s.left("g2", unseenFrom: 52); await s.open("g1"); await s.open("g2")
        #expect(s.conversations["g2"]?.unreadAfter == 51 && s.lineUsed["g2"] == nil, "看到 51 了，从 52 接着；这条线还没停过")
        #expect(Self.reads().count == 1, "回来不会再标一次已读")
        // 看完了的：照旧没有分界线
        s.left("g2", unseenFrom: nil); await s.open("g1"); await s.open("g2"); #expect(s.conversations["g2"]?.unreadAfter == nil)
        // 离开期间又来了新的（手里还缺着）：分界线还是在更早的那条没看到的上面
        s.left("g2", unseenFrom: 55); await s.open("g1")
        f.top = 70; f.unread = 10; await s.refreshGroups(); await s.open("g2")
        #expect(s.conversations["g2"]?.unreadAfter == 54 && s.conversations["g2"]?.messages.last?.seq == 70 && s.conversations["g2"]?.unreadUpTo == 70)
        #expect(Self.reads().count == 2)
        // 标为已读：没看到的也不要了。正开着的那个会话也一样，离开时不再记
        s.left("g2", unseenFrom: 60); await s.open("g1"); await s.markRead("g2"); await s.open("g2"); #expect(s.conversations["g2"]?.unreadAfter == nil)
        await s.markAllRead(); s.left("g2", unseenFrom: 60); await s.open("g1"); await s.open("g2"); #expect(s.conversations["g2"]?.unreadAfter == nil)
    }
    @MainActor @Test func 停在别的页时来的_回到聊天页要有分界线() async {
        let f = Chat(), s = await enter(f); defer { s.stop() }
        await s.open("g2"); Stub.seen = []
        s.left("g2", unseenFrom: nil); s.viewing = false; f.top = 90; await s.poll()
        #expect(s.conversations["g2"]?.unreadAfter == nil && s.conversations["g2"]?.messages.last?.seq == 90)
        s.viewing = true; #expect(s.conversations["g2"]?.unreadAfter == 60, "回来的那一刻就画好，列表摆出来时已经有了")
        for _ in 0..<100 where s.readSeq["g2"] != 90 || Self.reads().isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(s.readSeq["g2"] == 90 && Self.reads().count == 1, "已读照旧：回来标一次")
        // 从通讯录点回同一个会话（又打开一次）：分界线不能被冲掉
        await s.open("g2"); #expect(s.conversations["g2"]?.unreadAfter == 60)
        // 看了一部分又走开，期间没来新的：接着没看到的；都看完了：还是那条旧线，已经停过，不再停
        s.left("g2", unseenFrom: 75); s.viewing = false; s.viewing = true; #expect(s.conversations["g2"]?.unreadAfter == 74 && s.lineUsed["g2"] == nil)
        s.left("g2", unseenFrom: nil); s.viewing = false; s.viewing = true; #expect(s.conversations["g2"]?.unreadAfter == 74 && s.lineUsed["g2"] == 74)
        // 接着看，全看到了；没离开，又来了新的，从提示里再点进来：从新的那条算，不是上次离开时那条
        s.left("g2", unseenFrom: 80); s.viewing = false; s.viewing = true; #expect(s.conversations["g2"]?.unreadAfter == 79)
        s.caughtUp("g2"); await s.open("g2"); #expect(s.conversations["g2"]?.unreadAfter == nil)
        // 停在别的页时换了会话：不拿它很早以前的已读位置来画
        s.viewing = false; await s.open("g1"); s.viewing = true; #expect(s.conversations["g1"]?.unreadAfter == nil)
    }
    @MainActor @Test func 从别的页直接去另一个会话_没看到的那些还记着() async {
        let f = Chat(), s = await enter(f); defer { s.stop() }
        await s.open("g2"); s.left("g2", unseenFrom: nil); s.viewing = false; f.top = 90; await s.poll()
        // 通讯录里点了另一个会话：先回到聊天页、马上换走，g2 的列表没摆出来过
        s.viewing = true; await s.open("g1"); await s.open("g2"); #expect(s.conversations["g2"]?.unreadAfter == 60)
    }
    @MainActor @Test func 重启后记得看到哪_看过的艾特不再冒出来() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("read-\(UUID().uuidString).json"); defer { try? FileManager.default.removeItem(at: file) }
        let f = Chat(); f.unread = 20; f.at = [45]
        let first = ReadBook(file: file), a = await enter(f, canWrite: false, book: first)
        #expect(a.unread(a.group("g2")!) == 20, "第一次用：照服务器给的")
        await a.open("g2"); a.sawMentions("g2", in: 40...60); a.watch("g2", unseenFrom: nil); a.caughtUp("g2"); a.stop(); first.flush()
        // 只读：服务器那边的未读一直不减，还是 20
        let b = await enter(f, canWrite: false, book: ReadBook(file: file))
        #expect(b.unread(b.group("g2")!) == 0); await b.open("g2"); #expect(b.mentions.isEmpty && Self.reads().isEmpty); b.stop()
        // 关着的时候又来了三条，其中一条 @ 我
        f.top = 63; f.unread = 23; f.at = [45, 62]
        let c = await enter(f, canWrite: false, book: ReadBook(file: file)); defer { c.stop() }
        #expect(c.unread(c.group("g2")!) == 3); await c.open("g2"); #expect(c.mentions["g2"] == [62])
    }
    @MainActor @Test func 记着的比群里最新的还新时按最新的算_账号之间不串() async {
        let book = ReadBook(file: nil); book.note("me", "g2", .init(seq: 999, from: 990, at: [40, 995])); book.note("别人", "g1", .init(seq: 5))
        #expect(book.spots("me")["g2"]?.seq == 999 && book.spots("别人") == ["g1": .init(seq: 5)])
        let f = Chat(); f.unread = 20
        let s = await enter(f, canWrite: false, book: book); defer { s.stop() }
        #expect(s.readSeq["g2"] == 60 && s.mentions["g2"] == [40]); f.top = 62; f.unread = 22; await s.refreshGroups(); #expect(s.unread(s.group("g2")!) == 2, "以后来的照样算未读")
        // 退出登录只清手里的，不把记着的抹掉
        await s.signOut(); #expect(s.readSeq.isEmpty && s.mentions.isEmpty && book.spots("me")["g2"]?.seq == 60 && book.spots("me")["g2"]?.at == [40], "记着的也压下来")
    }
    /// 40 条未读，只看到第 31 条就退出
    @MainActor private func half(_ f: Chat, _ file: URL, canWrite: Bool) async {
        let book = ReadBook(file: file), a = await enter(f, canWrite: canWrite, book: book)
        await a.open("g2"); #expect(a.conversations["g2"]?.unreadAfter == 20 && a.mentions["g2"] == [25, 45, 58])
        a.watch("g2", unseenFrom: 32); a.sawMentions("g2", in: 21...31)
        a.stop(); book.flush()
    }
    @MainActor @Test func 没看完就退出_重启后剩下的还在() async {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("read-\(UUID().uuidString).json"); defer { try? FileManager.default.removeItem(at: file) }
        let f = Chat(); f.unread = 40; f.at = [25, 45, 58]
        await half(f, file, canWrite: false)
        let book = ReadBook(file: file), b = await enter(f, canWrite: false, book: book)
        #expect(b.unread(b.group("g2")!) == 29 && b.mentions["g2"] == [45, 58], "列表上照样看得出还有没看的")
        await b.open("g2"); #expect(b.conversations["g2"]?.unreadAfter == 31 && b.mentions["g2"] == [45, 58], "看过的 25 不再冒出来")
        #expect(Self.reads().isEmpty)
        // 这回都看完了
        b.watch("g2", unseenFrom: nil); b.sawMentions("g2", in: 32...60); b.left("g2", unseenFrom: nil); b.stop(); book.flush()
        let c = await enter(f, canWrite: false, book: ReadBook(file: file)); defer { c.stop() }
        #expect(c.unread(c.group("g2")!) == 0 && c.mentions.isEmpty); await c.open("g2"); #expect(c.conversations["g2"]?.unreadAfter == nil)
    }
    @MainActor @Test func 没看完就退出_服务器那边已经标成已读也接得上() async {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("read-\(UUID().uuidString).json"); defer { try? FileManager.default.removeItem(at: file) }
        let f = Chat(); f.unread = 40; f.at = [25, 45, 58]
        await half(f, file, canWrite: true); f.unread = 0
        let b = await enter(f, book: ReadBook(file: file)); defer { b.stop() }
        await b.open("g2"); #expect(b.conversations["g2"]?.unreadAfter == 31 && b.mentions["g2"] == [45, 58])
    }
    @MainActor @Test func 没看完就标为已读_重启后不再提示() async {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("read-\(UUID().uuidString).json"); defer { try? FileManager.default.removeItem(at: file) }
        let f = Chat(); f.unread = 40; f.at = [25, 45]
        let book = ReadBook(file: file), a = await enter(f, canWrite: false, book: book)
        await a.open("g2"); a.watch("g2", unseenFrom: 32); await a.markAllRead(); #expect(a.forgotten["g2"] == 60); a.stop(); book.flush()
        let b = await enter(f, canWrite: false, book: ReadBook(file: file)); defer { b.stop() }
        #expect(b.unread(b.group("g2")!) == 0 && b.mentions.isEmpty)
    }
    @MainActor @Test func 只读时看过的_打开同步已读以后补告诉服务器一次() async {
        let book = ReadBook(file: nil), f = Chat(); f.unread = 40
        let a = await enter(f, canWrite: false, book: book); await a.open("g2"); a.watch("g2", unseenFrom: nil); a.caughtUp("g2"); #expect(Self.reads().isEmpty); a.stop()
        // 重启、打开开关：本机早就看过了，服务器还是 40 条
        let b = await enter(f, canWrite: true, book: book); defer { b.stop() }
        #expect(b.unread(b.group("g2")!) == 0 && b.owes(b.group("g2")!) && !b.owes(b.group("g1")!), "服务器没有未读的不去打扰")
        Stub.seen = []; await b.open("g2"); #expect(Self.reads().count == 1); await b.markRead("g2"); await b.markAllRead(); await b.poll(); #expect(Self.reads().count == 1)
        let c = await enter(f, canWrite: true, book: book); defer { c.stop() }
        Stub.seen = []; await c.markAllRead(); #expect(Self.reads().count == 1, "一键已读也补"); await c.markAllRead(); #expect(Self.reads().count == 1)
    }
    @MainActor @Test func 整页盖着时来的不算看过_收起来才算() async {
        let f = Chat(), s = await enter(f); defer { s.stop() }
        await s.open("g2"); Stub.seen = []
        s.covered = true; f.top = 63; await s.poll()
        #expect(s.readSeq["g2"] == 60 && Self.reads().isEmpty && s.unread(s.group("g2")!) == 0, "这时服务器说没有未读"); f.unread = 3; await s.refreshGroups(); #expect(s.unread(s.group("g2")!) == 3)
        s.covered = false; for _ in 0..<100 where s.readSeq["g2"] != 63 || Self.reads().isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(s.readSeq["g2"] == 63 && Self.reads().count == 1 && s.unread(s.group("g2")!) == 0)
    }
    private func temp() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("read-\(UUID().uuidString).json") }
    @MainActor @Test func 没看完就退出_重启后没点进去又退出_还在() async {
        let file = temp(); defer { try? FileManager.default.removeItem(at: file) }
        let f = Chat(); f.unread = 40; f.at = [25, 45, 58]
        await half(f, file, canWrite: false)
        for _ in 0..<3 {
            let book = ReadBook(file: file), b = await enter(f, canWrite: false, book: book)
            #expect(b.unread(b.group("g2")!) == 29 && b.mentions["g2"] == [45, 58]); b.stop(); book.flush()
        }
        // 点进去了、列表还没摆出来就退出：也还在
        let book = ReadBook(file: file), b = await enter(f, canWrite: false, book: book); await b.open("g2"); b.stop(); book.flush()
        let c = await enter(f, canWrite: false, book: ReadBook(file: file)); defer { c.stop() }
        #expect(c.unread(c.group("g2")!) == 29)
    }
    @MainActor @Test func 最新几条还在取时整页收起来_分界线不跳过手里没看的() async {
        for how in 0..<3 {
            let f = Chat(); f.unread = 20
            let book = ReadBook(file: nil); book.note("me", "g2", .init(seq: 40))
            let s = await enter(f, canWrite: false, book: book); defer { s.stop() }
            if how == 1 { s.covered = true }; if how == 2 { s.window = .visible }
            f.top = 65; f.unread = 25; await s.refreshGroups(); #expect(s.unread(s.group("g2")!) == 25)
            Stub.handler = { r in if r.url!.path.contains("/g2/") { Thread.sleep(forTimeInterval: 0.25) }; return f.reply(r) }
            let opening = Task { await s.open("g2") }
            try? await Task.sleep(for: .milliseconds(60)); #expect(s.selected == "g2" && s.readSeq["g2"] == 40)
            s.covered = false; s.window = .active
            await opening.value; for _ in 0..<100 where s.readSeq["g2"] != 65 { try? await Task.sleep(for: .milliseconds(10)) }
            #expect(s.conversations["g2"]?.unreadAfter == 40 && s.readSeq["g2"] == 65, "\(how)")
        }
    }
    @MainActor @Test func 未读比一页还多_没看到底就退出_更早的不算看过() async {
        let file = temp(); defer { try? FileManager.default.removeItem(at: file) }
        let f = Chat(); f.top = 300; f.unread = 201
        let first = ReadBook(file: file); first.note("me", "g2", .init(seq: 99))
        let a = await enter(f, canWrite: false, book: first); #expect(a.unread(a.group("g2")!) == 201)
        await a.open("g2"); #expect(a.conversations["g2"]?.unreadAfter == 250)
        a.watch("g2", unseenFrom: 280); a.stop(); first.flush()
        let second = ReadBook(file: file), b = await enter(f, canWrite: false, book: second); #expect(b.unread(b.group("g2")!) == 201)
        // 一路看到最底下：和点「回到最新」一样，都算看过
        await b.open("g2"); b.watch("g2", unseenFrom: nil); b.caughtUp("g2"); b.stop(); second.flush()
        let c = await enter(f, canWrite: false, book: ReadBook(file: file)); defer { c.stop() }
        #expect(c.unread(c.group("g2")!) == 0)
    }
    @MainActor @Test func 群重建后序号变小_以后来的照样算未读() async {
        let file = temp(); defer { try? FileManager.default.removeItem(at: file) }
        let f = Chat(), old = ReadBook(file: file); old.note("me", "g2", .init(seq: 500)); f.top = 10
        let a = await enter(f, canWrite: false, book: old); await a.open("g2"); a.watch("g2", unseenFrom: nil); a.stop(); old.flush()
        f.top = 30; f.unread = 20
        let b = await enter(f, canWrite: false, book: ReadBook(file: file)); defer { b.stop() }
        #expect(b.unread(b.group("g2")!) == 20)
    }
}

/// 消息取失败、群列表和消息接口对不上、断网太久：没看过的不能算看过，看到底了也不能一直挂着未读
extension 接口 {
    private final class Box: @unchecked Sendable {
        var top = 60, list = 60, unread = 0, at: Set<Int> = [], fail = false, empty = false
        func reply(_ r: URLRequest) -> Stub.Reply {
            let p = r.url!.path, q = r.url!.query ?? ""
            if r.httpMethod == "POST" { return (200, #"{"ok":true}"#, [:]) }
            if p.hasSuffix("/chat/groups") { return (200, #"{"ok":true,"connected":true,"mapped":true,"imUserId":"me","groups":[{"group_id":"g1","name":"g1","unread_count":0,"last_message":{"msg_seq":60,"sent_at":5}},{"group_id":"g2","name":"g2","unread_count":\#(unread),"last_message":{"msg_seq":\#(list),"sent_at":4}}]}"#, [:]) }
            guard p.hasSuffix("messages") else { return (200, #"{"user":{"name":"x"}}"#, [:]) }
            let g2 = p.contains("/g2/")
            if g2, fail { return (500, "{}", [:]) }
            if g2, empty { return (200, #"{"messages":[],"hasMore":false}"#, [:]) }
            func num(_ k: String) -> Int? { q.split(separator: "&").first { $0.hasPrefix(k + "=") }.flatMap { Int($0.dropFirst(k.count + 1)) } }
            let max0 = g2 ? top : 60, limit = num("limit") ?? 100
            var lo: Int, hi: Int, more: Bool
            if let a = num("after") { lo = a + 1; hi = min(max0, a + limit); more = hi < max0 }
            else { hi = num("before").map { $0 - 1 } ?? max0; lo = max(1, hi - limit + 1); more = lo > 1 }
            return (200, #"{"messages":["# + (lo...max(lo, hi)).filter { $0 <= hi }.map { #"{"msg_seq":\#($0),"sender_user_id":"b","sent_at":5,"at_user_ids":[\#(g2 && at.contains($0) ? #""me""# : "")],"body":[{"type":"text","text":"x"}]}"# }.joined(separator: ",") + #"],"hasMore":\#(more)}"#, [:])
        }
    }
    @MainActor private func go(_ f: Box, _ book: ReadBook?, write: Bool = false) async -> ChatStore {
        Stub.seen = []; Stub.handler = { f.reply($0) }
        let a = ChatAPI(base: .production, protocols: [Stub.self]); a.setToken("tok")
        let s = ChatStore(api: a, vault: MemoryVault("tok"), canWrite: write); s.readBook = book
        s.startWith = "g1"; await s.start(); for _ in 0..<60 where s.conversations["g2"]?.loaded != true { try? await Task.sleep(for: .milliseconds(10)) }
        return s
    }
    @MainActor private func bottom(_ s: ChatStore) async { s.watch("g2", unseenFrom: nil); s.caughtUp("g2"); await s.poll(); await s.poll(); s.left("g2", unseenFrom: nil); await s.open("g1") }
    @MainActor private func n(_ s: ChatStore) -> Int { s.unread(s.group("g2")!) }
    @MainActor @Test func 群列表的最新一条取不到_看到底隔几秒就清掉() async {
        for empty in [false, true] { let f = Box(); f.list = 65; f.unread = 5; f.empty = empty; let book = ReadBook(file: nil)
            let s = await go(f, book); s.endWait = 5; await s.open("g2"); await bottom(s); #expect(n(s) == 5, "刚取两次还不能算：消息可能只是慢一拍"); s.endWait = 0; for i in 0..<3 { await s.open("g2"); await bottom(s); await s.refreshGroups(); #expect(n(s) == 0, "empty=\(empty) 第\(i)次 read=\(String(describing: s.readSeq["g2"]))") }
            await s.markRead("g2"); #expect(n(s) == 0, "手动标"); s.stop() }
    }
    @MainActor @Test func 第一次没取到_点重试看完了也算已读() async {
        let f = Box(); f.fail = true; f.unread = 20; let s = await go(f, ReadBook(file: nil)); defer { s.stop() }
        await s.open("g2"); #expect(s.conversations["g2"]?.error != nil); f.fail = false; await s.loadLatest("g2")
        #expect(s.conversations["g2"]?.unreadAfter == 40); s.watch("g2", unseenFrom: nil); s.caughtUp("g2"); await s.poll(); await s.poll(); #expect(s.readSeq["g2"] == 60)
        s.left("g2", unseenFrom: nil); await s.open("g1"); #expect(n(s) == 0)
    }
    @MainActor @Test func 开着时断了一大截_中间没取到的重启后还算未读() async {
        for page in [true, false] {
            let f = Box(); f.top = 100; f.list = 100; let book = ReadBook(file: nil)
            let a = await go(f, book); await a.open("g2"); a.watch("g2", unseenFrom: nil); a.caughtUp("g2"); #expect(a.readSeq["g2"] == 100)
            if page { a.left("g2", unseenFrom: nil); a.viewing = false }
            f.top = 300; f.list = 300; f.unread = 200; await a.poll(); await a.refreshGroups()
            #expect(a.conversations["g2"]?.messages.first?.seq == 251)
            if page { #expect(n(a) == 200); a.viewing = true; #expect(a.conversations["g2"]?.unreadAfter == 250) }
            try? await Task.sleep(for: .milliseconds(50)); a.watch("g2", unseenFrom: 262); a.stop()
            let b = await go(f, book); #expect(n(b) == 200, "page=\(page) spot=\(String(describing: book.spots("me")["g2"]))"); b.stop()
        }
    }
    @MainActor @Test func 取不到时一键已读_重启后也还是已读() async {
        let f = Box(); f.fail = true; f.unread = 20; let book = ReadBook(file: nil); let s = await go(f, book)
        await s.open("g2"); await s.markAllRead(); await s.open("g1"); #expect(n(s) == 0); s.stop()
        let b = await go(f, book); #expect(n(b) == 0, "spot=\(String(describing: book.spots("me")["g2"]))"); b.stop()
    }
    @MainActor @Test func 正开着的群标为已读_切走和重启后都不回来() async {
        for fail in [true, false] {
            let f = Box(); f.unread = 20; if fail { f.fail = true } else { f.list = 65 }
            let book = ReadBook(file: nil); let s = await go(f, book)
            await s.open("g2"); await s.markRead("g2"); await s.open("g1"); #expect(n(s) == 0, "本次 fail=\(fail)"); s.stop()
            let b = await go(f, book); #expect(n(b) == 0, "重启后 fail=\(fail) spot=\(String(describing: book.spots("me")["g2"]))"); b.stop()
            let k = ReadBook(file: nil), c = await go(f, k); await c.open("g2"); await c.markAllRead(); await c.open("g1"); #expect(n(c) == 0, "一键已读 fail=\(fail)"); c.stop()
        }
    }
}
