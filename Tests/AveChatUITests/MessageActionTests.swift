import AppKit
import SwiftUI
import Testing
@testable import ChatCore
@testable import AveChatUI

// 头像菜单、没发出去的、存图、连选、转发图片：逻辑和走一遍。数据全是编的

private func json(_ o: [String: Any]) -> ChatMessage { ChatMessage(try! JSONValue(data: JSONSerialization.data(withJSONObject: o))) }
private func text(_ s: String) -> [String: Any] { ["MsgType": "TIMTextElem", "MsgContent": ["Text": s]] }
private func pic(_ n: String) -> [String: Any] { ["MsgType": "TIMImageElem", "MsgContent": ["ImageInfoArray": [["URL": "https://demo.rich.my-imcloud.com/fake/\(n)_40x30.png", "Type": 1, "Width": 40, "Height": 30]]]] }
private let film: [String: Any] = ["MsgType": "TIMVideoFileElem", "MsgContent": ["VideoUrl": "https://demo.rich.my-imcloud.com/fake/v.mp4", "ThumbUrl": "https://demo.rich.my-imcloud.com/fake/c_40x30.png", "ThumbWidth": 40, "ThumbHeight": 30, "VideoSecond": 3]]
private let voice: [String: Any] = ["MsgType": "TIMSoundElem", "MsgContent": ["Url": "https://demo.rich.my-imcloud.com/fake/s.mp3", "Second": 4]]
private func message(_ seq: Int, _ body: [[String: Any]], sender: String = "demo-2001", name: String = "甲", at: Int = 1_798_207_380) -> ChatMessage {
    json(["msg_seq": seq, "sender_user_id": sender, "sender_nickname": name, "sent_at": at, "body": body])
}
private func out(_ id: String, _ s: Outgoing.State, image: Data? = nil) -> Outgoing { var o = Outgoing(id: id, text: image == nil ? "示例" : "", quote: nil, state: s, at: Date(timeIntervalSince1970: 5), after: 0); o.image = image; return o }
private let zero = CGPoint.zero

@MainActor @Suite struct 菜单按点的是什么来 {
    private func c(write: Bool = true, failed: Int = 0) -> MenuContext { MenuContext(canWrite: write, failed: failed, now: 0) }
    private func acts(_ s: Outgoing.State, failed: Int = 1, image: Data? = nil, write: Bool = true) -> [MenuItem] { MenuBuilder.items(.outgoing(out("a", s, image: image), "g", zero), c(write: write, failed: failed)) }

    @Test func 头像上是五项() {
        var t = MenuTarget(chat: "g", message: message(1, [text("好")]), mine: false, point: zero); t.kind = .person
        let l = MenuBuilder.items(t, c()); #expect(l.map(\.title) == ["查看资料", "@TA", "只看 TA 说的", "复制昵称", "复制账号"] && l.allSatisfy { $0.blocked == nil })
        #expect(MenuBuilder.items(t, c(write: false)).filter { $0.blocked != nil }.map(\.action) == [.mention], "只读时 @ 不了，别的照常")
        #expect(MenuMetrics.panel(l, footerLines: 0).height == MenuMetrics.pad * 2 + 5 * MenuMetrics.row + MenuMetrics.rule)
    }
    @Test func 点在头像上才算_气泡和上面空着的都不算() {
        let r = CGRect(x: 0, y: 100, width: 500, height: 80)
        #expect(MenuActions.avatar(CGPoint(x: 37, y: 160), in: r) && MenuActions.avatar(CGPoint(x: 21, y: 147), in: r))
        #expect(!MenuActions.avatar(CGPoint(x: 37, y: 140), in: r) && !MenuActions.avatar(CGPoint(x: 60, y: 160), in: r) && !MenuActions.avatar(CGPoint(x: 10, y: 160), in: r))
    }
    @Test func 没发出去的能重发_多于一条才有全部重发() {
        #expect(acts(.failed("网络不通")).map(\.action) == [.resend, .copyText, .discard])
        #expect(acts(.failed("网络不通"), failed: 3).first { $0.action == .resendAll }?.title == "全部重发（3 条）")
        #expect(acts(.unknown, failed: 3).map(\.action) == [.resend, .copyText, .discard], "不确定的只能自己决定要不要重发")
        #expect(acts(.failed("x"), image: Data([1])).map(\.action) == [.resend, .discard], "图片没有字可复制")
        #expect(acts(.failed("x"), failed: 2, write: false).filter { $0.blocked != nil }.map(\.action) == [.resend, .resendAll])
        #expect(acts(.failed("x")).last?.needsConfirm == true)
    }
    @Test func 正在发的不能删_发成了的只能复制() {
        let s = acts(.sending); #expect(s.map(\.action) == [.copyText, .discard] && s.last?.blocked != nil)
        #expect(acts(.sent).map(\.action) == [.copyText] && acts(.sent, image: Data([1])).isEmpty)
    }
    @Test func 还能取消的_删除换成取消发送() {
        let t = MenuTarget.outgoing(out("a", .sending, image: Data([1])), "g", zero), l = MenuBuilder.items(t, MenuContext(canWrite: true, cancels: true, now: 0))
        #expect(l.map(\.action) == [.cancelSend] && l[0].title == "取消发送" && l[0].blocked == nil && !l[0].needsConfirm && l[0].danger)
        #expect(MenuBuilder.items(.outgoing(out("a", .failed("x")), "g", zero), MenuContext(canWrite: true, cancels: true, now: 0)).last?.action == .discard, "停下来的还是删除")
    }
    @Test func 图片视频能存_存鼠标在的那张() {
        let m = message(1, [text("看"), pic("a"), pic("b"), film])
        let item = MenuBuilder.items(m, mine: false, c()).first { $0.action == .saveMedia }; #expect(item?.title == "存到「下载」" && item?.shortcut == "⌘S")
        func name(_ at: Int?) -> String { switch MenuBuilder.media(m, at: at) { case let .image(_, full, _, _, _): return full; case .video: return "视频"; default: return "-" } }
        #expect(name(2).contains("/b_") && name(3) == "视频" && name(nil).contains("/a_") && name(0).contains("/a_"), "点在字上：第一张")
        #expect(MenuBuilder.media(message(2, [text("没图"), voice])) == nil && !MenuBuilder.items(message(2, [voice]), mine: false, c()).contains { $0.action == .saveMedia })
        #expect(MenuActions.pictures([m, message(3, [pic("c")])]).count == 3, "多选存图不带视频")
    }
    @Test func 多选中按删除键() {
        func move(_ code: UInt16, typing: Bool = false, selecting: Bool = true, command: Bool = false) -> ChatKeys.Move? { ChatKeys.decide(key: "", code: code, command: command, plain: !command, typing: typing, textPicked: false, selecting: selecting, canUndo: false) }
        #expect(move(51) == .hideSelection && move(117) == .hideSelection)
        #expect(move(51, typing: true) == nil && move(51, selecting: false) == nil && move(51, command: true) == nil)
    }
}

@Suite struct 转发要发什么 {
    private var t: Timeline { var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!; return Timeline(calendar: cal, now: Date(timeIntervalSince1970: 1_800_000_000)) }
    private func plan(_ ms: [ChatMessage], note: String = "", named: Bool = true, way: ForwardLogic.Way = .merged) -> [String] {
        ForwardLogic.plan(ms, note: note, named: named, way: way, timeline: t).map { switch $0 { case let .text(s): return s; case let .picture(full, _): return "图 " + (full as NSString).lastPathComponent } }
    }
    private func relay(_ title: String, _ items: [(String, [String: Any])], abstracts: [String] = []) -> [String: Any] {
        ["MsgType": "TIMRelayElem", "MsgContent": ["Title": title, "MsgNum": items.count, "AbstractList": abstracts, "MsgList": items.map { ["From_AccountNick": $0.0, "MsgTimeStamp": 1_798_207_000, "MsgBody": [$0.1]] as [String: Any] }] as [String: Any]]
    }
    @Test func 合并合成一条_逐条一条一条() {
        let ms = [message(1, [text("第一句")], at: 1_798_207_380), message(2, [text("看图"), pic("a")], at: 1_798_207_440), message(3, [pic("b")], at: 1_798_207_500)]
        #expect(plan(ms, note: "附言") == ["附言\n\n转发 3 条消息\n甲 2026-12-25 14:03\n第一句\n\n甲 2026-12-25 14:04\n看图\n[图片 1]\n\n甲 2026-12-25 14:05\n[图片 2]", "图 a_40x30.png", "图 b_40x30.png"])
        #expect(plan(ms, note: "附言", way: .each) == ["附言", "转发自 甲：\n第一句", "转发自 甲：\n看图", "图 a_40x30.png", "转发自 甲：", "图 b_40x30.png"])
        #expect(plan(ms, named: false, way: .each) == ["第一句", "看图", "图 a_40x30.png", "图 b_40x30.png"])
        #expect(ForwardSheet.sum(ForwardLogic.plan(ms, way: .merged), .merged) == "合在一起发，每个会话收到 1 条文字、2 张图片")
    }
    @Test func 合并太长按消息拆开_不丢字() {
        let ms = (1...6).map { message($0, [text(String(repeating: "\($0)", count: 300))], at: 1_798_207_380 + $0) }, out = plan(ms)
        #expect(out.count == 2 && out.allSatisfy { $0.unicodeScalars.count <= 1000 })
        for n in 1...6 { #expect(out.contains { $0.contains(String(repeating: "\(n)", count: 300)) }) }
    }
    @Test func 别人的合并转发展开成里面的字和图() {
        let m = message(1, [relay("群聊的聊天记录", [("乙", text("外层")), ("丁", relay("更早的", [("丙", text("里层")), ("戊", pic("c"))]))])])
        #expect(plan([m], named: false) == ["[群聊的聊天记录]\n乙：外层\n丁：\n[更早的]\n丙：里层\n戊：[图片]", "图 c_40x30.png"] && !ForwardLogic.asWords([m]))
        let bare = message(1, [relay("只有摘要", [], abstracts: ["甲: 一"])])
        #expect(plan([bare], named: false) == ["[只有摘要]\n甲: 一"] && ForwardLogic.asWords([bare]))
    }
    @Test func 图片真的转图片_先后不变() {
        let ms = [message(1, [text("第一句")]), message(2, [text("看图"), pic("a")], at: 1_798_207_440), message(3, [text("第三句")], at: 1_798_207_500)]
        #expect(plan(ms, note: "附言", named: false) == ["附言\n\n第一句\n\n看图\n[图片]\n\n第三句", "图 a_40x30.png"])
        #expect(plan(ms, named: false, way: .each) == ["第一句", "看图", "图 a_40x30.png", "第三句"])
        #expect(plan([message(1, [pic("a"), pic("b")])]) == ["转发自 甲：", "图 a_40x30.png", "图 b_40x30.png"])
        #expect(plan([message(1, [pic("a")])], named: false) == ["图 a_40x30.png"], "不写原发送人时只有图")
    }
    @Test func 视频转不了_只有视频的整条跳过() {
        let v = message(1, [film]), both = message(2, [text("看这段"), film], at: 1_798_207_440)
        #expect(ForwardLogic.onlyVideo(v) && !ForwardLogic.onlyVideo(both) && ForwardLogic.hasVideo([both]) && plan([v]).isEmpty && plan([v], note: "附言").isEmpty)
        #expect(plan([v, both]) == ["转发自 甲：\n看这段"])
    }
    @Test func 语音照旧转成文字说明() { #expect(ForwardLogic.asWords([message(1, [voice])]) && plan([message(1, [voice])], named: false).first?.hasPrefix("[语音]") == true) }
}

@MainActor @Suite(.serialized) struct 消息动作走一遍 {
    private func make() async throws -> (AppModel, String) {
        setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1); DemoBackend.reset(live: false)
        let app = AppModel(); app.store.afterSend = []; await app.store.start(); app.store.stop()
        let g = try #require(app.store.groups.first { $0.name.contains("新人问答") }); await app.store.open(g.id)
        MenuCenter.shared.anchor = nil; MenuCenter.shared.confirming = false; MenuCenter.shared.undo = nil
        return (app, g.id)
    }
    private func until(_ ok: () -> Bool) async { for _ in 0..<300 where !ok() { try? await Task.sleep(for: .milliseconds(20)) } }

    @Test func 按住Shift连选_中间提示和折叠的不算() async throws {
        let (app, chat) = try await make(), all = try #require(app.store.conversations[chat]?.messages)
        let can = all.filter { !$0.recalled && !$0.isTip && !$0.hidden && RowGroups.shared.shown($0.seq, chat: chat, app: app) == $0.seq }.map(\.seq), a = can[can.count - 8], b = can[can.count - 1]
        // 第一条就按着 Shift：没有起点，当普通点
        MenuActions.pick(b, chat, app, shift: true); #expect(app.ui.selection == [b])
        MenuActions.pick(a, chat, app, shift: true); #expect(app.ui.selection == Set(can.suffix(8)), "从下往上也行")
        MenuActions.pick(a, chat, app); #expect(!app.ui.selection.contains(a) && app.ui.selection.count == 7)
        app.ui.stopSelecting(); MenuActions.pick(a, chat, app, shift: true); #expect(app.ui.selection == [a], "上一次多选的起点不留到这一次")
        app.ui.stopSelecting()
    }
    @Test func 删除键要按两次_中间换了选的重新问() async throws {
        let (app, chat) = try await make(), ms = try #require(app.store.conversations[chat]?.messages.filter { !$0.recalled && !$0.isTip && !$0.hidden }), a = ms[ms.count - 1].seq, b = ms[ms.count - 2].seq
        func press() -> Bool { ChatKeys.handle(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime + Double.random(in: 0...1), windowNumber: 0, context: nil, characters: "\u{7f}", charactersIgnoringModifiers: "\u{7f}", isARepeat: false, keyCode: 51)!, app, chat: chat) }
        #expect(!press()); MenuActions.pick(a, chat, app)
        #expect(press() && MenuCenter.shared.confirming && !app.local.isHidden(chat, a))
        MenuActions.pick(b, chat, app); #expect(!MenuCenter.shared.confirming)
        #expect(press() && press() && app.local.isHidden(chat, a) && app.local.isHidden(chat, b) && !app.ui.selecting && MenuCenter.shared.undo?.seqs.count == 2)
        MenuActions.undoHide(app); #expect(!app.local.isHidden(chat, a))
    }
    @Test func 头像菜单_填进草稿不换会话() async throws {
        let (app, chat) = try await make(), m = try #require(app.store.conversations[chat]?.messages.last { $0.senderID != app.store.me && !$0.isTip && !$0.senderID.isEmpty }), tick = app.ui.focusTick
        var t = MenuTarget(chat: chat, message: m, mine: false, point: zero); t.kind = .person
        app.store.drafts[chat] = "先说一句"; MenuActions.run(.mention, t, app)
        #expect(app.store.selected == chat && app.store.drafts[chat]?.contains("@") == true && app.store.drafts[chat]?.hasPrefix("先说一句") == true && app.ui.focusTick == tick + 1)
        MenuActions.run(.copyName, t, app); #expect(app.ui.toast == "昵称已复制"); MenuActions.run(.copyID, t, app); #expect(app.ui.toast == "账号已复制")
        MenuActions.run(.person, t, app); #expect(app.ui.profile == m.senderID); app.ui.profile = nil
        // 只读：一个字都不填
        app.settings.extra["probe.readonly"] = "1"; app.store.drafts[chat] = ""; MenuActions.run(.mention, t, app); #expect(app.store.drafts[chat] == "")
        #expect(MenuActions.context(t, app).canWrite == false)
    }
    @Test func 全部重发一条一条来_不确定的不碰() async throws {
        let (app, chat) = try await make()
        for s in ["失败的一", "失败的二"] { await app.store.post(s, to: chat) }
        let ids = MenuActions.failed(chat, app); #expect(ids.count == 2)
        let o = try #require(app.store.conversations[chat]?.outgoing.first), t = MenuTarget.outgoing(o, chat, zero)
        #expect(MenuActions.context(t, app).failed == 2 && t.row == "o\(o.id)" && t.message.plainText == "失败的一")
        // 演示服务器约定这两条永远发不出去：重发以后还是失败，次序不变，没有多出来的
        await MenuActions.resendAll(chat, app).value; #expect(MenuActions.failed(chat, app) == ids && app.store.conversations[chat]?.outgoing.count == 2)
        MenuActions.run(.discard, t, app); #expect(MenuActions.failed(chat, app) == [ids[1]] && MenuActions.live(t, app).kind != t.kind, "没了的当成已发送，菜单里不再给重发")
        MenuActions.run(.discard, .outgoing(try #require(app.store.conversations[chat]?.outgoing.first), chat, zero), app)
    }
    @Test func 右下角的感叹号_最早那条看不见才有() async throws {
        Motion.forced = false
        let (app, chat) = try await make(), dock = UnreadDock(), d = MessageTableDriver()
        d.view = { _ in AnyView(Color.gray.frame(height: 50)) }; d.dock = dock; dock.go = { [weak d] in d?.go(to: $0) }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 400), styleMask: [.borderless], backing: .buffered, defer: false); w.isReleasedWhenClosed = false
        d.scroll.frame = w.contentView!.bounds; w.contentView!.addSubview(d.scroll); w.contentView!.layoutSubtreeIfNeeded()
        let ms = (1...40).map { message($0, [text("x")]) }, rows = ms.map { Row.message($0, mine: false, joined: false, time: "") } + ["a", "b"].map { .outgoing(out($0, .failed("x")), joined: false, time: "") }
        dock.sync(app.store, chat, messages: ms, line: nil, hidden: [], failed: ["oa", "ob"]); d.update(rows, toEnd: 0)
        try await Task.sleep(for: .milliseconds(60)); #expect(!dock.failedAway, "就在眼前")
        d.scroll.contentView.scroll(to: .zero); d.scroll.reflectScrolledClipView(d.scroll.contentView); await until { dock.failedAway }; #expect(dock.failedAway)
        dock.go("oa"); await until { !dock.failedAway }; #expect(!dock.failedAway && d.aimedAt == "oa")
        d.scroll.contentView.scroll(to: .zero); await until { dock.failedAway }
        dock.sync(app.store, chat, messages: ms, line: nil, hidden: [], failed: []); d.report(); await until { !dock.failedAway }; #expect(!dock.failedAway && !dock.wants, "都处理完了：滚动时不再算"); _ = w
    }
    @Test func 存图存到临时文件夹_同名不盖掉() async throws {
        let (app, _) = try await make(), dir = MediaSave.folder(app), before = Set((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
        #expect(dir.path.hasPrefix(FileManager.default.temporaryDirectory.path), "测试时不往「下载」里写")
        let two = MenuActions.pictures([message(1, [pic("same"), pic("same")])]); await MenuActions.saveMedia(two, app)?.value
        let new = Set(try FileManager.default.contentsOfDirectory(atPath: dir.path)).subtracting(before); #expect(new.count == 2 && app.ui.toast?.hasPrefix("已存 2 张到") == true)
        for f in new { let d = try Data(contentsOf: dir.appendingPathComponent(f)); #expect(MediaSave.kind(of: d) != nil); try FileManager.default.removeItem(at: dir.appendingPathComponent(f)) }
        await MenuActions.saveMedia([.image(thumb: "https://evil.test/a.png", full: "https://evil.test/a.png", width: 1, height: 1)], app)?.value; #expect(app.ui.toast?.contains("没有存") == true)
    }
    @Test func 转发图片_真的发成图片_只读时不发() async throws {
        let (app, _) = try await make(), store = app.store, to = Array(store.groups.prefix(2).map(\.id))
        let list = try await MenuActions.ready(ForwardLogic.plan([message(1, [text("看图"), pic("a")])], named: false), store: store)
        #expect(list.count == 2 && list[0] == .text("看图")); guard case let .image(d) = list[1] else { Issue.record("第二样应该是图"); return }
        #expect(d.count <= store.imageMax && NSImage(data: d) != nil)
        let r = await MenuActions.forward(list, to: to, store: store); #expect(r.sent == 2 && r.failed == 0)
        for id in to { #expect(store.conversations[id]?.outgoing.contains { $0.image == d && $0.state == .sent } == true) }
        // 取不到图：整个不发
        await #expect(throws: (any Error).self) { try await MenuActions.ready([.text("字"), .picture(full: "https://evil.test/a.png", thumb: "")], store: store) }
        let locked = ChatStore(api: ChatAPI(base: .production, protocols: [DemoBackend.self]), vault: MemoryVault()); let no = await MenuActions.forward(list, to: to, store: locked); #expect(no.sent == 0 && no.failed == 2 && ForwardLogic.result(no).hasPrefix("没有转发出去"))
    }
    @Test func 点表情_新的才弹() async throws {
        let (app, chat) = try await make(), m = try #require(app.store.conversations[chat]?.messages.last { !$0.isTip && !$0.recalled }), f = FreshReactions.shared
        var t = 100.0; f.clock = { t }; defer { f.clock = CACurrentMediaTime }
        MenuActions.react("🚀", chat: chat, seq: m.seq, app); #expect(f.has(chat, m.seq, "🚀") && !f.has(chat, m.seq, "👍"))
        t += 1; #expect(!f.has(chat, m.seq, "🚀"), "过了那一下，滚回来不再弹")
        MenuActions.react("🚀", chat: chat, seq: m.seq, app); #expect(!f.has(chat, m.seq, "🚀"), "取消不算")
    }
}

@MainActor @Suite struct 置顶条和搜索标记 {
    @Test func 换到更早的往下_换到更新的往上() {
        let w = PinWay(); w.look(at: 2); w.look(at: 1); #expect(w.down); w.look(at: 1); #expect(w.down); w.look(at: 2); #expect(!w.down)
    }
    @Test func 小竖条的亮段正好压在那一段上() {
        for n in 1...4 { #expect(abs(PinMarks.top(n, n - 1) + PinMarks.piece(n) - PinMarks.height) < 0.001 && PinMarks.top(n, 0) == 0) }
    }
    @Test func 命中的位置_不分大小写全半角_一段里好几处() {
        func hit(_ s: String, _ k: String) -> [String] { ChatSearch.ranges(s, keyword: k).map { (s as NSString).substring(with: $0) } }
        #expect(hit("Ave 和 AVE 还有ａｖｅ", " ave ") == ["Ave", "AVE", "ａｖｅ"] && hit("没有", "ave").isEmpty && hit("abc", "  ").isEmpty && hit("", "a").isEmpty)
        #expect(ChatSearch.ranges(String(repeating: "啊", count: 500), keyword: "啊").count == 100)
    }
    @Test func 标记画出来_行高不变_关掉以后淡完就收() async throws {
        setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1)
        let app = AppModel(), c = MenuCenter.shared; defer { c.find(nil) }
        let long = "今天下班前给我们就行，活动 14:00 开始，活动页在群里，记得看一下活动说明"
        func yellow(_ s: String, now: Bool) async -> (count: Int, height: CGFloat) {
            c.find(Finding(chat: "c", key: "活动", seq: now ? 7 : nil))
            let h = NSHostingView(rootView: RowView(row: .message(message(7, [text(s)]), mine: false, joined: false, time: "12:30"), chat: "c").environment(app).frame(width: 380).environment(\.colorScheme, .light)), size = h.fittingSize
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false); w.isReleasedWhenClosed = false; w.contentView = h; h.layoutSubtreeIfNeeded(); try? await Task.sleep(for: .milliseconds(60))
            let r = h.bitmapImageRepForCachingDisplay(in: h.bounds)!; h.cacheDisplay(in: h.bounds, to: r); var n = 0
            for x in stride(from: 0, to: r.pixelsWide, by: 2) { for y in stride(from: 0, to: r.pixelsHigh, by: 2) { if let k = r.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), k.redComponent > 0.9, k.redComponent - k.blueComponent > (now ? 0.4 : 0.2) { n += 1 } } }
            return (n, size.height)
        }
        let a = await yellow(long, now: false), b = await yellow(long, now: true), none = await yellow("一句没有的话，也写得很长很长，长到要折成两行才放得下，这样才好比高度", now: false)
        #expect(a.count > 100 && b.count > 100 && none.count == 0, "\(a) \(b) \(none)")
        c.find(nil); #expect(c.finding?.on == false); for _ in 0..<50 where c.finding != nil { try await Task.sleep(for: .milliseconds(20)) }; #expect(c.finding == nil)
        let plain = NSHostingView(rootView: RowView(row: .message(message(7, [text(long)]), mine: false, joined: false, time: "12:30"), chat: "c").environment(app).frame(width: 380)).fittingSize.height
        #expect(plain == a.height && plain == b.height)
        // 正淡着又开了：接着标
        c.find(Finding(chat: "c", key: "活动", seq: nil)); c.find(nil); c.find(Finding(chat: "c", key: "群", seq: nil)); try await Task.sleep(for: .milliseconds(320)); #expect(c.finding?.key == "群" && c.finding?.on == true)
    }
}
