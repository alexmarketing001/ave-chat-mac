import AppKit
import SwiftUI
import Testing
@testable import ChatCore
@testable import AveChatUI

// 快捷键、Esc 往回退、再点一次「聊天」、⌃Tab 切换器。数据全是编的

@MainActor private func ready() async -> AppModel {
    setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1)
    let app = AppModel(); await app.store.start(); return app
}
private func key(_ code: UInt16, _ s: String = "", _ m: NSEvent.ModifierFlags = [], _ t: NSEvent.EventType = .keyDown) -> NSEvent {
    NSEvent.keyEvent(with: t, location: .zero, modifierFlags: m, timestamp: 1, windowNumber: 0, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code)!
}

@MainActor @Suite(.serialized) struct 列表的快捷键 {
    @Test func 数字键和换会话认得出来() {
        #expect(AppChords.command(18, "1", .command) == "folder:1" && AppChords.command(25, "9", .command) == "folder:9")
        #expect(AppChords.command(23, "5", [.command, .option]) == "chat:5" && AppChords.command(22, "§", [.command, .option]) == "chat:6", "按着 ⌥ 时出来的字不是数字，看键码")
        #expect(AppChords.command(126, "", .option) == "prev" && AppChords.command(125, "", .option) == "next")
        #expect(AppChords.command(3, "F", [.command, .shift]) == "search")
        // 这些归别人：⌃⌘1（聊天）、⌘F（群内搜索）、单按数字、⌘⌥↑（菜单）、⌘0（菜单）
        for (c, s, m) in [(18, "1", [.command, .control]), (3, "f", .command), (18, "1", []), (126, "", [.command, .option]), (29, "0", .command), (126, "", .command)] as [(UInt16, String, NSEvent.ModifierFlags)] { #expect(AppChords.command(c, s, m) == nil, "\(c)") }
        // 方向键自带的标记不算修饰键
        #expect(AppChords.command(126, "", [.option, .numericPad, .function]) == "prev")
    }
    @Test func 一览里写着新的键() {
        #expect(CommandCatalog.spec("chats").keys == ["⌃", "⌘", "1"] && CommandCatalog.spec("contacts").keys == ["⌃", "⌘", "2"])
        #expect(CommandCatalog.spec("saved").keys == ["⌘", "0"] && CommandCatalog.spec("back").keys == ["⌘", "["] && CommandCatalog.spec("attach").keys == ["⌘", "O"])
        let all: [ShortcutLine] = CommandCatalog.shortcutGroups(sendWithEnter: true).flatMap { (g: ShortcutGroup) in g.lines }
        func combos(_ t: String) -> [[String]] { all.first { $0.title == t }?.combos ?? [] }
        #expect(combos("搜索") == [["⌘", "K"], ["⇧", "⌘", "F"]])
        #expect(combos("上一个会话").contains(["⌥", "↑"]))
        #expect(combos("切换分组") == [["⌘", "1–9"]])
        #expect(CommandCatalog.shortcutGroups(sendWithEnter: true).last { $0.name == "触控板" }?.lines.map(\.title) == ["返回", "回复", "置顶、归档一个会话", "已读、标为未读"])
        #expect(Set(all.map(\.title)).count == all.count, "名字重了的话一览里会少一行")
    }
    @Test func 切分组打开第几个() async {
        let app = await ready(), ui = app.ui; defer { ChatListState.shared.clear() }
        app.local.data.folders = [.init(id: "f1", name: "重点", chats: [app.store.groups[2].id])]
        AppCommands.run("folder:3", app); #expect(app.listFolder == "groups")
        AppCommands.run("folder:6", app); #expect(app.listFolder == "f1", "自定义的接在固定的五个后面")
        AppCommands.run("folder:7", app); #expect(app.listFolder == "f1", "没有第七个：不动")
        // 在别的页、正在搜索时按：回到聊天页，搜索收掉，从头看起
        ui.tab = .contacts; ChatListState.shared.query = "手续费"; ChatListState.shared.offset = 300
        AppCommands.run("folder:1", app); #expect(ui.tab == .chats && app.listFolder == "all" && !ChatListState.shared.searching && ChatListState.shared.offset == 0)
        let l = app.listedChats
        AppCommands.run("chat:3", app); for _ in 0..<40 where app.store.selected != l[2].id { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(app.store.selected == l[2].id)
        // 光标在搜索框里、还没打字：列表也是被搜索页盖着的，一样要收掉
        let s = ChatListState.shared, b = s.blurTick; s.focused = true; defer { s.focused = false }
        AppCommands.run("folder:3", app); #expect(app.listFolder == "groups" && s.blurTick == b + 1); AppCommands.run("folder:3", app); #expect(s.blurTick == b + 2, "还是这个分组也收"); s.focused = false
        AppCommands.run("folder:1", app); #expect(s.blurTick == b + 2)
        ui.sheet = .newChat; AppCommands.run("folder:2", app); #expect(app.listFolder == "all", "面板开着时不在它后面换"); ui.sheet = nil
    }
    @Test func 换会话到头循环() {
        let l = ["a", "b", "c"]
        #expect(ChatListLogic.step(l, from: "c", by: 1, loops: true) == "a" && ChatListLogic.step(l, from: "a", by: -1, loops: true) == "c" && ChatListLogic.step(l, from: "a", by: 1, loops: true) == "b")
        #expect(ChatListLogic.step(["a"], from: "a", by: 1, loops: true) == nil && ChatListLogic.step(l, from: "c", by: 1) == nil, "直接按上下键的那种还是到头就停")
    }
    @Test func 返回收藏和选图() async {
        let app = await ready(), ui = app.ui
        ui.openFolders("x"); AppCommands.run("back", app); #expect(ui.pages == [.folders]); AppCommands.run("back", app); #expect(ui.pages.isEmpty); AppCommands.run("back", app); #expect(ui.pages.isEmpty)
        AppCommands.run("saved", app); #expect(ui.tab == .contacts && ui.contact == "saved")
        var got = 0; let t = NotificationCenter.default.addObserver(forName: .chatAttach, object: app, queue: nil) { _ in MainActor.assumeIsolated { got += 1 } }; defer { NotificationCenter.default.removeObserver(t) }
        AppCommands.run("attach", app); #expect(ui.tab == .chats); for _ in 0..<40 where got == 0 { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(got == 1)
    }
    @Test func Esc先清搜索再回全部() async {
        func t(typing: Bool = false, blank: Bool = false, search: Bool = false, folder: Bool = false, selecting: Bool = false, chat: Bool = false) -> EscTarget? {
            SettingsLogic.escTarget(menu: false, profile: false, viewer: false, selecting: selecting, chatSearch: chat, typing: typing, blank: blank, listSearch: search, folder: folder)
        }
        #expect(t(search: true, folder: true) == .listSearch && t(folder: true) == .folder && t() == nil)
        #expect(t(typing: true, folder: true) == nil, "正在打字：不抢")
        #expect(t(typing: true, blank: true, folder: true) == .folder, "输入框是空的：放过去")
        #expect(t(typing: true, blank: true, selecting: true) == nil && t(folder: true, selecting: true) == .selection && t(search: true, chat: true) == .chatSearch)
        let app = await ready(); defer { ChatListState.shared.clear() }
        app.ui.folder = "groups"; ChatListState.shared.query = "老周"
        AppCommands.run("escape", app); #expect(!ChatListState.shared.searching && app.listFolder == "groups"); AppCommands.run("escape", app); #expect(app.listFolder == "all")
        // 输入框边上的面板开着、焦点不在任何框里：先收面板，分组不动
        let d = ComposerMemory.draft(app.store.selected!, store: app.store)
        for p in [ComposerPanel.emoji, .attach, .quick] {
            app.ui.folder = "groups"; d.panel = p
            AppCommands.run("escape", app); #expect(d.panel == nil && app.listFolder == "groups"); AppCommands.run("escape", app); #expect(app.listFolder == "all")
        }
    }
    @Test func 再点一次聊天() async {
        let app = await ready(), s = ChatListState.shared; defer { s.clear(); s.focused = false }
        app.ui.folder = "groups"; s.query = "老周"
        app.tapChatsAgain(); #expect(!s.searching && app.listFolder == "groups", "先关搜索")
        s.focused = true; let b = s.blurTick; app.tapChatsAgain(); #expect(s.blurTick == b + 1 && app.listFolder == "groups", "还没打字也先收"); s.focused = false
        ListScroll.shared.detach(nil)   // 别的测试里的列表可能正挂着
        app.tapChatsAgain(); #expect(app.listFolder == "all", "已经在最上面：回全部"); app.tapChatsAgain(); #expect(app.listFolder == "all")
    }
    @Test func 没选会话时打字进搜索框() {
        #expect(ChatListKeys.types("n", []) && ChatListKeys.types("你", .shift) && ChatListKeys.types("å", .option))
        for s in ["\u{F700}", "\r", "\t", "\u{1b}", " ", "\u{7f}", ""] { #expect(!ChatListKeys.types(s, []), "\(s.unicodeScalars.map(\.value))") }
        #expect(!ChatListKeys.types("a", .command) && !ChatListKeys.types("a", .control))
    }
}

@MainActor @Suite(.serialized) struct 会话切换器 {
    @Test func 最近打开的去重只留二十个() {
        var l: [String] = []; for i in 1...25 { l = RecentChats.adding("c\(i)", to: l) }
        #expect(l.count == 20 && l.first == "c25"); l = RecentChats.adding("c20", to: l); #expect(l.first == "c20" && l.count == 20 && Set(l).count == 20)
    }
    @Test func 往后往前绕圈() async {
        let app = await ready(), g = Array(app.store.groups.prefix(3)), s = QuickSwitcher.shared; defer { s.close() }
        s.close(); #expect(!s.press(back: false, []) && !s.press(back: false, [g[0]]) && !s.open, "少于两个不弹")
        s.press(back: false, g); #expect(s.open && s.at == 1, "先停在上一个会话"); s.press(back: false, []); #expect(s.at == 2); s.press(back: false, []); #expect(s.at == 0); s.press(back: true, []); #expect(s.at == 2)
        #expect(s.close() == g[2].id && !s.open && s.close() == nil); s.press(back: true, g); #expect(s.at == 2, "反着来停在最后一个")
    }
    @Test func 松开Control才打开Esc不打开() async {
        let app = await ready(), g = app.store.groups, s = QuickSwitcher.shared, was = app.store.selected; defer { s.close() }
        s.close(); s.press(back: false, Array(g.prefix(4)))
        #expect(SwitcherKeys.take(key(48, "\t", .control), app) && s.at == 2); #expect(SwitcherKeys.take(key(48, "\t", [.control, .shift]), app) && s.at == 1)
        #expect(SwitcherKeys.take(key(123, "", .control), app) && s.at == 0 && SwitcherKeys.take(key(124, "", .control), app) && s.at == 1)
        #expect(SwitcherKeys.take(key(0, "a", .control), app) && s.open, "开着时别的键都不往后面传")
        #expect(SwitcherKeys.take(key(53, "\u{1b}", .control), app) && !s.open && app.store.selected == was)
        s.press(back: false, Array(g.prefix(4))); let want = g[1].id
        #expect(!SwitcherKeys.take(key(59, "", [.control], .flagsChanged), app) && s.open, "⌃ 还按着")
        _ = SwitcherKeys.take(key(59, "", [], .flagsChanged), app); #expect(!s.open)
        for _ in 0..<60 where app.store.selected != want { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(app.store.selected == want)
        #expect(!SwitcherKeys.take(key(48, "\t"), app) && !SwitcherKeys.take(key(53), app), "没开时单按 Tab、Esc 不归它")
    }
    @Test func 退出时才写进设置换数据源换一份() async {
        let app = await ready(), r = RecentChats.shared; r.adopt(app)
        let a = app.store.groups[0].id, b = app.store.groups[1].id
        r.note(a); r.note(b); #expect(app.settings.extra["list.recent.demo"] == nil && Array(r.chats(app).map(\.id).prefix(2)) == [b, a])
        r.save(app); #expect(app.settings.extra["list.recent.demo"]?.hasPrefix(b + "\n" + a) == true)
        let other = await ready(); r.adopt(other); #expect(r.ids.isEmpty); r.save(app); #expect(app.settings.extra["list.recent.demo"] != nil, "换走以后不拿新的那份去盖旧的")
    }
}
