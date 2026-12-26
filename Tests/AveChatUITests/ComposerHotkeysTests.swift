import AppKit
import Testing
import ChatCore
@testable import AveChatUI

@MainActor @Suite(.serialized) struct 输入区的快捷键 {
    @Test func 往上一条条挑_往下过了最新的就不引用() {
        let all = [3, 5, 9]
        #expect(ReplyPick.step(from: nil, up: true, in: all) == .quote(9) && ReplyPick.step(from: 9, up: true, in: all) == .quote(5) && ReplyPick.step(from: 3, up: true, in: all) == .stay)
        #expect(ReplyPick.step(from: 3, up: false, in: all) == .quote(5) && ReplyPick.step(from: 9, up: false, in: all) == .clear && ReplyPick.step(from: nil, up: false, in: all) == .stay)
        // 引用的那条后来被撤回、删掉了，照序号接着走
        #expect(ReplyPick.step(from: 7, up: true, in: all) == .quote(5) && ReplyPick.step(from: 7, up: false, in: all) == .quote(9))
        #expect(ReplyPick.step(from: nil, up: true, in: []) == .stay)
    }
    @Test func 哪些能回复() {
        func m(_ seq: Int, _ p: [Piece], recalled: Bool = false) -> ChatMessage { var x = ChatMessage(try! JSONValue(data: Data(#"{"msg_seq":\#(seq),"body":[]}"#.utf8))); x.pieces = p; x.recalled = recalled; return x }
        #expect(ReplyPick.list([m(1, [.text("a")]), m(2, [.tip("谁进群了")]), m(3, [], recalled: true), m(4, [.text("b")]), m(5, [.text("c")])], hidden: [4]) == [1, 5])
    }
    @Test func 什么时候接手() {
        typealias K = ComposerHotkeys
        let empty = K.Focus(empty: true), full = K.Focus(empty: false), tall = K.Focus(empty: false, scrolls: true)
        #expect(K.decide(code: 126, flags: .command, focus: empty) == .reply(up: true) && K.decide(code: 125, flags: [.command, .numericPad, .function], focus: .none) == .reply(up: false))
        #expect(K.decide(code: 126, flags: .command, focus: full) == nil, "有字时 ⌘↑ 是把光标送到开头"); #expect(K.decide(code: 126, flags: .command, focus: .other) == nil)
        #expect(K.decide(code: 126, flags: [], focus: empty) == nil, "单按上下键是换会话"); #expect(K.decide(code: 126, flags: [.command, .shift], focus: empty) == nil)
        #expect(K.decide(code: 116, flags: .function, focus: full) == .page(-1) && K.decide(code: 121, flags: [], focus: .none) == .page(1))
        #expect(K.decide(code: 116, flags: [], focus: tall) == nil, "草稿比框还高：翻的是草稿"); #expect(K.decide(code: 116, flags: [], focus: .other) == nil)
        #expect(K.decide(code: 48, flags: [], focus: .none) == .focus && K.decide(code: 48, flags: [], focus: empty) == nil && K.decide(code: 48, flags: [], focus: .other) == nil && K.decide(code: 48, flags: .shift, focus: .none) == nil)
    }
    private func press(_ code: UInt16, _ flags: NSEvent.ModifierFlags = [], _ s: ComposerStand) -> Bool {
        let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: s.window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
        return ComposerHotkeys.handle(e, s.app, chat: s.chat)
    }
    @Test func 真的窗口里走一遍() async {
        let app = await ComposerStand.ready(), s = ComposerStand(app); await s.rest(); let id = s.chat
        let can = ReplyPick.list(app.store.conversations[id]!.messages, hidden: [])
        // 无边框的测试窗口当不了主窗口，按键不归它：这里直接做动作，窗口那一道单独看
        #expect(!press(126, .command, s) || s.window.canBecomeMain)
        ComposerHotkeys.run(.reply(up: true), app, chat: id); #expect(app.store.quotes[id]?.seq == can.last)
        for _ in 0..<100 where app.ui.jump == nil { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(app.ui.jump.map { $0.chat == id && $0.seq == RowGroups.shared.shown(can.last!, chat: id, app: app) } == true, "列表跟着跳过去")
        ComposerHotkeys.run(.reply(up: true), app, chat: id); #expect(app.store.quotes[id]?.seq == can.dropLast().last)
        ComposerHotkeys.run(.reply(up: false), app, chat: id); ComposerHotkeys.run(.reply(up: false), app, chat: id); #expect(app.store.quotes[id] == nil)
        // 在本机删掉的跳过
        app.local.data.hiddenMessages[id] = [can.last!]; ComposerHotkeys.run(.reply(up: true), app, chat: id); #expect(app.store.quotes[id]?.seq == can.dropLast().last)
        var pages: [Int] = []
        let o = NotificationCenter.default.addObserver(forName: .chatPage, object: nil, queue: nil) { n in MainActor.assumeIsolated { pages.append(n.object as? Int ?? 0) } }
        ComposerHotkeys.run(.page(-1), app, chat: id); ComposerHotkeys.run(.page(1), app, chat: id); NotificationCenter.default.removeObserver(o); #expect(pages == [-1, 1])
        let tick = app.ui.focusTick; ComposerHotkeys.run(.focus, app, chat: id); #expect(app.ui.focusTick == tick + 1)
        #expect(ComposerHotkeys.Focus(s.text) == .field(empty: true, scrolls: false) && ComposerHotkeys.Focus(NSTextField()) == .other && ComposerHotkeys.Focus(s.view) == .none)
        // 拼音拼到一半：翻页、⌘↑、Tab 都归输入法（翻候选词）
        s.text.setMarkedText("shi", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        for (c, f) in [(116, .function), (121, .function), (126, .command), (125, .command), (48, [])] as [(UInt16, NSEvent.ModifierFlags)] { #expect(ComposerHotkeys.decide(code: c, flags: f, focus: .init(s.text)) == nil, "\(c)") }
        s.text.unmarkText(); s.text.string = ""
        // 菜单发来的「发送图片」：输入区接住（检查时不真的开文件面板）
        app.ui.toast = nil; NotificationCenter.default.post(name: .chatAttach, object: nil); #expect(app.ui.toast?.contains("选图片") == true)
    }
}
