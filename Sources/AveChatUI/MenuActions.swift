import SwiftUI
import AppKit
import ChatCore

/// 右键菜单这一块自己要记的零碎状态（「刚在本机删了什么」「置顶条停在第几条」）。
/// 单独放一处：不用往公共的 UIState 里加东西
@MainActor @Observable final class MenuCenter {
    static let shared = MenuCenter()
    struct Undo: Equatable { var chat: String, seqs: [Int], tick: Int }
    /// 刚在本机删掉的那几条：几秒内可以撤销
    var undo: Undo?
    /// 会话 → 置顶条现在停在第几条
    var pinIndex: [String: Int] = [:]
    /// 哪个会话的置顶列表正展开着
    var pinList: String?
    /// 已经有一层处理掉的那次按键（记的是按键的时间戳）。几处按键监听谁先收到不固定，所以谁处理了谁写，
    /// 别的监听看到是同一次就吞掉、不再收一层：同一次 Esc 不能既收菜单又退出多选
    @ObservationIgnored var handledKey: TimeInterval = -1
    /// 菜单看到了、但让开放行的那次按键（⌘K、⌘W……）：照常往下传，只是聊天区的快捷键不接手
    @ObservationIgnored var passedKey: TimeInterval = -1
    @ObservationIgnored private var ticks = 0
    func noteHidden(_ chat: String, _ seqs: [Int]) { ticks += 1; undo = Undo(chat: chat, seqs: seqs, tick: ticks) }
}

/// 菜单项、多选条、快捷键最后都走这里：同一件事只有一种做法
@MainActor enum MenuActions {
    static func context(_ t: MenuTarget, _ app: AppModel, now: Date = Date()) -> MenuContext {
        let l = app.local, seq = t.message.seq
        return MenuContext(canWrite: app.store.canWrite, pinned: l.isPinned(t.chat, seq), saved: l.isSaved(t.chat, seq), selected: app.ui.selection.contains(seq),
                           reactions: l.reactions(t.chat, seq).reduce(0) { $0 + $1.count }, mineReacted: !l.myReactions(t.chat, seq).isEmpty, picked: TextPicker.live?.picked?.row == "m\(seq)", now: Int(now.timeIntervalSince1970))
    }

    static func run(_ a: MenuAction, _ t: MenuTarget, _ app: AppModel) {
        let m = t.message, chat = t.chat
        switch a {
        case .reply: app.reply(to: m, in: chat)
        case .copyPicked: TextPicker.live?.copy()
        case .copyText: app.copy(m.plainText); app.toast("文字已复制")
        case .copyImage: copyImage(m, app)
        case .copyLink: if let u = MenuBuilder.links(m).first { app.copy(u); app.toast("链接已复制") }
        case .pin:
            let was = app.local.isPinned(chat, m.seq)
            app.local.togglePin(chat, m.seq)
            if was { app.toast("已取消置顶") } else {
                // 新置顶的那条马上显示在置顶条上
                MenuCenter.shared.pinIndex[chat] = shownPins(chat, app).firstIndex(of: m.seq)
                app.localOnly("置顶消息")
            }
        case .forward: app.ui.sheet = .forward(chat: chat, seqs: [m.seq])
        case .select: app.ui.toggle(m.seq); if app.ui.selection.isEmpty { app.ui.stopSelecting() }
        case .save:
            let was = app.local.isSaved(chat, m.seq)
            app.local.toggleSaved(saved(m, chat, app))
            if was { app.toast("已取消收藏") } else { app.localOnly("收藏") }
        case .reactions: app.ui.sheet = .reactions(chat: chat, seq: m.seq)
        case .profile: app.ui.profile = m.senderID
        case .recall: Task { if await app.store.recall(m, in: chat) { app.toast("已撤回") } }
        case .hideLocal: hide(chat, [m.seq], app)
        case .report: app.demoOnly("举报")
        }
    }

    /// 置顶条上画的那几条：在本机删掉的不画。置顶条停在第几条，数的也是这一份
    static func shownPins(_ chat: String, _ app: AppModel) -> [Int] { (app.local.data.pinnedMessages[chat] ?? []).filter { !app.local.isHidden(chat, $0) } }

    /// 点表情：只记在这台电脑上。第一次用的时候说明一句，以后不再提
    static func react(_ emoji: String, chat: String, seq: Int, _ app: AppModel) {
        app.local.toggleReaction(chat, seq, emoji)
        if !app.settings.flag("menu.reactionHint") { app.settings.setFlag("menu.reactionHint", true); app.localOnly("表情回应") }
    }

    static func saved(_ m: ChatMessage, _ chat: String, _ app: AppModel) -> LocalData.Saved {
        LocalData.Saved(chat: chat, seq: m.seq, name: app.name(of: m.senderID, fallback: m.name), text: m.summary, at: m.sentAt)
    }

    /// 图片和看大图用的是同一个地址（原图取不到地址时退回缩略图）
    static func imagePath(_ m: ChatMessage, store: ChatStore) -> String? {
        guard let img = MenuBuilder.image(m) else { return nil }
        return store.mediaPath(img.full) ?? store.mediaPath(img.thumb)
    }
    /// 取到图片后放进剪贴板。回 false = 没复制成
    @discardableResult static func copyImage(at path: String, loader: ImageLoader, to board: NSPasteboard = .general) async -> Bool {
        guard let pic = await loader.load(path) else { return false }
        board.clearContents()
        return board.writeObjects([pic])
    }
    static func copyImage(_ m: ChatMessage, _ app: AppModel) {
        guard let path = imagePath(m, store: app.store) else { app.toast("这张图片的地址取不到，没有复制"); return }
        let loader = app.loader
        // 截图检查时不动系统剪贴板：写进一块用完就丢的临时剪贴板，提示照常给
        let scratch = app.probing ? NSPasteboard.withUniqueName() : nil
        Task {
            app.toast(await copyImage(at: path, loader: loader, to: scratch ?? .general) ? "图片已复制" : "图片没有取到，没有复制")
            scratch?.releaseGlobally()
        }
    }

    // ---- 仅本机删除 ----
    static func hide(_ chat: String, _ seqs: [Int], _ app: AppModel) {
        let fresh = seqs.filter { !app.local.isHidden(chat, $0) }
        guard !fresh.isEmpty else { return }
        app.local.hide(chat, fresh)
        MenuCenter.shared.noteHidden(chat, fresh)
    }
    static func unhide(_ local: LocalState, _ chat: String, _ seqs: [Int]) {
        guard var set = local.data.hiddenMessages[chat] else { return }
        set.subtract(seqs)
        local.data.hiddenMessages[chat] = set.isEmpty ? nil : set
    }
    static func undoHide(_ app: AppModel) {
        guard let u = MenuCenter.shared.undo else { return }
        unhide(app.local, u.chat, u.seqs)
        MenuCenter.shared.undo = nil
        app.toast("已恢复 \(u.seqs.count) 条消息")
    }

    // ---- 多选 ----
    /// 选中的、现在还在手里的消息（撤回了的、本机删了的不算）
    static func chosen(_ chat: String, _ app: AppModel) -> [ChatMessage] {
        let pick = app.ui.selection
        return MenuText.ordered((app.store.conversations[chat]?.messages ?? []).filter { pick.contains($0.seq) && !$0.recalled && !$0.hidden && !app.local.isHidden(chat, $0.seq) })
    }
    static func copySelection(_ chat: String, _ app: AppModel) {
        let ms = chosen(chat, app)
        guard !ms.isEmpty else { app.toast("还没有选中消息"); return }
        // 名字用对方自己的昵称，不用我在本机写的备注：复制出去的东西可能贴给别人看
        app.copy(MenuText.transcript(ms))
        app.ui.stopSelecting(); app.toast("已复制 \(ms.count) 条消息")
    }
    static func saveSelection(_ chat: String, _ app: AppModel) {
        let ms = chosen(chat, app).filter { !app.local.isSaved(chat, $0.seq) }
        guard !ms.isEmpty else { app.toast("选中的消息都已经收藏过了"); app.ui.stopSelecting(); return }
        for m in ms { app.local.toggleSaved(saved(m, chat, app)) }
        app.ui.stopSelecting(); app.toast("已收藏 \(ms.count) 条：只保存在这台电脑上，别人看不到")
    }
    static func hideSelection(_ chat: String, _ app: AppModel) {
        let seqs = chosen(chat, app).map(\.seq)
        guard !seqs.isEmpty else { return }
        hide(chat, seqs, app); app.ui.stopSelecting()
    }
    static func forwardSelection(_ chat: String, _ app: AppModel) {
        let seqs = chosen(chat, app).map(\.seq)
        guard !seqs.isEmpty else { app.toast("还没有选中消息"); return }
        // 多选先留着：面板关掉不发（或者只读发不了）的话不用重新选一遍，真的发出去以后才收（见 forwarded）
        app.ui.sheet = .forward(chat: chat, seqs: seqs)
    }
    /// 转发发出去以后：发的正是多选里选中的那几条，多选到此结束。从右键菜单转发单独一条时，别的多选不动
    static func forwarded(_ chat: String, _ seqs: [Int], _ app: AppModel) {
        if app.ui.selecting, Set(seqs) == Set(chosen(chat, app).map(\.seq)) { app.ui.stopSelecting() }
    }

    /// 转发：每个会话依次发出这几段文字。全部发完后回「几个成了、几个没成」
    static func forward(_ texts: [String], to chats: [String], store: ChatStore) async -> (sent: Int, failed: Int) {
        guard store.canWrite, !texts.isEmpty else { return (0, chats.count) }
        var failed = 0
        await withTaskGroup(of: Bool.self) { group in
            for id in chats {
                group.addTask { @MainActor in
                    guard store.group(id) != nil else { return false }
                    for t in texts { await store.post(t, to: id) }
                    // 没发成的会留在那个会话下面等重发
                    return !(store.conversations[id]?.outgoing.contains { o in texts.contains(o.text) && o.state != .sent && o.state != .sending } ?? false)
                }
            }
            for await ok in group where !ok { failed += 1 }
        }
        return (chats.count - failed, failed)
    }
}

/// 找到消息列表、算出某一行在窗口里的位置（画菜单开着时那条消息的浅色底用）
@MainActor enum MenuAnchor {
    static var window: NSWindow? { NSApp.windows.first { $0.canBecomeMain } }
    static func table(in w: NSWindow?) -> MessageTableView? {
        guard let root = w?.contentView else { return nil }
        func find(_ v: NSView) -> MessageTableView? { if let t = v as? MessageTableView { return t }; return v.subviews.lazy.compactMap(find).first }
        return find(root)
    }
    /// 这条消息那一行在窗口里的位置（左上角为原点），只留看得见的那一段。找不到这条就用鼠标点的那一行
    static func rowFrame(seq: Int, at point: CGPoint, in w: NSWindow?) -> CGRect? {
        guard let w, let h = w.contentView?.bounds.height, let t = table(in: w), let clip = t.enclosingScrollView?.contentView else { return nil }
        let i = (t.dataSource as? MessageTableDriver)?.rows.firstIndex { $0.id == "m\(seq)" } ?? t.row(at: t.convert(NSPoint(x: point.x, y: h - point.y), from: nil))
        guard i >= 0, i < t.numberOfRows else { return nil }
        let r = t.convert(t.rect(ofRow: i), to: nil).intersection(clip.convert(clip.bounds, to: nil))
        guard !r.isNull, r.height > 4 else { return nil }
        return CGRect(x: r.minX, y: h - r.maxY, width: r.width, height: r.height)
    }
}

/// 聊天区的快捷键：多选时 ⌘C 复制、Esc 退出多选；消息里选着字时 ⌘C 复制那段、Esc 取消；刚在本机删了消息时 ⌘Z 撤销（输入框里有字时 ⌘Z 归输入框）。
/// 用本机按键监听：消息列表不拿键盘焦点，靠焦点的写法收不到
@MainActor final class ChatKeys {
    private var monitor: Any?
    func attach(_ app: AppModel, chat: String) {
        detach()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak app] e in
            MainActor.assumeIsolated { app.map { Self.handle(e, $0, chat: chat) } ?? false } ? nil : e
        }
    }
    func detach() { if let m = monitor { NSEvent.removeMonitor(m) }; monitor = nil }

    enum Move: Equatable { case copySelection, stopSelecting, undoHide, closePinList, copyPicked, clearPicked }

    /// 回 true = 这次按键归我们了，不再往下传
    static func handle(_ e: NSEvent, _ app: AppModel, chat: String) -> Bool {
        let ui = app.ui, center = MenuCenter.shared
        // 同一次按键已经有一层处理掉了（比如菜单刚被这次 Esc 收起）：吞掉，不再多收一层，也不漏给搜索框
        if e.timestamp == center.handledKey { return true }
        // 菜单、面板、大图、资料页、合并转发面板、确认框开着时归它们管；别的窗口（弹出的面板）里的按键也不碰
        guard e.timestamp != center.passedKey, ui.menu == nil, ui.sheet == nil, ui.viewer == nil, ui.pages.isEmpty, RowPanelState.shared.stack.isEmpty, ConfirmCenter.shared.current == nil,
              ui.tab == .chats, app.store.selected == chat else { return false }
        if let w = e.window, w.sheetParent != nil || w.attachedSheet != nil || !w.canBecomeMain { return false }
        let field = e.window?.firstResponder as? NSTextView
        let flags = e.modifierFlags.intersection([.command, .shift, .option, .control])
        let move = decide(key: e.charactersIgnoringModifiers?.lowercased() ?? "", code: e.keyCode, command: flags == .command, plain: flags.isEmpty, typing: field != nil,
                          textPicked: (field?.selectedRange().length ?? 0) > 0, selecting: ui.selecting, canUndo: center.undo?.chat == chat, listOpen: center.pinList == chat,
                          fieldEmpty: field.map { $0.string.isEmpty && !$0.hasMarkedText() } ?? true, picked: TextPicker.live != nil, composing: field?.hasMarkedText() ?? false)
        switch move {
        case .copySelection: MenuActions.copySelection(chat, app)
        case .stopSelecting: ui.stopSelecting()
        case .undoHide: MenuActions.undoHide(app)
        case .closePinList: center.pinList = nil
        case .copyPicked: TextPicker.live?.copy()
        case .clearPicked: TextPicker.live?.clear()
        case nil: return false
        }
        // 记下「这次按键我处理了」：别的监听（全局的 Esc、搜索框）后收到时不要再收一层
        center.handledKey = e.timestamp
        return true
    }
    /// 这次按键该做什么。拆成纯函数好测
    static func decide(key: String, code: UInt16, command: Bool, plain: Bool, typing: Bool, textPicked: Bool, selecting: Bool, canUndo: Bool, listOpen: Bool = false, fieldEmpty: Bool = false, picked: Bool = false, composing: Bool = false) -> Move? {
        // 展开的置顶列表先收
        if plain, code == 53, listOpen { return .closePinList }
        // 消息里选着字：焦点一直在输入框里，所以输入框自己没选字时 ⌘C 复制的是消息里的那段。拼字时的 Esc 归输入法
        if picked {
            if command, key == "c", !textPicked { return .copyPicked }
            if plain, code == 53, !composing { return .clearPicked }
        }
        if selecting {
            // 在搜索框里选了一段字：复制的是那段字，不是选中的消息
            if command, key == "c", !textPicked { return .copySelection }
            // 正在搜索框里打字：Esc 先归搜索框
            if plain, code == 53, !typing { return .stopSelecting }
        }
        // 输入框平时一直拿着焦点：它空着的时候 ⌘Z 归撤销删除，里面有字才是撤销打字。
        // 看「空不空」而不看它的撤销记录：发送后清空的输入框，撤销记录里可能还留着旧的
        if command, key == "z", canUndo, !typing || fieldEmpty { return .undoHide }
        return nil
    }
}

/// 「点在这一块外面就收起」：给画在窗口里的下拉列表用
@MainActor final class OutsideClick {
    private var monitor: Any?
    /// skip：这些地方（窗口坐标，左上角为原点）里的点击不算外面
    func start(skip: @escaping () -> [CGRect], _ close: @escaping () -> Void) {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { e in
            MainActor.assumeIsolated {
                guard let w = e.window, w === MenuAnchor.window, let h = w.contentView?.bounds.height else { close(); return }
                let p = CGPoint(x: e.locationInWindow.x, y: h - e.locationInWindow.y)
                if !skip().contains(where: { $0.contains(p) }) { close() }
            }
            return e
        }
    }
    func stop() { if let m = monitor { NSEvent.removeMonitor(m) }; monitor = nil }
}
