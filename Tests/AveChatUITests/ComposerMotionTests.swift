import AppKit
import SwiftUI
import Testing
import ChatCore
@testable import AveChatUI

/// 把真的聊天区（或只是输入区）摆进一个不显示的窗口里。演示数据，不联网。这个文件和旁边几个输入区的新测试共用
@MainActor final class ComposerStand {
    struct Host: View {
        let app: AppModel, whole: Bool
        var body: some View {
            let group = app.store.group(app.store.selected)!
            Group {
                if whole { ConversationPane(group: group) }
                else { PaneBottom { ComposerBar(group: group, draft: ComposerMemory.draft(group.id, store: app.store)) }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom) }
            }.id(group.id).environment(app).environment(\.imageLoader, app.loader)
        }
    }
    let app: AppModel, window: NSWindow, view: NSHostingView<Host>
    init(_ app: AppModel, whole: Bool = false, size: NSSize = NSSize(width: 700, height: 780)) {
        self.app = app
        view = NSHostingView(rootView: Host(app: app, whole: whole)); view.sizingOptions = []
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = view
    }
    static func ready() async -> AppModel {
        setenv("AVE_CHAT_DO", "wait:0", 1); setenv("AVE_CHAT_LIVE", "0", 1)
        let app = AppModel(); #expect(app.demo && app.probing)
        await app.store.start(); app.store.stop()
        return app
    }
    var chat: String { app.store.selected! }
    var draft: ComposerDraft { ComposerMemory.draft(chat, store: app.store) }
    func layout() { view.layoutSubtreeIfNeeded() }
    /// 等动画走完。先走几拍，再等外框和里面的字一样大
    func rest() async {
        for _ in 0..<6 { layout(); try? await Task.sleep(for: .milliseconds(15)) }
        for _ in 0..<80 where abs(outer - inner) > 0.01 || abs(box.frame.width - box.scroll.frame.width) > 0.01 { try? await Task.sleep(for: .milliseconds(15)); layout() }
        try? await Task.sleep(for: .milliseconds(60)); layout()
    }
    func find<V: NSView>(_ t: V.Type, _ v: NSView? = nil) -> V? { let v = v ?? view; return v as? V ?? v.subviews.lazy.compactMap { self.find(t, $0) }.first }
    var text: ComposerTextView { find(ComposerTextView.self)! }
    var box: ComposerBox { find(ComposerBox.self)! }
    /// 画面上外框里留给字的地方现在多高；字自己已经排成多高
    var outer: CGFloat { box.frame.height }
    var inner: CGFloat { box.scroll.frame.height }
    func write(_ s: String) { app.store.drafts[chat] = s }
    func type(_ s: String) { text.insertText(s, replacementRange: NSRange(location: NSNotFound, length: 0)) }
    func mark(_ s: String) { text.setMarkedText(s, selectedRange: NSRange(location: (s as NSString).length, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0)) }
    static func lines(_ n: Int) -> String { (1...n).map { "第 \($0) 行" }.joined(separator: "\n") }
    /// 一段时间里每隔几毫秒记一次。跑全部测试时几百条挤在一个主线程上，光看时间会一次都轮不到：次数也要够
    func watch(_ seconds: Double, _ each: () -> Void) async {
        let end = Date().addingTimeInterval(seconds); var n = 0
        while Date() < end || n < 30 { each(); n += 1; try? await Task.sleep(for: .milliseconds(5)); layout() }
        each()
    }
    /// 等到成立为止，最多十秒。成立了就马上往下走
    @discardableResult static func until(_ ok: () -> Bool, _ each: () -> Void = {}) async -> Bool {
        let end = Date().addingTimeInterval(10)
        while !ok() { if Date() > end { return false }; each(); try? await Task.sleep(for: .milliseconds(5)) }
        return true
    }
}

@MainActor @Suite(.serialized) struct 输入框变高变矮的动画 {
    private func height(_ n: Int) -> CGFloat { CGFloat(n) * ComposerGrow.line + 6 }

    @Test func 字一下排好_外框零点二秒里长到() async {
        defer { Motion.forced = nil }
        let s = ComposerStand(await ComposerStand.ready()); await s.rest()
        s.write("一"); await s.rest()
        let from = s.outer; #expect(from == ComposerField.minHeight)
        s.type("\n二\n三\n四"); s.layout()
        #expect(s.inner == height(4), "字当场排成最终的样子")
        // 主线程被别的测试占着时中间几帧会漏掉：多试几回，有一回看得见中间的样子、也按时到就算
        var smooth = false
        for turn in 0..<12 where !smooth {
            // 「减弱动态效果」的开关是全局的，别的用例等着的时候可能正开着它：每一回开始前定成关
            if turn > 0 { s.text.selectAll(nil); s.type("一"); await s.rest(); Motion.forced = false; s.type("\n二\n三\n四"); s.layout() }
            let start = Date(); var seen: [CGFloat] = [s.outer]
            let there = await ComposerStand.until({ s.outer == height(4) }) { s.layout(); seen.append(s.outer); #expect(s.inner == height(4)) }; #expect(there)
            #expect(zip(seen, seen.dropFirst()).allSatisfy { $0 <= $1 + 0.01 }, "一路往上，不来回")
            smooth = seen[0] < height(4) && Set(seen).count > 3 && Date().timeIntervalSince(start) < 0.5
        }
        #expect(smooth, "真的在动，不是一下跳过去")
        // 变矮也一样
        var slow = false
        for turn in 0..<12 where !slow {
            if turn > 0 { s.type("\n二\n三\n四"); await s.rest() }
            Motion.forced = false
            s.text.selectAll(nil); s.type("一"); s.layout(); #expect(s.inner == ComposerField.minHeight); slow = s.outer > ComposerField.minHeight
            await s.rest(); #expect(s.outer == ComposerField.minHeight)
        }
        #expect(slow)
    }
    @Test func 连着换行_从画面上现在的高度接着长() async {
        let s = ComposerStand(await ComposerStand.ready()); await s.rest(); s.write("一"); await s.rest()
        var smooth = false
        for turn in 0..<12 where !smooth {
            if turn > 0 { s.text.selectAll(nil); s.type("一"); await s.rest() }
            var seen: [CGFloat] = []
            for _ in 0..<4 { s.type("\n"); s.layout(); let end = Date().addingTimeInterval(0.05); while Date() < end { seen.append(s.outer); try? await Task.sleep(for: .milliseconds(5)) } }
            #expect(await ComposerStand.until({ s.outer == height(5) }) { s.layout(); seen.append(s.outer) })
            #expect(zip(seen, seen.dropFirst()).allSatisfy { $0 <= $1 + 0.01 }, "打断时不往回跳")
            // 相邻两次之间不该有大的跳：每一步都是接着走的。机器忙时会漏几帧，多试几回
            smooth = zip(seen, seen.dropFirst()).allSatisfy { $1 - $0 < ComposerGrow.line * 2.5 }
        }
        #expect(smooth)
    }
    @Test func 拼字拼长了也是同一套() async {
        let s = ComposerStand(await ComposerStand.ready()); s.write("开头"); await s.rest()
        var slow = false
        for turn in 0..<12 where !slow {
            if turn > 0 { s.mark("ni"); await s.rest() }
            s.mark(String(repeating: "ni hao ", count: 40)); s.layout()
            #expect(s.text.hasMarkedText() && s.inner > ComposerField.minHeight); slow = s.outer < s.inner
            await s.rest(); #expect(s.outer == s.inner && s.text.hasMarkedText())
        }
        #expect(slow)
    }
    @Test func 往外报的高度只有最终值() async {
        let app = await ComposerStand.ready(), s = ComposerStand(app, whole: true); await s.rest()
        s.write("一"); await s.rest()
        let one = app.ui.composerHeight; #expect(one == ComposerBar.side + ComposerGrow.top + ComposerGrow.bottom)
        var told: [CGFloat] = [one]
        s.type("\n二\n三")
        await s.watch(0.5) { if told.last != app.ui.composerHeight { told.append(app.ui.composerHeight) } }
        #expect(told == [one, one + ComposerGrow.line * 3 + 6 - ComposerField.minHeight], "\(told)：半路上的高度报出去的话，消息列表每一帧都要重排")
    }
    @Test func 减弱动态效果时一下到位() async {
        let app = await ComposerStand.ready(), s = ComposerStand(app); s.write("一"); await s.rest()
        Motion.forced = true; #expect(ComposerMotion.height == nil && ComposerMotion.width == nil)
        s.type("\n二\n三"); s.layout(); let at = s.outer; Motion.forced = nil
        #expect(at == height(3))
    }
}

@MainActor @Suite(.serialized) struct 发送键在框里 {
    @Test func 打第一个字_框变宽_字的宽度不再变() async {
        let s = ComposerStand(await ComposerStand.ready()); await s.rest()
        let empty = s.box.frame.width
        s.type("你"); s.layout()
        let first = s.inner, wide = s.box.scroll.frame.width
        #expect(wide == empty + TuckKey.size + 2, "话术按钮让出来的地方归了字")
        var slow = s.box.frame.width < wide; #expect(first == ComposerField.minHeight)
        let there = await ComposerStand.until({ s.box.frame.width == wide }) { s.layout(); #expect(s.box.scroll.frame.width == wide) }; #expect(there)
        s.type("好"); s.layout(); #expect(s.box.scroll.frame.width == wide && s.box.frame.width == wide, "第二个字起什么都不动")
        s.write(""); await s.rest(); #expect(s.box.frame.width == empty)
        for _ in 0..<12 where !slow { s.type("你"); s.layout(); slow = s.box.frame.width < wide; await s.rest(); s.write(""); await s.rest() }
        #expect(slow, "外框慢慢变宽")
    }
    @Test func 拼字拼到一半不变宽_选好字才变() async {
        let s = ComposerStand(await ComposerStand.ready()); await s.rest()
        let empty = s.box.frame.width
        s.mark("ni"); await s.rest(); #expect(s.box.frame.width == empty && s.text.hasMarkedText())
        s.mark("ni hao"); await s.rest(); #expect(s.box.frame.width == empty)
        s.type("你好"); await s.rest(); #expect(s.box.frame.width > empty)
    }
    @Test func 光有空格和回车时没有发送键() async {
        // 只看尺寸：发送键占的地方由 on 决定，字的宽度两种情况一样，打出第一个真的字时不会重新折行
        let s = ComposerStand(await ComposerStand.ready()); await s.rest()
        s.write("  "); await s.rest(); let blank = s.box.frame.width
        s.write("  字"); s.layout(); #expect(s.box.scroll.frame.width == blank)
    }
    @Test func 只有图也能发_大小照参数() {
        #expect(SendKey.size == CGSize(width: 40, height: 32) && SendKey.inset == 4 && SendKey.gain == 48)
        #expect(SendKey(on: true, ready: true, tip: "a") {} == SendKey(on: true, ready: true, tip: "a") {})
        #expect(SendKey(on: true, ready: true, tip: "a") {} != SendKey(on: true, ready: false, tip: "a") {})
    }
}

@MainActor @Suite(.serialized) struct 引用条 {
    private func message(_ seq: Int, _ pieces: [Piece], recalled: Bool = false) -> ChatMessage {
        var m = ChatMessage(try! JSONValue(data: Data(#"{"msg_seq":\#(seq),"sender_user_id":"a","sender_nickname":"甲","sent_at":1,"body":[]}"#.utf8))); m.pieces = pieces; m.recalled = recalled; return m
    }
    private func quote(_ seq: Int, recalled: Bool = false) -> Quote { var q = Quote(seq: seq, name: "甲", summary: "[图片]"); q.recalled = recalled; return q }

    @Test func 引用的是图就带小图_没有或撤回了就不带() {
        let list = [message(1, [.text("字")]), message(2, [.image(thumb: "s", full: "b", width: 1, height: 1)]), message(3, [.image(thumb: "", full: "b", width: 1, height: 1)]),
                    message(4, [.video(cover: "c", url: "v", width: 1, height: 1, seconds: 3)]), message(5, [.image(thumb: "s", full: "b", width: 1, height: 1)], recalled: true)]
        #expect(QuoteBar.picture(quote(1), in: list) == nil && QuoteBar.picture(quote(2), in: list) == "s" && QuoteBar.picture(quote(3), in: list) == "b" && QuoteBar.picture(quote(4), in: list) == "c")
        #expect(QuoteBar.picture(quote(5), in: list) == nil && QuoteBar.picture(quote(2, recalled: true), in: list) == nil && QuoteBar.picture(quote(9), in: list) == nil)
    }
    @Test func 出来收回各报一次高度_换一条不变高() async {
        let app = await ComposerStand.ready(), s = ComposerStand(app, whole: true); await s.rest()
        let one = app.ui.composerHeight, list = app.store.conversations[s.chat]!.messages.filter { !$0.recalled && !$0.isTip }
        var told = [one]
        func watch() async { await s.watch(0.4) { if told.last != app.ui.composerHeight { told.append(app.ui.composerHeight) } } }
        app.reply(to: list[list.count - 1], in: s.chat); await watch()
        #expect(told.count == 2 && told[1] > one, "\(told)")
        app.reply(to: list[list.count - 2], in: s.chat); await watch(); #expect(told.count == 2, "只换里面两行字")
        s.app.store.quotes[s.chat] = nil; await watch(); #expect(told.count == 3 && told[2] == one)
    }
}

@MainActor @Suite struct 草稿里艾特的人 {
    @Test func 名单跟着草稿一起存_读回来还认得() async {
        let app = await ComposerStand.ready(), id = app.store.selected!, d = ComposerMemory.draft(id, store: app.store)
        d.mentions.add(name: "小周", id: "u1"); d.mentions.addAll()
        #expect(app.store.draftMentions[id] == .init(picks: [.init(name: "小周", id: "u1")], all: true))
        #expect(MentionBook(d.mentions.saved) == d.mentions)
        // 重启：数据层是新的，从本机读回来的名单直接能用
        let other = app.store.groups.first { $0.id != id }!.id
        app.store.draftMentions[other] = .init(picks: [.init(name: "小林", id: "u2")])
        #expect(ComposerMemory.draft(other, store: app.store).mentions.resolve("@小林 在吗").ids == ["u2"])
        d.mentions = MentionBook(); #expect(app.store.draftMentions[id]?.isEmpty == true)
    }
}
