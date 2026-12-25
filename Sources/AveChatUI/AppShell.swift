import SwiftUI
import AppKit
import ChatCore

/// 整个窗口：没登录时是登录页，登录后是三栏（分组栏 | 列表 | 内容）
public struct RootView: View {
    @State private var app: AppModel
    public init(app: AppModel) { _app = State(initialValue: app) }
    public var body: some View {
        let store = app.store, set = app.settings
        // 主色、字号是全局的静态值：变了以后整页重画
        let _ = { Theme.accentName = set.accent; Theme.textSize = set.textSize }()
        pages
        .id("\(set.accent)-\(set.textSize)")
        .environment(app).environment(\.imageLoader, app.loader)
        .frame(minWidth: 920, minHeight: 560)
        .ignoresSafeArea()
        .onChange(of: set.appearance, initial: true) { _, a in Self.look(a) }
        .task(id: ObjectIdentifier(store)) { app.sync(); watching(store); await store.start(); Probe.run(app) }
        .onChange(of: app.ui.tab, initial: true) { watching(store) }
        .onChange(of: app.ui.pages.isEmpty && app.ui.viewer == nil) { watching(store) }
        .onChange(of: store.phase) { _, p in entered(p) }
        .onChange(of: set.allowSend) { app.sync() }.onChange(of: set.allowRead) { app.sync() }
        .onReceive(NotificationCenter.default.publisher(for: .chatCommand)) { n in AppCommands.run(n.object as? String ?? "", app) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in watching(store) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in watching(store) }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)) { _ in watching(store) }
        .onChange(of: AppShell.unreadChats(app)) { _, n in NSApp.dockTile.badgeLabel = n > 0 && set.flag("dockBadge", true) ? "\(n)" : nil }
        .onChange(of: store.toast) { _, t in if let t { app.ui.toast = t; store.toast = nil } }
    }
    /// 没登录、没连上、登录后的三种页面，加上各页共用的面板。单独拿出来：和 body 那一长串写在一起编译器算不动
    @ViewBuilder private var pages: some View {
        let store = app.store
        @Bindable var ui = app.ui
        Group {
            switch store.phase {
            case .checking: ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.canvas)
            case let .loggedOut(reason): LoginView(reason: reason)
            case let .notice(title, detail):
                VStack(spacing: 10) { Text(title).font(.system(size: 16, weight: .medium)); Text(detail).foregroundStyle(Theme.muted); HStack { Button("再试一次") { Task { await store.retryEnter() } }; Button("退出登录") { SettingsActions.signOut(app) } }.padding(.top, 8) }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.canvas)
                    // 退出登录会清掉钥匙串里的会话：先问一句（登录页、主界面各自挂了这一层，这一页也要有）
                    .overlay { ConfirmLayer() }
            case .ready: AppShell()
            }
        }
        // 面板挂在最外面这一层（要在 .environment 之前，面板里才拿得到 app）：没登录时「关于」「快捷键一览」也打得开
        .sheet(item: $ui.sheet) { kind in
            switch kind {
            case let .forward(chat, seqs): ForwardSheet(chat: chat, seqs: seqs)
            case .newChat: NewChatSheet()
            case .shortcuts: ShortcutsSheet()
            case let .reactions(chat, seq): ReactionsSheet(chat: chat, seq: seq)
            case .about: AboutSheet()
            }
        }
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
        // 消息列表只有聊天页才在屏幕上
        s.viewing = app.ui.tab == .chats
        s.covered = !app.ui.pages.isEmpty || app.ui.viewer != nil
        // 截图检查时窗口可能被挡住：当作在前台，照样取消息
        if app.probing { return }
        let shown = NSApp.windows.contains { $0.canBecomeMain && $0.isVisible && !$0.isMiniaturized && $0.occlusionState.contains(.visible) }
        s.window = Self.pace(shown: shown, active: NSApp.isActive)
    }
    /// 主窗口看不见（收起、最小化、全被挡住）= hidden；看得见但应用不在最前 = visible；都满足才是 active
    static func pace(shown: Bool, active: Bool) -> PollPace.Window { !shown ? .hidden : active ? .active : .visible }
}

struct AppShell: View {
    @Environment(AppModel.self) private var app
    /// 分组栏现在占多宽：分组放到列表上面时它收起来
    static func rail(_ app: AppModel) -> CGFloat { app.settings.foldersOnTop ? 0 : railWidth }
    /// 收起来、走完动画以后就不画了，免得每来一条消息还替看不见的它算一遍角标
    @State private var railGone = false
    static let railWidth: CGFloat = 72, listWidth: CGFloat = 316, topInset: CGFloat = 12
    /// 群资料侧栏的宽度；聊天区至少要留这么宽，不够就把侧栏盖在聊天区上
    static let inspectorWidth: CGFloat = 330, chatMinWidth: CGFloat = 420
    /// 内容区这么宽时，群资料和聊天区放不放得下并排（中间还有 1 点的分隔线）
    static func inspectorBeside(_ width: CGFloat) -> Bool { width >= inspectorWidth + 1 + chatMinWidth }
    /// 有未读的会话数：服务器算出来的，加上手动「标为未读」（仅本机）的。标签栏红点、程序坞角标用它，和分组栏角标一个口径
    static func unreadChats(_ app: AppModel) -> Int { unreadChats(app.store.groups, marks: app.local.data.unreadMarks) { app.store.unread($0) } }
    static func unreadChats(_ groups: [ChatGroup], marks: Set<String>, unread: (ChatGroup) -> Int) -> Int { groups.filter { unread($0) > 0 || marks.contains($0.id) }.count }
    var body: some View {
        let ui = app.ui, top = app.settings.foldersOnTop
        HStack(spacing: 0) {
            // 靠右对齐：收起时整栏停在窗口左边外面，不是原地被压扁
            Group { if !top || !railGone { FolderRail() } else { Color.clear } }.frame(width: Self.railWidth).frame(width: Self.rail(app), alignment: .trailing)
                .accessibilityHidden(top).zIndex(1)
            ZStack(alignment: .bottom) {
                Group {
                    switch ui.tab {
                    case .chats: ChatListPane()
                    case .contacts: ContactsPane()
                    case .settings: SettingsList()
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                // 列表滚到标签栏后面时渐渐隐掉，不让半截的字和头像从标签栏四周露出来
                LinearGradient(colors: [Theme.card.opacity(0), Theme.card], startPoint: .top, endPoint: .bottom).frame(height: ChatListPane.tabBarRoom).allowsHitTesting(false)
                TabBar().padding(.bottom, 12)
            }.frame(width: Self.listWidth).background(Theme.card).zIndex(1)
            Rectangle().fill(Theme.line).frame(width: 1).zIndex(1)
            // 资料页、聊天分组页从右边滑进来盖满内容区：下面的聊天区不拆，返回时滚动位置、草稿都还在
            SlideStage()
        }
        .task(id: top) { if top, !railGone { try? await Task.sleep(for: .seconds(0.6)); if Task.isCancelled { return } }; railGone = top }
        // 分组栏换位置时内容区边上会露出一条底：和盖着的那页同一个颜色才看不出来
        .background(ui.pages.isEmpty ? Theme.canvas : Theme.page)
        .overlay { RowPanelLayer() }
        .overlay { if let v = ui.viewer { MediaViewer(item: v) { ui.viewer = nil } } }
        .overlay { if ui.menu != nil { MessageMenuLayer() } }
        .overlay { SettingsOverlay() }
        // 提示条放在内容区的底部、输入框上面：放顶上会压住置顶消息条、群内搜索条；左边让开分组栏和列表栏，相对内容区居中
        .overlay(alignment: .bottom) { if let t = ui.toast { ToastView(text: t).allowsHitTesting(false).padding(.bottom, ui.tab == .chats ? max(84, ui.composerHeight + 26) : 84).padding(.leading, Self.rail(app) + Self.listWidth + 1).task(id: t) { try? await Task.sleep(for: .seconds(3.2)); if ui.toast == t { ui.toast = nil } } } }
        .animation(.easeOut(duration: 0.16), value: ui.toast)
        // 换页时把盖在上面的几层都收起来，不然会盖到通讯录、设置页上。放在这里：点标签栏、菜单、提示里的跳转都管得到
        .onChange(of: ui.pages) { _, p in
            // 打开时放下输入框的焦点，不然接着打的字会进到看不见的草稿里；回来再还给它
            if !p.isEmpty { RowPanelState.shared.close(); NSApp.keyWindow?.makeFirstResponder(nil) } else if ui.tab == .chats { ui.focusTick += 1 }
        }
        .onChange(of: app.store.selected) { ui.closePages() }
        .onChange(of: ui.contact) { ui.closePages() }
        .onChange(of: ui.tab) { ui.menu = nil; ui.viewer = nil; RowPanelState.shared.close(); MenuCenter.shared.pinList = nil }
    }
}

/// 右边内容区平时的样子：聊天、通讯录的一页、设置的一页。放在 SlideStage 里，资料页、聊天分组页从它上面滑过来
struct DetailArea: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        switch app.ui.tab {
        case .chats:
            if let g = app.store.group(app.store.selected) {
                GeometryReader { geo in
                    // 窗口窄（缩到最小 920 时内容区只有 531）放不下并排：群资料改成盖在聊天区右边，不再把聊天区挤坏。
                    // 聊天区始终在同一个位置，跨过这条线时输入框、滚动位置不会重建；群资料带上 id，换群时搜索框、滚动位置跟着清
                    let beside = AppShell.inspectorBeside(geo.size.width), w = min(AppShell.inspectorWidth, geo.size.width)
                    HStack(spacing: 0) {
                        ConversationPane(group: g).id(g.id)
                        if app.ui.inspector, beside { Rectangle().fill(Theme.line).frame(width: 1); GroupInfoPanel(group: g).id(g.id).frame(width: w).transition(.move(edge: .trailing)) }
                    }
                    .overlay(alignment: .trailing) {
                        if app.ui.inspector, !beside {
                            // 露出来的那一条聊天区压暗一点：点一下（或按 Esc）就收起群资料，它盖住了发送、多选条、搜索条的按钮
                            Button { app.ui.inspector = false } label: { Color.black.opacity(0.12).frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle()) }.buttonStyle(.plain).padding(.trailing, w).accessibilityLabel("收起群资料")
                        }
                    }
                    .overlay(alignment: .trailing) {
                        if app.ui.inspector, !beside {
                            GroupInfoPanel(group: g).id(g.id).frame(width: w).overlay(alignment: .leading) { Rectangle().fill(Theme.line).frame(width: 1) }
                                .background { Rectangle().fill(Theme.card).shadow(color: .black.opacity(0.16), radius: 18, x: -4) }.transition(.move(edge: .trailing))
                        }
                    }
                    .animation(.easeOut(duration: 0.18), value: app.ui.inspector)
                    .onChange(of: app.ui.selecting) { _, on in if on, !beside { app.ui.inspector = false } }
                    .onChange(of: app.ui.chatSearch != nil) { _, on in if on, !beside { app.ui.inspector = false } }
                }
            } else { EmptyNote(icon: "bubble.left.and.bubble.right", title: "选一个会话开始聊天", detail: app.store.groups.isEmpty ? "你的 App 账号还没有加入任何群" : "").background(Theme.wall) }
        case .contacts: ContactDetail()
        case .settings: SettingsDetail()
        }
    }
}

/// 列表栏底部浮着的标签栏：通讯录、聊天、设置
struct TabBar: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        HStack(spacing: 4) {
            item(.contacts, "person.crop.circle.fill", "通讯录")
            item(.chats, "bubble.left.and.bubble.right.fill", "聊天").overlay(alignment: .topTrailing) { if AppShell.unreadChats(app) > 0, app.ui.tab != .chats { Circle().fill(Theme.crit).frame(width: 8, height: 8).offset(x: -14, y: 8) } }
            Button { app.ui.tab = .settings } label: {
                // 和资料页、成员列表里的自己用同一个头像（见过自己的头像图就用图，没有才是字头像）
                PersonAvatar(uid: app.store.me, name: app.store.myName.isEmpty ? app.store.me : app.store.myName, size: 28).overlay(Circle().strokeBorder(app.ui.tab == .settings ? Theme.accent : .clear, lineWidth: 2).padding(-3))
                    .frame(width: 64, height: 40).background(app.ui.tab == .settings ? Theme.chip : .clear, in: .capsule).contentShape(.capsule)
            }.buttonStyle(.plain).help("设置").accessibilityLabel("设置")
        }.padding(5).glass(Capsule())
    }
    private func item(_ t: Tab, _ icon: String, _ name: String) -> some View {
        Button { app.ui.tab = t } label: { Image(systemName: icon).font(.system(size: 19)).foregroundStyle(app.ui.tab == t ? Theme.accent : Theme.text).frame(width: 64, height: 40).background(app.ui.tab == t ? Theme.chip : .clear, in: .capsule).contentShape(.capsule) }
            .buttonStyle(.plain).help(name).accessibilityLabel(name)
    }
}

struct ToastView: View {
    let text: String
    var body: some View { Text(text).font(.system(size: 13)).foregroundStyle(.white).multilineTextAlignment(.center).padding(.horizontal, 14).padding(.vertical, 8).background(.black.opacity(0.8), in: .rect(cornerRadius: 12)).frame(maxWidth: 460).transition(.opacity.combined(with: .move(edge: .bottom))) }
}
