import SwiftUI
import AppKit
import ChatCore

/// 用键盘挑要回复的那条：⌘↑ 从最新的一条往上，⌘↓ 往下，过了最新的一条就不引用了。
/// 只挑能回复的：系统提示、已撤回的、在本机删掉的都跳过
enum ReplyPick: Equatable {
    case quote(Int), clear, stay
    static func step(from now: Int?, up: Bool, in seqs: [Int]) -> ReplyPick {
        if up { return (now.map { n in seqs.last { $0 < n } } ?? seqs.last).map(ReplyPick.quote) ?? .stay }
        guard let now else { return .stay }
        return seqs.first { $0 > now }.map(ReplyPick.quote) ?? .clear
    }
    static func list(_ messages: [ChatMessage], hidden: Set<Int>) -> [Int] { messages.filter { !$0.recalled && !$0.isTip && !$0.hidden && !hidden.contains($0.seq) }.map(\.seq) }
}

/// 聊天区里和输入框有关的几个键：⌘↑ / ⌘↓ 挑要回复的，PageUp / PageDown 翻消息，Tab 回到输入框。
/// 输入区摆出来就听着，收起（多选、换会话）就不听；上面盖着别的东西时不接手
@MainActor final class ComposerHotkeys {
    enum Move: Equatable { case reply(up: Bool), page(Int), focus }
    private var monitor: Any?
    func attach(_ app: AppModel, chat: String) {
        detach()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak app] e in
            MainActor.assumeIsolated { app.map { Self.handle(e, $0, chat: chat) } ?? false } ? nil : e
        }
    }
    func detach() { if let m = monitor { NSEvent.removeMonitor(m) }; monitor = nil }

    /// 回 true = 这次按键归这里了
    static func handle(_ e: NSEvent, _ app: AppModel, chat: String) -> Bool {
        let center = MenuCenter.shared
        guard [48, 116, 121, 125, 126].contains(e.keyCode), e.timestamp != center.handledKey, e.timestamp != center.passedKey else { return false }
        guard ChatListKeys.quiet(app), app.store.selected == chat, let w = e.window, w.canBecomeMain, w.attachedSheet == nil else { return false }
        guard let m = decide(code: e.keyCode, flags: e.modifierFlags, focus: Focus(w.firstResponder)) else { return false }
        center.handledKey = e.timestamp
        run(m, app, chat: chat)
        return true
    }
    /// 焦点在哪
    enum Focus: Equatable {
        /// 输入框：空的 / 有字。scrolls：字比框高，框里自己能翻
        case field(empty: Bool, scrolls: Bool)
        /// 别的输入框（搜索框这类），或者正在拼字
        case other
        case none
        @MainActor init(_ r: NSResponder?) {
            switch r {
            // 正在拼字：这几个键都归输入法（翻候选词、挑词），当成别的框
            case let t as NSTextView where t.hasMarkedText(): self = .other
            case let t as ComposerTextView: self = .field(empty: t.string.isEmpty, scrolls: t.frame.height > (t.enclosingScrollView?.contentView.bounds.height ?? .infinity) + 1)
            case is NSText, is NSTextField: self = .other
            default: self = .none
            }
        }
        init(empty: Bool, scrolls: Bool = false) { self = .field(empty: empty, scrolls: scrolls) }
    }
    static func decide(code: UInt16, flags: NSEvent.ModifierFlags, focus: Focus) -> Move? {
        let held = flags.intersection([.command, .option, .control, .shift])
        switch code {
        case 125, 126:
            // 框里有字时 ⌘↑ ⌘↓ 是把光标送到头尾
            guard held == .command, focus == .none || focus == Focus(empty: true) else { return nil }
            return .reply(up: code == 126)
        case 116, 121:
            guard held.isEmpty, focus != .other else { return nil }
            if case .field(_, true) = focus { return nil }
            return .page(code == 116 ? -1 : 1)
        case 48: return held.isEmpty && focus == .none ? .focus : nil
        default: return nil
        }
    }
    static func run(_ m: Move, _ app: AppModel, chat: String) {
        switch m {
        case let .page(d): NotificationCenter.default.post(name: .chatPage, object: d)
        case .focus: app.ui.focusTick += 1
        case let .reply(up):
            guard app.store.canWrite || app.realShots else { app.toast("现在是只读：到「设置 › 隐私与安全」打开「允许发送」后才能回复"); return }
            let messages = app.store.conversations[chat]?.messages ?? []
            switch ReplyPick.step(from: app.store.quotes[chat]?.seq, up: up, in: ReplyPick.list(messages, hidden: app.local.data.hiddenMessages[chat] ?? [])) {
            case .stay: break
            case .clear: app.store.quotes[chat] = nil
            case let .quote(seq):
                guard let m = messages.last(where: { $0.seq == seq }) else { return }
                app.store.quotes[chat] = Quote(seq: seq, name: m.name, summary: m.summary); app.jump(to: seq, in: chat)
            }
        }
    }
}
