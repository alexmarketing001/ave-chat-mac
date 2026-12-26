import AppKit
import SwiftUI
import Testing
@testable import ChatCore
@testable import AveChatUI

@MainActor @Suite(.serialized) struct 撤回并重新编辑 {
    init() { Reedit.looks = []; Motion.forced = false }
    /// 演示数据里挑一个能说话的会话，自己发一条
    private struct Desk { let app: AppModel, store: ChatStore, chat: String, m: ChatMessage, box: DemoSandbox; func run(_ m: ChatMessage) async -> Bool { await Reedit.run(m, in: chat, app, store: store) } }
    private func make(_ text: String, quote: Bool = false) async throws -> Desk {
        setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1)
        // 自己的一份演示数据：共用的那份别的测试随时会重置
        let app = AppModel(), box = DemoBackend.sandbox(), s = ChatStore(api: ChatAPI(base: box.base, protocols: [DemoBackend.self]), vault: MemoryVault("demo")); s.afterSend = []
        await s.start(); s.stop()
        let g = try #require(s.groups.first { $0.name.contains("新人问答") }); await s.open(g.id)
        var q: Quote?
        if quote { let x = try #require(s.conversations[g.id]?.messages.last { !$0.recalled && !$0.isTip && $0.senderID != s.me }); q = Quote(seq: x.seq, name: x.name, summary: x.summary) }
        await s.post(text, to: g.id, quote: q); await s.poll()
        return Desk(app: app, store: s, chat: g.id, m: try #require(s.conversations[g.id]?.messages.last { $0.senderID == s.me && $0.plainText == text }), box: box)
    }
    private func now(_ d: Desk) -> ChatMessage? { d.store.conversations[d.chat]?.messages.first { $0.seq == d.m.seq } }

    @Test func 菜单里只给整条都是字的() async throws {
        let d = try await make("写错了一个字"), c = MenuContext(canWrite: true, now: d.m.sentAt + 60)
        let i = try #require(MenuBuilder.items(d.m, mine: true, c).first { $0.action == .reedit }); #expect(i.title == "撤回并重新编辑" && i.blocked == nil)
        #expect(!MenuBuilder.items(d.m, mine: false, c).contains { $0.action == .reedit }, "别人的不行")
        var old = c; old.now = d.m.sentAt + 8 * 86400; #expect(MenuBuilder.items(d.m, mine: true, old).first { $0.action == .reedit }?.blocked != nil, "超过七天")
        var p = d.m; p.pieces.append(.image(thumb: "", full: "", width: 1, height: 1)); #expect(!Reedit.fits(p) && Reedit.fits(d.m))
    }
    @Test func 先问一句_写明群里看得到() async throws {
        let d = try await make("写错了"); Reedit.ask(d.m, in: d.chat, d.app)
        let c = try #require(ConfirmCenter.shared.current); #expect(c.detail.contains("撤回了一条消息")); ConfirmCenter.shared.cancel()
        #expect(now(d)?.recalled == false, "没点确定之前什么都不做")
    }
    @Test func 原文放回去_已经写着的不覆盖() async throws {
        let d = try await make("写错了一个字", quote: true); d.store.drafts[d.chat] = "正写着别的"; #expect(d.m.quote != nil)
        #expect(await d.run(d.m))
        #expect(d.store.drafts[d.chat] == "写错了一个字\n正写着别的" && d.store.quotes[d.chat]?.seq == d.m.quote?.seq && now(d)?.recalled == true)
    }
    @Test func 已经引用着别的_不换掉() async throws {
        let d = try await make("写错了一个字", quote: true); d.store.quotes[d.chat] = Quote(seq: 1, name: "甲", summary: "x")
        #expect(await d.run(d.m) && d.store.quotes[d.chat]?.seq == 1 && d.app.ui.toast?.contains("没有带上") == true)
    }
    @Test func 没撤成_原文还在群里_输入框不动() async throws {
        let d = try await make("写错了一个字"); d.store.drafts[d.chat] = "正写着别的"
        var ghost = d.m; ghost.seq = 99_999   // 服务器上没有这一条
        #expect(await !d.run(ghost) && d.store.drafts[d.chat] == "正写着别的" && now(d)?.plainText == "写错了一个字")
    }
    @Test func 报了失败其实撤回了_原文也放回来() async throws {
        Reedit.looks = [0.05]; defer { Reedit.looks = [] }
        let d = try await make("写错了一个字")
        // 换一份数据里已经撤回：客户端这边先当它没成
        try await d.store.api.recall(d.chat, seq: d.m.seq, text: ""); #expect(now(d)?.recalled == false)
        #expect(await d.run(d.m) && d.store.drafts[d.chat] == "写错了一个字")
    }
    @Test func 只读时不发请求() async throws {
        let d = try await make("写错了一个字"), s = ChatStore(api: ChatAPI(base: .production, protocols: [DemoBackend.self]), vault: MemoryVault("demo")); #expect(!s.canWrite)
        #expect(await !Reedit.run(d.m, in: d.chat, d.app, store: s) && now(d)?.recalled == false && (s.drafts[d.chat] ?? "").isEmpty)
    }
}

@Suite struct 日历 {
    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/New_York")!; return c }
    @Test func 一个月有几天_头一天是周几() {
        let m = DayMonth(cal.date(from: DateComponents(year: 2026, month: 12, day: 26))!, cal); #expect(m.year == 2026 && m.month == 12 && m.days(cal) == 31 && m.lead(cal) == 1, "2026 年 12 月 1 日是周二")
        #expect(m.moved(1).name == "2027年1月" && m.moved(-12).name == "2025年12月" && m.moved(-10).days(cal) == 28 && m.moved(-10).lead(cal) == 6)
    }
    @Test func 换夏令时的那天只有二十三小时() {
        var m = DayMonth(Date(), cal); m.year = 2026; m.month = 3; #expect(m.span(8, cal).count == 23 * 3600 && m.span(9, cal).count == 86400 && m.span(8, cal).upperBound == m.span(9, cal).lowerBound)
    }
}
