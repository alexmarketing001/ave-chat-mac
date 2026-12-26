import AppKit
import SwiftUI
import Testing
@testable import ChatCore
@testable import AveChatUI

// 会话列表：换顺序的动画、滚回顶上、拖着排、撤销、右键菜单、发送状态、搜索页。数据全是编的

private func json(_ o: [String: Any]) -> JSONValue { try! JSONValue(data: JSONSerialization.data(withJSONObject: o)) }
private func chat(_ id: String, at: Int = 100, seq: Int = 5, from: String = "b", text: String = "你好", direct: Bool = false) -> ChatGroup {
    var o: [String: Any] = ["group_id": id, "name": id, "last_message_at": at, "last_message": ["msg_seq": seq, "sender_user_id": from, "sender_nickname": "昵称", "summary": text, "recalled": false]]
    if direct { o["type"] = "direct" }
    return ChatGroup(json(o), me: "me")
}
private func image(_ url: String) -> [String: Any] { ["MsgType": "TIMImageElem", "MsgContent": ["ImageInfoArray": [["Type": 1, "URL": url, "Width": 10, "Height": 10]]]] }
private func msg(_ seq: Int, _ from: String, _ body: [[String: Any]]?) -> ChatMessage { ChatMessage(json(["msg_seq": seq, "sender_user_id": from, "sent_at": 100, "recalled": body == nil, "body": body as Any? ?? NSNull()])) }
private let words: [[String: Any]] = [["MsgType": "TIMTextElem", "MsgContent": ["Text": "你好"]]]
private func out(_ s: Outgoing.State, at: Int, _ text: String = "在发\n第二行", image: Data? = nil) -> Outgoing { Outgoing(id: UUID().uuidString, text: text, quote: nil, state: s, at: Date(timeIntervalSince1970: Double(at)), after: 0, image: image) }
@MainActor private func ready() async -> AppModel { setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1); let app = AppModel(); await app.store.start(); return app }

@MainActor @Suite(.serialized) struct 会话列表换顺序 {
    private let l = (1...20).map { "c\($0)" }
    @Test func 一行提到顶上只算一行() {
        #expect(ListMotion.changed(l, ["c9"] + l.filter { $0 != "c9" }) == 1)
        #expect(ListMotion.changed(l, l) == 0 && ListMotion.changed(l, ["新"] + l) == 1 && ListMotion.changed(l, Array(l.dropFirst())) == 1)
        #expect(ListMotion.changed(l, l.reversed()) == 19)
    }
    @Test func 该动的才动() {
        let was = Motion.forced; defer { Motion.forced = was }; Motion.forced = false
        let m = ListMotion(), up = ["c9"] + l.filter { $0 != "c9" }
        #expect(m.next(l, folder: "all") == nil, "刚出来：直接到位")
        #expect(m.next(up, folder: "all") == .easeOut(duration: 0.2)); #expect(m.next(up, folder: "all") == .easeOut(duration: 0.2), "同一次画两遍，回的一样")
        #expect(m.next(l, folder: "groups") == nil, "换了分组"); #expect(m.next([], folder: "groups") == nil && m.next(l, folder: "groups") == nil, "空的变有")
        #expect(m.next(l.reversed(), folder: "groups") == nil, "一下变太多：不让满屏乱飞")
        // 拖着排完的那一次用让位那一档
        _ = m.next(l, folder: "groups"); m.dropped = true; #expect(m.next(up, folder: "groups") == .snappy(duration: 0.26)); #expect(m.next(l, folder: "groups") == .easeOut(duration: 0.2))
        Motion.forced = true; m.dropped = true; #expect(m.next(up, folder: "groups") == nil && RowDrag.spring == nil)
    }
}

@MainActor @Suite(.serialized) struct 滚回最上面 {
    private final class Flip: NSView { override var isFlipped: Bool { true } }
    private func stage(_ y: CGFloat) -> (NSScrollView, NSWindow, ListScroll) {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 400), styleMask: [.borderless], backing: .buffered, defer: false); w.isReleasedWhenClosed = false
        let s = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 400)), d = Flip(frame: NSRect(x: 0, y: 0, width: 300, height: 4000)); s.documentView = d; w.contentView!.addSubview(s)
        let l = ListScroll(); l.attach(s); s.contentView.scroll(to: NSPoint(x: 0, y: y)); return (s, w, l)
    }
    @Test func 过了半屏才出钮() {
        let (s, w, l) = stage(100); _ = w
        #expect(!l.far && !l.atTop); s.contentView.scroll(to: NSPoint(x: 0, y: 201)); #expect(l.far); s.contentView.scroll(to: .zero); #expect(!l.far && l.atTop)
        s.contentView.scroll(to: NSPoint(x: 0, y: 900)); #expect(l.far); l.detach(NSScrollView()); #expect(l.far, "别的滚动区拆掉不关它的事"); l.detach(s); #expect(!l.far && l.view == nil)
    }
    @Test func 滚的起点终点和打断() {
        let was = Motion.forced; defer { Motion.forced = was }; Motion.forced = false
        let (s, w, l) = stage(300); _ = w; var t = 0.0; l.clock = { t }
        func y() -> CGFloat { s.contentView.bounds.minY }
        l.top(); #expect(l.flying && y() == 300); t = 0.1; l.tick(); let mid = y(); #expect(mid > 0 && mid < 300); t = 0.6; l.tick(); #expect(y() == 0 && !l.flying)
        // 隔得远的先挪到一屏外
        s.contentView.scroll(to: NSPoint(x: 0, y: 3000)); t = 0; l.top(); #expect(y() == 400); t = 0.1; l.tick(); let a = y()
        // 半路上有人滚了：停在他滚到的地方
        s.contentView.scroll(to: NSPoint(x: 0, y: a + 60)); t = 0.2; l.tick(); #expect(!l.flying && y() == a + 60)
        Motion.forced = true; l.top(); #expect(!l.flying && y() == 0, "减弱动态效果：直接到位"); l.top(); #expect(!l.flying)
    }
    @Test func 曲线三十五分之一秒走完大半() { #expect(ListScroll.progress(0) == 0 && ListScroll.progress(0.35) > 0.98 && ListScroll.progress(0.6) == 1 && ListScroll.progress(0.1) > 0.4) }
}

@MainActor @Suite(.serialized) struct 拖着排先后 {
    @Test func 让位和出头() {
        let h = RowDrag.Held(id: "b", from: 1, count: 3, row: 76, dy: 80)
        #expect(h.to == 2 && RowDrag.shift(0, h) == 0 && RowDrag.shift(1, h) == 80 && RowDrag.shift(2, h) == -76)
        #expect(RowDrag.shift(1, .init(id: "b", from: 1, count: 3, row: 76, dy: 900)) == 84, "只在置顶这一段里，最多出头 8 点"); #expect(RowDrag.shift(1, .init(id: "b", from: 1, count: 3, row: 76, dy: -900)) == -84)
    }
    @Test func 松手回第几个() {
        let d = RowDrag(); #expect(d.drop() == nil); d.move("a", 0, 3, 76, dy: 150); #expect(d.busy && d.held?.to == 2 && d.drop() == 2 && d.held == nil && d.busy, "落位的那一下还算忙")
    }
    @Test func 看不到的置顶留在原位() {
        #expect(ChatListLogic.placePin("a", at: 1, shown: ["a", "b", "c"], ["a", "x", "b", "c"]) == ["b", "x", "a", "c"])
        #expect(ChatListLogic.placePin("a", at: 0, shown: ["a", "b"], ["a", "b"]) == ["a", "b"] && ChatListLogic.placePin("没有", at: 1, shown: ["a", "b"], ["a", "b"]) == ["a", "b"])
    }
}

@MainActor @Suite(.serialized) struct 列表里能撤销的事 {
    @Test func 归档撤销只还原它自己() async {
        let app = await ready(), a = app.store.groups[0].id, b = app.store.groups[1].id, c = UndoCenter.shared; defer { c.drop() }
        ListActions.archive(a, app); #expect(app.local.isArchived(a) && c.item?.text == "已归档")
        app.local.togglePin(b); c.undo(); #expect(!app.local.isArchived(a) && app.local.isPinned(b) && c.item == nil)
        // 只留最近的一条
        ListActions.archive(a, app); ListActions.archive(b, app); c.undo(); #expect(app.local.isArchived(a) && !app.local.isArchived(b))
        ListActions.archive(a, app); #expect(!app.local.isArchived(a) && c.item == nil, "取消归档不用撤销")
    }
    @Test func 移出分组放回原来的位置() async {
        let app = await ready(), ids = app.store.groups.prefix(3).map(\.id), c = UndoCenter.shared; defer { c.drop() }
        app.local.data.folders = [.init(id: "f", name: "重点", chats: Array(ids))]
        ListActions.takeOut(ids[1], from: "f", app); #expect(app.local.data.folders[0].chats == [ids[0], ids[2]] && c.item?.text == "已移出「重点」"); c.undo(); #expect(app.local.data.folders[0].chats == Array(ids))
        ListActions.takeOut(ids[1], from: "f", app); app.local.data.folders = []; c.undo(); #expect(app.local.data.folders.isEmpty, "分组已经没了：不出错")
    }
    @Test func 删分组撤销回到原处() async {
        let app = await ready(), c = UndoCenter.shared; defer { c.drop() }
        app.local.data.folders = [.init(id: "f1", name: "甲"), .init(id: "f2", name: "乙"), .init(id: "f3", name: "丙")]; app.ui.folder = "f2"
        FolderActions.remove("f2", app); #expect(app.local.data.folders.map(\.id) == ["f1", "f3"] && app.ui.folder == "all"); c.undo(); #expect(app.local.data.folders.map(\.id) == ["f1", "f2", "f3"] && app.ui.folder == "f2")
    }
    @Test func 到点作废按编号收() async {
        let app = await ready(), c = UndoCenter(); c.offer("一", app.local) {}; let t = c.item!.tick; c.offer("二", app.local) {}
        c.drop(t); #expect(c.item?.text == "二", "前一条的计时不收后一条"); #expect(abs(c.item!.until.timeIntervalSinceNow - 5) < 0.5); c.drop(c.item!.tick); #expect(c.item == nil)
    }
    @Test func 全部免打扰和全部已读() async {
        let app = await ready(), ids = app.store.groups.prefix(2).map(\.id)
        app.local.data.folders = [.init(id: "f", name: "重点", chats: Array(ids))]; app.local.mute(ids[0], until: Date().addingTimeInterval(600))
        FolderMenu.muteAll("f", true, app); #expect(ids.allSatisfy(app.local.isMuted) && app.local.data.muteUntil.isEmpty); FolderMenu.muteAll("f", false, app); #expect(app.local.data.mutedChats.isEmpty)
        app.local.data.unreadMarks = [ids[0], "别的"]; FolderMenu.readAll("f", app); #expect(app.local.data.unreadMarks == ["别的"])
        for _ in 0..<60 where ids.contains(where: { app.store.unread(app.store.group($0)!) > 0 }) { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(ids.allSatisfy { app.store.unread(app.store.group($0)!) == 0 } && app.store.groups.contains { app.store.unread($0) > 0 }, "只清这个分组里的")
        FolderMenu.addChats("f", app); #expect(ChatListState.shared.addTo == "f" && app.ui.pages == [.folders, .folder("f")]); ChatListState.shared.addTo = nil
    }
    @Test func 免打扰到几点怎么写() {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let now = c.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 17, minute: 30))!
        #expect(MuteFor.label(MuteFor.hour.end(from: now), now: now, calendar: c) == "免打扰到 18:30" && MuteFor.label(MuteFor.eight.end(from: now), now: now, calendar: c) == "免打扰到 明天 01:30")
        #expect(MuteFor.label(MuteFor.days.end(from: now), now: now, calendar: c) == "免打扰到 12月28日 17:30" && MuteFor.label(MuteFor.always.end(from: now), now: now, calendar: c) == "免打扰")
    }
}

@Suite struct 会话行的尾巴 {
    private typealias L = ChatListLogic
    @Test func 发到哪一步() {
        let g = chat("g"), theirs = [msg(5, "b", words)], mine = [msg(5, "me", words)]
        #expect(L.tail(g, messages: theirs, outgoing: [], me: "me").mark == nil && L.tail(g, messages: mine, outgoing: [], me: "me").mark == .tick)
        #expect(L.tail(g, messages: [msg(5, "me", nil)], outgoing: [], me: "me").mark == nil, "撤回了的不打勾")
        #expect(L.tail(chat("g", from: "me"), messages: [], outgoing: [], me: "me").mark == .tick, "手里没有：看摘要")
        let s = L.tail(g, messages: theirs, outgoing: [out(.sending, at: 200)], me: "me"); #expect(s.mark == .clock && s.text == "在发 第二行" && s.at == 200)
        #expect(L.tail(g, messages: theirs, outgoing: [out(.sent, at: 200)], me: "me").mark == .tick)
        let f = L.tail(g, messages: theirs, outgoing: [out(.failed("断网"), at: 50), out(.sending, at: 60)], me: "me"); #expect(f.mark == .bang && f.text == nil, "没发出去的先说；群里后来又有话，预览写最新的")
        #expect(L.tail(g, messages: theirs, outgoing: [out(.unknown, at: 200, "", image: Data([1]))], me: "me").text == "[图片]")
    }
    @Test func 小图最多三张视频带标() {
        let pics = [image("https://example.com/1"), image("https://example.com/2"), ["MsgType": "TIMVideoFileElem", "MsgContent": ["ThumbUrl": "https://example.com/v", "VideoUrl": "https://example.com/m"]], image("https://example.com/4")] as [[String: Any]]
        let t = L.tail(chat("g"), messages: [msg(5, "b", pics)], outgoing: [], me: "me").thumbs
        #expect(t.map(\.url) == ["https://example.com/1", "https://example.com/2", "https://example.com/v"] && t.map(\.video) == [false, false, true])
        #expect(L.tail(chat("g", seq: 6), messages: [msg(5, "b", pics)], outgoing: [], me: "me").thumbs.isEmpty, "手里的不是最后一条：只显示字")
        #expect(L.thumbIndent(0) == 0 && L.thumbIndent(1) == 21 && L.thumbIndent(3) == 57)
    }
    @Test func 拼成的小图按三十二像素缩() throws {
        let c = CGContext(data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 400, height: 200)); let i = c.makeImage()!
        let s = try #require(RowThumbs.strip([(i, false), (i, true)])); #expect(s.width == 78 && s.height == 32)
        let r = NSBitmapImageRep(cgImage: s); func a(_ x: Int, _ y: Int) -> CGFloat { r.colorAt(x: x, y: y)?.alphaComponent ?? 0 }
        #expect(a(16, 16) == 1 && a(0, 0) < 0.5 && a(34, 16) == 0 && a(52, 4) == 1 && a(74, 16) == 0, "圆角、两张之间、后面留的空")
        #expect((r.colorAt(x: 52, y: 16)?.greenComponent ?? 0) > 0.8 && (r.colorAt(x: 16, y: 16)?.greenComponent ?? 1) < 0.3, "视频中间有白的播放标")
    }
    @Test func 标签栏的数不算归档() {
        var d = LocalData(); let l = ["a", "b", "c", "d"].map { chat($0) }, n = ["a": 3, "b": 1]
        func t() -> (count: Int, muted: Bool) { ChatListLogic.tabBadge(l, d) { n[$0.id] ?? 0 } }
        #expect(t() == (2, false)); d.unreadMarks = ["c"]; #expect(t().count == 3); d.archivedChats = ["a"]; #expect(t().count == 2); d.mutedChats = ["b"]; #expect(!t().muted); d.mutedChats = ["b", "c"]; #expect(t() == (2, true)); d.archivedChats = ["a", "b", "c"]; #expect(t() == (0, false))
    }
}

@MainActor @Suite(.serialized) struct 搜索页和拖图 {
    @Test func 最近搜过的去重存得住() async {
        #expect(SearchHistory.adding(" btc ", to: ["手续费", "BTC"]) == ["btc", "手续费"] && SearchHistory.adding("  ", to: ["a"]) == ["a"])
        var l: [String] = []; for i in 1...30 { l = SearchHistory.adding("词\(i)", to: l) }; #expect(l.count == 20 && l.first == "词30")
        let app = await ready(); defer { ChatListState.shared.clear() }
        ChatListState.shared.query = "老周"; app.activate(.chat(app.store.groups[0].id)); #expect(SearchHistory.all(app) == ["老周"] && !ChatListState.shared.searching)
        app.activate(.chat(app.store.groups[0].id)); #expect(SearchHistory.all(app) == ["老周"], "没在搜索时不记"); SearchHistory.add("手续费", app); SearchHistory.remove("老周", app); #expect(SearchHistory.all(app) == ["手续费"]); SearchHistory.clear(app); #expect(app.settings.extra["list.searches.demo"] == nil)
    }
    @Test func 图拖到会话行上进待发区不发() async throws {
        let app = await ready(), id = app.store.groups[2].id, d = ComposerMemory.draft(id, store: app.store), n = app.store.conversations[id]?.outgoing.count ?? 0
        await ChatRowDrop.put([NSItemProvider(item: ProbeArt.png(seed: 1) as NSData, typeIdentifier: "public.png")], into: id, app)
        for _ in 0..<60 where app.store.selected != id { try await Task.sleep(for: .milliseconds(20)) }
        #expect(app.store.selected == id && d.images.count == 1 && (app.store.conversations[id]?.outgoing.count ?? 0) == n)
        await ChatRowDrop.put([NSItemProvider(object: "字" as NSString)], into: app.store.groups[0].id, app); #expect(app.store.selected == id && app.ui.toast?.contains("不是图片") == true)
    }
    @Test func 拖到哪个高度算哪一行() {
        func at(_ y: CGFloat) -> Int? { ChatRowDrop.index(y, row: 76, count: 3) }
        #expect(at(0) == 0 && at(75.9) == 0 && at(76) == 1 && at(227) == 2)
        #expect(at(228) == nil && at(-1) == nil && ChatRowDrop.index(10, row: 0, count: 3) == nil, "列表外面不算哪一行")
    }
    /// 换了内容、开了紧凑，行高都不变：分隔线、置顶拖动都按固定的行高算
    @Test func 行高固定() async {
        let app = await ready(), g = app.store.groups[0]
        for compact in [false, true] {
            app.settings.compactList = compact
            for t in [RowTail(), RowTail(mark: .bang, text: "很长的一句话没有发出去很长的一句话没有发出去"), RowTail(mark: .clock, text: "短")] {
                let h = NSHostingView(rootView: ChatListRow(group: g, unread: 120, mention: true, on: false, draft: "", tail: t).environment(app).frame(width: 304)); #expect(h.fittingSize.height == ChatListRow.height(compact))
            }
        }
    }
}
