import AppKit
import SwiftUI
import Testing
import ChatCore
@testable import AveChatUI

@Suite struct 输入区高度的算法 {
    @Test func 最高到聊天区的一半() {
        // 连同上下留的边正好一半；窗口变高变矮跟着变
        for pane: CGFloat in [560, 780, 1001, 1400] {
            let whole = ComposerGrow.limit(pane: pane) + ComposerGrow.top + ComposerGrow.bottom
            #expect(whole <= pane / 2 && whole > pane / 2 - 1, "\(pane)")
        }
        #expect(ComposerGrow.limit(pane: 10) == 0)
    }
    @Test func 字多高框多高_到顶就停() {
        #expect(ComposerGrow.field(content: 24, given: 300) == 24 && ComposerGrow.field(content: 108, given: 300) == 108)
        #expect(ComposerGrow.field(content: 300, given: 300) == 300)
        // 停住时是整行，而且不超过给的地方
        for given: CGFloat in stride(from: 80, to: 500, by: 7) {
            let h = ComposerGrow.field(content: 2000, given: given)
            #expect(h <= given && h > given - ComposerGrow.line && (h - ComposerGrow.inset).truncatingRemainder(dividingBy: ComposerGrow.line) == 0, "\(given)")
        }
        // 地方再小也看得到三行；本来就只有一行的不撑高
        #expect(ComposerGrow.field(content: 2000, given: 10) == ComposerGrow.leastField && ComposerGrow.leastField >= ComposerGrow.line * 3)
        #expect(ComposerGrow.field(content: 24, given: 10) == 24)
        // 玻璃分组拿算好的高度再问一遍，差一点点小数不能少一行
        for n in 2...30 { let h = CGFloat(n) * ComposerGrow.line + 6; #expect(ComposerGrow.field(content: h, given: h - 0.001) == h && ComposerGrow.field(content: 2000, given: h - 3 - 0.001) == max(ComposerGrow.leastField, h - 3), "\(n)") }
        #expect(ComposerGrow.field(content: 500, given: nil) == 500 && ComposerGrow.field(content: 500, given: .infinity) == 500)
    }
    @Test func 面板放得进窗口() {
        // 最矮的窗口、输入区顶到一半时，上面还剩两百多点：面板矮一点，照样能用
        let bar = ComposerGrow.limit(pane: 560), room = ComposerGrow.room(pane: 560, bar: bar)
        #expect(room > 240 && room + bar + ComposerGrow.bottom + ComposerGrow.gap <= 560)
        #expect(ComposerGrow.room(pane: 100, bar: 200) == 0)
    }
}

/// 把真的输入区摆进一个不显示的窗口里量。演示数据，不联网
@MainActor @Suite(.serialized) struct 输入框跟着内容长高 {
    private struct Host: View {
        let app: AppModel; let group: ChatGroup
        var body: some View {
            let draft = ComposerMemory.draft(group.id, store: app.store)
            // 和聊天区一样：面板开关带一小段动画
            PaneBottom { ComposerBar(group: group, draft: draft) }.id(group.id)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).animation(.easeOut(duration: 0.14), value: draft.panel).environment(app).environment(\.imageLoader, app.loader)
        }
    }
    @MainActor private final class Stage {
        let app: AppModel, window: NSWindow, view: NSHostingView<Host>
        init(_ app: AppModel, _ size: NSSize = NSSize(width: 700, height: 780)) {
            self.app = app
            view = NSHostingView(rootView: Host(app: app, group: app.store.group(app.store.selected)!)); view.sizingOptions = []
            window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.contentView = view
        }
        /// 等界面把改动画完
        func settle() async { for _ in 0..<4 { view.layoutSubtreeIfNeeded(); try? await Task.sleep(for: .milliseconds(15)) }; view.layoutSubtreeIfNeeded() }
        /// 等到变成这样为止，最多两秒：机器忙时一张图要几十毫秒才摆上来，写死等多久会偶尔等不到
        func settle(until ok: () -> Bool) async { for _ in 0..<33 { await settle(); if ok() { return } } }
        func resize(_ h: CGFloat) async { window.setContentSize(NSSize(width: 700, height: h)); await settle() }
        var text: ComposerTextView {
            func find(_ v: NSView) -> ComposerTextView? { v as? ComposerTextView ?? v.subviews.lazy.compactMap(find).first }
            return find(view)!
        }
        var box: CGFloat { text.enclosingScrollView!.frame.height }
        /// 框里往下滚了多少。不看 visibleRect：外框还在慢慢变高变矮时，它连外框没长到的那一截也算进去
        var scrolled: CGFloat { text.enclosingScrollView!.contentView.bounds.minY }
        /// 光标那一行在不在框里
        var caretShown: Bool {
            let t = text, r = t.layoutManager!.boundingRect(forGlyphRange: t.layoutManager!.glyphRange(forCharacterRange: NSRange(location: max(0, t.selectedRange().location - 1), length: 1), actualCharacterRange: nil), in: t.textContainer!).offsetBy(dx: 0, dy: t.textContainerOrigin.y)
            let seen = t.enclosingScrollView!.contentView.bounds   // 不看 visibleRect，原因同 scrolled
            return r.minY >= seen.minY - 1 && r.maxY <= seen.maxY + 1
        }
        func write(_ s: String) { app.store.drafts[app.store.selected!] = s }
        func type(_ s: String) { text.insertText(s, replacementRange: NSRange(location: NSNotFound, length: 0)) }
    }
    private func ready() async -> AppModel {
        setenv("AVE_CHAT_DO", "wait:0", 1); setenv("AVE_CHAT_LIVE", "0", 1)
        let app = AppModel(); #expect(app.demo && app.probing)
        await app.store.start(); app.store.stop()
        return app
    }
    private func lines(_ n: Int) -> String { (1...n).map { "第 \($0) 行" }.joined(separator: "\n") }

    @Test func 跟着行数长_到一半停住_删掉缩回() async {
        let s = Stage(await ready()); await s.settle()
        let one = s.box
        #expect(one == ComposerField.minHeight)
        s.write(lines(5)); await s.settle(); #expect(s.box == 5 * ComposerGrow.line + 6)
        s.write(lines(120)); await s.settle()
        let top = s.box
        #expect(top <= ComposerGrow.limit(pane: 780) && top > ComposerGrow.limit(pane: 780) - 40)
        // 超出的在框里滚：文字比框高，光标在最后，看得见最后一行
        #expect(s.text.frame.height > top * 3); #expect(s.caretShown)
        s.write(lines(3)); await s.settle(); #expect(s.box == 3 * ComposerGrow.line + 6); #expect(s.scrolled == 0)
        s.write(""); await s.settle(); #expect(s.box == one)
    }
    @Test func 上限跟着窗口走() async {
        let s = Stage(await ready()); s.write(lines(120)); await s.settle()
        var last: CGFloat = 0
        for h: CGFloat in [560, 780, 1000] {
            await s.resize(h)
            #expect(s.box > last && s.box <= ComposerGrow.limit(pane: h), "\(h)"); #expect(s.caretShown, "\(h)")
            last = s.box
        }
        await s.resize(560); #expect(s.box < last && s.caretShown)
    }
    @Test func 引用和待发图算在一半里() async {
        let app = await ready(), s = Stage(app), id = app.store.selected!
        s.write(lines(120)); await s.settle()
        let alone = s.box
        let m = app.store.conversations[id]!.messages.last { !$0.recalled && !$0.isTip }!
        app.reply(to: m, in: id); await s.settle { s.box < alone }
        let quoted = s.box
        #expect(quoted < alone)
        ComposerMemory.draft(id, store: app.store).images = [PendingImage.make(ProbeArt.png(seed: 1), name: "示例图")!]; await s.settle { s.box < quoted }
        #expect(s.box < quoted && s.box >= ComposerGrow.leastField)
        await s.resize(560); #expect(s.box >= ComposerGrow.leastField); #expect(s.caretShown)
    }
    @Test func 粘贴一大段后看得见最后一行() async {
        let s = Stage(await ready()); await s.settle()
        s.type(lines(80)); await s.settle()
        #expect(s.box > 300 && s.caretShown)
        // 写得下的时候停在最上面，第一行不会被顶出去
        s.write(""); await s.settle(); s.type(lines(6)); await s.settle()
        #expect(s.box == 6 * ComposerGrow.line + 6 && s.scrolled == 0)
    }
    @Test func 换到草稿很长的群第一次排版就对() async {
        let app = await ready(); let long = app.store.selected!, other = app.store.groups.first { $0.id != long }!
        app.store.drafts[long] = lines(40)
        // 新建一个：只排一次版，不等后面任何一拍
        let s = Stage(app); s.view.layoutSubtreeIfNeeded()
        let first = s.box
        #expect(first > 300 && s.caretShown)
        await s.settle(); #expect(s.box == first)
        s.view.rootView = Host(app: app, group: other); await s.settle(); #expect(s.box == ComposerField.minHeight)
        s.view.rootView = Host(app: app, group: app.store.group(long)!); s.view.layoutSubtreeIfNeeded(); #expect(s.box == first)
    }
    @Test func 拼字期间照样长高而且不打断() async {
        let app = await ready(), s = Stage(app); s.write("开头"); await s.settle()
        let pinyin = String(repeating: "ni hao ", count: 60)
        for n in [70, 200, 420] {
            let part = String(pinyin.prefix(n))
            s.text.setMarkedText(part, selectedRange: NSRange(location: n, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0)); await s.settle()
            #expect(s.text.hasMarkedText(), "\(n)"); #expect(app.store.drafts[app.store.selected!] == "开头", "拼到一半的不进草稿")
        }
        let tall = s.box
        #expect(tall > ComposerField.minHeight * 2)
        // 拼短了就缩回去；选好字才进草稿
        s.text.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0)); await s.settle()
        #expect(s.box == ComposerField.minHeight && s.text.hasMarkedText())
        s.type("你"); await s.settle(); #expect(app.store.drafts[app.store.selected!] == "开头你")
    }
    @Test func 选中一段拼字又取消_删掉的字不会自己回来() async {
        let app = await ready(), s = Stage(app), id = app.store.selected!
        func mark(_ p: String) { s.text.setMarkedText(p, selectedRange: NSRange(location: (p as NSString).length, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0)) }
        s.write("第一段，第二段"); await s.settle()
        s.text.setSelectedRange(NSRange(location: 0, length: 4)); mark("ni"); await s.settle()
        #expect(s.text.string == "ni第二段" && app.store.drafts[id] == "第一段，第二段", "拼到一半不进草稿")
        mark(""); await s.settle()
        #expect(s.text.string == "第二段" && app.store.drafts[id] == "第二段"); #expect(s.text.selectedRange() == NSRange(location: 0, length: 0), "光标留在原处")
        // 不选字、直接结束拼字（点了别处）：拼音留在框里，草稿也要跟上
        mark("hao"); await s.settle(); s.text.unmarkText(); await s.settle()
        #expect(!s.text.hasMarkedText() && s.text.string == "hao第二段" && app.store.drafts[id] == "hao第二段")
        #expect(s.text.selectedRange().location == 3)
    }
    @Test func 很高的时候切换深浅色_草稿高度光标都不变() async {
        let app = await ready(), s = Stage(app), id = app.store.selected!; s.window.appearance = NSAppearance(named: .aqua); s.write(lines(8)); await s.settle()
        let tall = s.box
        app.ui.composerHeight = tall + 34   // 平时由聊天区量好写进来：框自己上下各 8，外面上 6 下 12
        let old = s.text; old.setSelectedRange(NSRange(location: 3, length: 0)); s.window.makeFirstResponder(nil); await s.settle()
        s.window.appearance = NSAppearance(named: .darkAqua); await s.settle()
        if GlassLook.native { #expect(s.text !== old, "确实重建了") }
        #expect(s.box == tall && s.text.string == lines(8) && app.store.drafts[id] == lines(8))
        #expect(s.text.selectedRange() == NSRange(location: 3, length: 0), "光标留在原处")
        #expect(s.window.firstResponder !== s.text, "原来没焦点就不去抢")
        // 重建以后照样能写，写在光标那里
        s.type("好"); await s.settle()
        var want = lines(8); want.insert("好", at: want.index(want.startIndex, offsetBy: 3)); #expect(app.store.drafts[id] == want)
        // 选着一段、焦点在框里时切换：选中的那段和焦点都还在
        s.window.makeFirstResponder(s.text); s.text.setSelectedRange(NSRange(location: 2, length: 4)); let mid = s.text
        s.window.appearance = NSAppearance(named: .aqua); await s.settle()
        if GlassLook.native { #expect(s.text !== mid) }
        #expect(s.text.selectedRange() == NSRange(location: 2, length: 4)); #expect(s.window.firstResponder === s.text, "原来有焦点，重建后还给它")
    }
    @Test func 拼字拼到一半切换深浅色_拼完再换玻璃() async {
        let app = await ready(), s = Stage(app), id = app.store.selected!; s.window.appearance = NSAppearance(named: .aqua); s.write(lines(8)); await s.settle()
        app.ui.composerHeight = s.box + 34
        let old = s.text; s.window.makeFirstResponder(old); old.setSelectedRange(NSRange(location: 3, length: 0))
        old.setMarkedText("hao", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0)); await s.settle()
        s.window.appearance = NSAppearance(named: .darkAqua); await s.settle()
        #expect(s.text === old && old.hasMarkedText(), "拼到一半不打断")
        s.type("好"); await s.settle()
        var want = lines(8); want.insert("好", at: want.index(want.startIndex, offsetBy: 3))
        #expect(s.text.string == want && app.store.drafts[id] == want)
        if GlassLook.native { #expect(s.text !== old, "拼完补上那次重建") }
        #expect(s.text.selectedRange() == NSRange(location: 4, length: 0) && s.window.firstResponder === s.text)
    }
    @Test func 点一条长话术_框一下到位_不跟着面板慢慢长() async {
        let app = await ready(), s = Stage(app), draft = ComposerMemory.draft(app.store.selected!, store: app.store); await s.settle()
        draft.panel = .quick; await s.settle(); #expect(s.box == ComposerField.minHeight)
        // 和点话术一样：收起面板、插字在同一下里
        draft.panel = nil; s.type(lines(8)); s.view.layoutSubtreeIfNeeded()
        #expect(s.box == 8 * ComposerGrow.line + 6 && s.scrolled == 0)
    }
}
