import AppKit
import SwiftUI
import Testing
import ChatCore
@testable import AveChatUI

@MainActor @Suite struct 找表情 {
    @Test func 每个都有中文说法_不重复() {
        #expect(EmojiCatalog.recentMax == LocalState.recentEmojiMax)
        #expect(Set(EmojiWords.all.map(\.emoji)).count == EmojiWords.all.count && EmojiWords.all.count > 400)
        #expect(EmojiWords.all.filter { $0.chinese.isEmpty }.map(\.emoji) == [], "漏了中文说法的")
        for g in EmojiCatalog.groups { #expect(Set(g.items).count == g.items.count, "\(g.name)") }
    }
    @Test func 中英文都找得到_贴切的在前() {
        #expect(EmojiWords.find("火箭").first == "🚀" && EmojiWords.find("rocket").first == "🚀" && EmojiWords.find("ROCK").contains("🚀"))
        #expect(EmojiWords.find("红包") == ["🧧"] && EmojiWords.find("生日").first == "🎂"); #expect(EmojiWords.find("ok").prefix(3).contains("👌"))
        #expect(EmojiWords.find("fire").first == "🔥" && EmojiWords.find("thumbs up").contains("👍") && !EmojiWords.find("thumbs up").contains("👎"))
        #expect(EmojiWords.find("日本").first == "🇯🇵" && EmojiWords.find("japan").first == "🇯🇵" && EmojiWords.find("国旗").count == EmojiFlags.all.count)
        #expect(EmojiWords.find("  ").isEmpty && EmojiWords.find("没有这种词").isEmpty && EmojiWords.find("笑", limit: 3).count == 3)
    }
    @Test func 国旗画得出来() {
        // 画不出来的会变成两个字母方块：一面旗只该占一个字形
        let font = NSFont.systemFont(ofSize: 24)
        for f in EmojiFlags.all { let l = CTLineCreateWithAttributedString(NSAttributedString(string: f, attributes: [.font: font])); #expect(CTLineGetGlyphCount(l) == 1, "\(EmojiFlags.code(f) ?? "")") }
    }
    @Test func 肤色() {
        #expect(EmojiTone.apply(1, to: "👍") == "👍🏻" && EmojiTone.apply(5, to: "👍🏻") == "👍🏿" && EmojiTone.apply(0, to: "👍🏿") == "👍")
        #expect(EmojiTone.apply(3, to: "✌️") == "✌🏽" && EmojiTone.plain("✌🏽") == "✌️"); #expect(EmojiTone.apply(2, to: "🧑‍💻") == "🧑🏼‍💻")
        #expect(!EmojiTone.can("🔥") && EmojiTone.apply(3, to: "🔥") == "🔥" && EmojiTone.can("👋") && !EmojiTone.can("🇯🇵"))
    }
    @Test func 肤色记得住_恢复默认就删掉() async {
        let app = await ComposerStand.ready()
        EmojiTone.save(4, for: "👋", app.settings); #expect(EmojiTone.dressed("👋", app.settings) == "👋🏾" && EmojiTone.dressed("👍", app.settings) == "👍")
        EmojiTone.save(0, for: "👋🏾", app.settings); #expect(EmojiTone.dressed("👋", app.settings) == "👋" && !app.settings.extra.keys.contains { $0.hasPrefix("emoji.tone.") })
    }
    @Test func 面板多高() {
        func h(_ pane: CGFloat) -> CGFloat { PanelTall.height(pane: pane, room: ComposerGrow.room(pane: pane, bar: ComposerBar.side)) }
        #expect(h(700) == 450 && h(1200) == 550 && h(540) == 300); #expect(PanelTall.height(pane: 780, room: 200) == 200, "地方不够就矮一点，不顶出窗口")
        #expect(EmojiPicker.width == 350)
    }
    @Test func 悬停打开_鼠标走开就收_点过就留住() async {
        let d = ComposerDraft(), h = EmojiHover()
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        h.key(true, d); #expect(d.panel == nil); h.key(false, d); await wait(0.5); #expect(d.panel == nil, "只是路过")
        let open = { d.panel == .emoji }, shut = { d.panel == nil }
        h.key(true, d); #expect(await ComposerStand.until(open) && h.loose)
        h.key(false, d); h.panel(true, d); await wait(0.6); #expect(d.panel == .emoji, "移到面板上不收")
        h.panel(false, d); #expect(await ComposerStand.until(shut)); h.closed()
        h.key(true, d); #expect(await ComposerStand.until(open)); #expect(h.pin() && !h.pin()); h.key(false, d); await wait(0.6); #expect(d.panel == .emoji)
        d.panel = .attach; h.key(true, d); await wait(0.5); #expect(d.panel == .attach, "别的面板开着不抢")
    }
}

@MainActor @Suite(.serialized) struct 打冒号联想表情 {
    private func q(_ s: String) -> String? { EmojiQuery.find(in: s, caret: (s as NSString).length)?.keyword }
    @Test func 哪些算() {
        #expect(q(":笑") == "笑" && q("好的 :roc") == "roc" && q("第一行\n：开心") == "开心" && q(":100") == "100" && q(":thumbs_up") == "thumbs_up")
        for no in ["12:30", "https://a", "注意：开心", ":", "a:b", ": 笑", ":3", ":)", ":D", ":-", "：", "没有"] where no != ":-" { #expect(q(no) == nil, "\(no)") }
        #expect(q(":" + String(repeating: "字", count: 20)) != nil && q(":" + String(repeating: "字", count: 21)) == nil, "最多往回看 20 个字")
        #expect(EmojiQuery.find(in: "😀 :笑x", caret: 5) == EmojiQuery(range: NSRange(location: 3, length: 2), keyword: "笑"), "光标在中间，按 UTF-16 算")
        #expect(EmojiQuery.step(0, -1, count: 3) == 0 && EmojiQuery.step(1, 1, count: 3) == 2 && EmojiQuery.step(2, 1, count: 3) == 2)
    }
    private func send(_ sel: Selector, _ s: ComposerStand) -> Bool { s.text.delegate!.textView!(s.text, doCommandBy: sel) }
    @Test func 键盘选一个_换进正文_记进常用() async {
        let app = await ComposerStand.ready(), s = ComposerStand(app); await s.rest(); let id = s.chat
        s.type("冲 :火箭"); await s.rest()
        #expect(send(#selector(NSResponder.insertNewline(_:)), s), "回车是选它，不是发出去"); await s.rest()
        #expect(app.store.drafts[id] == "冲 🚀" && app.local.data.recentEmoji.first == "🚀")
        #expect(app.store.conversations[id]!.outgoing.isEmpty)
        // 左右键换一个；没有联想时左右键照旧移光标
        let list = EmojiQuery.options("笑"); s.type(" :笑"); await s.rest()
        #expect(send(#selector(NSResponder.moveRight(_:)), s)); await s.rest(); #expect(send(#selector(NSResponder.insertTab(_:)), s)); await s.rest()
        #expect(app.store.drafts[id] == "冲 🚀 " + list[1]); #expect(!send(#selector(NSResponder.moveLeft(_:)), s))
    }
    @Test func Esc收掉_接着打不再冒出来_拼字时不联想() async {
        let app = await ComposerStand.ready(), s = ComposerStand(app); await s.rest(); let id = s.chat
        s.type(":笑"); await s.rest(); #expect(send(#selector(NSResponder.cancelOperation(_:)), s)); await s.rest()
        s.type("哭"); await s.rest(); #expect(!send(#selector(NSResponder.moveRight(_:)), s), "同一个冒号，收了就不再出")
        s.write(""); await s.rest(); s.type(":"); s.mark("xiao"); await s.rest()
        #expect(!send(#selector(NSResponder.moveRight(_:)), s) && s.text.hasMarkedText()); s.type("笑"); await s.rest()
        #expect(send(#selector(NSResponder.moveRight(_:)), s) && app.store.drafts[id] == ":笑")
    }
}

@MainActor @Suite(.serialized) struct 表情面板 {
    private func find(_ v: NSView) -> NSScrollView? { v as? NSScrollView ?? v.subviews.lazy.compactMap(find).first }
    @Test func 长出来以后停在最上面_点分类就到那一类() async {
        let app = await ComposerStand.ready()
        let v = NSHostingView(rootView: EmojiPicker(onPick: { _ in }).frame(width: 350, height: 500).environment(app)); v.sizingOptions = []
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 350, height: 500), styleMask: .borderless, backing: .buffered, defer: false); w.isReleasedWhenClosed = false; w.contentView = v
        func wait(_ s: Double) async { for _ in 0..<Int(s / 0.015) { v.layoutSubtreeIfNeeded(); try? await Task.sleep(for: .milliseconds(15)) } }
        await wait(1.2)
        let s = find(v)!
        #expect(await ComposerStand.until({ abs(s.contentView.bounds.minY) < 0.01 }) { v.layoutSubtreeIfNeeded() }, "\(s.contentView.bounds)")
        func hook(_ v: NSView) -> EmojiScrollHook.Hook? { v as? EmojiScrollHook.Hook ?? v.subviews.lazy.compactMap(hook).first }
        let go = { hook(v)!.owner!.go($0) }
        Motion.forced = true; defer { Motion.forced = nil }
        go("thing"); await wait(0.4)
        let thing = s.contentView.bounds.minY; #expect(thing > 1000)
        go("flag"); await wait(0.4); #expect(s.contentView.bounds.minY > thing, "国旗在活动后面")
        go("recent"); await wait(0.4); #expect(abs(s.contentView.bounds.minY) < 1)
        // 滚到哪一类哪一类亮；带动画的那条路也到得了
        Motion.forced = false; go("thing"); #expect(await ComposerStand.until({ abs(s.contentView.bounds.minY - thing) < 1 }) { v.layoutSubtreeIfNeeded() })
        let order = ["a", "b", "c"], tops: [String: CGFloat] = ["a": 0, "b": 300, "c": 900]
        #expect(EmojiScroll.current(0, order, tops) == "a" && EmojiScroll.current(250, order, tops) == "a" && EmojiScroll.current(270, order, tops) == "b" && EmojiScroll.current(5000, order, tops) == "c" && EmojiScroll.current(-20, order, tops) == "a")
    }
}
