import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ChatCore

/// 右边的聊天区。从下往上叠：聊天背景 → 消息列表（铺满）→ 浮着的顶栏一列（顶栏、搜索条、置顶条、断线提示）和输入区。
/// 顶栏和输入区是盖在消息上面的：消息从它们下面滚过去，所以列表的头尾各垫一行空白让开位置
struct ConversationPane: View {
    @Environment(AppModel.self) private var app
    let group: ChatGroup
    @State private var atBottom = true
    @State private var dock = UnreadDock()
    @State private var toEnd = 0
    /// 上下两头被浮层盖住多高（量出来的）
    @State private var topInset: CGFloat
    @State private var bottomInset: CGFloat
    @State private var moreOpen = false
    @State private var dropping = false
    @State private var width: CGFloat = 700
    init(group: ChatGroup) {
        self.group = group
        // 用这个会话上次量到的高度起步：从固定的数起步的话，量出真值后列表头尾要再改一次
        let last = ConversationLayout.insets[group.id]
        _topInset = State(initialValue: last?.top ?? 72); _bottomInset = State(initialValue: last?.bottom ?? 58)
    }
    private var store: ChatStore { app.store }
    private var conv: Conversation { store.conversations[group.id] ?? Conversation() }
    /// 截图检查时摆出平时摆不出来的样子（setting:probe.offline=1 断线条、setting:probe.error=1 取不到消息）；平时不起作用
    private func probe(_ flag: String) -> Bool { app.probing && app.settings.flag(flag) }

    var body: some View {
        let c = conv
        let draft = ComposerMemory.draft(group.id, store: store)
        let (rows, ends) = RowGroups.shared.rows(group.id, app: app)
        ZStack {
            ChatWallpaper(style: app.settings.wallpaper).equatable()
            content(rows, ends, c)
            top.frame(maxHeight: .infinity, alignment: .top)
            // 输入区的面板（附件、表情、话术）开着时，点别处收起
            if draft.panel != nil { Color.black.opacity(0.001).onTapGesture { draft.panel = nil } }
            bottom(draft).frame(maxHeight: .infinity, alignment: .bottom)
            if moreOpen {
                Color.black.opacity(0.001).onTapGesture { moreOpen = false }
                ConversationMoreMenu(group: group) { moreOpen = false }
                    .padding(.top, AppShell.topInset + ConversationHeader.height + 6).padding(.trailing, 12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .transition(.opacity)
            }
            if dropping { dropHint }
        }
        .animation(.easeOut(duration: 0.14), value: moreOpen)
        .animation(.easeOut(duration: 0.14), value: draft.panel)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onDrop(of: [.fileURL, .image], isTargeted: $dropping) { providers in drop(providers, into: draft); return true }
        .clipped()
    }

    // ---- 浮在上面的一列 ----
    private var top: some View {
        VStack(spacing: 8) {
            ConversationHeader(group: group, moreOpen: $moreOpen, compact: width < ConversationLayout.narrow)
            if app.ui.chatSearch != nil { ConversationSearchBar(chat: group.id, compact: width < 640).transition(.opacity) }
            PinnedBar(chat: group.id)
            if store.disconnected || probe("probe.offline") {
                HStack(spacing: 7) { Image(systemName: "wifi.exclamationmark"); Text("连接中断：新消息暂时取不到，恢复后自动继续").lineLimit(1) }
                    .font(.system(size: 12.5)).foregroundStyle(Theme.warn).padding(.horizontal, 14).frame(height: 30).background(Theme.warnSoft, in: .capsule).glass(Capsule())
            }
        }
        .padding(.horizontal, 12).padding(.top, AppShell.topInset)
        .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded() } action: { topInset = $0; ConversationLayout.insets[group.id] = (topInset, bottomInset) }
        .animation(.easeOut(duration: 0.14), value: app.ui.chatSearch != nil)
    }

    @ViewBuilder private func bottom(_ draft: ComposerDraft) -> some View {
        Group { if app.ui.selecting { SelectionBar(chat: group.id) } else { ComposerBar(group: group, draft: draft) } }
            .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded() } action: { bottomInset = $0; ConversationLayout.insets[group.id] = (topInset, bottomInset); if app.ui.composerHeight != $0 { app.ui.composerHeight = $0 } }
    }

    // ---- 中间 ----
    @ViewBuilder private func content(_ rows: [Row], _ ends: Set<String>, _ c: Conversation) -> some View {
        if let e = c.error ?? (probe("probe.error") ? "服务器暂时没有回应（示例）" : nil) {
            note {
                Image(systemName: "exclamationmark.icloud").font(.system(size: 28, weight: .light)).foregroundStyle(Theme.warn)
                Text(group.isDirect ? "这个会话的消息没有取到" : "这个群的消息没有取到").font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.text)
                Text("原因：\(e)").font(.system(size: 12.5)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                Button { Task { await store.loadLatest(group.id) } } label: { Text("重试").font(.system(size: 13, weight: .regular)).foregroundStyle(.white).padding(.horizontal, 18).frame(height: 30).background(Theme.accent, in: .capsule).contentShape(.capsule) }.buttonStyle(.plain).padding(.top, 4)
            }
        } else if !c.loaded {
            ProgressView().controlSize(.small).padding(12).glass(Circle()).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if rows.isEmpty {
            note {
                Image(systemName: "bubble.left.and.bubble.right").font(.system(size: 28, weight: .light)).foregroundStyle(Theme.faint)
                Text(group.isDirect ? "还没有聊过" : "这个群还没有消息").font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.text)
                Text(store.canWrite ? "在下面写一句，打个招呼" : "有人发言后会出现在这里").font(.system(size: 12.5)).foregroundStyle(Theme.muted)
            }
        } else {
            // 列表不伸进窗口最上面的标题栏那一条：伸进去的话系统会给滚动区加它自己的标题栏效果（macOS 26），窗口截图也会整张变空。
            // 顶栏本身比这一条高，消息照样是从顶栏下面滚过去的
            list(rows, ends, c).padding(.top, ConversationLayout.titleBar)
        }
    }
    /// 中间的一小块说明（取不到、空群）
    private func note<V: View>(@ViewBuilder _ inner: () -> V) -> some View {
        VStack(spacing: 8) { inner() }.padding(.horizontal, 26).padding(.vertical, 22).frame(maxWidth: 340).glass(RoundedRectangle(cornerRadius: 18))
            .padding(.top, topInset).padding(.bottom, bottomInset).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func list(_ rows: [Row], _ ends: Set<String>, _ c: Conversation) -> some View {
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
            return app.store.selected == id && app.store.viewing && app.store.window == .active && app.ui.pages.isEmpty && app.ui.viewer == nil
        }
        dock.sync(store, group.id, messages: c.messages, line: line, hidden: app.local.data.hiddenMessages[group.id] ?? [])
        return MessageTable(rows: padded, toEnd: toEnd, jump: jump, extra: extra,
                            reach: c.messages.first?.seq ?? 0, atBottom: $atBottom, onNearTop: { Task { await store.loadOlder(group.id) } },
                            onMenu: { r, p in if case let .message(m, mine, _, _, _) = r { app.ui.menu = MenuTarget(chat: group.id, message: m, mine: mine, point: p) } },
                            onDouble: { r in if case let .message(m, _, _, _, _) = r, !app.ui.selecting { app.reply(to: m, in: group.id) } },
                            pick: TextPicker.Hooks(can: { !app.ui.selecting }, menuOpen: { app.ui.menu != nil }, tap: { RichText.act($0, app) }, copy: { app.copy($0); app.toast("已复制") }),
                            // 行高和字号、大表情、是否在多选（左边多一个选择圈）有关：这些变了就当成另一份
                            cache: "\(group.id)|\(app.settings.textSize)|\(app.settings.largeEmoji)|\(app.ui.selecting)", stopAtUnread: line != nil, dock: dock) { r in
            if let h = ConversationLayout.gapHeight(r) { Color.clear.frame(height: h) }
            else { RowView(row: r, chat: group.id, end: ends.contains(r.id)).environment(app).environment(\.imageLoader, app.loader) }
        }
        .overlay(alignment: .top) { if c.loadingOlder { ProgressView().controlSize(.small).padding(8).glass(Circle()).padding(.top, max(0, topInset - ConversationLayout.titleBar) + 8) } }
        .overlay(alignment: .bottomTrailing) { UnreadButtons(chat: group.id, dock: dock, atBottom: atBottom) { toEnd += 1 }.padding(.trailing, 14).padding(.bottom, bottomInset + 8) }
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
        .onChange(of: c.outgoing.count) { a, b in if b > a { toEnd += 1 } }
        // initial：列表刚建出来就带着的跳转（从别处跳到还没打开的会话）也要闪一下
        .onChange(of: app.ui.jump, initial: true) { _, j in
            guard let j, j.chat == group.id else { return }
            app.ui.flash = j.seq
            Task { try? await Task.sleep(for: .seconds(1.6)); if app.ui.flash == j.seq { app.ui.flash = nil } }
        }
        // 跳转用完要清：留着的话，下次回到这个会话（列表重建）会又跳回这条旧的
        .onDisappear { if app.ui.jump?.chat == group.id { app.ui.jump = nil } }
    }

    // ---- 把图片拖进来 ----
    private var dropHint: some View {
        VStack(spacing: 8) {
            Image(systemName: "photo.on.rectangle.angled").font(.system(size: 30, weight: .light)).foregroundStyle(Theme.accent)
            Text(store.canWrite ? "松手，把图片放进待发区" : "现在是只读，不能发图片").font(.system(size: 14, weight: .regular)).foregroundStyle(Theme.text)
            if store.canWrite { Text("一次最多 \(PendingImage.maxCount) 张，点发送才会发出去").font(.system(size: 12)).foregroundStyle(Theme.muted) }
        }
        .padding(.horizontal, 30).padding(.vertical, 24).glass(RoundedRectangle(cornerRadius: 18))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.accent.opacity(0.08))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.accent.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [7, 5])).padding(8))
        .allowsHitTesting(false)
    }
    private func drop(_ providers: [NSItemProvider], into draft: ComposerDraft) {
        Task { @MainActor in
            var found: [PendingImage] = []
            for p in providers.prefix(PendingImage.maxCount * 2) {
                if let url = await ConversationLayout.fileURL(p) { if let img = PendingImage.make(file: url) { found.append(img) } }
                else if let d = await ConversationLayout.imageData(p), let img = PendingImage.make(d, name: "拖进来的图片") { found.append(img) }
            }
            if found.isEmpty { app.toast("拖进来的不是图片。发文件是演示功能，要有接口后才能真的用") } else { draft.add(found, tried: providers.count, app: app) }
        }
    }
}

enum ConversationLayout {
    enum Edge { case top, bottom }
    /// 每个会话上次量到的顶栏、输入区高度
    @MainActor static var insets: [String: (top: CGFloat, bottom: CGFloat)] = [:]
    /// 窗口最上面属于标题栏的高度（窗口没有标题栏，但系统仍然把这一条当标题栏区域）
    static let titleBar: CGFloat = 32
    /// 聊天区窄到这个数以下（窗口最小、又开着群资料）时，顶栏只留头像和名字
    static let narrow: CGFloat = 420
    /// 列表头尾垫的空白行。借用「日期」这一种行（高度写在 label 里，变了列表会重新量），
    /// 这样不用改消息列表和行的类型；画的时候在 ConversationPane 里拦下来，不交给 RowView
    static func gap(_ edge: Edge, _ height: CGFloat) -> Row { .day(key: edge == .top ? Int.min : Int.max, label: String(Int(height.rounded()))) }
    static func gapHeight(_ r: Row) -> CGFloat? {
        guard case let .day(key, label) = r, key == Int.min || key == Int.max else { return nil }
        return CGFloat(Int(label) ?? 0)
    }

    static func fileURL(_ p: NSItemProvider) async -> URL? {
        guard p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) else { return nil }
        return await withCheckedContinuation { c in _ = p.loadObject(ofClass: URL.self) { u, _ in c.resume(returning: u) } }
    }
    static func imageData(_ p: NSItemProvider) async -> Data? {
        guard p.hasItemConformingToTypeIdentifier(UTType.image.identifier) else { return nil }
        return await withCheckedContinuation { c in _ = p.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { d, _ in c.resume(returning: d) } }
    }
}
