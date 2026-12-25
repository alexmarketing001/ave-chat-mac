import AppKit
import SwiftUI
import Testing
@testable import ChatCore
@testable import AveChatUI

/// 进群停在分界线、右下角两个按钮的数。用真的表格，每行固定 40 点高，窗口 600 点高：一屏 12 条左右
@MainActor @Suite struct 进群停在分界线 {
    private func message(_ n: Int, at: Bool = false) -> ChatMessage {
        ChatMessage(try! JSONValue(data: Data(#"{"msg_seq":\#(n),"sender_user_id":"b","sent_at":5,"at_user_ids":[\#(at ? #""me""# : "")],"body":[{"type":"text","text":"x"}]}"#.utf8)))
    }
    /// line：分界线画在哪条上面
    private func rows(_ r: ClosedRange<Int>, line: Int? = nil, top: CGFloat = 60, bottom: CGFloat = 54) -> [Row] {
        [ConversationLayout.gap(.top, top)] + r.flatMap { n -> [Row] in (n == line ? [.unread] : []) + [.message(message(n), mine: false, joined: false, time: "", atMe: false)] } + [ConversationLayout.gap(.bottom, bottom)]
    }
    private func make(_ r: [Row], stop: Bool = true) -> (MessageTableDriver, NSWindow) {
        let d = MessageTableDriver(), w = window(); d.stopAtUnread = stop; d.update(r, toEnd: 0); mount(d, w); return (d, w)
    }
    private func window() -> NSWindow { NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 600), styleMask: [.borderless], backing: .buffered, defer: false) }
    private func mount(_ d: MessageTableDriver, _ w: NSWindow) {
        w.isReleasedWhenClosed = false
        d.view = { r in AnyView(Color.gray.frame(height: ConversationLayout.gapHeight(r) ?? 40)) }
        d.scroll.frame = w.contentView!.bounds; d.scroll.autoresizingMask = [.width, .height]; w.contentView!.addSubview(d.scroll); w.contentView!.layoutSubtreeIfNeeded()
    }
    /// 分界线离顶栏下沿多远
    private func lineY(_ d: MessageTableDriver, top: CGFloat = 60) -> CGFloat { d.table.rect(ofRow: d.rows.firstIndex(of: .unread)!).minY - d.scroll.contentView.bounds.minY - top }
    private func hand(_ d: MessageTableDriver, to y: CGFloat) {
        d.scroll.contentView.scroll(to: NSPoint(x: 0, y: y)); d.scroll.reflectScrolledClipView(d.scroll.contentView)
        NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: d.scroll)
    }
    private func gapToEnd(_ d: MessageTableDriver) -> CGFloat { d.table.rect(ofRow: d.rows.count).maxY - d.scroll.contentView.bounds.maxY }

    @Test func 一屏放不下就停在分界线_放得下照旧贴底() {
        let (d, _) = make(rows(1...50, line: 21)); #expect(!d.atBottom && abs(lineY(d)) < 1)
        let (e, _) = make(rows(1...50, line: 45)); #expect(e.atBottom && abs(gapToEnd(e)) < 1)
        let (f, _) = make(rows(1...50)); #expect(f.atBottom && abs(gapToEnd(f)) < 1)
        // 停过一次的（换页再回来）：分界线还画着，但不停
        let (g, _) = make(rows(1...50, line: 21), stop: false); #expect(g.atBottom)
    }
    @Test func 顶栏量出真高度_输入区变高_往上取到更早的_都还停在分界线() {
        let (d, _) = make(rows(1...50, line: 21))
        d.update(rows(1...50, line: 21, top: 110), toEnd: 0); #expect(abs(lineY(d, top: 110)) < 1, "多了置顶条：不能被它盖住")
        d.update(rows(1...50, line: 21, top: 110, bottom: 200), toEnd: 0); #expect(abs(lineY(d, top: 110)) < 1)
        d.update(rows(-49...50, line: 21, top: 110), toEnd: 0); #expect(abs(lineY(d, top: 110)) < 1)
        d.update(rows(-49...53, line: 21, top: 110), toEnd: 0); #expect(abs(lineY(d, top: 110)) < 1 && !d.atBottom, "来新的也不跟到底")
    }
    @Test func 晚到的分界线_没动过就停过去() {
        let (d, _) = make(rows(1...50)); #expect(d.atBottom)
        d.clock = { CACurrentMediaTime() + 5 }   // 取了好几秒才回来
        d.update(rows(1...80, line: 51), toEnd: 0)
        #expect(!d.atBottom && abs(lineY(d)) < 1 && d.tableFlight == nil)
        // 晚到、但一屏放得下：照旧贴底
        let (e, _) = make(rows(1...50)); e.update(rows(1...53, line: 51), toEnd: 0); #expect(e.atBottom && abs(gapToEnd(e)) < 1)
    }
    @Test func 用户滚过就不抢() {
        let (d, _) = make(rows(1...50)); hand(d, to: 400); let y = d.scroll.contentView.bounds.minY
        d.update(rows(1...80, line: 51), toEnd: 0); #expect(abs(d.scroll.contentView.bounds.minY - y) < 1)
        // 停在分界线以后自己往下滚了：顶栏变高、来新的都不拉回去
        let (e, _) = make(rows(1...80, line: 21)); hand(e, to: 1500); let z = e.scroll.contentView.bounds.minY
        e.update(rows(1...81, line: 21), toEnd: 0); #expect(abs(e.scroll.contentView.bounds.minY - z) < 1)
        // 别处让它滚的（拖着选字滚到边上）也算动过
        let (f, _) = make(rows(1...80, line: 21)); f.scroll.contentView.scroll(to: NSPoint(x: 0, y: 1500)); let u = f.scroll.contentView.bounds.minY
        f.update(rows(1...81, line: 21), toEnd: 0); #expect(abs(f.scroll.contentView.bounds.minY - u) < 1)
    }
    @Test func 跳转优先_回到最新以后不再停() {
        let d = MessageTableDriver(), w = window(); d.stopAtUnread = true
        d.update(rows(1...80, line: 21), toEnd: 0); d.jump(to: "m60", tick: 1); mount(d, w)
        func mid(_ d: MessageTableDriver) -> CGFloat { d.table.rect(ofRow: d.rows.firstIndex { $0.id == "m60" }!).midY - d.scroll.contentView.bounds.midY - (over(d.rows.first) - over(d.rows.last)) / 2 }
        // 正中按没被顶栏、输入区盖住的那一块算
        func over(_ r: Row?) -> CGFloat { r.flatMap(ConversationLayout.gapHeight) ?? 0 }
        #expect(abs(mid(d)) < 1)
        d.update(rows(1...81, line: 21), toEnd: 0); #expect(abs(mid(d)) < 1, "跳过去以后不会又被拉回分界线")
        Motion.forced = true; defer { Motion.forced = nil }
        let (e, _) = make(rows(1...80, line: 21)); #expect(!e.atBottom)
        e.update(rows(1...80, line: 21), toEnd: 1); #expect(e.atBottom)
        e.update(rows(1...82, line: 21), toEnd: 1); #expect(e.atBottom && abs(gapToEnd(e)) < 1); _ = w
    }

    // ---- 看得见哪一段、角标 ----
    private func store(_ at: [Int], unread n: Int, last: Int) -> ChatStore {
        let s = ChatStore(api: ChatAPI(base: DemoBackend.base, protocols: [DemoBackend.self]), vault: MemoryVault(nil))
        s.book.opened("g", (1...last).map { message($0, at: at.contains($0)) }, count: n, upTo: last, me: "me"); s.shareMentions(); return s
    }
    private func settle() async { try? await Task.sleep(for: .milliseconds(40)) }
    @Test func 被顶栏和输入区盖住的不算看得见() {
        let (d, _) = make(rows(1...50, line: 21))
        // 60–546 是没被盖住的：分界线 40 点，再往下 11 条整的（到 540），第 12 条只露出 6 点
        #expect(d.visible() == 21...31)
        hand(d, to: d.scroll.contentView.bounds.minY + 25); #expect(d.visible() == 21...32, "露出一半就算")
    }
    @Test func 往下滚角标跟着减少_到底清零_往回滚不涨() async {
        let s = store([], unread: 30, last: 50), dock = UnreadDock(), ms = (1...50).map { message($0) }
        dock.sync(s, "g", messages: ms, line: 20, hidden: [])
        let d = MessageTableDriver(), w = window(); d.stopAtUnread = true; d.dock = dock; d.update(rows(1...50, line: 21), toEnd: 0); mount(d, w)
        await settle(); #expect(dock.ready && dock.below == 19, "看见了 21–31")
        hand(d, to: d.scroll.contentView.bounds.minY + 200); await settle(); #expect(dock.below == 14)
        hand(d, to: 100); await settle(); #expect(dock.below == 14)
        hand(d, to: 99999); await settle(); #expect(dock.below == 0 && d.atBottom && !dock.wants, "看完了，滚动时不再算")
        // 在上面看旧的时来了新的
        hand(d, to: 300); dock.sync(s, "g", messages: ms + [message(51), message(52)], line: 20, hidden: [52]); d.update(rows(1...52, line: 21), toEnd: 0)
        await settle(); #expect(dock.below == 1, "本机删掉的不算")
        _ = w
    }
    @Test func 随时退出都记得看到哪() async throws {
        setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1)
        let app = AppModel(), s = app.store, book = ReadBook(file: nil); s.readBook = book
        await s.start(); defer { s.stop() }
        let g = try #require(s.groups.first { $0.name.contains("合约策略") })
        for _ in 0..<300 where s.conversations[g.id]?.loaded != true { try? await Task.sleep(for: .milliseconds(20)) }
        await s.open(g.id)
        let c = try #require(s.conversations[g.id]), line = try #require(c.unreadAfter), last = c.messages.last!.seq, all = rows(c.messages.first!.seq...last, line: line + 1), dock = UnreadDock()
        func from() -> Int? { book.spots(s.me)[g.id]?.from }
        #expect(from() == line + 1, "列表还没摆出来就退出：一条都没看到")
        dock.sync(s, g.id, messages: c.messages, line: line, hidden: [])
        let d = MessageTableDriver(), w = window(); d.stopAtUnread = true; d.dock = dock; d.update(all, toEnd: 0); mount(d, w); await settle()
        let first = try #require(from()); #expect(first > line + 1 && first < line + 20 && book.spots(s.me)[g.id]?.at?.isEmpty == false, "停在分界线，看见了一屏")
        hand(d, to: d.scroll.contentView.bounds.minY + 200); await settle(); let next = try #require(from()); #expect(next > first)
        hand(d, to: 0); await settle(); #expect(from() == next, "往回翻不倒退")
        Motion.forced = true; defer { Motion.forced = nil }
        d.update(d.rows, toEnd: 1); await settle(); #expect(d.atBottom && from() == nil && book.spots(s.me)[g.id]?.seq == last); _ = w
    }
    @Test func 艾特滚到了就算看过_一路飞到底经过的不算() async {
        let s = store([26, 45, 90, 119], unread: 100, last: 120), dock = UnreadDock(), ms = (1...120).map { message($0) }
        func table(_ dock: UnreadDock) -> (MessageTableDriver, NSWindow) {
            dock.sync(s, "g", messages: ms, line: 20, hidden: [])
            let d = MessageTableDriver(), w = window(); d.stopAtUnread = true; d.dock = dock; d.update(rows(1...120, line: 21), toEnd: 0); mount(d, w); return (d, w)
        }
        #expect(s.mentions["g"] == [26, 45, 90, 119])
        let (d, w) = table(dock); await settle(); #expect(s.mentions["g"] == [45, 90, 119], "26 一打开就看得见")
        Motion.forced = false; defer { Motion.forced = nil }
        d.update(d.rows, toEnd: 1)
        for _ in 0..<100 where s.mentions["g"] != [45, 90] { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(d.atBottom && dock.below == 0 && s.mentions["g"] == [45, 90], "回到最新：看得见的 119 算看过，中间的留着")
        d.jump(to: "m45", tick: 1); await settle(); #expect(s.mentions["g"] == [90])
        // 换了一个会话再回来（新的表格）：没看过的还在；停过的分界线不再停
        let (e, v) = table(UnreadDock()); await settle(); #expect(s.mentions["g"] == [90]); _ = (w, e, v)
    }
    /// 点了「回到最新」，还没滚到就点上面的 @
    @Test func 飞到一半去艾特那条_不会又被拽回底部() async {
        Motion.forced = false; defer { Motion.forced = nil }
        let (d, w) = make(rows(1...200)); hand(d, to: 0)
        d.update(d.rows, toEnd: 1); try? await Task.sleep(for: .milliseconds(80))
        d.jump(to: "m45", tick: 1); let y = d.scroll.contentView.bounds.minY
        try? await Task.sleep(for: .milliseconds(500))
        #expect(abs(d.scroll.contentView.bounds.minY - y) < 1 && !d.atBottom && d.visible()?.contains(45) == true)
        // 作废的只是那一次：再点还能到底
        d.update(d.rows, toEnd: 2); for _ in 0..<100 where !d.atBottom { try? await Task.sleep(for: .milliseconds(20)) }
        try? await Task.sleep(for: .milliseconds(300)); #expect(d.atBottom && abs(gapToEnd(d)) < 1)
        // 飞到一半又开始用手滚：听手的
        hand(d, to: 0); d.update(d.rows, toEnd: 3); try? await Task.sleep(for: .milliseconds(60))
        NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: d.scroll); hand(d, to: 900)
        try? await Task.sleep(for: .milliseconds(500)); #expect(abs(d.scroll.contentView.bounds.minY - 900) < 1); _ = w
    }
    @Test func 没看完离开时记得看到哪_回来接着数() async {
        let s = store([], unread: 60, last: 80), ms = (1...80).map { message($0) }
        func table(_ dock: UnreadDock, line: Int) -> (MessageTableDriver, NSWindow) {
            dock.sync(s, "g", messages: ms, line: line, hidden: [])
            let d = MessageTableDriver(), w = window(); d.stopAtUnread = true; d.dock = dock; d.update(rows(1...80, line: line + 1), toEnd: 0); mount(d, w); return (d, w)
        }
        let a = UnreadDock(), (d, w) = table(a, line: 20); await settle(); #expect(a.unseenFrom == 32 && a.below == 49)
        hand(d, to: d.scroll.contentView.bounds.minY + 200); await settle(); #expect(a.unseenFrom == 37)
        let b = UnreadDock(), (e, v) = table(b, line: 36); await settle()
        #expect(!e.atBottom && abs(lineY(e)) < 1 && b.unseenFrom == 48 && b.below == 33, "停在没看到的第一条，条数从它往后数")
        hand(e, to: 99999); await settle(); #expect(b.unseenFrom == nil); _ = (w, v)
    }
    @Test func 没人看着时屏幕上有也不算看过() async {
        let s = store([26], unread: 30, last: 50), dock = UnreadDock(); var watching = false; dock.attended = { watching }
        dock.sync(s, "g", messages: (1...50).map { message($0) }, line: 20, hidden: [])
        let (d, w) = make(rows(1...50, line: 21)); d.dock = dock; dock.recheck = { [weak d] in d?.report() }
        dock.recheck(); await settle(); #expect(dock.ready && dock.below == 30 && s.mentions["g"] == [26])
        watching = true; dock.recheck(); await settle(); #expect(dock.below == 19 && s.mentions["g"] == nil); _ = w
    }
}

/// 用演示数据走一遍：打开 → 没看过的 @ 还在 → 点 @ → 一键已读
@MainActor @Suite(.serialized) struct 艾特提示走一遍 {
    private func until(_ ok: () -> Bool) async { for _ in 0..<300 where !ok() { try? await Task.sleep(for: .milliseconds(20)) } }
    @Test func 打开_点艾特_全部标为已读() async throws {
        setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1)
        let app = AppModel(); await app.store.start(); defer { app.store.stop() }
        let g = try #require(app.store.groups.first { $0.name.contains("合约策略") })
        await until { app.store.conversations[g.id]?.loaded == true }
        #expect(app.chatListInput.mentions.contains(g.id), "还没打开：看手里取到的")
        await app.store.open(g.id)
        let at = app.unseenMentions(g.id); #expect(at.count == 2 && app.store.unread(app.store.group(g.id)!) == 0)
        #expect(app.chatListInput.mentions.contains(g.id), "未读清了，@ 还没看到：标记接着亮")
        #expect(ChatListLogic.badge(app.store.groups, folder: "mentions", app.chatListInput).count >= 1)
        app.jumpToMention(in: g.id); await until { app.ui.jump != nil }
        #expect(app.ui.jump?.seq == at[0] && app.unseenMentions(g.id) == [at[1]], "先去最早那条，点了就算看过")
        // 本机删掉的不算
        app.local.data.hiddenMessages[g.id] = [at[1]]; #expect(app.unseenMentions(g.id).isEmpty && !app.chatListInput.mentions.contains(g.id))
        app.local.data.hiddenMessages[g.id] = nil; #expect(app.chatListInput.mentions.contains(g.id))
        app.markAllReadFromList(); await until { app.store.mentions.isEmpty && app.store.unreadGroups == 0 }
        #expect(app.chatListInput.mentions.isEmpty && app.unseenMentions(g.id).isEmpty)
    }
}
