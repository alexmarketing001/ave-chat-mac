import AppKit
import SwiftUI
import Testing
import ChatCore
@testable import AveChatUI

@MainActor @Suite(.serialized) struct 切深浅色不动输入框 {
    @Test func 撤销记录和光标都还在() async throws {
        setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1)
        let app = AppModel(); await app.store.start(); app.store.stop()
        let g = try #require(app.store.groups.first { $0.name.contains("新人问答") }); await app.store.open(g.id)
        let draft = ComposerMemory.draft(g.id, store: app.store)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 400), styleMask: .borderless, backing: .buffered, defer: false); w.isReleasedWhenClosed = false
        let v = NSHostingView(rootView: PaneBottom { ComposerBar(group: g, draft: draft) }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).environment(app).environment(\.imageLoader, app.loader)); v.sizingOptions = []; w.contentView = v
        defer { w.contentView = nil }
        func find(_ v: NSView) -> ComposerTextView? { v as? ComposerTextView ?? v.subviews.lazy.compactMap(find).first }
        func settle() async { for _ in 0..<12 { v.layoutSubtreeIfNeeded(); try? await Task.sleep(for: .milliseconds(20)) } }
        w.appearance = NSAppearance(named: .aqua); await settle()
        let t = try #require(find(v)); w.makeFirstResponder(t)
        t.insertText("第一段", replacementRange: NSRange(location: NSNotFound, length: 0)); t.breakUndoCoalescing(); await settle(); t.insertText("第二段", replacementRange: NSRange(location: NSNotFound, length: 0)); t.setSelectedRange(NSRange(location: 2, length: 1)); await settle()
        for n in [NSAppearance.Name.darkAqua, .aqua] { w.appearance = NSAppearance(named: n); await settle() }
        #expect(find(v) === t && t.string == "第一段第二段" && t.selectedRange() == NSRange(location: 2, length: 1) && w.firstResponder === t)
        #expect(t.undoManager?.canUndo == true); t.undoManager?.undo(); #expect(t.string == "第一段", "撤得回去")
    }
}
