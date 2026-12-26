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
        CommandGroup(replacing: .appSettings) { item("settings", "设置…", key: false); item("lock") }
        CommandGroup(replacing: .newItem) {}
        CommandMenu("会话") {
            item("search"); item("write"); item("attach")
            Divider()
            item("prev"); item("next")
            if let app { NumberItems(app: app) }
            Divider()
            item("refresh"); item("readall")
            Divider()
            item("info"); item("find"); item("back")
            Divider()
            item("logout-ask", "退出登录…")
        }
        CommandGroup(before: .toolbar) {
            item("chats"); item("contacts"); item("saved"); item("settings")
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
        let s = CommandCatalog.spec(id), off = app.map { !AppCommands.allowed(id, ready: $0.store.phase == .ready, sheet: $0.ui.sheet, asking: ConfirmCenter.shared.current != nil, locked: $0.lock.locked) } ?? false
        let b = Button(title ?? s.title) {
            // 这两个面板画在主窗口里：窗口收起来了就先叫回来，不然看不见，下次打开窗口时才突然盖着
            if id == "about" || id == "shortcuts", AppLifecycle.mainWindow.map({ !$0.isVisible || $0.isMiniaturized }) ?? true { AppLifecycle.showMainWindow() }
            NotificationCenter.default.post(name: .chatCommand, object: id)
        }.disabled(off)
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
            Text("跟随系统").tag("auto"); Text("浅色").tag("light"); Text("深色").tag("dark"); Text("定时深色").tag(NightHours.mode)
        }
        if let k = next.shortcut { Button("切换外观") { post(next.id) }.keyboardShortcut(k) }
        Toggle("紧凑列表", isOn: Binding(get: { set.compactList }, set: { _ in post("compact") }))
    }
}

/// 「切换分组」「打开第几个会话」两个子菜单。键标在菜单上，真按下去由 AppChords 先接住（同一件事只做一次）
struct NumberItems: View {
    let app: AppModel
    /// 锁着时连分组名也不列：菜单灰着一样看得见字
    static func folders(_ app: AppModel) -> [String] { app.lock.locked ? [] : ChatListLogic.folderOrder(app.local.data) }
    private func post(_ s: String) { NotificationCenter.default.post(name: .chatCommand, object: s) }
    var body: some View {
        let off = !AppCommands.allowed("folder:1", ready: app.store.phase == .ready, sheet: app.ui.sheet, asking: ConfirmCenter.shared.current != nil, locked: app.lock.locked)
        let folders = Self.folders(app)
        Menu("切换分组") {
            ForEach(Array(folders.prefix(9).enumerated()), id: \.element) { i, id in
                Button(ChatListLogic.folderName(id, app.local.data)) { post("folder:\(i + 1)") }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
            }
        }.disabled(off)
        Menu("打开第几个会话") {
            // 不写群名：群名跟着新消息换位置，菜单会一直重画
            ForEach(1..<10, id: \.self) { n in Button("第 \(n) 个") { post("chat:\(n)") }.keyboardShortcut(KeyEquivalent(Character("\(n)")), modifiers: [.command, .option]) }
        }.disabled(off)
    }
}

@MainActor enum AppCommands {
    /// 这条命令现在能不能做。菜单置灰和 run 用同一个判断，免得灰的能按、亮的没反应
    /// - 外观、紧凑列表、窗口：什么时候都行
    /// - 关于、快捷键一览：不用登录；别的面板（转发、新建……）开着时不顶掉它
    /// - 退出登录：要已登录；面板开着也行（先收起面板再问）
    /// - 其余都要已登录，而且没有面板开着：面板后面的页面看不到，不能在它后面换页、换会话
    /// - 确认框正问着（asking）：先答完。除了第一类都不做，免得在它后面换页，或者弹出面板把它挡住
    static func allowed(_ c: String, ready: Bool, sheet: SheetKind?, asking: Bool = false, locked: Bool = false) -> Bool {
        // 锁着：只留外观和窗口本身的事。换会话、打开设置、退出登录都要先输密码
        if locked { return ["appearance-next", "appearance:auto", "appearance:light", "appearance:dark", "appearance:night", "window", "hide-window"].contains(c) || c.hasPrefix("debug-") }
        switch c {
        case "appearance-next", "appearance:auto", "appearance:light", "appearance:dark", "appearance:night", "compact", "window", "hide-window", "lock": return true
        case "shortcuts", "about": return !asking && (sheet == nil || sheet == .shortcuts || sheet == .about)
        case "logout", "logout-ask": return !asking && ready
        default: return c.hasPrefix("debug-") || (!asking && ready && sheet == nil)
        }
    }

    /// 菜单、快捷键、菜单栏图标、截图脚本都走这里
    static func run(_ c: String, _ app: AppModel) {
        let store = app.store, ui = app.ui, set = app.settings
        guard allowed(c, ready: store.phase == .ready, sheet: ui.sheet, asking: ConfirmCenter.shared.current != nil, locked: app.lock.locked) else { return }
        // 不用登录也能做的
        switch c {
        case "appearance-next": set.appearance = SettingsLogic.nextAppearance(set.appearance); return
        case "appearance:auto", "appearance:light", "appearance:dark", "appearance:night": set.appearance = String(c.dropFirst("appearance:".count)); return
        case "compact": set.compactList.toggle(); return
        case "window": AppLifecycle.showMainWindow(); return
        case "hide-window": AppLifecycle.hideMainWindow(); return
        case "lock":
            // 还没设密码：带到能设的地方
            if app.lock.on { app.lock.lock() } else if store.phase == .ready, ui.sheet == nil, ConfirmCenter.shared.current == nil { ui.viewer = nil; ui.tab = .settings; ui.openSettings("privacy"); app.toast("先在这里设一个密码，⌃⌘L 才能锁上") }
            return
        case "shortcuts": ui.sheet = .shortcuts; return
        case "about": ui.sheet = .about; return
        default: if c.hasPrefix("debug-") { SettingsDebug.run(c, app); return }
        }
        let hasChat = store.group(store.selected) != nil
        // 大图盖满整块屏幕：要去别处的命令先把它收掉，不然做了也看不见
        if ["search", "write", "attach", "info", "find", "chats", "contacts", "saved", "settings"].contains(c) || c.hasPrefix("folder:") || c.hasPrefix("chat:") { ui.viewer = nil }
        // 单栏时停在列表上：这几样是对着聊天做的，先把它露出来
        if hasChat, ["write", "attach", "find"].contains(c) || c == "info" && ui.info == nil { ui.tab = .chats; ui.frame.detail = true }
        switch c {
        case "search": ui.tab = .chats; if ui.frame.single { ui.toList() }; ui.searchTick += 1
        // 带键的换会话到头接着从另一头来；直接按 ↑ ↓ 的那种到头就停（见 ChatListKeys）
        case "next": app.stepChat(1, loops: true)
        case "prev": app.stepChat(-1, loops: true)
        case "write": ui.tab = .chats; ui.closePages(); ui.focusTick += 1
        // 选图面板由输入区自己开。聊天区还没在屏幕上时等它搭好再说，不然没人接
        case "attach":
            guard hasChat else { return }
            let there = ui.tab == .chats; ui.tab = .chats; ui.closePages()
            if there { NotificationCenter.default.post(name: .chatAttach, object: app) } else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { NotificationCenter.default.post(name: .chatAttach, object: app) } }
        case "back": if ui.viewer != nil { ui.viewer = nil } else if ui.pages.isEmpty, ui.frame.single { ui.toList() } else { ui.back() }
        case "saved": ui.tab = .contacts; ui.openContact("saved")
        case "refresh": Task { await store.refreshGroups(); await store.poll() }
        // 和列表右上角的「一键已读」是同一个动作：手动标的「未读」也一起去掉
        case "readall": app.markAllReadFromList()
        // 资料开着就收起来（从通讯录看的那个群也一样）；没开就打开正聊着的这个会话的
        case "info": if let open = ui.info { ui.toggleInfo(open) } else if hasChat, let id = store.selected { ui.tab = .chats; ui.openInfo(id) }
        case "find": if hasChat { ui.tab = .chats; ui.closePages(); if ui.chatSearch == nil { ui.chatSearch = "" } }
        case "chats": ui.tab = .chats
        case "contacts": ui.tab = .contacts
        case "settings": ui.tab = .settings
        case "escape": if let t = SettingsLogic.escTarget(menu: ui.menu != nil, profile: !ui.pages.isEmpty, viewer: ui.viewer != nil, selecting: ui.selecting, chatSearch: ui.chatSearch != nil, typing: false, panel: ComposerMemory.opened(app) != nil, listSearch: ui.tab == .chats && (ChatListState.shared.searching || ChatListState.shared.kind != .chats), folder: ui.tab == .chats && app.listFolder != "all") { close(t, app) }
        case "banner-demo": BannerCenter.shared.preview(app)
        // 退出会清掉钥匙串里的会话：一律先问。确认框画在主窗口里，有面板开着会被挡住，先收起面板
        case "logout", "logout-ask": ui.sheet = nil; SettingsActions.signOut(app)
        default:
            if c.hasPrefix("folder:"), let n = Int(c.dropFirst("folder:".count)) { app.showFolder(n) }
            else if c.hasPrefix("chat:"), let n = Int(c.dropFirst("chat:".count)) { app.openListed(n) }
            else if c.hasPrefix("settings:") { ui.tab = .settings; ui.openSettings(String(c.dropFirst("settings:".count))) }
        }
    }
    /// Esc 收起的那一层
    static func close(_ t: EscTarget, _ app: AppModel) {
        let ui = app.ui
        switch t {
        case .menu: ui.menu = nil
        case .profile: ui.escape()
        case .viewer: ui.viewer = nil
        case .panel: ComposerMemory.opened(app)?.panel = nil
        case .selection: ui.stopSelecting()
        case .chatSearch: ui.chatSearch = nil
        case .listSearch: ChatListState.shared.clear(); ChatListState.shared.blurTick += 1
        case .folder: ui.folder = "all"
        }
    }
}

/// 不在菜单上（菜单里一项只能标一组键）、或者要抢在输入框前面的那几组键：⌘1–9 切分组、⌥⌘1–9 打开第几个会话、⌥↑ ⌥↓ 换会话、⇧⌘F 搜索
@MainActor enum AppChords {
    /// 主键盘上 1–9 的键码。看键码不看字：⌥ 按着时出来的是 ¡™£
    private static let digits: [UInt16: Int] = [18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9]
    /// 这一下是哪条命令；不是这几组键回 nil
    static func command(_ code: UInt16, _ letter: String, _ mods: NSEvent.ModifierFlags) -> String? {
        let m = mods.intersection([.command, .option, .control, .shift])
        if let n = digits[code] { return m == .command ? "folder:\(n)" : m == [.command, .option] ? "chat:\(n)" : nil }
        if m == .option { return code == 126 ? "prev" : code == 125 ? "next" : nil }
        if m == [.command, .shift], letter.lowercased() == "f" { return "search" }
        return nil
    }
}
