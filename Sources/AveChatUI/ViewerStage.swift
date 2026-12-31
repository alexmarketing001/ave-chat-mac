import SwiftUI
import AppKit
import ChatCore

/// 看大图的窗口：没有边框，盖住应用所在的整块屏幕。不进程序坞、不进「窗口」菜单和 ⌘` 的轮换。
/// 永远不当「主窗口」（canBecomeMain 为 false）：别处靠这一条找应用自己的那个窗口
@MainActor final class ViewerWindow: NSWindow {
    /// 平时的层级：刚好压住菜单栏和程序坞。Telegram 用的是弹出菜单那一层，我们低一点：
    /// 系统的弹出菜单、提示文字、挂在它上面的保存面板都还能露在上面
    static let high = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 1)
    var onClose: () -> Void = {}
    init(screen f: NSRect) {
        super.init(contentRect: f, styleMask: [.borderless], backing: .buffered, defer: false)
        isReleasedWhenClosed = false; isOpaque = false; backgroundColor = .clear; hasShadow = false; animationBehavior = .none
        isExcludedFromWindowsMenu = true; isMovable = false; title = "看大图"; appearance = NSAppearance(named: .darkAqua)
        level = Self.high
        // 主窗口是系统全屏时也盖得住。留在主窗口那个桌面上：不能写 .moveToActiveSpace，
        // 那样从别的桌面切回应用时，它会离开主窗口，单独跑去盖住别的桌面
        collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle, .transient]
        Backstage.place(self)
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    /// 系统默认不让窗口盖住菜单栏那一条：没有边框的也说清楚，要多大就多大
    override func constrainFrameRect(_ r: NSRect, to s: NSScreen?) -> NSRect { r }
    /// 截图检查时不管谁叫它露面，都先压到最底下、挪到屏幕外
    override func order(_ m: NSWindow.OrderingMode, relativeTo o: Int) { Backstage.place(self); super.order(m, relativeTo: o); Backstage.place(self) }
    override func setFrame(_ r: NSRect, display f: Bool) { super.setFrame(Backstage.on ? NSRect(origin: Backstage.corner(r.size) ?? r.origin, size: r.size) : r, display: f) }
    /// 触控板、右键先问一声：箭头、按钮、播放画面盖着的地方，双指滑动照样翻页
    var gesture: (NSEvent) -> Bool = { _ in false }
    override func sendEvent(_ e: NSEvent) {
        switch e.type {
        case .scrollWheel, .magnify, .smartMagnify, .rightMouseDown: if gesture(e) { return }
        default: break
        }
        super.sendEvent(e)
    }
    override func performClose(_ s: Any?) { onClose() }
    override func validateUserInterfaceItem(_ i: NSValidatedUserInterfaceItem) -> Bool { i.action == #selector(performClose(_:)) || super.validateUserInterfaceItem(i) }
}

/// 界面要看的那几样。画布自己每一帧都在变，只把按钮用得上的抄过来
@MainActor @Observable final class ViewerModel {
    enum Phase { case loading, ready, failed }
    fileprivate(set) var item: Viewing
    fileprivate(set) var index = 0
    fileprivate(set) var total = 0
    /// 能左右翻的那一整串：底下的缩略图条画它
    fileprivate(set) var around: [Viewing] = []
    /// 跟这张图一起发的字，和它露不露着
    fileprivate(set) var caption = ""
    let clock = CaptionClock()
    fileprivate(set) var phase = Phase.loading
    /// 取了一会儿还没到才出转圈：很快就到的不闪一下
    fileprivate(set) var slow = false
    fileprivate(set) var zoom: CGFloat = 1
    /// 图伸到底下那一排按钮后面去了：垫一层暗的，字才看得清
    fileprivate(set) var under = false
    /// 飞到位了 / 底下那一排露出来了
    fileprivate(set) var landed = false
    fileprivate(set) var shown = false
    fileprivate(set) var drag: CGFloat = 0
    /// 视频画在哪一块
    fileprivate(set) var stage = CGRect.zero
    /// 菜单开在哪一点；up：是从「更多」按钮长出来的
    var menu: (at: CGPoint, up: Bool)?
    /// 菜单里高亮的、等着再点一次的
    var hot: ViewerAction?
    var asking: ViewerAction?
    /// 这张图里的二维码，和菜单现在对着的那一个
    fileprivate(set) var codes: [QRCode] = []
    fileprivate(set) var aim: CGPoint?
    var qr: QRCode? { QRCode.pick(codes, at: aim) }
    let video = VideoSession()
    init(_ v: Viewing) { item = v }
    var isVideo: Bool { MediaGallery.isVideo(item) }
    var hasPrev: Bool { index > 0 }
    var hasNext: Bool { index < total - 1 }
}

/// 看大图从开到关的全过程。ui.viewer 是唯一的状态来源，这里只跟着它走：
/// 有值就开窗、换图，变成 nil 就飞回去、收窗。直接盯着状态，不靠主窗口的界面传话：主窗口被整个盖住时系统可能不再重画它
@MainActor final class ViewerStage {
    static let shared = ViewerStage()
    private var app: AppModel?
    private(set) var window: ViewerWindow?
    private(set) var model: ViewerModel?
    private(set) var canvas: ViewerCanvas?
    /// ui.viewer 里原样的那个（补来历之前）
    private var asked: Viewing?
    private(set) var closing = false
    private var plain = false, keys: Any?, observers: [NSObjectProtocol] = [], loading: Task<Void, Never>?, chat: String?, tab: Tab?
    private weak var host: NSWindow?
    /// 从哪一张缩略图飞出来的
    private weak var origin: NSView?
    /// 飞的时候藏起来的那一张：不管从哪条路收场，都要放出来，不然聊天里会留一块空白
    private var veiled: FlightBook.Spot?
    /// 前后各一张，滑的时候露出来
    private var near: [Int: Viewing] = [:]
    /// 关掉大图的那个键还按着没松：接着来的重复按键不能落到后面的窗口里（空格会打进输入框，Esc、⌘W 会再收一层）
    private(set) var held: UInt16?
    private var tail: Any?
    /// 真的把窗口摆出来。测试里关着：窗口照样建，只是不上屏幕
    let live: Bool
    /// 把键盘焦点还给主窗口。测试里换成记一笔
    var giveBack: (NSWindow) -> Void = { w in if NSApp.isActive, w.isVisible { w.makeKeyAndOrderFront(nil) } }
    var mainWindow: () -> NSWindow? = { AppLifecycle.mainWindow }
    init(live: Bool = true) { self.live = live }

    /// 开着、还没开始关
    var open: Bool { window != nil && !closing }
    /// 窗口正盖在屏幕上：主窗口这时被它挡得严严实实，但人还在用这个应用
    static var covering: Bool { shared.window?.isVisible == true }

    func attach(_ app: AppModel) { guard self.app !== app else { return }; self.app = app; watch() }
    private func watch() {
        guard let app else { return }
        withObservationTracking { _ = app.ui.viewer; _ = app.ui.sheet; _ = app.ui.tab; _ = app.store.selected; _ = app.store.phase } onChange: { [weak self] in Task { @MainActor in self?.sync(); self?.watch() } }
    }
    /// 对一遍：该开、该换、该关
    func sync() {
        guard let app else { return }
        // 面板（快捷键一览、关于）画在主窗口里；换了页、换了会话、退出登录：都先把大图收掉
        if open, app.ui.sheet != nil || app.store.phase != .ready || app.ui.tab != tab || (model?.item.from.face == false && app.store.selected != chat) { if app.ui.viewer == asked { app.ui.viewer = nil }; plain = true }
        guard let v = app.ui.viewer else { if open { close() }; plain = false; return }
        if !open { start(v, app) } else if v != asked { asked = v; show(v, app) }
    }
    /// 关掉。改完状态马上照着做，不等观察那一下：关不掉的话整块屏幕都是黑的
    func dismiss() { app?.ui.viewer = nil; if open { sync() } }
    /// 关掉，不飞回去：接着要滚动列表、换页的时候用，原来那张不在原处了
    func closePlainly(_ app: AppModel) { plain = true; app.ui.viewer = nil; if window == nil { plain = false } else { sync() } }

    // ---- 开 ----
    private func start(_ v: Viewing, _ app: AppModel) {
        // 上一次还没收完：只拆窗口。不能用 drop()：关到一半又点开同一张时，它会把刚点开的这个也清掉，
        // 窗口开着、状态却是空的，按什么都关不掉
        tear()
        guard let host = mainWindow() else { app.ui.viewer = nil; return }
        self.host = host; asked = v; chat = app.store.selected; tab = app.ui.tab
        let item = Self.known(v, app), m = ViewerModel(item), c = ViewerCanvas(frame: .zero)
        let w = ViewerWindow(screen: Self.screen(of: host))
        window = w; model = m; canvas = c; closing = false; plain = false
        c.changed = { [weak self] in self?.copyState() }
        c.blank = { [weak self] in self?.dismiss() }
        c.asked = { [weak m, weak c] p in m?.aim = c?.spot(p); m?.hot = nil; m?.asking = nil; withAnimation(Motion.pop) { m?.menu = (p, false) } }
        // 滑过去了才发现那张没了（刚被撤回）：滑回来
        c.paged = { [weak app, weak c] d in if let app, !MediaGallery.move(app, by: d) { c?.comeBack() } }
        c.beside = { [weak self] d in self?.neighbour(d) }
        w.gesture = { [weak self] e in self?.gesture(e) ?? false }
        w.onClose = { [weak self] in if let e = NSApp.currentEvent, e.type == .keyDown { self?.hold(e.keyCode) }; self?.dismiss() }
        let h = NSHostingView(rootView: MediaViewer(model: m, canvas: c, stage: self).environment(app).environment(\.imageLoader, app.loader).environment(\.colorScheme, .dark).probeLook())
        h.sizingOptions = []; h.safeAreaRegions = []; w.contentView = h
        // 从哪儿飞出来：鼠标点着的那一张
        let spot = FlightBook.shared.find(item.spot, near: NSEvent.mouseLocation)
        origin = spot?.view
        c.floor = item.from.face ? max(108, spot?.rect?.width ?? 0) : 0
        listen(w)
        if live, !NSApp.isActive { w.level = .normal }
        if live { if Backstage.on { w.orderFrontRegardless() } else { w.makeKeyAndOrderFront(nil) } }
        h.layoutSubtreeIfNeeded(); w.makeFirstResponder(c)
        show(item, app)
        let from = Motion.reduced || !c.hasImage ? nil : spot?.rect.map { c.convert(w.convertFromScreen($0), from: nil) }
        if from != nil { veil(spot) }
        c.enter(from: from, corner: spot?.corner ?? 0) { [weak self, weak m] in self?.veil(nil); m?.landed = true; self?.copyState() }
        withAnimation(.easeInOut(duration: ViewerMath.fade)) { m.shown = true }
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: host)
    }
    /// 盖住主窗口所在的那块屏幕
    static func screen(of w: NSWindow?) -> NSRect { (w?.screen ?? NSScreen.main ?? NSScreen.screens.first)?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900) }
    /// 只给了地址的：到手里的消息里找一遍，补上是谁、什么时候发的
    static func known(_ v: Viewing, _ app: AppModel) -> Viewing {
        guard v.from == ViewSource() else { return v }
        let all = MediaGallery.items(app)
        if let i = MediaGallery.index(v, in: all) { return all[i] }
        var o = v; o.from.name = v.title; return o
    }

    // ---- 换图 ----
    private func show(_ v: Viewing, _ app: AppModel) {
        guard let m = model, let c = canvas else { return }
        let item = Self.known(v, app), fresh = m.item != item
        // 同一个视频连着发了两遍：画面认的是地址，关了就没人再打开，接着放就是
        if fresh, !(m.isVideo && m.item.full == item.full) { m.video.close() }
        m.item = item; m.menu = nil; m.slow = false; loading?.cancel(); m.codes = []; m.aim = nil; scan(item, m, app)
        if let p = MediaGallery.place(app) {
            m.index = p.index; m.total = p.all.count; m.around = p.all
            near = [:]; for d in [-1, 1] where p.all.indices.contains(p.index + d) { near[d] = p.all[p.index + d] }
        } else { m.index = 0; m.total = 0; m.around = []; near = [:] }
        m.caption = ViewerCaption.text(item, app); if m.caption.isEmpty { m.clock.stop() } else { m.clock.fresh() }
        c.stretch = m.isVideo
        let said = CGSize(width: item.from.width, height: item.from.height), loader = app.loader
        func size(_ i: NSImage?) -> CGSize { i?.size ?? .zero }
        let thumb = item.thumb.flatMap(loader.cached), soft = said.width > 0 ? item.small.flatMap(loader.softened) : nil, full = m.isVideo ? nil : loader.cached(item.full)
        // 原图没到之前先垫着小图，照消息里写的宽高摆
        c.show(cg(full ?? thumb ?? soft), size: full.map(\.size) ?? (said.width > 0 ? said : size(thumb)))
        m.phase = full != nil || m.isVideo ? .ready : .loading
        guard full == nil else { ahead(app); return }
        loading = Task { [weak self, weak m] in
            if m?.isVideo == true {
                if thumb == nil, let t = item.thumb, let i = await loader.load(t), !Task.isCancelled, let g = self?.cg(i) { c.sharpen(g, size: said.width > 0 ? said : i.size) }
                self?.ahead(app); return
            }
            let wait = Task { try? await Task.sleep(for: .seconds(0.3)); if !Task.isCancelled { m?.slow = true } }
            // 手里什么都没有：最小那一档糊成底，再换列表里那一档。和原图一起取，不排在它前面；原图先到了就不再往回换
            // 消息没写宽高的不垫糊图：糊图只有几十像素，照它的大小摆，画面会忽小忽大
            let blur = Task {
                guard thumb == nil, soft == nil, said.width > 0, let s = item.small else { return }
                try? await Task.sleep(for: .seconds(0.15))
                guard !Task.isCancelled, m?.phase == .loading, let i = await loader.soft(s), !Task.isCancelled, m?.phase == .loading, let g = self?.cg(i) else { return }
                c.sharpen(g, size: said)
            }
            let base = Task {
                guard thumb == nil, let t = item.thumb, t != item.full, let i = await loader.load(t), !Task.isCancelled, m?.phase == .loading, let g = self?.cg(i) else { return }
                blur.cancel(); c.sharpen(g, size: said.width > 0 ? said : i.size)
            }
            // 快速来回翻：上一张晚回来也不能改这一张的画面
            let img = await withTaskCancellationHandler { await loader.load(item.full) } onCancel: { blur.cancel(); base.cancel(); wait.cancel() }
            wait.cancel(); blur.cancel(); base.cancel()
            guard !Task.isCancelled, let m else { return }
            m.slow = false
            if let img, let g = self?.cg(img) { c.sharpen(g, size: img.size); m.phase = .ready } else { m.phase = .failed }
            self?.ahead(app)
        }
    }
    private func overMenu() -> Bool {
        guard let m = model, let at = m.menu, let c = canvas, let w = window else { return false }
        let r = ViewerMenuSize.place(at.at, ViewerMenuSize.size(ViewerAction.items(m.item, qr: m.qr)), in: c.bounds.size, up: at.up)
        return MenuSession.holds([r], c.convert(w.mouseLocationOutsideOfEventStream, from: nil))
    }
    /// 看着的这张里有没有二维码：打开就认，等点右键时菜单里已经有了。鼠标在开着的菜单里时先不加，免得正要点的那一项突然换掉
    private func scan(_ v: Viewing, _ m: ViewerModel, _ app: AppModel) {
        guard !MediaGallery.isVideo(v) else { return }
        Task { [weak self, weak m] in
            let l = await QRBook.shared.look(v.full, app.loader) ?? []
            while !l.isEmpty, let m, m.item == v, self?.overMenu() == true { try? await Task.sleep(for: .seconds(0.1)) }
            if !l.isEmpty, let m, m.item == v { m.codes = l }
        }
    }
    func retry() { guard let app, let m = model else { return }; app.loader.forget(m.item.full); if let t = m.item.thumb { app.loader.forget(t) }; show(m.item, app) }
    private func cg(_ i: NSImage?) -> CGImage? { i?.cgImage(forProposedRect: nil, context: nil, hints: nil) }
    /// 前后各先取一张：翻过去、滑过去时马上就有
    private func ahead(_ app: AppModel) { for v in near.values { let p = MediaGallery.isVideo(v) ? v.thumb : v.full; if let p { Task { _ = await app.loader.load(p) } } } }
    private func neighbour(_ d: Int) -> (image: CGImage?, size: CGSize, stretch: Bool)? {
        guard let v = near[d], let l = app?.loader else { return nil }
        let video = MediaGallery.isVideo(v), i = (video ? nil : l.cached(v.full)) ?? v.thumb.flatMap(l.cached) ?? (v.from.width > 0 ? v.small.flatMap(l.softened) : nil), said = CGSize(width: v.from.width, height: v.from.height)
        return (cg(i), !video && l.cached(v.full) != nil ? i!.size : said.width > 0 ? said : i?.size ?? .zero, video)
    }
    /// 手里的图多了少了：重新数一遍
    func recount() {
        guard open, let app, let m = model else { return }
        // 正看着的这张被撤回了：不知道前后是谁了，不再给翻
        guard let p = MediaGallery.place(app) else { m.index = 0; m.total = 0; m.around = []; near = [:]; return }
        m.index = p.index; m.total = p.all.count; m.around = p.all
        near = [:]; for d in [-1, 1] where p.all.indices.contains(p.index + d) { near[d] = p.all[p.index + d] }
    }
    /// 消息里没写视频多大的：能播了再按它自己的宽高摆
    func videoReady() {
        guard open, let m = model, m.isVideo, m.video.phase == .ready, m.item.from.width <= 0, let s = m.video.player.currentItem?.presentationSize, s.width > 0 else { return }
        canvas?.resize(s)
    }
    private func gesture(_ e: NSEvent) -> Bool {
        guard open, let c = canvas, let m = model, ConfirmCenter.shared.current == nil else { return ConfirmCenter.shared.current == nil }
        // 菜单开着：滑动不动后面的图，右键照常交给菜单外面那一层
        if m.menu != nil { if e.type == .rightMouseDown { shutMenu() }; return true }
        switch e.type {
        case .scrollWheel: c.scrollWheel(with: e)
        case .magnify: if !m.isVideo { c.magnify(with: e) }
        case .smartMagnify: if !m.isVideo { c.smartMagnify(with: e) }
        case .rightMouseDown: c.rightMouseDown(with: e)
        default: return false
        }
        return true
    }
    private func copyState() {
        guard let m = model, let c = canvas else { return }
        if m.zoom != c.zoom { m.zoom = c.zoom }
        if m.drag != c.drag { m.drag = c.drag }
        let r = c.rest.rect, low = !m.isVideo && r.maxY > c.bounds.height - ViewerMath.strip + 1
        if m.under != low { m.under = low }
        if m.isVideo, m.stage != r { m.stage = r }
    }

    // ---- 关 ----
    private func close() {
        guard let w = window, let c = canvas, let m = model, !closing else { return }
        closing = true; loading?.cancel(); unlisten()
        w.ignoresMouseEvents = true; endSheet(w)
        m.menu = nil
        if m.isVideo, let i = m.video.still() { c.sharpen(i, size: c.natural) }
        m.landed = false; m.video.close(); m.clock.stop()
        withAnimation(.easeInOut(duration: ViewerMath.fade)) { m.shown = false }
        // 键盘先还回去：飞的这一下里接着打字也不会丢
        if let host { giveBack(host) }
        let spot = plain || Motion.reduced ? nil : FlightBook.shared.find(m.item.spot, first: origin)
        plain = false
        let to = spot?.rect.map { c.convert(w.convertFromScreen($0), from: nil) }
        // 飞进来一半就关，而且这次不飞回去：原来那张也放出来
        veil(to != nil ? spot : nil)
        c.leave(to: to, corner: spot?.corner ?? 0) { [weak self, weak w] in
            guard let self, self.window === w else { return }
            guard to != nil else { self.tear(); return }
            // 落回去以后原来那张露出来，飞的这张在它上面淡掉
            self.veil(nil); c.melt { [weak self, weak w] in if let self, self.window === w { self.tear() } }
        }
    }
    /// 马上收掉，不带动画：主窗口收起来了、屏幕没了
    func drop() {
        guard window != nil else { return }
        if let app, app.ui.viewer != nil, app.ui.viewer == asked { app.ui.viewer = nil }
        tear()
    }
    private func tear() {
        loading?.cancel(); unlisten(); model?.video.close(); model?.clock.stop(); canvas?.stop(); veil(nil)
        if let w = window { endSheet(w); w.orderOut(nil); w.contentView = nil; w.close() }
        window = nil; model = nil; canvas = nil; asked = nil; near = [:]; closing = false
        if let host { NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: host) }
    }

    private func veil(_ s: FlightBook.Spot?) { if veiled !== s { veiled?.hide(false) }; veiled = s; s?.hide(true) }
    /// 保存面板还挂着就收场（退出登录、来了通知换会话）：先替它按取消，不然面板会单独留在屏幕上
    private func endSheet(_ w: NSWindow) { if let s = w.attachedSheet { if let p = s as? NSSavePanel { p.cancel(nil) } else { w.endSheet(s, returnCode: .cancel) } } }
    /// 往磁盘上写的时候包一层。第一次存到「下载」，系统会弹「允许访问」：它比大图窗口低，会被挡在黑底下面，
    /// 看起来就是卡死了。半秒还没写完就先降下来让它露面，写完再升回去
    func aside<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        let w = live && !Backstage.on ? window : nil
        let t = Task { try? await Task.sleep(for: .seconds(0.5)); if !Task.isCancelled { w?.level = .normal } }
        defer { t.cancel(); if let w, w === window, NSApp.isActive { w.level = ViewerWindow.high } }
        return try await Task.detached(operation: work).value
    }

    // ---- 键盘、屏幕、主窗口 ----
    private func hold(_ k: UInt16) {
        held = k
        if tail == nil { tail = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] e in MainActor.assumeIsolated { self?.eats(e) ?? false } ? nil : e } }
    }
    /// 是关掉大图那个键的重复按键。松开了、按了别的键，就不再管
    func eats(_ e: NSEvent) -> Bool {
        guard let k = held else { return false }
        if e.type == .keyDown, e.isARepeat, e.keyCode == k { return true }
        held = nil
        // 正在一个个问监听，等这一轮问完再拆
        DispatchQueue.main.async { [weak self] in if let self, self.held == nil, let t = self.tail { NSEvent.removeMonitor(t); self.tail = nil } }
        return false
    }
    private func listen(_ w: ViewerWindow) {
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in MainActor.assumeIsolated { self?.key(e) ?? false } ? nil : e }
        func on(_ n: Notification.Name, _ o: Any? = nil, _ f: @escaping () -> Void) { observers.append(NotificationCenter.default.addObserver(forName: n, object: o, queue: .main) { _ in MainActor.assumeIsolated(f) }) }
        // 换了屏幕、改了分辨率：跟着主窗口现在在的那块屏幕重新摆
        on(NSApplication.didChangeScreenParametersNotification) { [weak self] in self?.fitScreen() }
        on(NSWindow.didChangeScreenNotification, host) { [weak self] in self?.fitScreen() }
        on(NSWindow.willCloseNotification, host) { [weak self] in self?.drop() }
        on(NSWindow.willMiniaturizeNotification, host) { [weak self] in self?.drop() }
        guard live, !Backstage.on else { return }
        // 主窗口被别的操作叫成了接键盘的那个（⌘`、点通知）：它被盖着看不见，键盘还是要归大图
        on(NSWindow.didBecomeKeyNotification, host) { [weak self] in DispatchQueue.main.async { if let self, self.open, NSApp.isActive, let w = self.window, w.attachedSheet == nil { w.makeKeyAndOrderFront(nil) } } }
        // 切到别的应用：降成普通窗口，别压在人家上面；切回来再升上去
        on(NSApplication.didResignActiveNotification) { [weak w] in w?.level = .normal }
        on(NSApplication.didBecomeActiveNotification) { [weak w] in guard let w else { return }; w.level = ViewerWindow.high; if w.attachedSheet == nil { w.makeKeyAndOrderFront(nil) } }
    }
    private func unlisten() { if let keys { NSEvent.removeMonitor(keys) }; keys = nil; observers.forEach(NotificationCenter.default.removeObserver); observers = [] }
    func fitScreen() {
        guard let w = window, !closing else { return }
        guard let host, host.isVisible || !live else { drop(); return }
        w.setFrame(Self.screen(of: host), display: true); Backstage.place(w)
    }

    /// 回 true = 这次按键到此为止
    func key(_ e: NSEvent) -> Bool {
        guard open, let app, let w = window, e.window === w, w.attachedSheet == nil else { return false }
        let center = MenuCenter.shared
        if e.timestamp == center.handledKey { return true }
        let plainKey = e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
        // 确认框盖在最上面：回车确认、Esc 取消，别的键都不往下传
        if ConfirmCenter.shared.current != nil {
            if e.modifierFlags.contains(.command) { return false }
            if plainKey, e.keyCode == 53 { center.handledKey = e.timestamp; ConfirmCenter.shared.cancel() } else if plainKey, e.keyCode == 36 || e.keyCode == 76 { ConfirmCenter.shared.enter(e) }
            return true
        }
        if model?.menu != nil, menuKey(e) { center.handledKey = e.timestamp; return true }
        guard let k = ViewerKey.of(code: e.keyCode, chars: e.charactersIgnoringModifiers ?? "", flags: e.modifierFlags, video: model?.isVideo ?? false, again: e.isARepeat) else { return false }
        center.handledKey = e.timestamp; if k == .close { hold(e.keyCode) }; press(k, app); return true
    }
    func press(_ k: ViewerKey, _ app: AppModel) {
        guard let c = canvas, let m = model else { return }
        let picture = !m.isVideo
        switch k {
        // 按键翻页不加动画
        case .back: MediaGallery.move(app, by: -1)
        case .forward: MediaGallery.move(app, by: 1)
        case .close: dismiss()
        case .playPause: NotificationCenter.default.post(name: .mediaViewerSpace, object: nil)
        case .zoomIn: if picture { c.setZoom(c.zoom + ViewerMath.step, ViewerMath.press) }
        case .zoomOut: if picture { c.setZoom(c.zoom - ViewerMath.step, ViewerMath.press) }
        case .actualSize: if picture { c.setZoom(1, ViewerMath.press) }
        case .rotate: if picture { c.rotate() }
        case .copy: ViewerActions.copy(m.item, app)
        case .saveAs: ViewerActions.saveAs(m.item, app, video: m.video, window: window)
        case let .skip(n): m.video.skip(Double(n) * PlayMemory.skip)
        case let .frame(n): m.video.frame(n)
        case let .faster(n): app.toast("播放速度 \(PlayMemory.text(m.video.faster(n)))×")
        case .swallow: break
        }
    }
    /// 菜单开着时：上下选、回车做、Esc 收。带 ⌘ 的照常（⌘C 直接复制）
    private func menuKey(_ e: NSEvent) -> Bool {
        guard let m = model, !e.modifierFlags.contains(.command) else { return false }
        let l = ViewerAction.items(m.item, qr: m.qr), i = m.hot.flatMap(l.firstIndex)
        switch e.keyCode {
        case 53: shutMenu()
        case 125: m.hot = l[((i ?? -1) + 1) % l.count]; m.asking = nil
        case 126: m.hot = l[((i ?? 0) - 1 + l.count) % l.count]; m.asking = nil
        case 36, 76: if !e.isARepeat, let h = m.hot { choose(h) }
        default: break
        }
        return true
    }
    /// 从「更多」按钮打开菜单：不知道鼠标在图上哪里
    func unaim() { model?.aim = nil }
    func shutMenu() { withAnimation(.easeOut(duration: 0.1)) { model?.menu = nil }; model?.asking = nil; model?.hot = nil }
    func choose(_ a: ViewerAction) {
        guard let app, let m = model else { return }
        if a.asks, m.asking != a { m.asking = a; m.hot = a; return }
        let q = m.qr; shutMenu(); ViewerActions.run(a, m.item, app, video: m.video, window: window, qr: q)
    }
}
