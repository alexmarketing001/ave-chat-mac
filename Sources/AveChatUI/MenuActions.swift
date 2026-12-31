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
    /// 多选条上的删除正等着「再点一次」（点按钮、按 Delete 都走它）
    var confirming = false
    /// 多选时最后点的那一条：按住 Shift 再点一条，中间的一起选上
    @ObservationIgnored var anchor: (chat: String, seq: Int)?
    /// 群内搜索在找什么。关掉以后留一小会儿，让标记淡掉再收
    private(set) var finding: Finding?
    func find(_ f: Finding?) {
        if let f, !f.key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { finding = f; return }
        guard finding?.on == true else { return }
        finding?.on = false
        DispatchQueue.main.asyncAfter(deadline: .now() + FoundSurface.fade + 0.05) { [weak self] in MainActor.assumeIsolated { if self?.finding?.on == false { self?.finding = nil } } }
    }
    @ObservationIgnored private var ticks = 0
    func noteHidden(_ chat: String, _ seqs: [Int]) { ticks += 1; undo = Undo(chat: chat, seqs: seqs, tick: ticks) }
}

/// 菜单项、多选条、快捷键最后都走这里：同一件事只有一种做法
@MainActor enum MenuActions {
    static func context(_ t: MenuTarget, _ app: AppModel, qr: QRCode? = nil, now: Date = Date()) -> MenuContext {
        let l = app.local, seq = t.message.seq
        var gov: SilenceMenu?
        if case .outgoing = t.kind {} else if !t.mine { gov = GovernActions.menu(t.message.senderID, in: t.chat, role: t.message.role, app) }
        if case .message = t.kind {} else {
            var cancels = false; if case let .outgoing(o) = t.kind { cancels = app.store.canCancel(o.id) }
            return MenuContext(canWrite: canWrite(app), failed: failed(t.chat, app).count, cancels: cancels, silence: gov, now: Int(now.timeIntervalSince1970))
        }
        return MenuContext(canWrite: app.store.canWrite, pinned: l.isPinned(t.chat, seq), saved: l.isSaved(t.chat, seq), selected: app.ui.selection.contains(seq),
                           reactions: l.reactions(t.chat, seq).reduce(0) { $0 + $1.count }, mineReacted: !l.myReactions(t.chat, seq).isEmpty, picked: TextPicker.live?.picked?.row == "m\(seq)", governs: app.store.governs(t.chat), silence: gov, qr: qr, now: Int(now.timeIntervalSince1970))
    }

    /// 截图检查时用 setting:probe.readonly=1 摆出只读的样子（和输入区同一个开关）
    static func canWrite(_ app: AppModel) -> Bool { app.store.canWrite && !(app.probing && app.settings.flag("probe.readonly")) }

    /// 在消息列表的某一行上按了右键：整行交过来，哪种行弹什么都在这里分。point：窗口里的位置，左上角为原点。
    /// end：这一行旁边画着头像（同一个人连着说的最后一条）
    static func open(_ row: Row, _ point: CGPoint, _ chat: String, _ app: AppModel, end: Bool = false) {
        Dust.shared.warm()
        switch row {
        case let .message(m, mine, _, _):
            var t = MenuTarget(chat: chat, message: m, mine: mine, point: point)
            if !m.recalled, !m.isTip, !app.ui.selecting, end, !mine, !m.senderID.isEmpty, m.senderID != "administrator", onAvatar(point) { t.kind = .person }
            else if let (i, r, p) = piece(m, chat, point) { t.piece = i; t.at = .init(point: CGPoint(x: p.x - r.minX, y: r.maxY - p.y), box: r.size) }
            app.ui.menu = t
        case let .outgoing(o, _, _): if !app.ui.selecting { app.ui.menu = .outgoing(o, chat, point) }
        default: break
        }
    }
    /// 鼠标在不在头像上：行的左边那一格、最下面头像那么高
    private static func onAvatar(_ point: CGPoint) -> Bool {
        guard let w = MenuAnchor.window, let h = w.contentView?.bounds.height, let t = MenuAnchor.table(in: w) else { return false }
        let p = t.convert(NSPoint(x: point.x, y: h - point.y), from: nil), i = t.row(at: p)
        return i >= 0 && avatar(p, in: t.rect(ofRow: i))
    }
    static func avatar(_ p: CGPoint, in row: CGRect) -> Bool { CGRect(x: row.minX + MessageTableDriver.side, y: row.maxY - RowStyle.avatar, width: RowStyle.avatar, height: RowStyle.avatar).contains(p) }
    /// 鼠标在这条消息的哪张图上。图片自己登记着在屏幕上的位置（看大图从那里飞出来，见 FlightBook）
    private static func piece(_ m: ChatMessage, _ chat: String, _ point: CGPoint) -> (Int, CGRect, NSPoint)? {
        guard m.pieces.contains(where: \.isMedia), let w = MenuAnchor.window, let h = w.contentView?.bounds.height else { return nil }
        let p = w.convertPoint(toScreen: NSPoint(x: point.x, y: h - point.y))
        for i in m.pieces.indices { if let r = FlightBook.shared.find(Viewing.spot(chat: chat, seq: m.seq, piece: i), near: p)?.rect, r.contains(p) { return (i, r, p) } }
        return nil
    }

    static func run(_ a: MenuAction, _ t: MenuTarget, _ app: AppModel, qr: QRCode? = nil) {
        let m = t.message, chat = t.chat
        switch a {
        case .reply: app.reply(to: m, in: chat)
        case .copyPicked: TextPicker.live?.copy()
        case .copyText: app.copy(m.plainText); app.toast("文字已复制")
        case .copyImage: copyImage(m, app)
        case .openQR: if let qr { QRActions.open(qr, app) }
        case .copyQR: if let qr { QRActions.copy(qr, app) }
        case .copyLink: if let u = MenuBuilder.links(m).first { app.copy(u); app.toast("链接已复制") }
        case .pin:
            let was = app.local.isPinned(chat, m.seq)
            app.local.togglePin(chat, m.seq)
            if was { app.toast("已取消置顶") } else {
                // 新置顶的那条马上显示在置顶条上
                MenuCenter.shared.pinIndex[chat] = shownPins(chat, app).firstIndex(of: m.seq)
                app.localOnly("置顶消息")
            }
        case .forward: forward(chat, m.seq, app)
        case .select: pick(m.seq, chat, app); if app.ui.selection.isEmpty { app.ui.stopSelecting() }
        case .saveMedia: if let p = MenuBuilder.media(m, at: t.piece) { saveMedia([p], app) }
        case .save:
            let was = app.local.isSaved(chat, m.seq)
            app.local.toggleSaved(saved(m, chat, app))
            if was { app.toast("已取消收藏") } else { app.localOnly("收藏") }
        case .reactions: app.ui.sheet = .reactions(chat: chat, seq: m.seq)
        case .profile: app.ui.profile = m.senderID
        case .recall: Task { Dust.shared.expect(chat, [m.seq]); if await app.store.recall(m, in: chat) { app.toast("已撤回") } else { Dust.shared.forget(chat, [m.seq]) } }
        case .reedit: Reedit.ask(m, in: chat, app)
        case .recallOther: GovernActions.askRecall(m, in: chat, app)
        case .silence: GovernActions.askSilence(m.senderID, m.name, in: chat, app)
        case .unsilence: GovernActions.askUnsilence(m.senderID, m.name, in: chat, app)
        case .hideLocal: hide(chat, [m.seq], app)
        case .report: app.demoOnly("举报")
        case .person: app.ui.profile = m.senderID
        case .mention:
            // 就在这个群里 @，不换会话；填的是昵称不是备注：群里别人看到的是昵称
            guard canWrite(app) else { return }
            PersonActions.fillMention(m.senderID, nick: nick(m, app), in: chat, store: app.store); app.ui.focusTick += 1
        case .onlyThem: app.ui.chatSearch = app.ui.chatSearch ?? ""; app.ui.chatSearchFrom = m.senderID
        case .copyName: app.copy(nick(m, app)); app.toast("昵称已复制")
        case .copyID: PersonActions.copyID(m.senderID, app)
        case .resend: if case let .outgoing(o) = t.kind { Task { await app.store.retry(o.id) } }
        case .resendAll: resendAll(chat, app)
        case .discard: if case let .outgoing(o) = t.kind { app.store.discard(o.id) }
        // 菜单开着的工夫里传完了：说清楚为什么那一条还在
        case .cancelSend: if case let .outgoing(o) = t.kind, !app.store.cancel(o.id), case .outgoing(let now) = live(t, app).kind, now.state == .sending { app.toast("已经传完了，取消不了：发出去以后可以撤回") }
        }
    }
    private static func nick(_ m: ChatMessage, _ app: AppModel) -> String { app.store.people[m.senderID].flatMap { $0.name.isEmpty ? nil : $0.name } ?? (m.name.isEmpty ? m.senderID : m.name) }

    // ---- 没发出去的 ----
    /// 菜单对着的那一条现在是什么样。已经从群里回来了的当成「已发送」
    static func live(_ t: MenuTarget, _ app: AppModel) -> MenuTarget {
        guard case let .outgoing(o) = t.kind else { return t }
        var t = t, now = o
        if let x = app.store.conversations[t.chat]?.outgoing.first(where: { $0.id == o.id }) { now = x } else { now.state = .sent }
        t.kind = .outgoing(now); return t
    }
    /// 明确没发出去的那几条，按先后。「不确定」的不算
    static func failed(_ chat: String, _ app: AppModel) -> [String] { (app.store.conversations[chat]?.outgoing ?? []).compactMap { if case .failed = $0.state { return $0.id }; return nil } }
    /// 一个会话正在跑的那一轮「全部重发」
    @MainActor private final class Resend { var ids: [String] = [], task: Task<Void, Never>?; let line = SendLine.shared.hold(0) }
    private static var resends: [String: Resend] = [:]
    /// 一条发完有了结果再发下一条：群里的先后和原来一样。等着的时候被删掉、已经单独重发了的跳过。
    /// 跑着的时候又点一次：还是那一轮，只把新失败的排到后面，不会两轮同时发
    @discardableResult static func resendAll(_ chat: String, _ app: AppModel) -> Task<Void, Never> {
        let store = app.store, key = "\(ObjectIdentifier(store).hashValue) \(chat)", r = resends[key] ?? Resend(), new = failed(chat, app).filter { !r.ids.contains($0) }
        r.ids += new; r.line.add(new.count)
        if let t = r.task { return t }
        let t = Task { @MainActor in
            while !r.ids.isEmpty {
                let id = r.ids.removeFirst(); r.line.take()
                guard case .failed? = store.conversations[chat]?.outgoing.first(where: { $0.id == id })?.state else { continue }
                await store.retry(id, wait: false)
            }
            resends[key] = nil
        }
        r.task = t; resends[key] = r
        return t
    }

    // ---- 存图片、视频 ----
    /// 取原样的内容存进「下载」。存了几张、存在哪都说清楚
    @discardableResult static func saveMedia(_ list: [Piece], _ app: AppModel) -> Task<Void, Never>? {
        let store = app.store, dir = MediaSave.folder(app), place = MediaSave.place(app)
        var jobs: [(path: String, video: Bool)] = []
        for p in list {
            switch p {
            case let .image(thumb, full, _, _, _): if let u = store.mediaPath(full) ?? store.mediaPath(thumb) { jobs.append((u, false)) }
            case let .video(_, url, _, _, _, _): if let u = store.mediaPath(url, kind: .video) { jobs.append((u, true)) }
            default: break
            }
        }
        guard !jobs.isEmpty else { app.toast("地址不在允许的范围里，没有存"); return nil }
        // 视频要整段取下来，可能要等一会儿
        if jobs.contains(where: \.video) { app.toast("正在取视频，取完存到\(place)") }
        return Task { @MainActor in
            var saved: [URL] = [], why = ""
            for j in jobs {
                do { saved.append(try await MediaSave.keep(j.path, video: j.video, in: dir, store.api)) } catch { why = (error as? ChatError)?.text ?? error.localizedDescription }
            }
            let lost = list.count - saved.count
            if saved.isEmpty { app.toast("没有存上：\(why)") }
            else if list.count == 1 { app.toast("已存到\(place)：\(saved[0].lastPathComponent)", saved: saved) }
            else { app.toast("已存 \(saved.count) 张到\(place)" + (lost > 0 ? "，\(lost) 张没有取到" : ""), saved: saved) }
        }
    }
    /// 选中的消息里的图片
    static func pictures(_ ms: [ChatMessage]) -> [Piece] { ms.flatMap { $0.pieces.filter { if case .image = $0 { return true }; return false } } }
    static func savePictures(_ chat: String, _ app: AppModel) {
        let l = pictures(chosen(chat, app))
        guard !l.isEmpty else { return }
        saveMedia(l, app); app.ui.stopSelecting()
    }

    /// 置顶条上画的那几条：在本机删掉的不画。置顶条停在第几条，数的也是这一份
    static func shownPins(_ chat: String, _ app: AppModel) -> [Int] { (app.local.data.pinnedMessages[chat] ?? []).filter { !app.local.isHidden(chat, $0) } }

    /// 点表情：只记在这台电脑上。第一次用的时候说明一句，以后不再提
    static func react(_ emoji: String, chat: String, seq: Int, _ app: AppModel) {
        toggleReaction(emoji, chat: chat, seq: seq, app)
        if !app.settings.flag("menu.reactionHint") { app.settings.setFlag("menu.reactionHint", true); app.localOnly("表情回应") }
    }

    static func toggleReaction(_ emoji: String, chat: String, seq: Int, _ app: AppModel) {
        if !app.local.reactions(chat, seq).contains(where: { $0.emoji == emoji }) { FreshReactions.shared.note(chat, seq, emoji) }
        app.local.toggleReaction(chat, seq, emoji)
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
        Dust.shared.expect(chat, fresh)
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
    /// 点了一条：选上 / 去掉。按住 Shift 时把上次点的那条到这条之间的都选上
    static func pick(_ seq: Int, _ chat: String, _ app: AppModel, shift: Bool = false) {
        let c = MenuCenter.shared
        if shift, app.ui.selecting, let a = c.anchor, a.chat == chat, a.seq != seq, !app.ui.selection.isEmpty { app.ui.selection.formUnion(between(a.seq, seq, chat, app)) }
        else { app.ui.toggle(seq) }
        c.anchor = (chat, seq); c.confirming = false
    }
    /// 两条之间（连同两头）能选的：撤回了的、提示、本机删了的、被刷屏折叠收起来的不算
    static func between(_ a: Int, _ b: Int, _ chat: String, _ app: AppModel) -> [Int] {
        let r = min(a, b)...max(a, b)
        return (app.store.conversations[chat]?.messages ?? []).filter { r.contains($0.seq) && !$0.recalled && !$0.isTip && !$0.hidden && !app.local.isHidden(chat, $0.seq) }
            .map(\.seq).filter { RowGroups.shared.shown($0, chat: chat, app: app) == $0 }
    }
    /// 删掉选中的：第一次只是问，几秒内再来一次才真的删
    static func askHide(_ chat: String, _ app: AppModel) {
        guard !chosen(chat, app).isEmpty else { return }
        Dust.shared.warm()
        if MenuCenter.shared.confirming { MenuCenter.shared.confirming = false; hideSelection(chat, app) } else { MenuCenter.shared.confirming = true }
    }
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
    static func forward(_ chat: String, _ seq: Int, _ app: AppModel) { app.ui.sheet = .forward(chat: chat, seqs: [seq]) }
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

    /// 转发时真正发出去的：图片已经取好、压到能发的大小
    enum Sending: Equatable { case text(String), image(Data) }
    /// 把图片都取下来。有一张取不到就整个不发：发到一半才发现缺图，群里已经收不回来了
    static func ready(_ parts: [ForwardLogic.Part], store: ChatStore) async throws -> [Sending] {
        var out: [Sending] = []
        for p in parts {
            switch p {
            case let .text(s): out.append(.text(s))
            case let .picture(full, thumb):
                guard let path = store.mediaPath(full) ?? store.mediaPath(thumb) else { throw ChatError.failed("图片的地址不在允许的范围里") }
                let raw = try await store.api.media(path: path), max = store.imageMax
                if raw.count <= max, let k = MediaSave.kind(of: raw), k != "webp" { out.append(.image(raw)); continue }
                guard let small = await Task.detached(operation: { ImageSqueeze.fit(raw, limit: max) }).value else { throw ChatError.failed("图片太大，压不到能发的大小") }
                out.append(.image(small))
            }
        }
        return out
    }
    /// 转发完是什么结果。cut：半路停下、后面的没有发也没留下记录的会话（登录过期、关了发送），发出去了几段
    struct Forwarded: Equatable {
        struct Cut: Equatable { var name: String, done: Int }
        var sent = 0, failed = 0, parts = 0, cut: [Cut] = []
    }
    /// 转发：每个会话依次发出这几段文字、图片，前一段有了结果就发下一段。看每一段自己的结果，不去翻会话里的记录：
    /// 登录过期时记录整个清掉了，只读时根本没留下
    static func forward(_ list: [Sending], to chats: [String], store: ChatStore, line: SendLine? = nil) async -> Forwarded {
        guard !list.isEmpty else { return Forwarded(failed: chats.count) }
        var all = Forwarded(parts: list.count)
        await withTaskGroup(of: (ok: Bool?, cut: Forwarded.Cut?).self) { group in
            for id in chats {
                let name = store.group(id)?.name ?? "", line = (line ?? .shared).hold(list.count)
                group.addTask { @MainActor in
                    defer { line.close() }
                    var done = 0, off = 0, ok = true
                    for x in list {
                        line.take()
                        let r = switch x { case let .text(t): await store.post(t, to: id, wait: false); case let .image(d): await store.sendImage(d, to: id, wait: false) }
                        switch r {
                        case .sent: done += 1
                        // 自己取消的那一段不算没发成，后面的照发
                        case .cancelled: off += 1
                        // 没发成的会留在那个会话下面等重发，后面的照发
                        case .failed, .unsure: ok = false
                        case .none: return (false, .init(name: name, done: done))
                        }
                    }
                    // 一段不剩全取消了：既没发出去，也不是没发成
                    return (off == list.count ? nil : ok, nil)
                }
            }
            for await r in group { if let ok = r.ok { if ok { all.sent += 1 } else { all.failed += 1 } }; if let c = r.cut { all.cut.append(c) } }
        }
        return all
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
    static func rowFrame(_ id: String, at point: CGPoint, in w: NSWindow?) -> CGRect? {
        guard let w, let h = w.contentView?.bounds.height, let t = table(in: w), let clip = t.enclosingScrollView?.contentView else { return nil }
        let i = (t.dataSource as? MessageTableDriver)?.rows.firstIndex { $0.id == id } ?? t.row(at: t.convert(NSPoint(x: point.x, y: h - point.y), from: nil))
        guard i >= 0, i < t.numberOfRows else { return nil }
        let r = t.convert(t.rect(ofRow: i), to: nil).intersection(clip.convert(clip.bounds, to: nil))
        guard !r.isNull, r.height > 4 else { return nil }
        return CGRect(x: r.minX, y: h - r.maxY, width: r.width, height: r.height)
    }
}

/// 聊天区的快捷键：多选时 ⌘C 复制、Delete 在本机删除、Esc 退出多选；消息里选着字时 ⌘C 复制那段、Esc 取消；刚在本机删了消息时 ⌘Z 撤销（输入框里有字时 ⌘Z 归输入框）。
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

    enum Move: Equatable { case copySelection, stopSelecting, undoHide, closePinList, copyPicked, clearPicked, hideSelection }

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
        case .hideSelection: MenuActions.askHide(chat, app)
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
            // Delete / 向前删除
            if plain, code == 51 || code == 117, !typing { return .hideSelection }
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
