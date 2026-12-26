import SwiftUI
import AppKit
import ChatCore

/// 应用一级的事：关了窗口不退出、点程序坞图标把窗口叫回来、全局的 Esc 和回车、菜单栏图标、程序坞角标、记住上次的会话。
/// 都只在应用开着的时候起作用，不装任何常驻的东西

/// 应用代理（main.swift 里挂上）
public final class AveAppDelegate: NSObject, NSApplicationDelegate {
    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.applicationIconImage = AppIcon.image(256)
        // 语音、视频播放时落的临时文件：一启动就碰一下这个目录，把上次闪退留下的清掉，也把「退出时删」登记上（不碰的话要等第一次播放才做）
        _ = MediaFile.dir
    }
    /// 关掉窗口只是收起来：应用还在程序坞里，继续按慢节奏看有没有新消息
    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    /// 退出（⌘Q、菜单、程序坞）：还有没发完的先问一句。截图检查不问
    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply { Backstage.on || AppLifecycle.shared.mayQuit() ? .terminateNow : .terminateCancel }
    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { AppLifecycle.showMainWindow() }
        return true
    }
}

/// 挂在主窗口内容上：把 app 交给下面的 AppLifecycle
public struct AppHooks: ViewModifier {
    let app: AppModel, window: String
    @Environment(\.openWindow) private var openWindow
    /// window：主窗口在 App 里登记的 id，窗口被关掉以后靠它重新打开
    public init(app: AppModel, window: String) { self.app = app; self.window = window }
    public func body(content: Content) -> some View {
        content.onAppear { AppLifecycle.shared.attach(app) { openWindow(id: window) } }
    }
}

@MainActor final class AppLifecycle {
    static let shared = AppLifecycle()
    private var app: AppModel?
    private var reopen: (() -> Void)?
    private var monitor: Any?
    /// 已经处理过「打开上次的会话」的那一次登录
    private var restored: ObjectIdentifier?
    /// 已经点过「仍然退出」
    private var quitting = false
    func mayQuit() -> Bool {
        guard !quitting, let app, !QuitAsk.pass(app, quit: { [weak self] in self?.quitting = true; NSApp.terminate(nil) }) else { return true }
        Self.showMainWindow(); return false
    }

    static var mainWindow: NSWindow? { NSApp.windows.first { $0.canBecomeMain && !($0 is NSPanel) } }
    static func showMainWindow() {
        if !Backstage.on { NSApp.activate(ignoringOtherApps: true) }
        // 要看的是主窗口：盖在它上面的大图先收掉
        ViewerStage.shared.drop()
        if let w = mainWindow { if w.isMiniaturized { w.deminiaturize(nil) }; w.makeKeyAndOrderFront(nil) } else { shared.reopen?() }
        shared.interceptClose()
    }
    /// 「关闭窗口」其实是收起来：窗口和里面的状态（停在哪个群、滚到哪儿、写了一半的字）都留着，叫回来还是原样。
    /// 真的关掉的话，重新打开时界面会从头来一遍，回到第一个会话
    static func hideMainWindow() {
        guard let w = mainWindow, w.attachedSheet == nil else { return }
        ViewerStage.shared.drop()
        if w.styleMask.contains(.fullScreen) { w.toggleFullScreen(nil); return }
        // 听写条跟着窗口看不见了：话筒也关
        Dictation.shared.stop(); w.orderOut(nil)
    }
    /// 红色按钮、⌘W、「窗口 › 关闭」走的都是「窗口该不该关」这一问：在这里接住，改成收起
    private func interceptClose() {
        guard let w = Self.mainWindow, !(w.delegate is CloseInterceptor) else { return }
        let i = CloseInterceptor(); i.original = w.delegate
        closer = i; w.delegate = i
    }
    private var closer: CloseInterceptor?

    func attach(_ app: AppModel, reopen: @escaping () -> Void) {
        self.reopen = reopen
        guard self.app !== app else { return }
        self.app = app
        SettingsActions.dropDemoWrites(app)
        ViewerStage.shared.attach(app)
        CopyMenu.shared.watch()
        // 注意不能写成 self?.key(e) ?? e：key 回 nil 的意思是「这一下用掉了」，那样写会又把按键放回去，
        // 结果是这里收了一层，按键还接着传给别的监听和输入框（一次 Esc 收两层、盖着东西时回车照样发出去，都是这么来的）
        if monitor == nil { monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in guard let self else { return e }; return self.key(e) } }
        // 这时窗口可能还没摆好，晚一拍再接
        DispatchQueue.main.async { [weak self] in self?.interceptClose() }
        watch()
    }

    /// 盯着用到的那几项，变了就重新摆一遍
    private func watch() {
        guard let app else { return }
        withObservationTracking { refresh(app) } onChange: { [weak self] in Task { @MainActor in self?.watch() } }
    }
    private func refresh(_ app: AppModel) {
        let store = app.store, set = app.settings
        // 「登录页一出来就打开登录网页」的记号只管紧接着的那一次：已经进来了就作废，免得以后退出登录、会话过期时网页自己弹出来
        if case .loggedOut = store.phase {} else if store.phase != .checking { LoginView.openWebNext = false }
        StatusItemController.shared.update(app)
        // 程序坞角标：有未读的会话数。AppShell 里也会设一次，关掉开关时晚一点再清，保证最后是空的
        // 数会话还是数消息、免打扰的算不算，见 DockBadge
        let label = store.phase == .ready ? DockBadge.text(app) : nil
        if set.flag("dockBadge", true) { NSApp.dockTile.badgeLabel = label }
        else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { if !set.flag("dockBadge", true) { NSApp.dockTile.badgeLabel = nil } } }
        rememberChat(app)
    }
    /// 记住停在哪个会话；刚登录时换回上次的（演示数据和正式站各记各的）
    private func rememberChat(_ app: AppModel) {
        let store = app.store, set = app.settings, key = app.demo ? "lastChat.demo" : "lastChat"
        guard store.phase == .ready else { restored = nil; return }
        // 数据层登录后会先打开最新的那个会话：等它开了再换，也免得把记下的「上次」冲掉
        guard let now = store.selected else { return }
        if restored != ObjectIdentifier(store) {
            restored = ObjectIdentifier(store)
            if let id = SettingsLogic.restoreTarget(enabled: set.flag("reopenLast", true), last: set.extra[key], selected: now, groups: store.groups.map(\.id)) { Task { await store.open(id) }; return }
        }
        if set.extra[key] != now { set.jot(key, now) }
    }

    /// 全局的 Esc 和回车：只管主窗口，面板开着、输入法正在拼字时不插手
    private func key(_ e: NSEvent) -> NSEvent? {
        if ViewerStage.shared.eats(e) { return nil }
        if let app, app.lock.locked { return Self.whileLocked(e) }
        if e.keyCode == 36 || e.keyCode == 76 { return enter(e) }
        if let c = AppChords.command(e.keyCode, e.charactersIgnoringModifiers ?? "", e.modifierFlags) { return chord(c, e) }
        guard e.keyCode == 53, e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return e }
        // 同一次 Esc 只收一层。Esc 有好几处各自在听，先后不固定：别处（右键菜单、资料页、面板）收过这一下了，这里就到此为止
        if e.timestamp == MenuCenter.shared.handledKey { return nil }
        guard let app, app.store.phase == .ready, app.ui.sheet == nil, let w = e.window, w === Self.mainWindow, w.attachedSheet == nil else { return e }
        let text = w.firstResponder as? NSTextView
        if text?.hasMarkedText() == true { return e }
        // 确认框开着：Esc 就是取消
        if ConfirmCenter.shared.current != nil { MenuCenter.shared.handledKey = e.timestamp; ConfirmCenter.shared.cancel(); return nil }
        let ui = app.ui
        // 合并转发、刷屏折叠的面板盖在聊天上：这一下归它（它自己接 Esc），不越过它去收后面的多选、群内搜索
        if ui.menu == nil, ui.pages.isEmpty, ui.viewer == nil, !RowPanelState.shared.stack.isEmpty { return e }
        if Self.listTakesEsc(menu: ui.menu != nil) { return e }
        // 置顶消息的下拉列表开着：先归它（聊天区自己的监听会收），不越过它去退出多选
        if ui.menu == nil, ui.pages.isEmpty, ui.viewer == nil, MenuCenter.shared.pinList != nil { return e }
        // 消息里选着字：也先归聊天区的监听（它清掉选中），不越过它去收群内搜索
        if ui.menu == nil, ui.pages.isEmpty, ui.viewer == nil, TextPicker.live != nil { return e }
        // 整页盖着、正在左边的搜索框里打字：先归搜索框（清空），再按一次才退整页
        if ui.menu == nil, ui.viewer == nil, !ui.pages.isEmpty, PageFocus.typingBeside(w) { return e }
        // 不在聊天页时，聊天页里的多选、群内搜索看不见，不算可收的层
        let inChat = ui.tab == .chats
        guard let t = SettingsLogic.escTarget(menu: ui.menu != nil, profile: !ui.pages.isEmpty, viewer: ui.viewer != nil, selecting: inChat && ui.selecting, chatSearch: inChat && ui.chatSearch != nil, typing: text != nil,
                                              blank: Self.blank(text, app), panel: ComposerMemory.opened(app) != nil, listSearch: inChat && (ChatListState.shared.searching || ChatListState.shared.kind != .chats), folder: inChat && !(ui.frame.single && ui.frame.detail) && app.listFolder != "all") else {
            // 单栏、什么都没开着：Esc 回到列表
            guard ui.frame.single, ui.frame.detail, text == nil || Self.blank(text, app) else { return e }
            MenuCenter.shared.handledKey = e.timestamp; ui.toList(); return nil
        }
        // 记下这一下已经用掉了：别的监听后看到时，上面那层已经没了，不记的话它们会接着再收一层
        MenuCenter.shared.handledKey = e.timestamp
        AppCommands.close(t, app)
        return nil
    }
    /// 会话预览开着、列表里有一行滑开着、正拿着一个会话：各有各的监听，这一下 Esc 归它们，不越过去退出多选、换回「全部」
    static func listTakesEsc(menu: Bool) -> Bool { !menu && ChatPeek.shared.chat != nil || RowReveal.shared.resting || ChatCarry.shared.id != nil }
    /// 锁着时：按键只给密码框。确认框（忘记密码）问着时，回车是确认、Esc 是取消；别的快捷键一概不做
    static func whileLocked(_ e: NSEvent) -> NSEvent? {
        let ask = ConfirmCenter.shared
        if ask.current != nil {
            switch e.keyCode { case 53: ask.cancel(); return nil; case 36, 76: ask.enter(e); return nil; default: return e.modifierFlags.contains(.command) ? e : nil }
        }
        return e
    }
    /// 焦点在空着的聊天输入框里，而且没有引用、没开表情那些面板：Esc 对它没有用处
    static func blank(_ text: NSTextView?, _ app: AppModel) -> Bool {
        guard let text, !text.isFieldEditor, text.string.isEmpty, let id = app.store.selected else { return false }
        return app.store.quotes[id] == nil && ComposerMemory.draft(id, store: app.store).panel == nil
    }
    /// 菜单里没有的那几组键（见 AppChords）。只管主窗口；拼字时归输入法，面板、右键菜单开着时不动后面的列表
    private func chord(_ c: String, _ e: NSEvent) -> NSEvent? {
        guard let app, app.store.phase == .ready, app.ui.menu == nil, let w = e.window, w === Self.mainWindow, w.attachedSheet == nil else { return e }
        guard e.timestamp != MenuCenter.shared.handledKey, (w.firstResponder as? NSTextView)?.hasMarkedText() != true else { return e }
        guard AppCommands.allowed(c, ready: true, sheet: app.ui.sheet, asking: ConfirmCenter.shared.current != nil, locked: app.lock.locked) else { return e }
        MenuCenter.shared.handledKey = e.timestamp
        AppCommands.run(c, app); return nil
    }
    /// 回车。这些层都只是画在窗口上，键盘焦点一直留在后面的聊天输入框里：不拦的话，确认框的「回车确认」轮不到，
    /// 资料页、大图、面板盖着时回车还会把看不见的草稿发出去
    private func enter(_ e: NSEvent) -> NSEvent? {
        guard let app, app.ui.sheet == nil, let w = e.window, w === Self.mainWindow, w.attachedSheet == nil else { return e }
        // 右键菜单已经用掉的那一下（选中了某一项）：到此为止，别再拿它去点确认框
        if e.timestamp == MenuCenter.shared.handledKey { return nil }
        let text = w.firstResponder as? NSTextView
        if text?.hasMarkedText() == true { return e }
        let ui = app.ui
        // 单行的框（搜索框、资料页里的备注）用的是 field editor，回车是它们自己的事，放行
        switch SettingsLogic.enterMove(confirm: ConfirmCenter.shared.current != nil, covered: !ui.pages.isEmpty || ui.viewer != nil || !RowPanelState.shared.stack.isEmpty,
                                       composing: text.map { !$0.isFieldEditor } ?? false, plain: e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty) {
        case .accept: ConfirmCenter.shared.enter(e); return nil
        case .swallow: return nil
        case .pass: return e
        }
    }
}

/// 垫在窗口原来的代理前面：只把「该不该关」改成收起，别的原样转给原来的代理（SwiftUI 自己的）
final class CloseInterceptor: NSObject, NSWindowDelegate {
    var original: NSWindowDelegate?
    func windowShouldClose(_ sender: NSWindow) -> Bool { AppLifecycle.hideMainWindow(); return false }
    override func responds(to s: Selector!) -> Bool { super.responds(to: s) || (original?.responds(to: s) ?? false) }
    override func forwardingTarget(for s: Selector!) -> Any? { original }
}

/// 截图检查用的几个命令（command:debug-…），只在 AVE_CHAT_DO 那种运行方式下认
@MainActor enum SettingsDebug {
    static func run(_ c: String, _ app: AppModel) {
        guard app.probing else { return }
        let parts = c.split(separator: ":", maxSplits: 1).map(String.init), arg = parts.count > 1 ? parts[1] : ""
        switch parts[0] {
        case "debug-menus":
            // 菜单是点开时才刷新的：这里照着点开的步骤走一遍再读
            func open(_ m: NSMenu?) { guard let m else { return }; m.delegate?.menuNeedsUpdate?(m); m.delegate?.menuWillOpen?(m); m.update(); m.items.forEach { open($0.submenu) } }
            open(NSApp.mainMenu); print("MENU 代理=\(NSApp.mainMenu?.items.compactMap { $0.submenu?.delegate }.count ?? 0)"); dump(NSApp.mainMenu, 0)
        case "debug-status":
            print("PROBE " + StatusItemController.shared.debugText)
            if !arg.isEmpty, let r = StatusItemController.shared.debugImage() { try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: arg)) }
        case "debug-set":
            let kv = arg.split(separator: "=", maxSplits: 1).map(String.init), v = kv.count > 1 ? kv[1] : "", s = app.settings
            switch kv[0] {
            case "allowSend": s.allowSend = v == "1"
            case "allowRead": s.allowRead = v == "1"
            case "menuBarIcon": s.menuBarIcon = v == "1"
            case "inAppBanner": s.inAppBanner = v == "1"
            case "largeEmoji": s.largeEmoji = v == "1"
            default: print("PROBE debug-set 不认识：\(kv[0])")
            }
        case "debug-local":
            // 往仅本机数据里放几样，看「数据与存储」有数时的样子
            let ids = app.store.groups.map(\.id)
            app.local.data.pinnedChats = Array(ids.prefix(2)); app.local.data.mutedChats = Set(ids.dropFirst(2).prefix(1))
            app.local.data.quickReplies = ["收到", "稍等，我看一下"]; app.local.data.remarks = ["demo-2001": "示例备注"]
            if let g = ids.first { app.local.toggleReaction(g, 1, "👍"); app.local.togglePin(g, 2) }
        case "debug-scroll": ScrollKeeper.latest?.scrollTo(CGFloat(Double(arg) ?? 0))
        case "debug-banner": print("PROBE 提示条=\(BannerCenter.shared.current.map { "\($0.name)｜\($0.who)｜\($0.text)｜另有\($0.more)" } ?? "无")")
        case "debug-reopen":
            // 关掉窗口再叫回来，看应用是不是还在、窗口回不回得来
            // 默认：点红色按钮；menu：走菜单里的「关闭」；real：绕过询问直接关掉
            if arg == "real" { AppLifecycle.mainWindow?.close() } else if arg == "menu" { AppLifecycle.mainWindow?.performClose(nil) } else { AppLifecycle.mainWindow?.standardWindowButton(.closeButton)?.performClick(nil) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                let closed = !(AppLifecycle.mainWindow?.isVisible ?? false)
                AppLifecycle.showMainWindow()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { print("PROBE 关窗后窗口不可见=\(closed) 叫回来后可见=\(AppLifecycle.mainWindow?.isVisible ?? false) 窗口数=\(NSApp.windows.filter { $0.canBecomeMain }.count)"); fflush(stdout) }
            }
        // 面板（sheet）开着时 NSApp.terminate 不生效，截图脚本会一直挂着：先自己截图，再用这个直接退出
        case "debug-exit": fflush(stdout); exit(0)
        case "debug-dock": print("PROBE 程序坞角标=\(NSApp.dockTile.badgeLabel ?? "无") 未读会话=\(AppShell.unreadChats(app))")
        default: print("PROBE 不认识的调试命令：\(c)")
        }
        fflush(stdout)
    }
    private static func dump(_ m: NSMenu?, _ depth: Int) {
        for i in m?.items ?? [] {
            let f = i.keyEquivalentModifierMask
            let mods = (f.contains(.control) ? "⌃" : "") + (f.contains(.option) ? "⌥" : "") + (f.contains(.shift) ? "⇧" : "") + (f.contains(.command) ? "⌘" : "")
            let key = i.keyEquivalent.isEmpty ? "" : "  [\(mods)\(i.keyEquivalent.unicodeScalars.first.map { $0.value == 0xF700 ? "↑" : $0.value == 0xF701 ? "↓" : i.keyEquivalent } ?? "")]"
            print("MENU " + String(repeating: "    ", count: depth) + (i.isSeparatorItem ? "————" : i.title + key + (i.state == .on ? "  ✓" : "") + (i.isEnabled ? "" : "  (灰)")))
            dump(i.submenu, depth + 1)
        }
    }
}
