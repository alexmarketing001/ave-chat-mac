import Testing
import AppKit
import SwiftUI
@testable import ChatCore
@testable import AveChatUI

@MainActor @Suite(.serialized) struct 几样小的 {
    private func g(_ id: String) -> ChatGroup { try! ChatGroup(JSONValue(data: Data("{\"group_id\":\"\(id)\",\"name\":\"\(id)\"}".utf8)), me: "") }

    // ---- 角标 ----
    @Test func 角标_数会话还是数消息_免打扰算不算() {
        let l = ["a", "b", "c", "d"].map(g), n = ["a": 3, "b": 10]
        func count(_ messages: Bool, _ muted: Bool) -> Int { DockBadge.count(l, marks: ["b", "c"], quiet: ["b"], messages: messages, muted: muted) { n[$0.id] ?? 0 } }
        // b 免打扰；c 没有未读数，手动标的
        #expect(count(false, true) == 3 && count(false, false) == 2 && count(true, true) == 14 && count(true, false) == 4)
        #expect(DockBadge.text(0) == nil && DockBadge.text(7) == "7" && DockBadge.text(12000) == "9999+")
    }
    @Test func 角标_默认和以前一样_改了马上变() async {
        let app = await ComposerStand.ready(), s = app.settings
        #expect(DockBadge.count(app) == AppShell.unreadChats(app) && DockBadge.count(app) > 0 && NotifySettings.untouched(s))
        let chats = DockBadge.count(app); s.setFlag(DockBadge.messages, true); #expect(DockBadge.count(app) >= chats && !NotifySettings.untouched(s))
        s.setFlag("dockBadge", false); #expect(DockBadge.text(app) == nil)
        NotifySettings.restore(s); #expect(DockBadge.count(app) == chats && DockBadge.text(app) == "\(chats)")
    }

    // ---- 字符脸 ----
    @Test func 字符脸_前面要是空白_整个词才算() {
        func at(_ s: String) -> String? { Emoticon.find(in: s, before: (s as NSString).length)?.emoji }
        #expect(at(":)") == "🙂" && at("好的 :D") == "😃" && at("好\n<3") == "❤️" && at(">:(") == "😠")
        #expect(at("好:)") == nil && at("http://") == nil && at("12:30") == nil && at("(:)") == nil && at("") == nil && at(":) ") == nil && at("看 https://a.co/:)") == nil)
        #expect(Emoticon.finish("好的 :)") == "好的 🙂" && Emoticon.finish("好的") == "好的" && Emoticon.finish("👨‍👩‍👧 :P") == "👨‍👩‍👧 😛")
    }
    @Test func 打空格才换_默认不换_撤销换得回来_拼字不受影响() async {
        let s = ComposerStand(await ComposerStand.ready()); await s.rest()
        s.type(":)"); s.type(" "); #expect(s.text.string == ":) ", "默认关")
        s.write(""); s.app.settings.setFlag(Emoticon.key, true); await s.rest(); #expect(s.text.swaps)
        s.type("好 :)"); #expect(s.text.string == "好 :)"); s.type(" "); await ComposerStand.until { s.text.string == "好 🙂 " }; #expect(s.text.string == "好 🙂 " && s.text.selectedRange().location == 5 && s.app.store.drafts[s.chat] == "好 🙂 ")
        s.text.undoManager?.undo(); #expect(s.text.string == "好 :) ", "只撤「换」这一下")
        s.write(""); await s.rest(); s.type(":)"); s.mark("ni "); #expect(s.text.string == ":)ni "); s.text.unmarkText()
        // 贴进来的一大段不动
        s.write(""); await s.rest(); s.type("甲 :) 乙"); #expect(s.text.string == "甲 :) 乙")
    }
    @Test func 拼写检查默认关_开了马上生效() async {
        let s = ComposerStand(await ComposerStand.ready()); await s.rest(); #expect(!s.text.isContinuousSpellCheckingEnabled)
        s.app.settings.setFlag(ComposerSend.spell, true); await s.rest(); #expect(s.text.isContinuousSpellCheckingEnabled)
        s.app.settings.setFlag(ComposerSend.spell, false); await s.rest(); #expect(!s.text.isContinuousSpellCheckingEnabled)
    }

    // ---- 气泡 ----
    @Test func 气泡的尖角不出框() {
        for tail in [0.0, 20, 400] as [CGFloat] {
            let r = CGRect(x: 0, y: 0, width: 160, height: 48), p = TipShape(corner: TipBubble.corner, arrow: TipBubble.arrow, tail: tail).path(in: r)
            #expect(r.insetBy(dx: -0.5, dy: -0.5).contains(p.boundingRect) && abs(p.boundingRect.maxY - 48) < 1)
        }
        #expect(TipBubble.corner == 10 && TipBubble.arrow == 8 && TipBubble.time == 0.2 && TipBubble.stay == 3)
    }
}

/// 省电是全局的一个开关：单独一组，改完马上还原
@MainActor @Suite(.serialized) struct 省电开关 {
    @Test func 开了动画直接到位_动图停下() async {
        let app = await ComposerStand.ready(), was = Motion.forced; Motion.forced = nil
        defer { app.settings.setFlag(PowerSave.key, false); PowerSave.follow(app.settings); Motion.forced = was }
        #expect(!PowerSave.on); var told = 0
        let o = NotificationCenter.default.addObserver(forName: PowerSave.changed, object: nil, queue: nil) { _ in told += 1 }; defer { NotificationCenter.default.removeObserver(o) }
        app.settings.setFlag(PowerSave.key, true); PowerSave.follow(app.settings); PowerSave.follow(app.settings)
        #expect(PowerSave.on && Motion.reduced && told == 1, "没变就不再通知")
    }
}

@MainActor @Suite struct 链接条上写什么 {
    @Test func 三种链接各写各的() {
        var t = TokenInfo(); t.symbol = "DEMO"; t.chain = "bsc"; t.price = 1.5; t.change24h = 12
        let a = LinkGlance.line(.token(t)); #expect(a.title == "DEMO" && a.detail.contains("24h") && a.detail.contains(" · "))
        t.honeypot = true; #expect(LinkGlance.line(.token(t)).detail.contains("貔貅"))
        #expect(LinkGlance.line(.token(TokenInfo())) == .init(title: "代币", detail: "代币", picture: ""))
    }
}
