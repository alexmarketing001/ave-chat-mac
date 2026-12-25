import AppKit
import SwiftUI
import Testing
@testable import AveChatUI

@MainActor @Suite struct 输入框 {
    final class Box { var text = ""; var sent = 0 }
    private func make(_ b: Box) -> (ComposerTextView, ComposerField.Coordinator) {
        let f = ComposerField(text: Binding(get: { b.text }, set: { b.text = $0 }), height: .constant(24), focusTick: 0, onSend: { b.sent += 1 }, onEscape: {})
        let c = ComposerField.Coordinator(f); let tv = ComposerTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 40)); tv.delegate = c; return (tv, c)
    }
    @Test func 拼到一半不算草稿选好字才算() {
        let b = Box(); let (tv, _) = make(b)
        tv.setMarkedText("ni hao", selectedRange: NSRange(location: 6, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0)); tv.didChangeText()
        #expect(tv.hasMarkedText()); #expect(b.text == ""); #expect(b.sent == 0)
        tv.insertText("你好", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(b.text == "你好"); #expect(!tv.hasMarkedText())
        tv.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(b.sent == 1)
    }
    @Test func 链接认得准() {
        let a = RichText.make("看 https://example.com/a，快来 https://a.com@evil.test/x")
        #expect(a.runs.compactMap(\.link).map(\.absoluteString) == ["https://example.com/a"])
        #expect(AveLogo.image != nil)
    }
    @Test func 只读条上的话跟着同步已读的开关() {
        // 「允许发送」关、「同步已读」开：看过的消息会在服务器上标成已读，不能再写「不会改未读数」
        #expect(ComposerBar.readOnlyNote(markRead: false).contains("不会改未读数"))
        #expect(!ComposerBar.readOnlyNote(markRead: true).contains("不会改未读数") && ComposerBar.readOnlyNote(markRead: true).contains("已读会同步到服务器"))
        for on in [false, true] { #expect(ComposerBar.readOnlyNote(markRead: on).contains("只读") && ComposerBar.readOnlyNote(markRead: on).contains("不会发消息")) }
    }
}
