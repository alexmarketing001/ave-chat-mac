import SwiftUI
import AppKit
import ChatCore

/// 整个窗口：没登录时是登录页，登录后是三栏（分组栏 | 列表 | 内容）
public struct RootView: View {
    @State private var app: AppModel
    public init(app: AppModel) { _app = State(initialValue: app) }
    public var body: some View {
        let store = app.store, set = app.settings
        // 主色、字号、字体是全局的静态值：变了以后整页重画
        let _ = { Theme.accentName = set.accent; Theme.textSize = set.textSize; TextFace.now = TextFace.current(set) }()
        pages
        .id("\(set.accent)-\(set.textSize)-\(TextFace.current(set))")
        .environment(app).environment(\.imageLoader, app.loader).modifier(PowerSaveHook(settings: set)).probeLook()
        // 最大也写上：不写的话系统每次问「窗口最小能多小」都要把整个界面量一遍，输入框长高时每一帧都问
        .frame(minWidth: ListFit.window, maxWidth: .infinity, minHeight: 560, maxHeight: .infinity).modifier(ListMeasure(app: app))
        .background { if Backstage.on { BackstageHook() } }
        .ignoresSafeArea()
        .onChange(of: LookClock.key(set), initial: true) { LookClock.shared.follow(set) }.onChange(of: LookFade.key(set)) { LookFade.run() }
        .task(id: ObjectIdentifier(store)) { app.sync(); watching(store); await store.start(); Probe.run(app) }
        .onChange(of: app.ui.tab, initial: true) { watching(store) }
        .onChange(of: app.ui.frame.hidesDetail) { watching(store) }
        .onChange(of: app.ui.pages.isEmpty && app.ui.viewer == nil) { watching(store) }
        .onChange(of: store.phase) { _, p in entered(p) }
        .onReceive(NotificationCenter.default.publisher(for: .chatCommand)) { n in AppCommands.run(n.object as? String ?? "", app) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in watching(store) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in watching(store) }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)) { _ in watching(store) }
        .onChange(of: DockBadge.text(app)) { _, t in NSApp.dockTile.badgeLabel = t }
        .onChange(of: store.toast) { _, t in if let t { app.ui.toast = t; store.toast = nil } }
    }
    /// 没登录、没连上、登录后的三种页面，加上各页共用的面板。单独拿出来：和 body 那一长串写在一起编译器算不动
    @ViewBuilder private var pages: some View { FillLayout { inside } }
    @ViewBuilder private var inside: some View {
        let store = app.store
        Group {
            switch store.phase {
            // 还没看过存着的登录：不知道有没有登录，只转圈，不画主界面的架子（那是 ShellGate 的事）
            case .checking: ZStack { if !store.known { Spinner(size: .page) } }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.canvas)
            case let .loggedOut(reason):
                LoginView(reason: reason)
                    // 退出那一刻要说的话（等着的转发没有发出去）：主界面已经不在了，在这里说
                    .overlay(alignment: .bottom) { if let t = app.ui.toast { ToastView(text: t).padding(.bottom, 28) } }
            case let .notice(title, detail):
                NoticeView(title: title, detail: detail)
                    // 退出登录会清掉存着的登录：先问一句（登录页、主界面各自挂了这一层，这一页也要有）
                    .overlay { ConfirmLayer() }
            case .ready: AppShell()
            }
        }
        .overlay { ShellGate() }
        // 面板挂在最外面这一层（要在 .environment 之前，面板里才拿得到 app）：没登录时「关于」「快捷键一览」也打得开
        .modifier(SheetHost(app: app))
    }
    /// 深浅色设在应用上，不用 preferredColorScheme：它卡住的是窗口自己的外观，选回「跟随系统」时清不掉，窗口会一直停在深色
    static func look(_ a: String) { NSApp.appearance = a == "dark" ? NSAppearance(named: .darkAqua) : a == "light" ? NSAppearance(named: .aqua) : nil }
    private func entered(_ p: ChatStore.Phase) {
        // 登录状态没了：界面回到刚进来的样子，免得下次登录还停在上次的页、带着上次的搜索词和面板
        if case .loggedOut = p { app.ui.reset(); RowPanelState.shared.close(); MenuCenter.shared.pinList = nil; RowHeightCache.clear() }
        // 已经进来了：「登录页一出来就打开登录网页」的标记不再作数，免得以后退出登录、会话过期时网页自己弹出来
        if case .loggedOut = p {} else if p != .checking { LoginView.openWebNext = false }   // 进来了，或停在「没有连上」页：都算已经离开登录页
    }
    /// 告诉数据层「现在有没有人在看」。应用切到前台 / 后台、窗口被挡住 / 收起 / 最小化、换页、换数据源都走这一个函数：
    /// 以前应用在最前就一律算在看，窗口收起来、停在通讯录或设置页时，新消息也被标成已读
    private func watching(_ s: ChatStore) {
        // 消息列表只有聊天页才在屏幕上；单栏停在列表上时也不在
        s.viewing = app.ui.tab == .chats && !app.ui.frame.hidesDetail
        s.covered = !app.ui.pages.isEmpty || app.ui.viewer != nil
        // 截图检查时窗口可能被挡住：当作在前台，照样取消息
        if app.probing { return }
        // 看大图时主窗口被自己的大图窗口盖着：人还在用，不算收起来
        let shown = ViewerStage.covering || NSApp.windows.contains { $0.canBecomeMain && $0.isVisible && !$0.isMiniaturized && $0.occlusionState.contains(.visible) }
        s.window = Self.pace(shown: shown, active: NSApp.isActive)
    }
    /// 主窗口看不见（收起、最小化、全被挡住）= hidden；看得见但应用不在最前 = visible；都满足才是 active
    static func pace(shown: Bool, active: Bool) -> PollPace.Window { !shown ? .hidden : active ? .active : .visible }
}

/// 给多大就填多大，几层叠着。和 ZStack 的差别是不去问里面要多大：窗口每排一次版都会从最外面问起，
/// 用 ZStack 的话，敲一个字也要把整个界面的大小、对齐多量两遍
struct FillLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions(by: CGSize(width: 1180, height: 780)) }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) { for v in subviews { v.place(at: CGPoint(x: b.midX, y: b.midY), anchor: .center, proposal: ProposedViewSize(b.size)) } }
    func explicitAlignment(of guide: HorizontalAlignment, in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGFloat? { nil }
    func explicitAlignment(of guide: VerticalAlignment, in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGFloat? { nil }
}

struct AppShell: View {
    @Environment(AppModel.self) private var app
    /// 分组栏现在占多宽：分组放到列表上面时它收起来
    static func rail(_ app: AppModel) -> CGFloat { app.settings.foldersOnTop ? 0 : railWidth }
    /// 新系统上分组栏是一块内缩的玻璃，四周要留边，宽一点
    /// listWidth：列表刚装好时的宽度；现在多宽看 ui.frame（见 ListWidth.swift）
    static let railWidth: CGFloat = GlassLook.native ? 78 : 72, listWidth: CGFloat = ListFit.normal, topInset: CGFloat = 12
    /// 内容区顶到窗口左上角时（单栏），它左上角的按钮要让开红黄绿多少
    static let lights: CGFloat = 74
    /// 内容区左边占掉多宽
    static func aside(_ app: AppModel) -> CGFloat { app.ui.frame.single ? 0 : rail(app) + app.ui.frame.box.list + 1 }
    /// 有未读的会话数：服务器算出来的，加上手动「标为未读」（仅本机）的。标签栏红点、程序坞角标用它，和分组栏角标一个口径
    static func unreadChats(_ app: AppModel) -> Int { unreadChats(app.store.groups, marks: app.local.data.unreadMarks) { app.store.unread($0) } }
    static func unreadChats(_ groups: [ChatGroup], marks: Set<String>, unread: (ChatGroup) -> Int) -> Int { groups.filter { unread($0) > 0 || marks.contains($0.id) }.count }
    var body: some View {
        let ui = app.ui, f = ui.frame, single = f.single
        Group {
            if single { SlideStage(single: true) } else {
                HStack(spacing: 0) {
                    // 比竖线还靠上：头像列里搜索时它展开盖在竖线和聊天上面
                    ListSide().zIndex(2)
                    Rectangle().fill(Theme.line).frame(width: 1).zIndex(1)
                    // 群资料、个人资料、聊天分组页从右边滑进来盖满内容区：下面的聊天区不拆，返回时滚动位置、草稿都还在
                    SlideStage()
                }
                .overlay(alignment: .topLeading) { if !f.peeking { ListHandle(app: app).frame(width: ListFit.grip).offset(x: Self.aside(app) - 0.5 - ListFit.grip / 2) } }
            }
        }
        .modifier(ListMeasure(app: app))
        .background { DetailKeeper() }
        // 分组栏换位置时内容区边上会露出一条底：和盖着的那页同一个颜色才看不出来
        .background(ui.pages.isEmpty ? Theme.canvas : Theme.page)
        .overlay { RowPanelLayer() }
        .overlay { FlightDeck().allowsHitTesting(false).ignoresSafeArea() }
        .overlay { if ui.menu != nil { MessageMenuLayer() } }
        .overlay { ChatPeekLayer() }
        .overlay { QuickSwitcherLayer() }
        .overlay { SettingsOverlay() }
        // 提示条放在内容区的底部、输入框上面：放顶上会压住置顶消息条、群内搜索条；左边让开分组栏和列表栏，相对内容区居中
        // 转发的撤销条在提示条下面，两条同时在时提示条往上让
        .overlay(alignment: .bottom) { VStack(spacing: 8) { if let t = ui.toast { ToastView(text: t) }; ForwardBar() }.padding(.bottom, ui.tab == .chats && ui.pages.isEmpty && !f.hidesDetail ? max(84, ui.composerHeight + 26) : 84).padding(.leading, Self.aside(app)).padding(.horizontal, 12) }
        .animation(.easeOut(duration: 0.16), value: ui.toast)
        // 换页时把盖在上面的几层都收起来，不然会盖到通讯录、设置页上。放在这里：点标签栏、菜单、提示里的跳转都管得到
        .onChange(of: ui.pages) { _, p in
            // 打开时放下输入框的焦点，不然接着打的字会进到看不见的草稿里；回来再还给它（群内搜索开着时归搜索框，见 ConversationSearchBar）
            if !p.isEmpty { Dictation.shared.stop(); RowPanelState.shared.close(); NSApp.keyWindow?.makeFirstResponder(nil) } else if ui.tab == .chats, ui.chatSearch == nil { ui.focusTick += 1 }
        }
        .onChange(of: ui.tab) {
            ui.menu = nil; ui.viewer = nil; Dictation.shared.stop(); RowPanelState.shared.close(); MenuCenter.shared.pinList = nil
            // 头像列里展开的搜索在换标签时已经收回去了（见 UIState.tab），搜索词也不留：一列头像里放不下搜索结果
            if f.box.mode == .narrow { ChatListState.shared.clear() }
        }
        // 大图盖上来、单栏退回列表：听写条看不见了，话筒也关
        .onChange(of: ui.viewer != nil || f.hidesDetail) { _, on in if on { Dictation.shared.stop() } }
    }
}

/// 记着右边露着什么。单独一块：它要看选中的会话，写在 AppShell 里的话，每切一次会话整个外壳都要重算
private struct DetailKeeper: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let ui = app.ui, f = ui.frame, some = app.store.selected != nil
        Color.clear
            // 窗口拖窄成单栏的那一刻，正看着的那一页接着看
            .onChange(of: "\(ui.tab.rawValue)|\(some)|\(ui.contact ?? "")|\(f.single)", initial: true) {
                if !f.single { f.detail = ui.tab == .chats ? app.store.selected != nil : ui.tab == .settings || ui.contact != nil }
            }
            // 单栏时会话不是点出来的，是启动时恢复的（或者换了数据源重新选的）：直接给看，不然下面那句会把它当成「回到列表了」放下
            .onChange(of: some, initial: true) { _, now in if now, f.single, ui.tab == .chats { f.detail = true } }
            // 单栏回到列表：滑出去以后才真的放下这个会话，不然滑到一半里面就空了。放下以后它的新消息照常算未读
            .task(id: f.hidesDetail && ui.tab == .chats && some) {
                guard f.hidesDetail, ui.tab == .chats, app.store.selected != nil else { return }
                try? await Task.sleep(for: .seconds(SlideSpring.settle + 0.12))
                if !Task.isCancelled, f.hidesDetail { app.store.close() }
            }
    }
}

/// 右边内容区平时的样子：聊天、通讯录的一页、设置的一页。放在 SlideStage 里，群资料、个人资料、聊天分组页从它上面滑过来
struct DetailArea: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        // 单栏时回列表的按钮：聊天的在它自己的顶栏里，设置、通讯录的一页在这里给
        page.overlay(alignment: .topLeading) { if app.ui.frame.single, app.ui.tab != .chats, SettingsDepth.shared.page == nil { PageBack { app.ui.toList() } } }
    }
    @ViewBuilder private var page: some View {
        switch app.ui.tab {
        case .chats:
            if let g = app.store.group(app.store.selected) {
                // 背景放在聊天区外面：换会话时聊天区整块重建，背景和是哪个会话无关，不跟着重画。
                // 窗口改过大小的，下一次换会话时重建一次：按旧大小画的那一张系统会一直留着，十来 MB
                ZStack {
                    ChatWallpaper(style: app.settings.wallpaper).equatable().id("\(ConversationLayout.size)")
                    ConversationPane(group: g).id(g.id)
                }
            } else { EmptyNote(icon: "bubble.left.and.bubble.right", title: "选一个会话开始聊天", detail: app.store.groups.isEmpty ? "你的 App 账号还没有加入任何群" : "").background(Theme.wall) }
        case .contacts: ContactDetail()
        case .settings: SettingsDetail()
        }
    }
}

/// 提示条。过几秒自己收；带按钮的（「在访达中显示」「撤销」）停久一点、能点，不带的不挡鼠标。主窗口和看大图的窗口各画一条
struct ToastView: View {
    @Environment(AppModel.self) private var app
    let text: String
    /// 平时停多久、带按钮时停多久
    static let stay = 3.2, stayWithButton = 4.0
    var body: some View {
        let native = GlassLook.native, act = app.ui.toastButton, side: CGFloat = native ? 16 : 14
        let line = HStack(spacing: 12) {
            Text(text).font(.system(size: 13)).foregroundStyle(native ? Theme.text : .white).multilineTextAlignment(.center)
            if let act {
                Button { app.ui.toast = nil; act.run() } label: {
                    Text(act.title).font(.system(size: 13, weight: .medium)).foregroundStyle(native ? Theme.accentInk : Color(red: 0.62, green: 0.72, blue: 1)).lineLimit(1).fixedSize().padding(.vertical, 4).contentShape(.rect)
                }.buttonStyle(.press)
            }
        }.padding(.horizontal, side).padding(.vertical, act == nil ? (native ? 9 : 8) : 5)
        Group {
            if native { line.glass(RoundedRectangle(cornerRadius: 17, style: .continuous), tint: Theme.card.opacity(0.5)) } else { line.background(.black.opacity(0.8), in: .rect(cornerRadius: 12)) }
        }
        .frame(maxWidth: 460).allowsHitTesting(act != nil)
        .task(id: app.ui.toastTick) { try? await Task.sleep(for: .seconds(act == nil ? Self.stay : Self.stayWithButton)); if !Task.isCancelled, app.ui.toast == text { app.ui.toast = nil } }
        .transition(Motion.appear(.move(edge: .bottom)))
    }
}
