import SwiftUI
import AppKit
import ChatCore

extension Notification.Name { static let chatCommand = Notification.Name("ave.chat.command") }

/// 菜单栏里的菜单和快捷键。名字、按键都在 CommandCatalog 里（SettingsLogic.swift），和「快捷键一览」是同一份
public struct ChatCommands: Commands {
    private let app: AppModel?
    public init() { app = nil }
    /// 带上 app：菜单里的勾（外观、紧凑列表）能跟着设置变
    public init(app: AppModel) { self.app = app }
    private func item(_ id: String, _ title: String? = nil, key: Bool = true) -> some View { CommandItem(app: app, id: id, title: title, key: key) }
    public var body: some Commands {
        CommandGroup(replacing: .appInfo) { item("about") }
        // 「显示」菜单里的「设置」已经占了 ⌘,：这一项不再绑一次
        CommandGroup(replacing: .appSettings) { item("settings", "设置…", key: false) }
        CommandGroup(replacing: .newItem) {}
        CommandMenu("会话") {
            item("search"); item("write")
            Divider()
            item("prev"); item("next")
            Divider()
            item("refresh"); item("readall")
            Divider()
            item("info"); item("find")
            Divider()
            item("logout-ask", "退出登录…")
        }
        CommandGroup(before: .toolbar) {
            item("chats"); item("contacts"); item("settings")
            Divider()
            if let app { StatefulItems(app: app) } else { item("appearance-next", "切换外观"); item("compact") }
            Divider()
        }
        CommandGroup(replacing: .help) { item("shortcuts"); item("about") }
    }
}

/// 菜单里的一项。单独做成一个 View（Commands 自己不会跟着状态重画）：没登录、或有面板开着时，做不了的项是灰的
private struct CommandItem: View {
    let app: AppModel?
    let id: String
    var title: String? = nil
    var key = true
    var body: some View {
        let s = CommandCatalog.spec(id), off = app.map { !AppCommands.allowed(id, ready: $0.store.phase == .ready, sheet: $0.ui.sheet, asking: ConfirmCenter.shared.current != nil) } ?? false
        let b = Button(title ?? s.title) { NotificationCenter.default.post(name: .chatCommand, object: id) }.disabled(off)
        if key, let k = s.shortcut { b.keyboardShortcut(k) } else { b }
    }
}

/// 菜单里带勾的几项。单独做成一个 View：这样设置一变它就重画，勾不会停在旧的状态上
private struct StatefulItems: View {
    let app: AppModel
    private func post(_ s: String) { NotificationCenter.default.post(name: .chatCommand, object: s) }
    var body: some View {
        let set = app.settings, next = CommandCatalog.spec("appearance-next")
        Picker("外观", selection: Binding(get: { set.appearance }, set: { post("appearance:\($0)") })) {
            Text("跟随系统").tag("auto"); Text("浅色").tag("light"); Text("深色").tag("dark")
        }
        if let k = next.shortcut { Button("切换外观") { post(next.id) }.keyboardShortcut(k) }
        Toggle("紧凑列表", isOn: Binding(get: { set.compactList }, set: { _ in post("compact") }))
    }
}

@MainActor enum AppCommands {
    /// 这条命令现在能不能做。菜单置灰和 run 用同一个判断，免得灰的能按、亮的没反应
    /// - 外观、紧凑列表、窗口：什么时候都行
    /// - 关于、快捷键一览：不用登录；别的面板（转发、新建……）开着时不顶掉它
    /// - 退出登录：要已登录；面板开着也行（先收起面板再问）
    /// - 其余都要已登录，而且没有面板开着：面板后面的页面看不到，不能在它后面换页、换会话
    /// - 确认框正问着（asking）：先答完。除了第一类都不做，免得在它后面换页，或者弹出面板把它挡住
    static func allowed(_ c: String, ready: Bool, sheet: SheetKind?, asking: Bool = false) -> Bool {
        switch c {
        case "appearance-next", "appearance:auto", "appearance:light", "appearance:dark", "compact", "window", "hide-window": return true
        case "shortcuts", "about": return !asking && (sheet == nil || sheet == .shortcuts || sheet == .about)
        case "logout", "logout-ask": return !asking && ready
        default: return c.hasPrefix("debug-") || (!asking && ready && sheet == nil)
        }
    }

    /// 菜单、快捷键、菜单栏图标、截图脚本都走这里
    static func run(_ c: String, _ app: AppModel) {
        let store = app.store, ui = app.ui, set = app.settings
        guard allowed(c, ready: store.phase == .ready, sheet: ui.sheet, asking: ConfirmCenter.shared.current != nil) else { return }
        // 不用登录也能做的
        switch c {
        case "appearance-next": set.appearance = SettingsLogic.nextAppearance(set.appearance); return
        case "appearance:auto", "appearance:light", "appearance:dark": set.appearance = String(c.dropFirst("appearance:".count)); return
        case "compact": set.compactList.toggle(); return
        case "window": AppLifecycle.showMainWindow(); return
        case "hide-window": AppLifecycle.hideMainWindow(); return
        case "shortcuts": ui.sheet = .shortcuts; return
        case "about": ui.sheet = .about; return
        default: if c.hasPrefix("debug-") { SettingsDebug.run(c, app); return }
        }
        func step(_ d: Int) { let l = store.visibleGroups; guard let i = l.firstIndex(where: { $0.id == store.selected }), l.indices.contains(i + d) else { return }; app.open(l[i + d].id) }
        let hasChat = store.group(store.selected) != nil
        switch c {
        case "search": ui.tab = .chats; ui.searchTick += 1
        case "next": app.stepChat(1)
        case "prev": app.stepChat(-1)
        case "write": ui.tab = .chats; ui.closePages(); ui.focusTick += 1
        case "refresh": Task { await store.refreshGroups(); await store.poll() }
        // 和列表右上角的「一键已读」是同一个动作：手动标的「未读」也一起去掉
        case "readall": app.markAllReadFromList()
        case "info": if hasChat { if ui.tab != .chats || !ui.pages.isEmpty { ui.tab = .chats; ui.closePages(); ui.inspector = true } else { ui.inspector.toggle() } }
        case "find": if hasChat { ui.tab = .chats; ui.closePages(); if ui.chatSearch == nil { ui.chatSearch = "" } }
        case "chats": ui.tab = .chats
        case "contacts": ui.tab = .contacts
        case "settings": ui.tab = .settings
        case "escape": if let t = SettingsLogic.escTarget(menu: ui.menu != nil, profile: !ui.pages.isEmpty, viewer: ui.viewer != nil, selecting: ui.selecting, chatSearch: ui.chatSearch != nil, typing: false) { close(t, app) }
        case "banner-demo": BannerCenter.shared.preview(app)
        // 退出会清掉钥匙串里的会话：一律先问。确认框画在主窗口里，有面板开着会被挡住，先收起面板
        case "logout", "logout-ask": ui.sheet = nil; SettingsActions.signOut(app)
        default: if c.hasPrefix("settings:") { ui.tab = .settings; ui.openSettings(String(c.dropFirst("settings:".count))) }
        }
    }
    /// Esc 收起的那一层
    static func close(_ t: EscTarget, _ app: AppModel) {
        let ui = app.ui
        switch t {
        case .menu: ui.menu = nil
        case .profile: ui.escape()
        case .viewer: ui.viewer = nil
        case .selection: ui.stopSelecting()
        case .chatSearch: ui.chatSearch = nil
        }
    }
}
