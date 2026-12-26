import SwiftUI
import AppKit
import ChatCore

/// 会话列表这一栏多宽。全是纯函数，好测：
/// - 够宽：列表宽度自己拖，300 到「聊天区至少剩 420」
/// - 拖得太窄（比 300 再少 100），或者窗口只放得下一窄条：只剩一列头像
/// - 窗口比 720 还窄：单栏，列表占满，点进会话以后聊天从右边滑进来盖住它
enum ListFit {
    enum Mode: Equatable { case full, narrow, single }
    struct Box: Equatable { var mode = Mode.full, list = normal }
    static let normal: CGFloat = 316, least: CGFloat = 300, narrow: CGFloat = 90
    /// 右边至少留多宽；窗口窄过多少用单栏；整个窗口最窄多少
    static let chat: CGFloat = 420, solo: CGFloat = 720, window: CGFloat = 460
    /// 拖过界多远才吸成一列头像
    static let over: CGFloat = 100
    /// 拖动条多宽（中间那 1 点是看得见的竖线）
    static let grip: CGFloat = 8

    /// 列表最宽能拖到多少
    static func most(window: CGFloat, rail: CGFloat) -> CGFloat { window - rail - chat - 1 }
    /// want：自己拖成多宽；narrow：自己收成了一列头像。window 是 0 = 还没量到，照自己拖的来
    static func box(window: CGFloat, rail: CGFloat, want: CGFloat, narrow on: Bool) -> Box {
        guard window > 0 else { return on ? Box(mode: .narrow, list: narrow) : Box(mode: .full, list: max(least, want)) }
        if window < solo { return Box(mode: .single, list: max(0, window - rail)) }
        let most = most(window: window, rail: rail)
        return on || most < least ? Box(mode: .narrow, list: narrow) : Box(mode: .full, list: min(max(want, least), most))
    }
    /// 竖线拖到了 x（从列表左沿量起）：该多宽；nil = 吸成一列头像
    static func pull(_ x: CGFloat, window: CGFloat, rail: CGFloat) -> CGFloat? {
        let most = window > 0 ? most(window: window, rail: rail) : .infinity
        return x < least - over || most < least ? nil : min(max(x, least), most).rounded()
    }
}

/// 列表这一栏现在的样子。每个窗口一份，放在 UIState 里；宽度记在这台电脑的设置里
@MainActor @Observable final class ListFrame {
    static let widthKey = "list.width", narrowKey = "list.narrow"
    /// 先写好再通知。照平常那样写是先通知后写：界面正好还有没画完的更新时，它一收到通知就当场重算，读到的是旧宽度，
    /// 写好以后又没人再告诉它，列表就停在旧样子上（启动时收成头像列遇到过）
    var box: ListFit.Box { access(keyPath: \.box); return kept }
    @ObservationIgnored private var kept = ListFit.Box()
    /// 单栏时：右边那一页（聊天、资料、设置的一页）盖着列表没有
    var detail = false
    /// 只剩一列头像时要搜索：列表先展开盖在聊天上面，搜完收回去。聊天区不跟着换宽度
    var peek = false
    /// 收回成一列头像。展开着的那一页看到它收了，自己把搜索词和焦点清掉
    func fold() { if peek { withAnimation(Self.snap) { peek = false } } }
    /// 正拖着竖线
    private(set) var dragging = false
    @ObservationIgnored private(set) var want = ListFit.normal
    @ObservationIgnored private(set) var narrow = false
    @ObservationIgnored private(set) var window: CGFloat = 0
    @ObservationIgnored private var rail: CGFloat = 0
    /// 正吸过去或弹回来：这期间接着拖，跟的也是同一条弹簧，不会一下跳到位
    @ObservationIgnored private var until = 0.0
    @ObservationIgnored var clock: () -> Double = { CACurrentMediaTime() }

    var single: Bool { box.mode == .single }
    /// 单栏、停在列表上：聊天区不在屏幕上
    var hidesDetail: Bool { single && !detail }
    /// 列表自己画多宽。展开着搜索时比占的地方宽
    var inner: CGFloat { peeking ? ListFit.normal : box.list }
    var peeking: Bool { box.mode == .narrow && peek }
    /// 列表里现在只画头像
    var slim: Bool { box.mode == .narrow && !peek }
    static var snap: Animation? { Motion.reduced ? nil : .spring(duration: 0.35, bounce: 0) }

    func load(_ s: AppSettings) {
        want = s.extra[Self.widthKey].flatMap(Double.init).map { max(ListFit.least, CGFloat($0)) } ?? ListFit.normal
        narrow = s.flag(Self.narrowKey); refit()
    }
    private func save(_ s: AppSettings) {
        let w = want == ListFit.normal ? nil : String(Int(want))
        if s.extra[Self.widthKey] != w { s.extra[Self.widthKey] = w }
        if s.flag(Self.narrowKey) != narrow { s.setFlag(Self.narrowKey, narrow) }
    }
    /// 窗口、分组栏的宽度变了
    func measured(_ w: CGFloat, rail r: CGFloat) { guard w != window || r != rail else { return }; window = w; rail = r; refit() }
    private func refit() {
        let b = ListFit.box(window: window, rail: rail, want: want, narrow: narrow)
        // 拖窗口时一帧问一次：没变就不写，写了整个外壳要重算
        if b != kept { kept = b; withMutation(keyPath: \.box) {}; if b.mode != .narrow, peek { peek = false } }
    }

    // ---- 拖竖线 ----
    func drag(to x: CGFloat) {
        guard !single else { return }
        if !dragging { dragging = true }
        let w = ListFit.pull(x, window: window, rail: rail), flip = (w == nil) != (box.mode == .narrow)
        if flip { until = clock() + 0.35 }
        withAnimation(flip || clock() < until ? Self.snap : nil) { narrow = w == nil; if let w { want = w }; refit() }
    }
    func drop(_ s: AppSettings) { dragging = false; save(s) }
    /// 双击竖线：回到刚装好时的宽度
    func restore(_ s: AppSettings) { dragging = false; withAnimation(Self.snap) { want = ListFit.normal; narrow = false; refit() }; save(s) }
    /// 读屏、键盘一下调一点
    func nudge(_ d: CGFloat, _ s: AppSettings) {
        guard !single else { return }
        drag(to: narrow ? (d > 0 ? ListFit.least : 0) : box.list + d < ListFit.least && box.list <= ListFit.least ? 0 : max(ListFit.least, box.list + d)); drop(s)
    }
}

extension EnvironmentValues {
    /// 左边这一栏只剩一列头像
    var listSlim: Bool { get { self[ListSlimKey.self] } set { self[ListSlimKey.self] = newValue } }
}
private struct ListSlimKey: EnvironmentKey { static let defaultValue = false }

extension UIState {
    /// 盖在最下面那层上的一共有几页。单栏时最下面是列表，聊天自己也算一页
    var covers: Int { pages.count + (frame.single && frame.detail ? 1 : 0) }
    /// 单栏时回到列表
    func toList() { closePages(); frame.detail = false }
}

/// 列表和内容区之间那条竖线上看不见的把手：左右拖改列表的宽度，双击复位
struct ListHandle: NSViewRepresentable {
    let app: AppModel
    final class V: NSView {
        weak var app: AppModel?
        private var hold: CGFloat?
        private var frameOf: ListFrame? { app?.ui.frame }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
        override func mouseDown(with e: NSEvent) {
            guard let app, let f = frameOf else { return }
            if e.clickCount == 2 { hold = nil; f.restore(app.settings); return }
            // 记住手按在竖线左边还是右边几点：一按下去线不能跳
            hold = e.locationInWindow.x - f.box.list
        }
        override func mouseDragged(with e: NSEvent) { if let hold { frameOf?.drag(to: e.locationInWindow.x - hold) } }
        override func mouseUp(with e: NSEvent) { guard hold != nil, let app else { return }; hold = nil; if frameOf?.dragging == true { frameOf?.drop(app.settings) } }
        override func isAccessibilityElement() -> Bool { true }
        override func accessibilityRole() -> NSAccessibility.Role? { .splitter }
        override func accessibilityLabel() -> String? { "会话列表的宽度" }
        override func accessibilityValue() -> Any? { frameOf.map { Int($0.box.list) } }
        override func accessibilityPerformIncrement() -> Bool { step(20) }
        override func accessibilityPerformDecrement() -> Bool { step(-20) }
        private func step(_ d: CGFloat) -> Bool { guard let app, let f = frameOf else { return false }; f.nudge(d, app.settings); return true }
    }
    func makeNSView(context: Context) -> V { let v = V(); v.app = app; v.toolTip = "左右拖：改列表宽度；双击：恢复"; return v }
    func updateNSView(_ v: V, context: Context) {}
}

/// 量窗口多宽，告诉 ListFrame
struct ListMeasure: ViewModifier {
    let app: AppModel
    func body(content: Content) -> some View {
        let rail = AppShell.rail(app)
        content.onGeometryChange(for: CGFloat.self) { $0.size.width.rounded() } action: { app.ui.frame.measured($0, rail: AppShell.rail(app)); width = $0 }
            .onChange(of: rail) { _, r in if width > 0 { app.ui.frame.measured(width, rail: r) } }
    }
    @State private var width: CGFloat = 0
}

/// 左边这一截：分组栏和列表。平时摆在内容区左边；单栏时它是最底下那一层，聊天从右边滑过来盖住它
struct ListSide: View {
    @Environment(AppModel.self) private var app
    /// 分组栏收起来、走完动画以后就不画了，免得每来一条消息还替看不见的它算一遍角标
    @State private var railGone = false
    var body: some View {
        let top = app.settings.foldersOnTop
        HStack(spacing: 0) {
            // 靠右对齐：收起时整栏停在窗口左边外面，不是原地被压扁
            Group { if !top || !railGone { FolderRail() } else { Color.clear } }.frame(width: AppShell.railWidth).frame(width: AppShell.rail(app), alignment: .trailing)
                .accessibilityHidden(top).zIndex(1)
            ListColumn().zIndex(1)
        }
        .overlay { CarryGhost() }
        .task(id: top) { if top, !railGone { try? await Task.sleep(for: .seconds(0.6)); if Task.isCancelled { return } }; railGone = top }
    }
}

/// 列表这一栏：聊天、通讯录、设置的入口，和浮在底下的标签栏
private struct ListColumn: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let ui = app.ui, f = ui.frame, slim = f.slim
        ZStack(alignment: .bottom) {
            Group {
                switch ui.tab {
                case .chats: ChatListPane()
                case .contacts: ContactsPane()
                case .settings: SettingsList()
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            ListFloor()
        }
        .environment(\.listSlim, slim)
        .frame(width: f.inner).background(Theme.card)
        // 展开着搜索：盖在聊天上面，边上投一道影子
        .background { if f.peeking { PeekEnds(frame: f, busy: { ui.sheet != nil || ui.menu != nil || ConfirmCenter.shared.current != nil }); Rectangle().fill(Theme.card).shadow(color: .black.opacity(0.2), radius: 14, x: 4) } }
        .frame(width: f.box.list, alignment: .leading)
    }
}

/// 展开着搜索时，点到列表外面就收。那一下照常往下传：点的是消息、按钮，该做什么还做什么。只在展开着的时候听
struct PeekEnds: NSViewRepresentable {
    let frame: ListFrame, busy: () -> Bool
    final class V: NSView {
        var frameOf: ListFrame?, busy: () -> Bool = { false }
        private var monitor: Any?
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window == nil { stop() } else if monitor == nil { monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] e in MainActor.assumeIsolated { self?.press(e) }; return e } } }
        func stop() { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil }
        func press(_ e: NSEvent) {
            guard let window, e.window === window, !busy(), !convert(bounds, to: nil).contains(e.locationInWindow) else { return }
            // 先让这一下走完：收的时候搜索框要让出焦点，别和被点的那个抢
            DispatchQueue.main.async { [weak self] in self?.frameOf?.fold() }
        }
    }
    func makeNSView(context: Context) -> V { let v = V(); v.frameOf = frame; v.busy = busy; return v }
    func updateNSView(_ v: V, context: Context) { v.busy = busy }
    static func dismantleNSView(_ v: V, coordinator: ()) { v.stop() }
}

/// 单栏时顶栏最左边的「回到列表」：上面写着别的会话还有几个没看
struct BackToList: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let n = ChatListLogic.tabBadge(app.store.groups, app.local.data) { app.store.unread($0) }
        IconButton(icon: "chevron.left", help: "回到会话列表（Esc）", size: ConversationHeader.height, look: .glass, glyph: 16) { if AppModel.clicks(NSApp.currentEvent) != 2 { app.ui.toList() } }
            .accessibilityLabel("回到会话列表").accessibilityValue(n.count > 0 ? "\(n.count) 个会话有未读" : "")
    }
}

/// 返回键右上角的未读数。要叠在顶栏那组玻璃外面：放在组里会被玻璃盖成影子
struct BackBadge: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let n = ChatListLogic.tabBadge(app.store.groups, app.local.data) { app.store.unread($0) }
        TabBadge(count: n.count, muted: n.muted).offset(x: 3, y: -3)
            .frame(width: ConversationHeader.height, height: ConversationHeader.height, alignment: .topTrailing)
            .padding(.leading, AppShell.lights).allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// 会话行的底：平时整行；只剩一列头像时是正中 64 见方的一块
struct SlimPlate: Shape {
    var slim = false
    static let side: CGFloat = 64, radius: CGFloat = 14
    func path(in r: CGRect) -> Path {
        guard slim else { return Path(roundedRect: r, cornerRadius: 12) }
        let s = min(Self.side, r.height)
        return Path(roundedRect: CGRect(x: r.midX - s / 2, y: r.midY - s / 2, width: s, height: s), cornerRadius: Self.radius)
    }
}

/// 只剩一列头像时的一行：头像，右下角是未读数、@ 或者没发出去的感叹号。名字在鼠标停上去的提示里
struct SlimFace: View {
    @Environment(AppModel.self) private var app
    let group: ChatGroup
    let unread: Int, mention: Bool, marked: Bool, muted: Bool, bad: Bool, on: Bool, compact: Bool
    var body: some View {
        Avatar(name: group.name, key: group.id, path: app.store.mediaPath(group.avatarURL), size: compact ? 44 : 50)
            .overlay(alignment: .bottomTrailing) { mark.offset(x: 6, y: 3) }
            .frame(maxWidth: .infinity).frame(height: ChatListRow.height(compact)).contentShape(.rect)
            .help(group.name)
    }
    /// 四周留一圈和底一样的颜色，压在头像上看得清
    @ViewBuilder private var mark: some View {
        let ring = on ? ChatListStyle.solid : Theme.card
        if bad { SendMarkIcon(mark: .bang, on: false).padding(3).background(ring, in: .circle) }
        else if mention { Text("@").font(.system(size: 12, weight: .bold)).foregroundStyle(on ? Theme.accent : .white).offset(y: -0.5).frame(width: 19, height: 19).background(on ? .white : ChatListStyle.solid, in: .circle).padding(2).background(ring, in: .circle) }
        else if unread > 0 { Badge(count: unread, muted: muted, onAccent: on).padding(2).background(ring, in: .capsule) }
        else if marked { Circle().fill(on ? .white : muted ? Theme.faint : Theme.accent).frame(width: 11, height: 11).padding(2).background(ring, in: .circle) }
    }
}

/// 只剩一列头像时列表最上面：新建、搜索；分组放在列表上面时那排标签放不下，收成一个菜单
struct SlimHead: View {
    @Environment(AppModel.self) private var app
    @Environment(\.colorScheme) private var scheme
    let search: () -> Void
    var body: some View {
        let top = app.settings.foldersOnTop, look: IconButton.Look = GlassLook.native ? .glass : .bare
        GlassGroup {
            VStack(spacing: 6) {
                IconButton(icon: "square.and.pencil", help: "新建", look: look, rim: true) { app.ui.sheet = .newChat }
                IconButton(icon: "magnifyingglass", help: "搜索（⌘K）", look: look, rim: true, action: search)
                if top { folders }
            }
        }
        // 分组栏收起来时这一列顶到窗口左上角：让开红黄绿
        .id(scheme).frame(maxWidth: .infinity).padding(.top, top ? 36 : 10).padding(.bottom, 8)
    }
    private var folders: some View {
        let now = app.listFolder, icon = ChatListLogic.builtins.first { $0.id == now }?.icon ?? app.local.data.folders.first { $0.id == now }.map { $0.icon + ".fill" } ?? "folder.fill"
        return Menu {
            Picker("分组", selection: Binding(get: { now }, set: { app.showFolder($0) })) {
                ForEach(ChatListLogic.folderOrder(app.local.data), id: \.self) { Text(ChatListLogic.folderName($0, app.local.data)).tag($0) }
            }.pickerStyle(.inline).labelsHidden()
            Divider()
            Button("管理分组…") { app.ui.openFolders() }
        } label: { Image(systemName: icon).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.accentInk).frame(width: 32, height: 32).contentShape(.circle) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help("分组：\(ChatListLogic.folderName(now, app.local.data))").accessibilityLabel("切换分组")
    }
}

/// 通讯录、设置入口在一列头像里的样子：只留图标，名字在鼠标停上去的提示里
struct SlimCell<Face: View>: View {
    let name: String, on: Bool, height: CGFloat
    let action: () -> Void
    @ViewBuilder let face: () -> Face
    @State private var hover = false
    var body: some View {
        Button(action: action) { face().frame(maxWidth: .infinity).frame(height: height).contentShape(.rect) }
            .buttonStyle(ChatRowStyle(on: on, hover: hover, slim: true)).onHover { hover = $0 }
            .help(name).accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
    }
}
