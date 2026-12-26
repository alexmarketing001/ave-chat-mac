import SwiftUI
import AppKit

/// 搜索框用 AppKit 的 NSTextField：中文输入法拼到一半时（「ni hao」还没变成「你好」）不能把拼音当成搜索词，
/// 否则每敲一个字母结果就跳一次。SwiftUI 的 TextField 分不出「正在拼」
struct ChatListSearchField: NSViewRepresentable {
    @Binding var text: String
    var placeholder = "搜索"
    /// 变了就拿焦点 / 丢焦点
    var focusTick = 0, blurTick = 0
    /// 按 Tab 能不能走到它（窗口一打开就在的搜索框不行：系统会把焦点给它，见 makeNSView）
    var tabs = false
    /// 上下键：-1 / 1
    var onMove: (Int) -> Void = { _ in }
    var onSubmit: () -> Void = {}
    var onEscape: () -> Void = {}
    var onFocus: (Bool) -> Void = { _ in }
    /// 框建好了交出去：要当场拿焦点、等不到下一次刷新的地方用
    var onField: (Field) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> Field {
        let f = Field()
        f.delegate = context.coordinator
        f.isBordered = false; f.drawsBackground = false; f.focusRingType = .none; f.isBezeled = false
        f.font = .systemFont(ofSize: 13.5); f.textColor = NSColor(Theme.text)
        f.cell?.usesSingleLineMode = true; f.cell?.isScrollable = true; f.cell?.wraps = false; f.lineBreakMode = .byTruncatingTail
        f.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [.foregroundColor: NSColor(Theme.muted), .font: NSFont.systemFont(ofSize: 13.5)])
        f.setAccessibilityLabel("搜索")
        f.setContentHuggingPriority(.defaultLow, for: .horizontal); f.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        // 开窗口时系统会把第一个能输入的框设成焦点：搜索框不要，只在点它或按 ⌘K 时才拿
        f.refusesFirstResponder = !tabs
        context.coordinator.blurTick = blurTick; context.coordinator.focusTick = focusTick
        onField(f)
        return f
    }
    func updateNSView(_ f: Field, context: Context) {
        let c = context.coordinator
        c.parent = self
        // 拼字期间不从外面改字，否则会打断输入法
        if f.stringValue != text, !c.composing(f) { f.stringValue = text }
        if c.focusTick != focusTick {
            c.focusTick = focusTick
            DispatchQueue.main.async { f.refusesFirstResponder = false; f.window?.makeFirstResponder(f) }
        }
        if c.blurTick != blurTick { c.blurTick = blurTick; DispatchQueue.main.async { if f.currentEditor() != nil { f.window?.makeFirstResponder(nil) } } }
    }

    final class Field: NSTextField {
        override func mouseDown(with e: NSEvent) { refusesFirstResponder = false; super.mouseDown(with: e) }
        override func becomeFirstResponder() -> Bool {
            let ok = super.becomeFirstResponder()
            if ok { (delegate as? Coordinator)?.parent.onFocus(true) }
            return ok
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: ChatListSearchField
        var focusTick = 0, blurTick = 0
        init(_ p: ChatListSearchField) { parent = p }
        func composing(_ f: NSTextField) -> Bool { (f.currentEditor() as? NSTextView)?.hasMarkedText() ?? false }
        /// 框里的字变了。composing：输入法还在拼，这时候的字不算数
        func accept(_ s: String, composing: Bool) { if !composing, parent.text != s { parent.text = s } }
        func controlTextDidChange(_ n: Notification) {
            guard let f = n.object as? NSTextField else { return }
            accept(f.stringValue, composing: composing(f))
        }
        func controlTextDidEndEditing(_ n: Notification) {
            guard let f = n.object as? NSTextField else { return }
            accept(f.stringValue, composing: false)
            f.refusesFirstResponder = !parent.tabs
            parent.onFocus(false)
        }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
            // 拼字时上下键、回车、Esc 都是输入法在用（选字、取消），不接手
            if textView.hasMarkedText() { return false }
            return handle(sel)
        }
        func handle(_ sel: Selector) -> Bool {
            switch sel {
            case #selector(NSResponder.moveUp(_:)): parent.onMove(-1); return true
            case #selector(NSResponder.moveDown(_:)): parent.onMove(1); return true
            case #selector(NSResponder.insertNewline(_:)): parent.onSubmit(); return true
            case #selector(NSResponder.cancelOperation(_:)): parent.onEscape(); return true
            default: return false
            }
        }
    }
}
