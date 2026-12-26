import AppKit
import SwiftUI
import Testing
@testable import ChatCore
@testable import AveChatUI

// 列表宽度和单栏、左右滑一行、拖进分组和归档行、会话预览、分类搜索、只看一个人。数据全是编的

private func json(_ o: [String: Any]) -> JSONValue { try! JSONValue(data: JSONSerialization.data(withJSONObject: o)) }
private func chat(_ id: String, at: Int = 100) -> ChatGroup { ChatGroup(json(["group_id": id, "name": "群\(id)", "last_message_at": at]), me: "me") }
private func text(_ s: String) -> [String: Any] { ["MsgType": "TIMTextElem", "MsgContent": ["Text": s]] }
private func image(_ url: String) -> [String: Any] { ["MsgType": "TIMImageElem", "MsgContent": ["ImageInfoArray": [["Type": 1, "URL": url, "Width": 10, "Height": 10]]]] }
private func msg(_ seq: Int, _ from: String, _ body: [[String: Any]]?, at: Int = 100) -> ChatMessage { ChatMessage(json(["msg_seq": seq, "sender_user_id": from, "sender_nickname": "昵称\(from)", "sent_at": at, "recalled": body == nil, "body": body as Any? ?? NSNull()])) }
@MainActor private func ready() async -> AppModel { setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1); let app = AppModel(); await app.store.start(); return app }

@MainActor @Suite(.serialized) struct 列表的宽度 {
    private let rail: CGFloat = 78
    @Test func 窗口多宽是哪种样子() {
        func box(_ w: CGFloat, _ want: CGFloat = 316, _ on: Bool = false) -> ListFit.Box { ListFit.box(window: w, rail: rail, want: want, narrow: on) }
        #expect(box(1180) == .init(mode: .full, list: 316) && box(1180, 316, true) == .init(mode: .narrow, list: 90))
        #expect(box(1180, 2000).list == 681, "最宽到聊天区还剩 420"); #expect(box(1180, 10).list == 300)
        #expect(box(798).mode == .narrow, "放不下 300 就只剩头像"); #expect(box(799) == .init(mode: .full, list: 300))
        #expect(box(720).mode == .narrow && box(719) == .init(mode: .single, list: 641)); #expect(box(460).list == 382)
        #expect(ListFit.box(window: 0, rail: rail, want: 340, narrow: false).list == 340, "还没量到窗口：照自己拖的")
    }
    @Test func 拖过界一百点才吸成头像列() {
        #expect(ListFit.pull(299, window: 1180, rail: rail) == 300 && ListFit.pull(200, window: 1180, rail: rail) == 300 && ListFit.pull(199, window: 1180, rail: rail) == nil)
        #expect(ListFit.pull(9999, window: 1180, rail: rail) == 681 && ListFit.pull(340.4, window: 1180, rail: rail) == 340)
        #expect(ListFit.pull(400, window: 760, rail: rail) == nil, "窗口本来就放不下")
    }
    @Test func 拖_松手记住_双击复位() {
        let s = AppSettings(nil), f = ListFrame(); f.load(s); f.measured(1180, rail: rail)
        f.drag(to: 380); #expect(f.dragging && f.box.list == 380 && s.extra[ListFrame.widthKey] == nil, "拖着的时候不写"); f.drop(s); #expect(!f.dragging && s.extra[ListFrame.widthKey] == "380")
        let g = ListFrame(); g.load(s); g.measured(1180, rail: rail); #expect(g.box.list == 380, "下次打开还是这么宽")
        f.drag(to: 120); f.drop(s); #expect(f.slim && f.box.list == 90 && s.flag(ListFrame.narrowKey)); f.drag(to: 260); #expect(f.box == .init(mode: .full, list: 300)); f.drop(s)
        f.restore(s); #expect(f.box.list == 316 && s.extra[ListFrame.widthKey] == nil && !s.flag(ListFrame.narrowKey))
    }
    @Test func 窗口变窄又变宽_自己拖的宽度不丢() {
        let s = AppSettings(nil), f = ListFrame(); f.load(s); f.measured(1400, rail: rail); f.drag(to: 500); f.drop(s)
        f.measured(900, rail: rail); #expect(f.box.list == 401); f.measured(600, rail: rail); #expect(f.single); f.measured(1400, rail: rail); #expect(f.box.list == 500)
    }
    @Test func 键盘和读屏一下一下调() {
        let s = AppSettings(nil), f = ListFrame(); f.load(s); f.measured(1180, rail: rail)
        f.nudge(20, s); #expect(f.box.list == 336); f.nudge(-20, s); f.nudge(-20, s); #expect(f.box.list == 300); f.nudge(-20, s); #expect(f.slim); f.nudge(20, s); #expect(f.box.list == 300)
    }
    @Test func 头像列里搜索时展开_聊天不跟着动() {
        let f = ListFrame(); f.load(AppSettings(nil)); f.measured(780, rail: rail); #expect(f.slim && f.inner == 90)
        f.peek = true; #expect(!f.slim && f.peeking && f.inner == 316 && f.box.list == 90); f.measured(1180, rail: rail); #expect(!f.peek)
    }
    @Test func 单栏时聊天是盖上来的一页() async throws {
        let app = await ready(), ui = app.ui; ui.frame.measured(600, rail: rail)
        #expect(ui.frame.single && ui.frame.hidesDetail && ui.covers == 0, "一开始停在列表")
        app.open(try #require(app.store.groups.last?.id)); #expect(!ui.frame.hidesDetail && ui.covers == 1)
        ui.openInfo("x"); #expect(ui.covers == 2); ui.escape(); #expect(ui.covers == 1); ui.escape(); #expect(ui.covers == 0, "再退一层就回到列表")
        ui.tab = .settings; #expect(ui.covers == 0); ui.openSettings("privacy"); #expect(ui.covers == 1); ui.tab = .chats; #expect(ui.covers == 0)
        AppCommands.run("find", app); #expect(!ui.frame.hidesDetail && ui.chatSearch != nil, "群内搜索：先把聊天露出来"); AppCommands.run("search", app); #expect(ui.frame.hidesDetail)
        ui.frame.detail = true; ui.frame.measured(1180, rail: rail); #expect(ui.covers == 0 && !ui.frame.hidesDetail)
    }
    @Test func 宽度先写好再通知() {
        // 通知到的那一刻就去读，要读到新的：读到旧的话，界面会停在旧样子上
        final class Box: @unchecked Sendable { var w: CGFloat = 0 }
        let f = ListFrame(), got = Box(); f.measured(1180, rail: 72)
        withObservationTracking { _ = f.box } onChange: { MainActor.assumeIsolated { got.w = f.box.list } }
        f.drag(to: 400); #expect(got.w == 400 && f.box.list == 400)
    }
    @Test func 单栏停在列表上不算看过() async {
        // 界面交给数据层的那个条件：聊天页、没锁、聊天真的在屏幕上
        let app = await ready(); app.ui.frame.measured(600, rail: rail); app.ui.frame.detail = false
        #expect(app.ui.frame.hidesDetail); app.ui.frame.detail = true; #expect(!app.ui.frame.hidesDetail)
    }
}

@MainActor @Suite(.serialized) struct 左右滑一行会话 {
    private func s(_ dx: CGFloat, _ dy: CGFloat = 0, _ k: SwipeBack.Kind, _ at: TimeInterval = 0) -> RowPull.Sample { .init(dx: dx, dy: dy, kind: k, at: at) }
    @Test func 横着的归我_竖着的放行() {
        var p = RowPull(); #expect(p.feed(s(0, 5, .began)) { true } == .pass && p.feed(s(30, 0, .changed)) { true } == .pass); _ = p.feed(s(0, 0, .ended)) { true }
        p = RowPull(); #expect(p.feed(s(-2, 0, .began)) { true } == .hold); let r = p.feed(s(-20, 1, .changed, 0.02)) { true }; #expect(r == .grab(-22) && p.dragging)
        #expect(p.feed(s(-10, 0, .changed, 0.04)) { true } == .drag(-32))
        if case let .release(x, speed, cancelled) = p.feed(s(0, 0, .ended, 0.05), can: { true }) { #expect(x == -32 && speed < 0 && !cancelled) } else { Issue.record("该松手了") }
        #expect(p.feed(s(-9, 0, .momentum)) { true } == .swallow, "惯性吃掉，不让列表接着动")
        p = RowPull(); #expect(p.feed(s(3, 0, .began)) { false } == .pass, "不让滑的时候一下都不扣")
    }
    @Test func 停在哪() {
        #expect(RevealMath.open(2) == 110 && RevealMath.open(1) == 60 && RevealMath.open(0) == 0)
        #expect(RevealMath.full(2, width: 300) == 157.5 && RevealMath.full(2, width: 200) == 130)
        func rest(_ x: CGFloat, _ v: CGFloat = 0, _ n: Int = 2) -> RevealMath.Rest { RevealMath.rest(x, speed: v, count: n, width: 300) }
        #expect(rest(-54) == .closed && rest(-56) == .open && rest(-20, -51) == .open && rest(-20, -49) == .closed)
        #expect(rest(-100, 60) == .closed, "往回甩就收"); #expect(rest(-157) == .open && rest(-158) == .fire && rest(200, 0, 1) == .fire && rest(200, 0, 0) == .closed)
        #expect(abs(RevealMath.pull(500, left: 0, right: 2, width: 300)) <= 16, "那一边没有钮：只让一小截"); #expect(RevealMath.pull(-900, left: 1, right: 2, width: 300) == -300)
        #expect(RevealMath.shown(0, far: 50) == 1 && RevealMath.shown(1, far: 50) == 0 && RevealMath.shown(0, far: 30) == 0.5)
    }
    @Test func 展开_点钮_监听不漏() async throws {
        let app = await ready(), id = try #require(app.store.groups.dropFirst(2).first?.id), r = RowReveal(), was = app.local.isPinned(id)
        r.begin(id, width: 300, acts: RevealAct.pair(id, app)); r.drag(-80); #expect(!r.watching); r.release(speed: 0, cancelled: false); #expect(r.x == -110 && r.resting && r.watching)
        r.fire(r.acts.right[1]); #expect(app.local.isPinned(id) == !was && !r.watching && r.x == 0)
        r.begin(id, width: 300, acts: RevealAct.pair(id, app)); r.drag(-80); r.release(speed: 0, cancelled: true); #expect(r.x == 0 && !r.watching, "被系统打断：收回去")
        r.close(animated: false); #expect(r.id == nil)
    }
    @Test func 滑到底直接归档_往右滑标未读() async throws {
        let app = await ready(), was = Motion.forced; defer { Motion.forced = was }; Motion.forced = true   // 等完再设：等的时候别的测试会改它
        let id = try #require(app.store.groups.first { app.store.unread($0) == 0 && !ListActions.isUnread($0.id, app) }?.id), r = RowReveal(); var ticks = 0; r.tick = { ticks += 1 }
        r.begin(id, width: 300, acts: RevealAct.pair(id, app)); r.drag(-150); #expect(!r.armed); r.drag(-160); #expect(r.armed && ticks == 1); r.drag(-150); #expect(!r.armed, "拉回来就不算到底"); r.drag(-170)
        r.release(speed: 0, cancelled: false); #expect(app.local.isArchived(id)); ListActions.archive(id, app); UndoCenter.shared.undo()
        r.begin(id, width: 300, acts: RevealAct.pair(id, app)); #expect(r.acts.left.map(\.id) == ["unread"]); r.drag(200); r.release(speed: 0, cancelled: false); #expect(app.local.data.unreadMarks.contains(id))
        #expect(RevealAct.pair(id, app).left.map(\.id) == ["read"] && RevealAct.pair("没有这个群", app).left.isEmpty)
        r.close(animated: false)
    }
    @Test func 标已读走同一道只读检查() async throws {
        let app = await ready(), g = try #require(app.store.groups.first { app.store.unread($0) > 0 })
        app.store.allowRead = false; let writes = app.store.canMarkRead
        ListActions.read(g.id, app); #expect(app.store.canMarkRead == writes, "不会自己把开关打开")
        for _ in 0..<50 where app.store.group(g.id).map({ app.store.unread($0) }) != 0 { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(app.store.group(g.id).map { app.store.unread($0) } == 0)
    }
}

@MainActor @Suite(.serialized) struct 拖进分组和归档行 {
    @Test func 放在哪会怎样() {
        var d = LocalData(); d.folders = [.init(id: "f1", name: "重点", chats: ["a"]), .init(id: "f2", name: "没看过的", kind: .unread)]; d.archivedChats = ["z"]
        #expect(ChatCarry.what("b", on: "f1", d) == .add("f1") && ChatCarry.what("a", on: "f1", d) == .already("重点") && ChatCarry.what("b", on: "f2", d) == nil, "按规则算的分组放不进")
        #expect(ChatCarry.what("b", on: "archived", d) == .archive && ChatCarry.what("z", on: "archived", d) == .already("归档"))
        #expect(ChatCarry.what("z", on: "all", d) == .unarchive && ChatCarry.what("b", on: "all", d) == nil && ChatCarry.what("b", on: "mentions", d) == nil && ChatCarry.what("b", on: "没有", d) == nil)
    }
    @Test func 加进去能撤销() async throws {
        let app = await ready(), id = try #require(app.store.groups.first?.id)
        app.local.data.folders = [.init(id: "f1", name: "重点", chats: [])]
        ListActions.putIn(id, to: "f1", app); #expect(app.local.data.folders[0].chats == [id]); ListActions.putIn(id, to: "f1", app); #expect(app.local.data.folders[0].chats == [id], "放两次还是一个")
        UndoCenter.shared.undo(); #expect(app.local.data.folders[0].chats.isEmpty)
    }
    @Test func 走出一点才算拖_置顶的要横着走() async throws {
        let app = await ready(), id = try #require(app.store.groups.first?.id), c = ChatCarry(); RowReveal.shared.close(animated: false)
        c.move(id, by: CGSize(width: 5, height: 5), at: .zero, pin: false, app); #expect(c.id == nil && !c.busy)
        c.move(id, by: CGSize(width: 0, height: 60), at: .zero, pin: true, app); #expect(c.id == nil, "置顶的竖着拖是换先后"); c.move(id, by: CGSize(width: -40, height: 10), at: .zero, pin: true, app); #expect(c.id == id && c.busy)
        c.cancel(whole: true); #expect(c.id == nil && c.busy, "按了 Esc：这一次剩下的都不算"); c.move(id, by: CGSize(width: -80, height: 10), at: .zero, pin: true, app); #expect(c.id == nil)
        c.end(app); #expect(!c.busy && c.swallowsClick, "刚松手那一下不当成点开")
        app.ui.menu = nil; c.move(id, by: CGSize(width: 20, height: 0), at: .zero, pin: false, app); #expect(c.id == id); c.interrupted(); #expect(!c.busy)
    }
    @Test func 只认自己那一格() {
        // 两格上下挨着，中间隔 4 点。不裁剪的视图 visibleRect 比自己大，以前拖到下面那格会算到上面那格头上
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 80, height: 200), styleMask: [.borderless], backing: .buffered, defer: true); w.isReleasedWhenClosed = false
        let h = NSHostingView(rootView: VStack(spacing: 4) { ForEach(["t-a", "t-b"], id: \.self) { id in Color.clear.frame(width: 60, height: 54).background { CarryZone(id: id) } } }.frame(width: 80, height: 200)); h.frame = NSRect(x: 0, y: 0, width: 80, height: 200)
        w.contentView = h; h.layoutSubtreeIfNeeded(); defer { w.contentView = nil }
        let c = ChatCarry.shared
        #expect(c.target(CGPoint(x: 40, y: 100 + 2 + 27)) == "t-a" && c.target(CGPoint(x: 40, y: 100 - 2 - 27)) == "t-b" && c.target(CGPoint(x: 40, y: 100)) == nil)
        #expect(c.middle(of: "t-b") == CGPoint(x: 40, y: 71))
    }
    @Test func 归档行里有谁() {
        var d = LocalData(); d.archivedChats = ["a", "c"]; let l = [chat("a", at: 5), chat("b", at: 9), chat("c", at: 7)]
        #expect(ArchiveRow.chats(l, d).map(\.id) == ["c", "a"] && ArchiveRow.names(ArchiveRow.chats(l, d)) == "群c、群a"); #expect(ArchiveRow.chats(l, LocalData()).isEmpty)
    }
}

@MainActor @Suite(.serialized) struct 会话预览 {
    @Test func 看一眼不算看过() async throws {
        let app = await ready(), p = ChatPeek(), g = try #require(app.store.groups.first { app.store.unread($0) > 0 && $0.id != app.store.selected })
        // 演示数据是大家共用的：别的测试往正开着的群里说一句，这边轮询到，已读就往前走了，和预览无关
        app.store.stop(); app.store.readBook = ReadBook(file: nil)
        let read = app.store.readSeq, unread = app.store.unread(g), at = app.store.selected, spots = app.store.readBook?.spots(app.store.me), local = app.local.data
        p.open(g.id, app); for _ in 0..<100 where p.rows(app) == nil { try? await Task.sleep(for: .milliseconds(10)) }
        let rows = try #require(p.rows(app)); #expect(!rows.isEmpty)
        #expect(app.store.readSeq == read && app.store.unread(app.store.group(g.id)!) == unread && app.store.selected == at && app.store.readBook?.spots(app.store.me) == spots && app.local.data == local)
        p.close(); #expect(p.chat == nil && p.page == nil && p.rows(app) == nil)
    }
    @Test func 单独取的那一页不放进会话里() async throws {
        let app = await ready(), p = ChatPeek(), g = try #require(app.store.groups.first { app.store.conversations[$0.id]?.loaded != true && $0.id != app.store.selected })
        p.open(g.id, app); for _ in 0..<100 where p.page == nil && p.error == nil { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(p.page != nil || app.store.conversations[g.id]?.loaded == true); #expect((p.page?.count ?? 0) <= ChatPeek.most); p.close()
    }
    @Test func 最近三十条_删掉的不画() {
        let l = (1...50).map { msg($0, $0 % 2 == 0 ? "a" : "me", [text("第 \($0) 条")]) }
        func seqs(_ rows: [Row]) -> [Int] { rows.compactMap { if case let .message(m, _, _, _, _) = $0 { m.seq } else { nil } } }
        let r = ChatPeek.rows(l, hidden: [50], me: "me", read: nil); #expect(seqs(r) == Array(20...49))
    }
    @Test func 摆在列表右边不出窗口() {
        let w = CGSize(width: 1180, height: 780), a = ChatPeek.place(window: w, aside: 395, from: 60)
        #expect(a.frame == CGRect(x: 403, y: 12, width: 380, height: 520) && a.anchor.x == 0); #expect(ChatPeek.place(window: w, aside: 395, from: 760).frame.maxY == 768)
        let s = ChatPeek.place(window: CGSize(width: 460, height: 560), aside: 0, from: 100); #expect(s.frame.minX == 40 && s.frame.height == 520 && s.anchor.x == 0.5, "单栏居中"); #expect(ChatPeek.place(window: CGSize(width: 380, height: 400), aside: 0, from: nil).frame.size == CGSize(width: 356, height: 376))
    }
}

@MainActor @Suite(.serialized) struct 分类搜索 {
    private var all: [String: Conversation] {
        var a = Conversation(), b = Conversation()
        a.messages = [msg(1, "u1", [image("https://x/1.png")], at: 10), msg(2, "u2", [text("看 https://example.com/abc 这个")], at: 20), msg(3, "u1", [image("https://x/3.png")], at: 30)]
        b.messages = [msg(7, "u2", [image("https://x/7.png")], at: 25), msg(8, "u2", nil, at: 40)]
        return ["a": a, "b": b]
    }
    private let names = ["a": "示例群甲", "b": "示例群乙"]
    @Test func 新的在前_撤回删掉的不算() {
        let f = SearchShelf.find(.photo, "", all, names: names); #expect(f.media.map(\.item.seq) == [3, 7, 1])
        #expect(SearchShelf.find(.photo, "", all, names: names, hidden: ["a": [3]]).media.map(\.item.seq) == [7, 1]); #expect(SearchShelf.find(.photo, "", all, names: ["b": "乙"]).media.map(\.item.seq) == [7], "不在群里的不算")
        #expect(SearchShelf.find(.link, "", all, names: names).links.count == 1 && SearchShelf.find(.file, "", all, names: names).count == 0 && SearchShelf.find(.chats, "", all, names: names).count == 0)
    }
    @Test func 按群名_谁发的_网址找() {
        #expect(SearchShelf.find(.photo, "乙", all, names: names).media.map(\.item.seq) == [7] && SearchShelf.find(.photo, "昵称u1", all, names: names).media.count == 2)
        #expect(SearchShelf.find(.photo, "老王", all, names: names, who: ["u2": "老王"]).media.map(\.item.seq) == [7], "备注也认"); #expect(SearchShelf.find(.link, "甲 example", all, names: names).links.count == 1, "几个词都要对上")
        #expect(SearchShelf.find(.link, "乙 example", all, names: names).links.isEmpty)
    }
    @Test func 只看一个人() {
        let l = [msg(1, "u1", [text("早")]), msg(2, "u2", [text("早啊")]), msg(3, "u1", [text("吃了吗")]), msg(4, "u3", nil), msg(5, "u2", [text("吃了")])]
        #expect(ChatSearch.speakers(l) == ["u2", "u1"], "最近说话的在前，撤回的不算")
        #expect(ChatSearch.hits(l, keyword: "早", from: "u1") == [1]); #expect(Set(ChatSearch.hits(l, keyword: "", from: "u1")) == [1, 3], "不写字就是 TA 说的全部"); #expect(ChatSearch.hits(l, keyword: "").isEmpty)
    }
    @Test func 关掉搜索_人也一起清() { let ui = UIState(); ui.chatSearch = "a"; ui.chatSearchFrom = "u1"; ui.chatSearch = "ab"; #expect(ui.chatSearchFrom == "u1"); ui.chatSearch = nil; #expect(ui.chatSearchFrom == nil) }
    @Test func 收起搜索时标签回到会话() { let s = ChatListState.shared; s.kind = .photo; s.clear(); #expect(s.kind == .chats) }
}
