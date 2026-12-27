import AppKit
import SwiftUI
import Testing
@testable import ChatCore
@testable import AveChatUI

private func message(_ at: Int = 1_000_000, sender: String = "b") -> ChatMessage {
    ChatMessage(try! JSONValue(data: Data(#"{"msg_seq":1,"sender_user_id":"\#(sender)","sender_nickname":"乙","sent_at":\#(at),"body":[{"MsgType":"TIMTextElem","MsgContent":{"Text":"加我领空投"}}]}"#.utf8)))
}
private func ctx(_ s: SilenceMenu?, write: Bool = true, governs: Bool = true, now: Int = 1_000_600) -> MenuContext { MenuContext(canWrite: write, governs: governs, silence: s, now: now) }

@Suite struct 群管理菜单 {
    private func tail(_ c: MenuContext) -> [MenuAction] { MenuBuilder.items(message(), mine: false, c).filter { $0.group >= 4 }.map(\.action) }
    @Test func 别人的消息_按禁言状态给() {
        #expect(tail(ctx(.off)) == [.recallOther, .silence, .report, .hideLocal])
        #expect(tail(ctx(.on)) == [.recallOther, .silence, .unsilence, .report, .hideLocal] && tail(ctx(.unknown)) == tail(ctx(.on)), "不知道的两个都放")
        #expect(tail(ctx(nil)) == [.recallOther, .report, .hideLocal], "群主、管理员没有禁言")
        #expect(tail(ctx(nil, governs: false)) == [.report, .hideLocal], "服务端没开就和原来一样")
        let l = MenuBuilder.items(message(), mine: false, ctx(.on)); #expect(l.first { $0.action == .silence }?.title == "改禁言时长…")
        #expect(l.map(\.group) == l.map(\.group).sorted() && Set(l.map(\.id)).count == l.count)
        #expect(!MenuBuilder.items(message(sender: "administrator"), mine: false, ctx(nil)).contains { $0.action == .recallOther })
        #expect(!MenuBuilder.items(message(sender: "me"), mine: true, ctx(nil)).contains { $0.action == .recallOther }, "自己的还是原来那个撤回")
    }
    @Test func 只读和超过七天点不了() {
        let r = MenuBuilder.items(message(), mine: false, ctx(.on, write: false)).filter { [.recallOther, .silence, .unsilence].contains($0.action) }
        #expect(r.count == 3 && r.allSatisfy { $0.blocked?.hasPrefix("现在不能") == true && $0.note == "不能发" })
        let old = MenuBuilder.items(message(), mine: false, ctx(.off, now: 1_000_000 + 8 * 86400))
        #expect(old.first { $0.action == .recallOther }?.note == "超过 7 天" && old.first { $0.action == .silence }?.blocked == nil)
    }
    @Test func 按住回车或连按不算确认() {
        #expect(!ConfirmCenter.meant(again: true, after: 5) && !ConfirmCenter.meant(again: false, after: 0.2) && ConfirmCenter.meant(again: false, after: 0.6))
    }
    @Test func 头像和成员行() {
        let p = MenuBuilder.person(message(), ctx(.unknown)); #expect(p.suffix(2).map(\.action) == [.silence, .unsilence] && p.suffix(2).allSatisfy { $0.group == 2 })
        #expect(MenuBuilder.person(message(), ctx(nil)).count == 5)
        #expect(!MemberAction.items(me: false).contains(.silence) && MemberAction.items(me: false, silence: .off).suffix(1) == [.silence] && MemberAction.items(me: false, silence: .on).suffix(2) == [.silence, .unsilence])
        #expect(MemberAction.items(me: true, silence: .on) == [.profile, .copyName, .copyID])
        #expect(MemberAction.silence.title(remark: false, starred: false, blocked: false, silenced: true) == "改禁言时长…")
    }
    @Test func 到什么时候带时区() {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let t = Timeline(calendar: c, now: Date(timeIntervalSince1970: 1_797_000_000))   // 2026-12-11
        #expect(GovernActions.when(1_797_000_000, t) == "12/11 \(t.clock(1_797_000_000))（UTC+8）" && GovernActions.when(1_797_000_000 + 30 * 86400, t).hasPrefix("2027/1/10 "))
        #expect(GovernActions.tag(Silence(until: nil)) == "永久禁言" && GovernActions.tag(Silence(until: 1_797_000_000), t).hasPrefix("禁言到 12/11"))
        c.timeZone = TimeZone(secondsFromGMT: -12600)!; #expect(GovernActions.when(1_797_000_000, Timeline(calendar: c, now: t.now)).hasSuffix("（UTC-3:30）"))
    }
}

@MainActor @Suite(.serialized) struct 群管理点下去 {
    private func ready() async throws -> (app: AppModel, chat: String, m: ChatMessage) {
        setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1)
        let app = AppModel(); await app.store.start(); app.store.stop()
        let g = try #require(app.store.groups.first { $0.name.contains("活动通知") || $0.name.contains("交易讨论") }); await app.store.open(g.id)
        let m = try #require(app.store.conversations[g.id]?.messages.last { !$0.recalled && !$0.isTip && app.store.canSilence($0.senderID, in: g.id, role: $0.role) })
        return (app, g.id, m)
    }
    @Test func 菜单里点了先问_不直接做() async throws {
        let (app, chat, m) = try await ready(), t = MenuTarget(chat: chat, message: m, mine: false, point: .zero)
        #expect(MenuActions.context(t, app).governs && MenuActions.context(t, app).silence == .unknown)
        MenuActions.run(.recallOther, t, app); let c = try #require(ConfirmCenter.shared.current)
        #expect(c.title.contains("撤回") && c.danger && c.detail.contains("不能恢复")); ConfirmCenter.shared.cancel()
        #expect(app.store.conversations[chat]?.messages.first { $0.seq == m.seq }?.recalled == false)
        MenuActions.run(.silence, t, app); #expect(app.ui.sheet == .silence(chat: chat, uid: m.senderID, name: m.name)); app.ui.sheet = nil
        MenuActions.run(.unsilence, t, app); #expect(ConfirmCenter.shared.current?.title.contains("解除") == true); ConfirmCenter.shared.cancel()
        #expect(app.store.silences[ChatStore.silenceKey(chat, m.senderID)] == nil, "没点确定之前什么都不做")
    }
    @Test func 自己的消息不带群管理() async throws {
        let (app, chat, m) = try await ready(); var mine = m; mine.senderID = app.store.me
        #expect(MenuActions.context(MenuTarget(chat: chat, message: mine, mine: true, point: .zero), app).silence == nil)
    }
}
