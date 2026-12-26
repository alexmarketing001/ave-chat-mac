import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ChatCore

/// 右边的聊天区。从下往上叠：聊天背景（在 DetailArea 里，换会话时不重建）→ 消息列表（铺满）→ 浮着的顶栏一列（顶栏、搜索条、置顶条、断线提示）和输入区。
/// 顶栏和输入区是盖在消息上面的：消息从它们下面滚过去，所以列表的头尾各垫一行空白让开位置
struct ConversationPane: View {
    // 没写 private 的几样，消息列表那一半（ConversationList.swift）也要用
    @Environment(AppModel.self) var app
    let group: ChatGroup
    @State var atBottom = true
    @State var dock = UnreadDock()
    @State var toEnd = 0
    /// 上下两头被浮层盖住多高（量出来的）
    @State var topInset: CGFloat
    @State var bottomInset: CGFloat
    /// 输入区、多选条各自量到的高
    @State private var barHeights: [Bool: CGFloat] = [:]
    @State private var moreOpen = false
    @State private var dropping: DropSight?
    /// 从上一个会话量到的起步，不然每换一次会话都要为它再画一遍
    @State private var width = ConversationLayout.size.width
    @State private var height = ConversationLayout.size.height
    @Namespace private var space
    init(group: ChatGroup) {
        self.group = group
        // 用这个会话上次量到的高度起步：从固定的数起步的话，量出真值后列表头尾要再改一次
        let last = ConversationLayout.insets[group.id]
        _topInset = State(initialValue: last?.top ?? 72); _bottomInset = State(initialValue: last?.bottom ?? 58)
    }
    var store: ChatStore { app.store }
    private var conv: Conversation { store.conversations[group.id] ?? Conversation() }
    /// 截图检查时摆出平时摆不出来的样子（setting:probe.offline=1 断线条、setting:probe.error=1 取不到消息）；平时不起作用
    private func probe(_ flag: String) -> Bool { app.probing && app.settings.flag(flag) }

    var body: some View {
        let c = conv
        let draft = ComposerMemory.draft(group.id, store: store)
        let (rows, ends) = RowGroups.shared.rows(group.id, app: app)
        ZStack {
            content(rows, ends, c)
            ChatEdges(style: app.settings.wallpaper, top: topInset, bottom: bottomInset).equatable()
            // 顶栏里带着「更多」的菜单，菜单开着时要盖在最上面
            top.frame(maxHeight: .infinity, alignment: .top).zIndex(moreOpen ? 2 : 0)
            // 输入区的面板（附件、表情、话术）开着时，点别处收起
            if draft.panel != nil { Color.black.opacity(0.001).onTapGesture { draft.panel = nil } }
            bottom(draft).frame(maxHeight: .infinity, alignment: .bottom)
            if moreOpen { Color.black.opacity(0.001).onTapGesture { moreOpen = false }.zIndex(1) }
            ZStack { dropLayer }.animation(.easeOut(duration: 0.25), value: (probeDrop ?? dropping) != nil).zIndex(3)
        }
        .animation(Motion.pop, value: moreOpen)
        .animation(Motion.pop, value: draft.panel)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { width = $0.width; height = $0.height; ConversationLayout.size = $0 }
        .onDrop(of: ConversationDrop.types, delegate: ConversationDrop(sight: $dropping, height: height - max(0, bottomInset - ComposerGrow.top), canWrite: store.canWrite) { drop($0, $1, into: draft) })
        .clipped()
    }

    // ---- 浮在上面的一列 ----
    private var top: some View {
        VStack(spacing: 8) {
            ConversationHeader(group: group, moreOpen: $moreOpen).zIndex(1)
            // 几个条另成一组，不和顶栏放一起：「更多」的菜单会盖到它们上面，同一组里叠着的玻璃会粘成一块
            GlassGroup(spacing: 6) {
                VStack(spacing: 8) {
                    if app.ui.chatSearch != nil { ConversationSearchBar(chat: group.id, compact: width < 640).glassID("search", in: space).transition(.opacity) }
                    // 排在置顶条前面：「已在本机删除」小条和置顶列表都从置顶条底下往下挂，排在后面会被它们压住，同一组里叠着的玻璃会粘成一块
                    if store.disconnected || probe("probe.offline") {
                        HStack(spacing: 7) { Image(systemName: "wifi.exclamationmark"); Text("连接中断：新消息暂时取不到，恢复后自动继续").lineLimit(1) }
                            .font(.system(size: 12.5)).foregroundStyle(Theme.warn).padding(.horizontal, 14).frame(height: 30).background(Theme.warnSoft, in: .capsule).glass(Capsule())
                    }
                    PinnedBar(chat: group.id)
                }
            }.allowsHitTesting(!moreOpen)
        }
        .padding(.horizontal, 12).padding(.top, AppShell.topInset)
        .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded() } action: { topInset = $0; ConversationLayout.insets[group.id] = (topInset, bottomInset) }
        .animation(Motion.pop, value: app.ui.chatSearch != nil)
    }

    @ViewBuilder private func bottom(_ draft: ComposerDraft) -> some View {
        // 换的那一下两块都在。玻璃分组放在输入区自己里面，不套在这外面，原因见 PaneBottom
        PaneBottom {
            if app.ui.selecting { measured(SelectionBar(chat: group.id), true).transition(ConversationLayout.swap) } else { measured(ComposerBar(group: group, draft: draft).equatable(), false).transition(ConversationLayout.swap) }
        }
        .animation(Motion.pop, value: app.ui.selecting)
        // 动画没走完就又换回去时，回来的还是原来那一块，高没变就不会再报一次：用记着的
        .onChange(of: app.ui.selecting) { _, on in if let h = barHeights[on] { settle(h) } }
    }
    /// 各量各的高：外面套的那层在动画走完之前是两块里高的那个。只认现在该显示的那一块报的
    private func measured(_ v: some View, _ selecting: Bool) -> some View {
        v.onGeometryChange(for: CGFloat.self) { $0.size.height.rounded() } action: { barHeights[selecting] = $0; if app.ui.selecting == selecting { settle($0) } }
    }
    private func settle(_ h: CGFloat) {
        if bottomInset != h { bottomInset = h }
        ConversationLayout.insets[group.id] = (topInset, h); if app.ui.composerHeight != h { app.ui.composerHeight = h }
    }

    // ---- 中间 ----
    @ViewBuilder private func content(_ rows: [Row], _ ends: Set<String>, _ c: Conversation) -> some View {
        if let e = c.error ?? (probe("probe.error") ? "服务器暂时没有回应（示例）" : nil) {
            note {
                Image(systemName: "exclamationmark.icloud").font(.system(size: 28, weight: .light)).foregroundStyle(Theme.warn)
                Text(group.isDirect ? "这个会话的消息没有取到" : "这个群的消息没有取到").font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.text)
                Text("原因：\(e)").font(.system(size: 12.5)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                Button { Task { await store.loadLatest(group.id) } } label: { Text("重试").font(.system(size: 13, weight: .regular)).foregroundStyle(.white).padding(.horizontal, 18).frame(height: 30).background(Theme.accentSolid, in: .capsule).contentShape(.capsule) }.buttonStyle(.plain).padding(.top, 4)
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
        VStack(spacing: 8) { inner() }.padding(.horizontal, 26).padding(.vertical, 22).frame(maxWidth: 340).glassPanel(18).glassFollowsLook()
            .padding(.top, topInset).padding(.bottom, bottomInset).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // ---- 把图片拖进来 ----
    /// 拖着时盖在消息上的提示。输入区不盖：在那里松手都是放进待发区（见 DropSight.zone），上面那块跟着亮
    @ViewBuilder private var dropLayer: some View {
        if let s = probeDrop ?? dropping { ConversationDropLayer(sight: s).padding(.bottom, max(0, bottomInset - ComposerGrow.top)).transition(.opacity) }
    }
    /// 截图检查用：setting:probe.drop=pending / send / other / readonly 摆出拖着东西的样子
    private var probeDrop: DropSight? {
        guard app.probing else { return nil }
        switch app.settings.extra["probe.drop"] {
        case "pending": return DropSight(kind: .images, zone: .pending)
        case "send": return DropSight(kind: .images, zone: .send)
        case "other": return DropSight(kind: .other)
        case "readonly": return DropSight(kind: .readOnly)
        default: return nil
        }
    }
    private func drop(_ providers: [NSItemProvider], _ zone: DropSight.Zone, into draft: ComposerDraft) {
        let chat = group.id
        Task { @MainActor in
            let found = await ConversationLayout.images(from: providers)
            if found.isEmpty { app.toast("拖进来的不是图片。发文件是演示功能，要有接口后才能真的用"); return }
            guard zone == .send else { draft.add(found, tried: providers.count, app: app); PhotoDesk.show(app); return }
            if found.count > PendingImage.maxCount { app.toast("一次最多发 \(PendingImage.maxCount) 张，多出来的 \(found.count - PendingImage.maxCount) 张没有发") }
            await ImageSend.run(Array(found.prefix(PendingImage.maxCount)), to: chat, app)
        }
    }
}

/// 消息滚到顶栏那一摞、输入区底下之前先淡掉，条上的字才不会和消息挤在一起，几条之间的缝里也不露半截字。
/// 做法是把聊天背景再盖一份在消息上，只留上下两头：和真的背景严丝合缝，看着就是消息自己淡了。
/// 不给消息列表加遮罩：那样每滚一帧整个列表都要多画一遍，这一份画好就不动了
private struct ChatEdges: View, Equatable {
    let style: String, top: CGFloat, bottom: CGFloat
    /// 从看得清到淡没走多长；其中有多少在条的外面
    private static let reach: CGFloat = 24, out: CGFloat = 10
    nonisolated static func == (a: Self, b: Self) -> Bool { a.style == b.style && a.top == b.top && a.bottom == b.bottom }
    var body: some View {
        GeometryReader { g in
            VStack(spacing: 0) {
                Strip(style: style, pane: g.size, height: max(Self.reach, top + Self.out), top: true).equatable()
                Spacer(minLength: 0)
                // bottom 里有输入区上面空着的那一截
                Strip(style: style, pane: g.size, height: max(Self.reach, bottom - ComposerGrow.top + Self.out), top: false).equatable()
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
    /// 一头的那一条。只画这么高的一条，不是整块画好再裁：整块的话每个会话要多占一张和聊天区一样大的图，输入框每长一行还要全部重画
    private struct Strip: View, Equatable {
        let style: String, pane: CGSize, height: CGFloat, top: Bool
        nonisolated static func == (a: Self, b: Self) -> Bool { a.style == b.style && a.pane == b.pane && a.height == b.height && a.top == b.top }
        var body: some View {
            let from = top ? 0 : pane.height - height
            ChatWallpaper(style: style, rows: from...(from + height)).frame(width: pane.width, height: pane.height).offset(y: -from)
                .frame(width: pane.width, height: height, alignment: .top).clipped()
                .mask {
                    VStack(spacing: 0) {
                        if top { Color.black }
                        LinearGradient(gradient: .eased(.black), startPoint: top ? .bottom : .top, endPoint: top ? .top : .bottom).frame(height: ChatEdges.reach)
                        if !top { Color.black }
                    }
                }.drawingGroup()
        }
    }
}

enum ConversationLayout {
    enum Edge { case top, bottom }
    /// 每个会话上次量到的顶栏、输入区高度
    @MainActor static var insets: [String: (top: CGFloat, bottom: CGFloat)] = [:]
    /// 聊天区上次量到的大小
    @MainActor static var size = CGSize(width: 700, height: 700)
    /// 窗口最上面属于标题栏的高度（窗口没有标题栏，但系统仍然把这一条当标题栏区域）
    static let titleBar: CGFloat = 32
    /// 菜单、列表：从挨着按钮的那个角长出来，收起时只淡掉。自己带 .grows 的面板用 PanelGrow.transition
    /// 长出来时不调整块的透明度：半透明的玻璃糊不住后面的字，头一帧会和菜单的字叠在一起
    @MainActor static func grow(_ corner: UnitPoint) -> AnyTransition {
        Motion.reduced ? .opacity : .asymmetric(insertion: .scale(scale: PanelGrow.from, anchor: corner).animation(PanelGrow.come), removal: .opacity.animation(PanelGrow.go))
    }
    /// 多选条和输入区互相换：从下面浮上来、沉下去。不用缩放：输入框是系统的文字框，缩放过会留下半个点的偏移
    @MainActor static var swap: AnyTransition { Motion.reduced ? .opacity : .offset(y: 12).combined(with: .opacity) }
    /// 列表头尾垫的空白行。借用「日期」这一种行（高度写在 label 里，变了列表会重新量），
    /// 这样不用改消息列表和行的类型；画的时候在 ConversationPane 里拦下来，不交给 RowView
    static func gap(_ edge: Edge, _ height: CGFloat) -> Row { .day(key: edge == .top ? Int.min : Int.max, label: String(Int(height.rounded()))) }
    static func gapHeight(_ r: Row) -> CGFloat? {
        guard case let .day(key, label) = r, key == Int.min || key == Int.max else { return nil }
        return CGFloat(Int(label) ?? 0)
    }

    /// 拖进来的东西里有哪些是图片。拖到聊天区、拖到会话行上都用这一份
    @MainActor static func images(from providers: [NSItemProvider]) async -> [PendingImage] {
        var found: [PendingImage] = []
        for p in providers.prefix(PendingImage.maxCount * 2) {
            if let url = await fileURL(p) { if let img = PendingImage.make(file: url) { found.append(img) } }
            else if let d = await imageData(p), let img = PendingImage.make(d, name: "拖进来的图片") { found.append(img) }
        }
        return found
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
