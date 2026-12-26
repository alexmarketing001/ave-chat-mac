import SwiftUI
import AppKit
import ChatCore

/// 聊天区中间的消息列表：行、右键、双击、跳转、右下角的圆钮怎么接到 MessageTable 上。
/// 还是 ConversationPane 的一部分，只是单独放一个文件：改消息列表的和改输入区的互不碰对方
extension ConversationPane {
    func list(_ rows: [Row], _ ends: Set<String>, _ c: Conversation) -> some View {
        let jump = app.ui.jump.flatMap { $0.chat == group.id ? (id: "m\($0.seq)", tick: $0.tick) : nil }
        let padded = [ConversationLayout.gap(.top, max(0, topInset - ConversationLayout.titleBar) + 4)] + rows + [ConversationLayout.gap(.bottom, max(0, bottomInset - 4))]
        // 这个会话一个表情回应都没有时（大多数会话）不用逐行去算：每行一次排序，消息多了每次刷新都要花时间
        let plain = (app.local.othersReactions[group.id]?.isEmpty ?? true) && (app.local.data.reactions[group.id]?.isEmpty ?? true)
        // 高度还看行外东西的消息：正文里 @ 了人（认得的昵称会加粗，可能多折一行）、有有效期的卡片（过期后多一行）
        let groups = RowGroups.shared, outside = groups.hasOutside, now = Date().timeIntervalSince1970 * 1000
        let names = outside ? NickBook.shared.version(app) &* 31 &+ NickBook.shared.mine(app).hashValue : 0
        // 预览卡片取到了，那一行会变高：把卡片的版面并进去。一张都没有时不逐行去问
        let previews = app.previews, cards = previews.any
        let extra: (Row) -> Int = { r in
            // 自己刚发、还没回来的那条也可能有卡片
            if cards, case let .outgoing(o, _, _) = r { return o.image == nil ? previews.layout(PreviewPick.targets(text: o.text)) : 0 }
            guard outside || !plain || cards, case let .message(m, _, _, _, _) = r else { return 0 }
            let x = (outside ? groups.outside(m.seq, names: names, now: now) : 0) &+ (cards ? previews.layout(groups.targets(m.seq)) : 0)
            return plain ? x : app.local.reactions(group.id, m.seq).reduce(x) { $0 &* 31 &+ $1.count &+ $1.emoji.hashValue }
        }
        // 停过一次的分界线不再停、也不再从它数起（换页再回来时列表是重建的）
        let line = store.lineUsed[group.id] == c.unreadAfter ? nil : c.unreadAfter
        dock.attended = { [weak app, id = group.id] in
            guard let app else { return false }
            return app.store.selected == id && app.store.viewing && app.store.window == .active && app.ui.pages.isEmpty && app.ui.viewer == nil && app.store.conversations[id]?.aside != true
        }
        if !c.aside { dock.sync(store, group.id, messages: c.messages, line: line, hidden: app.local.data.hiddenMessages[group.id] ?? [], failed: c.outgoing.isEmpty ? [] : MenuActions.failed(group.id, app).map { "o\($0)" }) }
        return MessageTable(rows: padded, toEnd: toEnd, jump: jump, extra: extra,
                            reach: c.messages.first?.seq ?? 0, atBottom: $atBottom, onNearTop: { Task { await store.loadOlder(group.id) } },
                            onMenu: { r, p in MenuActions.open(r, p, group.id, app, end: ends.contains(r.id)) },
                            onDouble: { r in if case let .message(m, _, _, _, _) = r, !app.ui.selecting { app.reply(to: m, in: group.id) } },
                            onArrive: { id in light(id) },
                            pick: TextPicker.Hooks(can: { !app.ui.selecting }, menuOpen: { app.ui.menu != nil }, tap: { RichText.act($0, app) }, copy: { app.copy($0); app.toast("已复制") }),
                            swipe: SwipeReply.Hooks(can: { swipes }, reply: { app.reply(to: $0, in: group.id) }, tick: { if !app.probing { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) } }),
                            faces: FloatingAvatar.Hooks(chat: group.id, draw: { m in AnyView(RowFace(m: m, seat: AvatarSeat()).environment(app).environment(\.imageLoader, app.loader)) },
                                                        menu: { m, p in if !app.ui.selecting { app.ui.menu = MenuTarget(chat: group.id, message: m, mine: false, point: p, kind: .person) } }, idle: { app.ui.selecting }),
                            sweep: sweeping, newest: !c.aside,
                            // 行高和字号、大表情、是否在多选（左边多一个选择圈）有关：这些变了就当成另一份
                            cache: "\(group.id)|\(app.settings.textSize)|\(TextFace.now)|\(app.settings.largeEmoji)|\(app.ui.selecting)", stopAtUnread: line != nil, dock: dock) { r in
            if let h = ConversationLayout.gapHeight(r) { Color.clear.frame(height: h) }
            else { RowView(row: r, chat: group.id, end: ends.contains(r.id)).environment(app).environment(\.imageLoader, app.loader) }
        }
        .overlay(alignment: .top) { if c.loadingOlder { ProgressView().controlSize(.small).padding(8).glass(Circle()).padding(.top, max(0, topInset - ConversationLayout.titleBar) + 8) } }
        .overlay(alignment: .bottomTrailing) { UnreadButtons(chat: group.id, dock: dock, atBottom: atBottom && !c.aside) { store.backToNewest(group.id); toEnd += 1 }.padding(.trailing, 12).padding(.bottom, bottomInset + 8) }
        .onAppear { store.listShown = group.id }
        .onDisappear {
            if store.listShown == group.id { store.listShown = nil }
            store.settleMentions(group.id)
            store.left(group.id, unseenFrom: dock.unseenFrom)
        }
        // 盖着的资料页、大图收起，应用回到前台、窗口露出来：这时屏幕上的才算看见。晚一拍：「有没有人在看」也是听这几个通知改的（见 RootView.watching）
        .onChange(of: app.ui.pages.isEmpty && app.ui.viewer == nil) { _, clear in if clear { dock.recheck() } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in DispatchQueue.main.async { dock.recheck() } }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)) { _ in DispatchQueue.main.async { dock.recheck() } }
        // 看很早以前的一段时滚到了底下：接着往后取
        .onChange(of: atBottom && c.aside ? c.messages.last?.seq : nil) { _, n in if n != nil { Task { await store.loadNewer(group.id) } } }
        .onChange(of: c.outgoing.count) { a, b in if b > a { toEnd += 1 } }
        // 输入区的 PageUp / PageDown
        .onReceive(NotificationCenter.default.publisher(for: .chatPage)) { n in if let way = n.object as? Int { dock.page(way) } }
        // 跳转用完要清：留着的话，下次回到这个会话（列表重建）会又跳回这条旧的
        .onDisappear { if app.ui.jump?.chat == group.id { app.ui.jump = nil } }
    }
    /// 跳过去的那一条露出来了：亮一下。列表正在更新时就会来，晚一拍再改状态
    private func light(_ id: String) {
        guard id.hasPrefix("m"), let seq = Int(id.dropFirst()) else { return }
        let app = app, chat = group.id
        DispatchQueue.main.async {
            guard app.store.selected == chat else { return }
            // 正亮着的又跳了一次：从头再亮
            if app.ui.flash == seq { app.ui.flash = nil }
            DispatchQueue.main.async { app.ui.flash = seq }
            Task { try? await Task.sleep(for: .seconds(1.6)); if app.ui.flash == seq { app.ui.flash = nil } }
        }
    }
    /// 拖着连选要用的几样
    private var sweeping: DragPick.Hooks {
        let app = app, chat = group.id
        return .init(can: { calm }, selecting: { app.ui.selecting }, picked: { app.ui.selection },
                     able: { m in !m.recalled && !m.isTip && !m.hidden },
                     set: { s in if !app.ui.selecting { app.ui.selecting = true }; app.ui.selection = s; MenuCenter.shared.confirming = false },
                     end: { seq in if let seq { MenuCenter.shared.anchor = (chat, seq) } else { app.ui.stopSelecting() } },
                     tap: { m, shift in MenuActions.pick(m.seq, chat, app, shift: shift) })
    }
    /// 上面没有盖着别的层
    private var calm: Bool {
        let ui = app.ui
        return ui.tab == .chats && ui.menu == nil && ui.sheet == nil && ui.viewer == nil && ui.pages.isEmpty && ChatPeek.shared.chat == nil && RowPanelState.shared.stack.isEmpty && ConfirmCenter.shared.current == nil
    }
    /// 现在能不能左滑回复：多选中、上面盖着别的层时不能
    private var swipes: Bool { calm && !app.ui.selecting }
}
