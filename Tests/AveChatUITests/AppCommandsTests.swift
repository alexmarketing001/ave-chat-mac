import AppKit
import SwiftUI
import Testing
import ChatCore
@testable import AveChatUI

@MainActor @Suite struct 命令现在能不能做 {
    private let page = ["search", "write", "prev", "next", "refresh", "readall", "info", "find", "chats", "contacts", "settings", "settings:privacy", "escape", "banner-demo"]
    private let free = ["appearance-next", "appearance:auto", "appearance:light", "appearance:dark", "compact", "window", "hide-window", "debug-menus"]

    @Test func 没登录时只剩不依赖页面的() {
        for c in free + ["about", "shortcuts"] { #expect(AppCommands.allowed(c, ready: false, sheet: nil), "\(c)") }
        for c in page + ["logout", "logout-ask"] { #expect(!AppCommands.allowed(c, ready: false, sheet: nil), "\(c)") }
    }
    @Test func 登录后没有面板时都能做() {
        for c in free + page + ["about", "shortcuts", "logout", "logout-ask"] { #expect(AppCommands.allowed(c, ready: true, sheet: nil), "\(c)") }
    }
    @Test func 面板开着时不在它后面换页换会话() {
        for sheet in [SheetKind.newChat, .shortcuts, .about, .forward(chat: "g", seqs: [1]), .reactions(chat: "g", seq: 1)] {
            for c in page { #expect(!AppCommands.allowed(c, ready: true, sheet: sheet), "\(c)") }
            for c in free + ["logout", "logout-ask"] { #expect(AppCommands.allowed(c, ready: true, sheet: sheet), "\(c)") }
        }
    }
    @Test func 确认框问着的时候先答完() {
        for c in page + ["about", "shortcuts", "logout", "logout-ask"] { #expect(!AppCommands.allowed(c, ready: true, sheet: nil, asking: true), "\(c)") }
        for c in free { #expect(AppCommands.allowed(c, ready: true, sheet: nil, asking: true), "\(c)") }
    }
    @Test func 关于和快捷键一览不顶掉别的面板() {
        for c in ["about", "shortcuts"] {
            #expect(AppCommands.allowed(c, ready: true, sheet: .about)); #expect(AppCommands.allowed(c, ready: true, sheet: .shortcuts))
            #expect(!AppCommands.allowed(c, ready: true, sheet: .newChat)); #expect(!AppCommands.allowed(c, ready: true, sheet: .forward(chat: "g", seqs: [1])))
        }
    }
}

/// 和截图检查一样的运行方式：一定是演示数据，设置和本机状态只放内存，不碰用户自己的
@MainActor @Suite(.serialized) struct 命令和跳转 {
    private func make() -> AppModel {
        setenv("AVE_CHAT_DO", "wait:0", 1); setenv("AVE_CHAT_LIVE", "0", 1)
        let app = AppModel()
        #expect(app.demo); #expect(app.probing)
        return app
    }
    private func ready() async -> AppModel {
        let app = make()
        await app.store.start(); app.store.stop()
        #expect(app.store.phase == .ready)
        return app
    }
    /// 跳转是另起的任务：等到条件成立（最多几秒）
    private func until(_ seconds: Double = 4, _ ok: () -> Bool) async {
        for _ in 0..<Int(seconds * 50) where !ok() { try? await Task.sleep(for: .milliseconds(20)) }
    }
    private func plain(_ app: AppModel, _ chat: String) -> [ChatMessage] { (app.store.conversations[chat]?.messages ?? []).filter { !$0.recalled && !$0.isTip && !$0.hidden } }

    @Test func 调试版里真实截图的开关不起作用() {
        // AVE_CHAT_REAL 只在正式版里认：调试版和测试永远用演示数据，不碰正式站
        setenv("AVE_CHAT_REAL", "1", 1); defer { unsetenv("AVE_CHAT_REAL") }
        let app = AppModel()
        #expect(app.demo && !app.realShots && app.probing)
    }
    @Test func 没登录也能看关于和快捷键一览() {
        let app = make()
        #expect(app.store.phase != .ready)
        AppCommands.run("about", app); #expect(app.ui.sheet == .about)
        AppCommands.run("shortcuts", app); #expect(app.ui.sheet == .shortcuts)
        // 退出登录、换页这些还是不动
        AppCommands.run("logout", app); AppCommands.run("contacts", app)
        #expect(app.ui.tab == .chats); #expect(app.ui.sheet == .shortcuts)
    }
    @Test func 面板开着时命令不动后面的页面() async {
        let app = await ready()
        let before = app.store.selected
        app.ui.sheet = .newChat
        for c in ["contacts", "settings", "info", "find", "next", "prev", "search", "write", "about", "shortcuts"] { AppCommands.run(c, app) }
        #expect(app.ui.tab == .chats); #expect(app.ui.info == nil && app.ui.pages.isEmpty); #expect(app.ui.chatSearch == nil); #expect(app.ui.sheet == .newChat)
        #expect(app.ui.searchTick == 0); #expect(app.ui.focusTick == 0)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(app.store.selected == before)
        // 外观这类不依赖页面的照常
        let compact = app.settings.compactList
        AppCommands.run("compact", app); #expect(app.settings.compactList == !compact)
    }
    @Test func 两条退出登录的命令都先问而且先收起面板() async {
        let app = await ready()
        for c in ["logout", "logout-ask"] {
            app.ui.sheet = .shortcuts
            AppCommands.run(c, app)
            #expect(app.ui.sheet == nil, "\(c)"); #expect(ConfirmCenter.shared.current?.title == "退出登录？", "\(c)")
            // 确认框问着的时候，命令不在它后面换页、也不弹面板把它挡住
            AppCommands.run("contacts", app); AppCommands.run("about", app)
            #expect(app.ui.tab == .chats, "\(c)"); #expect(app.ui.sheet == nil, "\(c)")
            ConfirmCenter.shared.cancel()
            // 没点确认就还登录着
            #expect(app.store.phase == .ready, "\(c)")
        }
    }
    @Test func 一键已读也去掉手动标的未读() async throws {
        let app = await ready()
        let g = try #require(app.store.groups.last)
        app.local.data.unreadMarks = [g.id]
        AppCommands.run("readall", app)
        #expect(app.local.data.unreadMarks.isEmpty)
        await until { app.store.unreadGroups == 0 }
        #expect(app.store.unreadGroups == 0)
        // 右上角的按钮跟着变淡，但还能点：点了告诉人没有未读
        #expect(!app.hasUnreadToClear)
        app.ui.toast = nil; app.markAllReadFromList(); #expect(app.ui.toast == "没有未读的会话")
        app.local.data.unreadMarks = [g.id]; #expect(app.hasUnreadToClear)
    }
    @Test func 一打开就停在全部() async {
        let app = await ready()
        #expect(app.ui.folder == "all" && app.listFolder == "all")
        // 停在已经没有的分组上：列表、标题、分组栏都当成「全部」
        app.ui.folder = "unread"; #expect(app.listFolder == "all" && app.listedChats.count == app.store.visibleGroups.count)
        // 换账号、换数据源也回到「全部」
        app.ui.folder = "mentions"; app.ui.reset(); #expect(app.ui.folder == "all")
    }
    @Test func 一键已读在菜单和快捷键里一个叫法() {
        #expect(CommandCatalog.spec("readall").title == "一键已读")
        #expect(!CommandCatalog.all.contains { $0.title.contains("全部标为已读") })
    }

    @Test func 换数据源时页面外面的零碎状态也清掉() throws {
        // 整段不让出主线程：环境变量、几个共用的状态改完就还原，不影响同时在跑的别的测试
        let app = make()
        let list = ChatListState.shared, menu = MenuCenter.shared, panel = RowPanelState.shared
        let keep = (list.query, list.cursor, list.expanded, menu.undo, menu.pinIndex, menu.pinList, panel.stack)
        defer {
            list.query = keep.0; list.cursor = keep.1; list.expanded = keep.2; menu.undo = keep.3; menu.pinIndex = keep.4; menu.pinList = keep.5
            panel.close(); for (i, p) in keep.6.enumerated() { if i == 0 { panel.open(p) } else { panel.push(p) } }
            unsetenv("AVE_CHAT_BASE")
        }
        // 「正式」那一边指到本机一个不会去连的地址：只建不启动，不联网、不碰钥匙串
        setenv("AVE_CHAT_BASE", "http://127.0.0.1:9", 1)
        app.settings.allowSend = true; app.settings.allowRead = true
        app.ui.tab = .contacts; app.ui.contact = "demo-2001"; app.ui.chatSearch = "收到"; app.ui.toggle(3); app.ui.sheet = .newChat; app.ui.openInfo("g", "files"); app.ui.infoQuery = "老周"
        list.query = "示例"; menu.noteHidden("g", [1]); menu.pinIndex = ["g": 2]; menu.pinList = "g"; panel.open(.repeats([], chat: "g"))
        app.switchMode(demo: false)
        #expect(!app.demo)
        #expect(app.ui.tab == .chats); #expect(app.ui.contact == nil); #expect(app.ui.chatSearch == nil); #expect(!app.ui.selecting); #expect(app.ui.sheet == nil); #expect(app.ui.pages.isEmpty && app.ui.infoTab == "members" && app.ui.infoQuery.isEmpty)
        #expect(list.query.isEmpty); #expect(menu.undo == nil); #expect(menu.pinIndex.isEmpty); #expect(menu.pinList == nil); #expect(panel.stack.isEmpty)
        // 连正式站一律从只读开始
        #expect(!app.settings.allowSend); #expect(!app.settings.allowRead)
        app.store.stop()
    }
    @Test func 地址写错时回演示数据并说一句() {
        defer { unsetenv("AVE_CHAT_BASE") }
        // 漏了 http://：以前会悄悄落到正式站
        setenv("AVE_CHAT_BASE", "localhost:8787", 1)
        let app = make()
        #expect(app.demo); #expect(app.ui.toast?.contains("AVE_CHAT_BASE") == true)
        // 写对了、或者没写：不提示
        setenv("AVE_CHAT_BASE", "http://127.0.0.1:9", 1)
        #expect(make().ui.toast == nil)
        unsetenv("AVE_CHAT_BASE")
        #expect(make().ui.toast == nil)
    }

    @Test func 本机删除的不跳只提示() async throws {
        let app = await ready()
        let chat = try #require(app.store.selected), m = try #require(plain(app, chat).last)
        app.local.hide(chat, [m.seq]); app.ui.toast = nil
        app.jump(to: m.seq, in: chat)
        // 这一步不用等：没有去取、没有换会话
        #expect(app.ui.toast?.contains("本机删除") == true); #expect(app.ui.jump == nil)
        try? await Task.sleep(for: .milliseconds(150))
        #expect(app.ui.jump == nil)
    }
    @Test func 撤回的不跳只提示() async throws {
        let app = await ready()
        var found: (String, Int)?
        for g in app.store.groups where found == nil {
            await app.store.open(g.id)
            if let m = app.store.conversations[g.id]?.messages.first(where: { $0.recalled }) { found = (g.id, m.seq) }
        }
        let (chat, seq) = try #require(found, "演示数据里应该有撤回的消息")
        app.ui.toast = nil
        app.jump(to: seq, in: chat)
        await until { app.ui.toast != nil }
        #expect(app.ui.toast == "这条消息已被撤回"); #expect(app.ui.jump == nil)
    }
    @Test func 折叠起来的跳到还画着的那一条() async throws {
        let app = await ready()
        var found: (String, Int, Int)?
        for g in app.store.groups where found == nil {
            await app.store.open(g.id)
            let c = app.store.conversations[g.id] ?? Conversation()
            var last = 0
            for r in Timeline().rows(c.messages, outgoing: c.outgoing, me: app.store.me, unread: nil) {
                if case let .message(m, _, _, _, _) = r { last = m.seq } else if case let .folded(_, ms, _) = r, last > 0, let f = ms.last, found == nil { found = (g.id, f.seq, last) }
            }
        }
        let (chat, folded, drawn) = try #require(found, "演示数据里应该有刷屏折叠")
        #expect(folded != drawn)
        app.jump(to: folded, in: chat)
        await until { app.ui.jump != nil }
        #expect(app.ui.jump?.chat == chat); #expect(app.ui.jump?.seq == drawn)
    }
    @Test func 跳到别的群先退出多选和群内搜索() async throws {
        let app = await ready()
        let a = try #require(app.store.selected), b = try #require(app.store.groups.first { $0.id != a }?.id)
        await app.store.open(b)
        let inB = try #require(plain(app, b).last?.seq)
        await app.store.open(a)
        let inA = try #require(plain(app, a).last?.seq)
        // 同一个群里跳（搜索条自己的上一条 / 下一条、引用、置顶）：搜索和多选都留着
        app.ui.chatSearch = "收到"; app.ui.toggle(inA)
        app.jump(to: inA, in: a)
        await until { app.ui.jump != nil }
        #expect(app.ui.jump?.seq == inA); #expect(app.ui.chatSearch == "收到"); #expect(app.ui.selection == [inA])
        // 跳到别的群：都清掉
        app.jump(to: inB, in: b)
        await until { app.ui.jump?.chat == b }
        #expect(app.store.selected == b); #expect(app.ui.jump?.seq == inB)
        #expect(app.ui.chatSearch == nil); #expect(!app.ui.selecting); #expect(app.ui.selection.isEmpty)
    }
    @Test func 跳转的号码一直往上加用完会清() async throws {
        let app = await ready()
        let chat = try #require(app.store.selected), ms = plain(app, chat)
        let m = try #require(ms.last)
        app.jump(to: m.seq, in: chat)
        await until { app.ui.jump != nil }
        let first = try #require(app.ui.jump?.tick)
        // 中途被清掉（换页、别处清）以后再跳：号码不能重，否则消息列表当成同一次、不动
        app.ui.jump = nil
        app.jump(to: m.seq, in: chat)
        await until { app.ui.jump != nil }
        #expect((app.ui.jump?.tick ?? 0) > first)
        // 手动打开会话：没用完的跳转作废
        app.open(chat); #expect(app.ui.jump == nil)
        // 跳转是一次性的：过一会儿自己清掉，重建聊天区不会又跳回去
        app.jump(to: m.seq, in: chat)
        await until { app.ui.jump != nil }
        #expect(app.ui.jump != nil)
        await until(6) { app.ui.jump == nil }
        #expect(app.ui.jump == nil)
    }
    @Test func 太早取不到的说一句() async throws {
        let app = await ready()
        let chat = try #require(app.store.selected)
        app.ui.toast = nil
        app.jump(to: -5, in: chat)
        await until { app.ui.toast != nil }
        #expect(app.ui.toast == "这条消息太早了，没有取到"); #expect(app.ui.jump == nil)
    }
}

@MainActor @Suite struct 截图检查的工具 {
    private func scroll(_ frame: NSRect, content: CGFloat) -> NSScrollView {
        let s = NSScrollView(frame: frame)
        s.documentView = NSView(frame: NSRect(x: 0, y: 0, width: frame.width, height: content))
        s.tile()   // 没进窗口不会自己排：先排一次，里面那块才有大小
        return s
    }
    @Test func 找点下面能滚的最里面那个滚动区() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        let list = scroll(NSRect(x: 0, y: 0, width: 200, height: 400), content: 2000)
        let page = scroll(NSRect(x: 200, y: 0, width: 400, height: 400), content: 1200)
        let inner = scroll(NSRect(x: 0, y: 0, width: 400, height: 150), content: 900)
        // 滚动区自己是从上往下排的、里面的内容从下往上：short 贴着 page 的上边，inner 在 page 内容的最下面，两个不重叠
        let short = scroll(NSRect(x: 0, y: 0, width: 400, height: 100), content: 60)
        root.addSubview(list); root.addSubview(page)
        page.documentView?.addSubview(inner); page.addSubview(short)
        // 各找各的
        #expect(Probe.scrollArea(root, NSPoint(x: 100, y: 200)) === list)
        #expect(Probe.scrollArea(root, NSPoint(x: 400, y: 200)) === page)
        // 内容不比窗口高的（滚不动）不算：落到外面那个能滚的
        #expect(Probe.scrollArea(root, short.convert(NSPoint(x: 10, y: 10), to: nil)) === page)
        // 套着的取最里面那个
        #expect(Probe.scrollArea(root, inner.convert(NSPoint(x: 10, y: 10), to: nil)) === inner)
        // 藏起来的不算
        inner.isHidden = true
        #expect(Probe.scrollArea(root, inner.convert(NSPoint(x: 10, y: 10), to: nil)) === page)
        list.isHidden = true
        #expect(Probe.scrollArea(root, NSPoint(x: 100, y: 200)) == nil)
    }
    @Test func 截图前只把圆角到半高的连续圆角换掉() {
        func layer(_ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ curve: CALayerCornerCurve = .continuous) -> CALayer {
            let l = CALayer(); l.bounds = CGRect(x: 0, y: 0, width: w, height: h); l.cornerRadius = r; l.cornerCurve = curve; return l
        }
        let root = layer(400, 300, 0)
        let capsule = layer(200, 50, 25), circle = layer(48, 48, 24), card = layer(300, 200, 14), plain = layer(200, 50, 25, .circular), masked = layer(100, 100, 0)
        masked.mask = layer(36, 36, 18)
        for l in [capsule, card, plain, masked] { root.addSublayer(l) }
        capsule.addSublayer(circle)
        let changed = Probe.roundEnds(root)
        #expect(Set(changed.map(ObjectIdentifier.init)) == Set([capsule, circle, masked.mask!].map(ObjectIdentifier.init)))
        #expect(capsule.cornerCurve == .circular); #expect(circle.cornerCurve == .circular); #expect(masked.mask?.cornerCurve == .circular)
        // 普通圆角的卡片不动：它的连续圆角离屏也画得对
        #expect(card.cornerCurve == .continuous)
    }
}
