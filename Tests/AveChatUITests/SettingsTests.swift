import AppKit
import SwiftUI
import Testing
import ChatCore
@testable import AveChatUI

@Suite struct 设置的页和命令 {
    @Test func 每一页都找得到不认识的回通用() {
        // UIState.settingsPage 注释里列的那几个值都要有对应的页
        for id in ["general", "notifications", "privacy", "data", "appearance", "shortcuts", "about", "account"] { #expect(SettingsCatalog.normalized(id) == id) }
        #expect(SettingsCatalog.normalized("") == "general")
        #expect(SettingsCatalog.normalized("没有这一页") == "general")
        let ids = SettingsCatalog.all.map(\.id)
        #expect(Set(ids).count == ids.count)
    }
    @Test func 命令不重名快捷键不撞() {
        let all = CommandCatalog.all
        // 「关于」在应用菜单和帮助菜单里各出现一次，是同一条
        #expect(Set(all.map(\.id)).count == all.count)
        let keyed = all.filter { $0.key != nil }.map { $0.keys.joined(separator: "+") }
        #expect(Set(keyed).count == keyed.count)
        // 原来就有的命令名不能丢
        for id in ["search", "write", "next", "prev", "refresh"] { #expect(all.contains { $0.id == id }) }
    }
    @Test func 键帽上的字() {
        #expect(CommandCatalog.spec("search").keys == ["⌘", "K"])
        #expect(CommandCatalog.spec("prev").keys == ["⌥", "⌘", "↑"])
        #expect(CommandCatalog.spec("next").keys == ["⌥", "⌘", "↓"])
        #expect(CommandCatalog.spec("settings").keys == ["⌘", ","])
        #expect(CommandCatalog.spec("shortcuts").keys == ["⌘", "/"])
        #expect(CommandCatalog.spec("appearance-next").keys == ["⇧", "⌘", "D"])
        // ⌘R 是消息右键菜单里的「回复」，「马上取一次」让开
        #expect(CommandCatalog.spec("refresh").keys == ["⇧", "⌘", "R"])
        #expect(CommandCatalog.spec("refresh").shortcut == KeyboardShortcut("r", modifiers: [.command, .shift]))
        #expect(!CommandCatalog.all.contains { $0.keys == ["⌘", "R"] })
        #expect(CommandCatalog.spec("readall").keys.isEmpty)
        #expect(CommandCatalog.spec("readall").shortcut == nil)
        #expect(CommandCatalog.spec("info").shortcut == KeyboardShortcut("i", modifiers: .command))
        #expect(CommandCatalog.spec("prev").shortcut == KeyboardShortcut(.upArrow, modifiers: [.command, .option]))
    }
    @Test func 快捷键一览跟着发送键变() {
        func line(_ enter: Bool, _ title: String) -> [[String]] { CommandCatalog.shortcutGroups(sendWithEnter: enter).flatMap(\.lines).first { $0.title == title }?.combos ?? [] }
        #expect(line(true, "发送") == [["↩"]]); #expect(line(true, "换行") == [["⇧", "↩"]])
        #expect(line(false, "发送") == [["⌘", "↩"]]); #expect(line(false, "换行") == [["↩"]])
        // 菜单里带键的命令在一览里一条不少
        let titles = Set(CommandCatalog.shortcutGroups(sendWithEnter: true).flatMap(\.lines).map(\.title))
        for c in CommandCatalog.all where c.key != nil { #expect(titles.contains(c.title)) }
        #expect(line(true, "马上取一次") == [["⇧", "⌘", "R"]])
        // 右键菜单里标的那几个键只在菜单开着时管用：一览里要说到
        let menu = CommandCatalog.shortcutGroups(sendWithEnter: true).flatMap(\.lines).first { $0.title == "消息菜单" }
        for k in ["⌘R 回复", "⌘C", "⌘D", "⌘⌫"] { #expect(menu?.note.contains(k) == true, "\(k)") }
    }
    @Test func 外观轮着换() {
        #expect(SettingsLogic.nextAppearance("auto") == "light")
        #expect(SettingsLogic.nextAppearance("light") == "dark")
        #expect(SettingsLogic.nextAppearance("dark") == "auto")
        #expect(SettingsLogic.nextAppearance("乱写的") == "auto")
        #expect(SettingsLogic.appearanceName("dark") == "深色")
        for n in Theme.accentNames { #expect(SettingsLogic.accentTitles[n] != nil) }
    }
    @Test func 版本号读不到写横线() {
        #expect(SettingsLogic.version(nil) == "—")
        #expect(SettingsLogic.version([:]) == "—")
        #expect(SettingsLogic.version(["CFBundleShortVersionString": "0.2.0"]) == "0.2.0")
        #expect(SettingsLogic.version(["CFBundleShortVersionString": "0.2.0", "CFBundleVersion": "2"]) == "0.2.0（2）")
    }
}

@Suite struct 仅本机数据的清理 {
    private func full() -> LocalData {
        var d = LocalData()
        d.pinnedChats = ["a", "b"]; d.mutedChats = ["c"]; d.archivedChats = ["d"]; d.unreadMarks = ["e", "f"]
        d.folders = [.init(name: "示例分组", chats: ["a"])]
        d.reactions = ["a": ["1": ["👍", "🎉"], "2": ["👍"]]]; d.recentEmoji = ["👍"]
        d.pinnedMessages = ["a": [1, 2, 3]]; d.hiddenMessages = ["a": [4], "b": [5, 6]]
        d.saved = [.init(chat: "a", seq: 1, name: "示例用户", text: "示例", at: 1)]
        d.remarks = ["u1": "备注"]; d.starredPeople = ["u2"]; d.blockedPeople = ["u3"]
        d.quickReplies = ["收到", "稍等"]
        return d
    }
    @Test func 每一类数得对() {
        let d = full()
        let want: [LocalCategory: Int] = [.pins: 2, .mutes: 1, .archive: 3, .folders: 1, .reactions: 3, .pinnedMessages: 3, .hidden: 3, .saved: 1, .remarks: 3, .quickReplies: 2]
        for c in LocalCategory.allCases { #expect(c.count(d) == want[c], "\(c.name)") }
        #expect(LocalCategory.total(d) == 22)
        #expect(LocalCategory.total(LocalData()) == 0)
    }
    @Test func 清一类只动这一类() {
        for c in LocalCategory.allCases {
            var d = full(); c.clear(&d)
            #expect(c.count(d) == 0, "\(c.name)")
            for other in LocalCategory.allCases where other != c { #expect(other.count(d) == other.count(full()), "清「\(c.name)」动到了「\(other.name)」") }
        }
    }
    @Test func 全部清空以后和新的一样() {
        // LocalData 以后加了新的一项、这里没归到哪一类，这条会挂：提醒把它加进 LocalCategory
        var d = full(); LocalCategory.clearAll(&d)
        #expect(d == LocalData())
    }
}

@Suite struct 提示条和Esc {
    private typealias S = SettingsLogic.ChatSnap
    private let seen = ["a": 10, "b": 20, "c": 30]
    private func now(_ a: Int = 10, _ b: Int = 20, _ c: Int = 30, unread: Int = 1, text: String = "示例用户：你好") -> [S] {
        [S(id: "a", name: "甲群", lastSeq: a, unread: unread, lastText: text), S(id: "b", name: "乙群", lastSeq: b, unread: unread, lastText: text), S(id: "c", name: "丙群", lastSeq: c, unread: unread, lastText: text)]
    }
    @Test func 别的群来了新消息才提示() {
        #expect(SettingsLogic.freshChats(seen: seen, now: now(), selected: "a", muted: []).isEmpty)
        #expect(SettingsLogic.freshChats(seen: seen, now: now(10, 21), selected: "a", muted: []).map(\.id) == ["b"])
        #expect(SettingsLogic.freshChats(seen: seen, now: now(10, 21, 35), selected: "a", muted: []).map(\.id) == ["b", "c"])
    }
    @Test func 正在看的和免打扰的不提示() {
        #expect(SettingsLogic.freshChats(seen: seen, now: now(11), selected: "a", muted: []).isEmpty)
        #expect(SettingsLogic.freshChats(seen: seen, now: now(10, 21, 31), selected: nil, muted: ["b"]).map(\.id) == ["c"])
    }
    @Test func 第一次见到的群和自己发的不提示() {
        // 刚登录、刚进群：没有上一次可比
        #expect(SettingsLogic.freshChats(seen: [:], now: now(11, 21, 31), selected: nil, muted: []).isEmpty)
        #expect(SettingsLogic.freshChats(seen: ["a": 10], now: now(11, 21, 31), selected: nil, muted: []).map(\.id) == ["a"])
        #expect(SettingsLogic.freshChats(seen: seen, now: now(11, unread: 0), selected: nil, muted: []).isEmpty)
        #expect(SettingsLogic.freshChats(seen: seen, now: now(11, text: "我：收到"), selected: nil, muted: []).isEmpty)
    }
    @Test func 预览拆成谁和说了什么() {
        #expect(SettingsLogic.split("示例用户：你好：在吗").who == "示例用户")
        #expect(SettingsLogic.split("示例用户：你好：在吗").what == "你好：在吗")
        #expect(SettingsLogic.split("[图片]").who == ""); #expect(SettingsLogic.split("[图片]").what == "[图片]")
    }
    @Test func Esc一层一层收() {
        func t(menu: Bool = false, profile: Bool = false, viewer: Bool = false, selecting: Bool = false, search: Bool = false, typing: Bool = false) -> EscTarget? {
            SettingsLogic.escTarget(menu: menu, profile: profile, viewer: viewer, selecting: selecting, chatSearch: search, typing: typing)
        }
        #expect(t() == nil)
        #expect(t(menu: true, profile: true, viewer: true, selecting: true, search: true) == .menu)
        // 大图盖住整个窗口：从群资料的图片里点开时，先收大图，群资料留着
        #expect(t(profile: true, viewer: true, selecting: true, search: true) == .viewer)
        #expect(t(profile: true, selecting: true, search: true) == .profile)
        #expect(t(selecting: true, search: true) == .selection)
        #expect(t(search: true) == .chatSearch)
        // 焦点在输入框里：盖在上面的照样收，多选和搜索留给那一页自己处理
        #expect(t(menu: true, typing: true) == .menu)
        #expect(t(viewer: true, selecting: true, typing: true) == .viewer)
        #expect(t(selecting: true, search: true, typing: true) == nil)
        // 输入框边上的面板：焦点不在框里时排在多选前面；焦点在框里时由输入框自己收
        func p(typing: Bool = false, profile: Bool = false) -> EscTarget? { SettingsLogic.escTarget(menu: false, profile: profile, viewer: false, selecting: true, chatSearch: true, typing: typing, panel: true, listSearch: true, folder: true) }
        #expect(p() == .panel && p(typing: true) == nil && p(profile: true) == .profile)
    }
    @Test func 回车先给确认框盖着东西时不发草稿() {
        func m(confirm: Bool = false, covered: Bool = false, composing: Bool = false, plain: Bool = true) -> EnterMove {
            SettingsLogic.enterMove(confirm: confirm, covered: covered, composing: composing, plain: plain)
        }
        // 平时：回车照常给输入框（发送、换行都是它自己的事）
        #expect(m() == .pass); #expect(m(composing: true) == .pass); #expect(m(composing: true, plain: false) == .pass)
        // 确认框开着：回车就是确认，焦点在哪儿都一样
        #expect(m(confirm: true) == .accept); #expect(m(confirm: true, composing: true) == .accept); #expect(m(confirm: true, covered: true, composing: true) == .accept)
        // 带着 ⌘ / Shift 的回车不算确认，但也不能落到后面的输入框里（「⌘ 回车发送」时那就是发送）
        #expect(m(confirm: true, composing: true, plain: false) == .swallow); #expect(m(confirm: true, plain: false) == .pass)
        // 资料卡、大图、面板盖着：焦点还在聊天输入框时吞掉；在单行的框里（备注、搜索）放行
        #expect(m(covered: true, composing: true) == .swallow); #expect(m(covered: true, composing: true, plain: false) == .swallow)
        #expect(m(covered: true) == .pass)
    }
    @Test func 演示里开的写开关不带到正式站() {
        #expect(SettingsLogic.dropsDemoWrites(demo: false, markedInDemo: true))
        // 在正式站自己打开的留着；还在演示数据里也不动
        #expect(!SettingsLogic.dropsDemoWrites(demo: false, markedInDemo: false))
        #expect(!SettingsLogic.dropsDemoWrites(demo: true, markedInDemo: true))
    }
}

@MainActor @Suite(.serialized) struct 命令和菜单栏图标 {
    /// 和截图检查一样的运行方式：一定是演示数据，设置和本机状态只放内存，不碰用户自己的
    private func make() -> AppModel {
        setenv("AVE_CHAT_DO", "wait:0", 1); setenv("AVE_CHAT_LIVE", "0", 1)
        let app = AppModel()
        #expect(app.demo); #expect(app.probing)
        return app
    }
    private func ready() async -> AppModel {
        let app = make()
        await app.store.start()
        #expect(app.store.phase == .ready)
        return app
    }
    @Test func 显示类的命令() async {
        let app = await ready()
        AppCommands.run("contacts", app); #expect(app.ui.tab == .contacts)
        AppCommands.run("settings", app); #expect(app.ui.tab == .settings)
        AppCommands.run("chats", app); #expect(app.ui.tab == .chats)
        AppCommands.run("settings:privacy", app); #expect(app.ui.tab == .settings); #expect(app.ui.settingsPage == "privacy")
        AppCommands.run("settings:乱写", app); #expect(app.ui.settingsPage == "general")
        AppCommands.run("shortcuts", app); #expect(app.ui.sheet == .shortcuts)
        AppCommands.run("about", app); #expect(app.ui.sheet == .about)
    }
    @Test func 群资料和群内搜索() async {
        let app = await ready()
        #expect(app.store.selected != nil)
        app.ui.tab = .settings
        AppCommands.run("info", app); #expect(app.ui.tab == .chats); #expect(app.ui.info == app.store.selected && app.ui.pages.count == 1)
        AppCommands.run("info", app); #expect(app.ui.info == nil && app.ui.pages.isEmpty && app.ui.tab == .chats)
        #expect(app.ui.chatSearch == nil)
        AppCommands.run("find", app); #expect(app.ui.chatSearch == "")
        app.ui.chatSearch = "规则"
        AppCommands.run("find", app); #expect(app.ui.chatSearch == "规则")
    }
    @Test func Esc命令按层收() async {
        let app = await ready()
        app.ui.profile = "demo-2001"; app.ui.toggle(3); app.ui.chatSearch = "x"
        AppCommands.run("escape", app); #expect(app.ui.profile == nil); #expect(app.ui.selecting)
        AppCommands.run("escape", app); #expect(!app.ui.selecting); #expect(app.ui.selection.isEmpty); #expect(app.ui.chatSearch == "x")
        AppCommands.run("escape", app); #expect(app.ui.chatSearch == nil)
        AppCommands.run("escape", app)
    }
    @Test func 外观和紧凑列表不登录也能切() {
        let app = make()
        #expect(app.store.phase != .ready)
        let before = (app.settings.appearance, app.settings.compactList)
        AppCommands.run("appearance:dark", app); #expect(app.settings.appearance == "dark")
        AppCommands.run("appearance-next", app); #expect(app.settings.appearance == "auto")
        AppCommands.run("compact", app); #expect(app.settings.compactList == !before.1)
        // 没登录时别的命令不动界面
        AppCommands.run("settings", app); #expect(app.ui.tab == .chats)
    }
    @Test func 一键已读() async {
        let app = await ready()
        #expect(app.store.unreadGroups > 0)
        AppCommands.run("readall", app)
        for _ in 0..<50 where app.store.unreadGroups > 0 { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(app.store.unreadGroups == 0)
    }
    @Test func 菜单栏图标上的数字和菜单() {
        typealias C = StatusModel.Chat
        let chats = (1...8).map { C(id: "g\($0)", name: "示例群 \($0)", unread: $0 % 2 == 0 ? 0 : $0) }
        let m = SettingsLogic.statusModel(chats, limit: 3)
        #expect(m.title == "4"); #expect(m.chats.map(\.id) == ["g1", "g3", "g5"]); #expect(m.more == 1)
        #expect(SettingsLogic.statusModel([]).title == "")
        #expect(SettingsLogic.badgeText(120) == "99+")
        let e = StatusItemController.entries(m, ready: true)
        #expect(e.first == .open); #expect(e.last == .quit)
        #expect(e.contains(.chat(C(id: "g3", name: "示例群 3", unread: 3))))
        #expect(e.contains(.note("另有 1 个会话有未读")))
        #expect(StatusItemController.entries(StatusModel(), ready: true).contains(.note("没有未读消息")))
        #expect(StatusItemController.entries(StatusModel(), ready: false).contains(.note("还没有登录")))
    }
    @Test func 启动时换回上次的会话() {
        let g = ["a", "b", "c"]
        #expect(SettingsLogic.restoreTarget(enabled: true, last: "b", selected: "a", groups: g) == "b")
        #expect(SettingsLogic.restoreTarget(enabled: false, last: "b", selected: "a", groups: g) == nil)
        #expect(SettingsLogic.restoreTarget(enabled: true, last: "a", selected: "a", groups: g) == nil)
        #expect(SettingsLogic.restoreTarget(enabled: true, last: "退掉的群", selected: "a", groups: g) == nil)
        #expect(SettingsLogic.restoreTarget(enabled: true, last: nil, selected: "a", groups: g) == nil)
    }
    @Test func 确认框点了才做() {
        var done = 0
        Confirm.ask("示例", "示例说明", ok: "好") { done += 1 }
        #expect(ConfirmCenter.shared.current?.title == "示例")
        ConfirmCenter.shared.cancel(); #expect(done == 0); #expect(ConfirmCenter.shared.current == nil)
        Confirm.ask("示例", "示例说明", ok: "好") { done += 1 }
        ConfirmCenter.shared.accept(); #expect(done == 1); #expect(ConfirmCenter.shared.current == nil)
        ConfirmCenter.shared.accept(); #expect(done == 1)
    }
    @Test func 允许发送要先确认() {
        let app = make()
        defer { ConfirmCenter.shared.cancel() }
        #expect(!app.settings.allowSend)
        SettingsActions.allowSend(app)
        #expect(!app.settings.allowSend)
        ConfirmCenter.shared.accept()
        #expect(app.settings.allowSend)
        // 是在演示数据里打开的：记一笔，下次启动直接连正式站时靠它关掉
        #expect(app.settings.extra[SettingsActions.demoWriteKey] == "1")
        // 还在演示数据里：启动时的检查不动它
        SettingsActions.dropDemoWrites(app); #expect(app.settings.allowSend)
    }
    @Test func 同步已读也要先确认() {
        let app = make()
        defer { ConfirmCenter.shared.cancel() }
        #expect(!app.settings.allowRead)
        SettingsActions.allowRead(app)
        #expect(!app.settings.allowRead); #expect(ConfirmCenter.shared.current?.detail.contains("未读数") == true)
        ConfirmCenter.shared.cancel(); #expect(!app.settings.allowRead)
        SettingsActions.allowRead(app); ConfirmCenter.shared.accept()
        #expect(app.settings.allowRead); #expect(app.settings.extra[SettingsActions.demoWriteKey] == "1")
    }
    @Test func 退出登录后界面回到刚进来的样子() async {
        let app = await ready()
        defer { ConfirmCenter.shared.cancel() }
        app.ui.tab = .contacts; app.ui.contact = "demo-2031"; app.ui.chatSearch = "收到"; app.ui.toggle(3)
        SettingsActions.signOut(app); ConfirmCenter.shared.accept()
        for _ in 0..<50 where app.store.phase == .ready || app.ui.tab != .chats { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(app.store.phase != .ready)
        #expect(app.ui.tab == .chats); #expect(app.ui.contact == nil); #expect(app.ui.chatSearch == nil); #expect(!app.ui.selecting)
    }
}

/// 玻璃按钮用的是系统自己的，四周的边距是减出来的：和老系统上的一样高，宽窄差不到一个字，换了系统版面不挪
@MainActor @Suite(.serialized) struct 统一的按钮 {
    private func size<V: View>(_ v: V, old: Bool) -> CGSize {
        let was = GlassLook.off; GlassLook.off = old; defer { GlassLook.off = was }
        let h = NSHostingView(rootView: v); h.layoutSubtreeIfNeeded(); return h.fittingSize
    }
    @Test func 新老系统一样大() {
        for height in [26.0, 28, 30, 32, 36, 42] {
            for kind in [PushButton.Kind.main, .plain, .danger, .remove] {
                let b = PushButton(title: "清空", kind: kind, height: height) {}
                let new = size(b, old: false), old = size(b, old: true), inside = size(b.environment(\.flatButtons, true), old: false)
                #expect(abs(old.height - height) < 0.6 && abs(new.height - height) < 0.6 && abs(inside.height - height) < 0.6, "\(kind) \(height)：\(new) \(old) \(inside)")
                #expect(abs(new.width - old.width) <= 6, "\(kind) \(height)：\(new) \(old)")
            }
        }
    }
    @Test func 群资料的几栏放得进最小的窗口() {
        // 窗口最小 920 时的内容区；胶囊居中，吸顶时左边不能碰到返回钮（14 + 36，再留 12）
        let room = 920 - AppShell.railWidth - AppShell.listWidth - 1
        for old in [false, true] { #expect(size(InfoTabs(options: GroupInfoPage.tabs, now: "members") { _ in }, old: old).width < room - 2 * (14 + 36 + 12)) }
    }
}
