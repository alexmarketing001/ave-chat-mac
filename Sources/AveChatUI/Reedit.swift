import SwiftUI
import AppKit
import ChatCore

/// 撤回并重新编辑：先问一句，撤回成了才把原文放回输入框。
/// 接口没有「改已经发出去的消息」，所以是撤回再发一条，群里看得到那条撤回提示，要先说清楚
@MainActor enum Reedit {
    /// 只有整条都是字的才行：图片、卡片撤回以后拿不回来
    nonisolated static func fits(_ m: ChatMessage) -> Bool {
        !m.pieces.isEmpty && !m.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && m.pieces.allSatisfy { if case .text = $0 { return true }; return false }
    }
    static func ask(_ m: ChatMessage, in chat: String, _ app: AppModel) {
        Confirm.ask("撤回这条消息，改好再发？", "群里会看到「撤回了一条消息」。原文会放回输入框，改好以后要再点一次发送；已经看到或者复制过的人不受影响。", ok: "撤回并编辑", danger: true) { Task { await run(m, in: chat, app) } }
    }
    /// 撤回没成时隔多久各再看一眼（秒）：网断在半路上时，群里可能其实已经撤回了
    static var looks: [Double] = [0.5, 3, 8, 20]
    /// 回 true：撤回了，原文放回去了。store 平时不用给（测试里各用各的演示数据）
    @discardableResult static func run(_ m: ChatMessage, in chat: String, _ app: AppModel, store given: ChatStore? = nil) async -> Bool {
        let store = given ?? app.store, who = store.me
        guard MenuActions.canWrite(app), store.canWrite else { app.toast("现在是只读：到「设置 › 隐私与安全」打开「允许发送」后才能撤回"); return false }
        let had = store.quotes[chat] != nil
        Dust.shared.expect(chat, [m.seq])
        if await store.recall(m, in: chat) { await restore(m, in: chat, who, store, app); done(m, had, app); return true }
        Dust.shared.forget(chat, [m.seq])
        // 没成：消息和原文都还在群里，输入框也没动过。只有「其实撤回了、回话没收到」的时候原文会没，盯一小会儿
        for s in looks {
            try? await Task.sleep(for: .seconds(s))
            guard store.me == who else { return false }
            if store.selected == chat { await store.poll() }
            guard store.conversations[chat]?.messages.first(where: { $0.seq == m.seq })?.recalled == true else { continue }
            await restore(m, in: chat, who, store, app); done(m, had, app); return true
        }
        return false
    }
    private static func done(_ m: ChatMessage, _ had: Bool, _ app: AppModel) {
        app.toast(had && m.quote != nil ? "已撤回，原文放回了输入框。输入框里已经引用着别的消息，原来那条引用没有带上" : "已撤回，原文放回了输入框")
    }
    /// 放回输入框：接在已经写着的字前面，引用、@ 也带上。正在拼字就等拼完：这时改字会打断输入法，拼完那一下又会把放回去的冲掉
    static func restore(_ m: ChatMessage, in chat: String, _ who: String, _ store: ChatStore, _ app: AppModel) async {
        while composing(chat, app) { try? await Task.sleep(for: .milliseconds(120)) }
        let saved = names(m, store)
        if store.me == who { ComposerMemory.draft(chat, store: store).mentions.add(saved) }
        store.putBack(m.plainText, quote: m.quote.flatMap { $0.recalled ? nil : $0 }, mentions: saved, to: chat, of: who)
        if store.selected == chat, app.ui.tab == .chats, app.ui.pages.isEmpty { app.ui.focusTick += 1 }
    }
    /// 这条里 @ 了谁：昵称取正文里真的写着的那个
    static func names(_ m: ChatMessage, _ store: ChatStore) -> DraftBox.Mentions {
        .init(picks: m.atIDs.compactMap { id in store.people[id].flatMap { !$0.name.isEmpty && m.plainText.contains("@" + $0.name) ? .init(name: $0.name, id: id) : nil } }, all: m.atAll)
    }
    private static func composing(_ chat: String, _ app: AppModel) -> Bool {
        guard app.store.selected == chat else { return false }
        return NSApp?.windows.contains { ($0.firstResponder as? ComposerTextView)?.hasMarkedText() == true } ?? false
    }
}
