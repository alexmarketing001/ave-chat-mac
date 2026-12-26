import AppKit
import SwiftUI
import Testing
@testable import ChatCore
@testable import AveChatUI

private typealias L = ChatListLogic
private func chat(_ id: String, at: Int, direct: Bool = false) -> ChatGroup {
    var o: [String: Any] = ["group_id": id, "name": id, "member_count": 3, "last_message_at": at]
    if direct { o["type"] = "direct" }
    return ChatGroup(try! JSONValue(data: JSONSerialization.data(withJSONObject: o)), me: "me")
}

@MainActor @Suite struct 盖在内容区上的几页 {
    @Test func 左下角按钮开了再点就收() {
        let ui = UIState()
        ui.toggleFolders(); #expect(ui.pages == [.folders] && ui.foldersOpen && ui.tab == .chats)
        ui.toggleFolders(); #expect(ui.pages.isEmpty)
        // 停在编辑页上再点：两层一起收
        ui.openFolders("a"); #expect(ui.pages == [.folders, .folder("a")])
        ui.toggleFolders(); #expect(ui.pages.isEmpty)
    }
    @Test func 同一页不会叠出两层() {
        let ui = UIState()
        ui.openFolders("a"); ui.openFolders("b"); #expect(ui.pages == [.folders, .folder("b")])
        ui.openFolders(); #expect(ui.pages == [.folders]); ui.openFolders(); #expect(ui.pages == [.folders])
        ui.back(); ui.back(); ui.back(); #expect(ui.pages.isEmpty, "退过头了也没事")
    }
    @Test func 和资料页互相盖() {
        let ui = UIState()
        ui.profile = "u1"; #expect(ui.pages == [.person("u1")] && ui.profile == "u1")
        // 换一个人还是一层
        ui.profile = "u2"; #expect(ui.pages == [.person("u2")])
        // 看着资料点左下角：盖上去；收起来又回到资料
        ui.toggleFolders(); #expect(ui.pages == [.person("u2"), .folders] && ui.profile == nil)
        ui.toggleFolders(); #expect(ui.pages == [.person("u2")])
        // 盖着分组页时从搜索结果点人：资料盖在它上面，退回来还是分组页
        ui.closePages(); ui.openFolders(); ui.profile = "u3"; #expect(ui.pages == [.folders, .person("u3")])
        ui.profile = nil; #expect(ui.pages == [.folders]); ui.profile = nil; #expect(ui.pages == [.folders], "关资料不碰分组页")
        // 被资料盖住时点左下角：先露出分组页，不是悄悄关掉
        ui.profile = "u3"; ui.toggleFolders(); #expect(ui.pages == [.folders])
    }
    @Test func 换标签页都收起来() {
        let ui = UIState()
        ui.openFolders("a"); ui.tab = .settings; #expect(ui.pages.isEmpty)
        // 换过去的同时打开：留得住
        ui.tab = .chats; ui.apply("settings", "folders"); #expect(ui.tab == .settings && ui.pages == [.folders] && ui.settingsPage == "general")
        ui.tab = .settings; #expect(ui.pages == [.folders], "没换就不收")
        // 点设置里别的一项：收起来，停在那一项
        ui.openSettings("privacy"); #expect(ui.pages.isEmpty && ui.settingsPage == "privacy")
        ui.openSettings("folders"); #expect(ui.pages == [.folders] && ui.settingsPage == "privacy", "退回去还是原来那一页")
        ui.reset(); #expect(ui.pages.isEmpty)
    }
    @Test func Esc一层一层退_先清搜索词() {
        let ui = UIState()
        ui.openFolders("a"); ui.folderQuery = "交易"
        ui.escape(); #expect(ui.folderQuery.isEmpty && ui.pages.count == 2)
        ui.escape(); #expect(ui.pages == [.folders]); ui.escape(); #expect(ui.pages.isEmpty); ui.escape()
    }
    @Test func 返回按自己是第几层算_连着来两下也只退一层() {
        let ui = UIState()
        // 编辑页是第二层：下面留一层
        ui.openFolders("a"); ui.keepPages(1); ui.keepPages(1); #expect(ui.pages == [.folders])
        ui.profile = "u1"; ui.keepPages(1); ui.keepPages(1); #expect(ui.pages == [.folders])
    }
    @Test func 通讯录里点当前那个人也收() {
        let ui = UIState(); ui.tab = .contacts
        ui.openContact("u1"); ui.toggleFolders(); #expect(ui.pages == [.folders])
        ui.openContact("u1"); #expect(ui.pages.isEmpty && ui.contact == "u1")
        ui.toggleFolders(); ui.openContact("saved"); #expect(ui.pages.isEmpty && ui.contact == "saved")
    }
    @Test func 面板开着时Esc不归后面的整页() {
        func win() -> NSWindow { let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false); w.isReleasedWhenClosed = false; w.alphaValue = 0; return w }
        let w = win(), sheet = win(); w.orderFrontRegardless(); defer { w.orderOut(nil) }
        #expect(!EscCatcher.elsewhere(nil) && !EscCatcher.elsewhere(w))
        w.beginSheet(sheet); #expect(EscCatcher.elsewhere(w) && EscCatcher.elsewhere(sheet)); w.endSheet(sheet); #expect(!EscCatcher.elsewhere(w))
    }
    /// 26 上「新建」「关于」这些是窗口里的一层，不是单独的窗口：焦点、按键、点击都要自己管住
    @Test func 窗口里的面板管住焦点和按键_关上还回去() async throws {
        let app = await ready(), w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.alphaValue = 0; w.orderFrontRegardless(); defer { w.orderOut(nil) }
        let page = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 700)), behind = NSTextField(frame: NSRect(x: 10, y: 10, width: 200, height: 24)), stage = SheetStage(app: app)
        w.contentView = page; stage.frame = page.bounds; page.addSubview(behind); page.addSubview(stage)
        func key(_ c: String, _ code: UInt16) -> NSEvent { NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)! }
        func at() -> NSView? { PageFocus.view(w) }
        func until(_ ok: () -> Bool) async throws { for _ in 0..<200 where !ok() { try await Task.sleep(for: .milliseconds(10)) }; #expect(ok()) }
        w.makeFirstResponder(behind); #expect(at() === behind && stage.hitTest(NSPoint(x: 20, y: 20)) == nil && !stage.key(key("a", 0)))
        // 打开：焦点进面板的搜索框，后面点不到，后面的整页也不接 Esc
        app.ui.openFolders(); app.ui.sheet = .newChat; stage.show(.newChat)
        try await until { at() != nil && at() !== behind }
        #expect(at()?.isDescendant(of: stage) == true && stage.hitTest(NSPoint(x: 20, y: 20)) != nil && EscCatcher.elsewhere(w) && stage.isAccessibilityModal())
        // 后面的东西抢焦点：拿回来
        w.makeFirstResponder(behind); try await until { at()?.isDescendant(of: stage) == true }
        // Esc 只关面板，后面的整页留着；焦点还给原来的框
        #expect(stage.key(key("\u{1b}", 53)) && app.ui.sheet == nil && app.ui.pages == [.folders])
        stage.show(nil); #expect(at() === behind && stage.hitTest(NSPoint(x: 20, y: 20)) == nil && !EscCatcher.elsewhere(w))
        // 没有输入框的面板：字母、回车都不落到后面
        app.ui.sheet = .about; stage.show(.about); try await until { at() !== behind }
        #expect(stage.key(key("a", 0)) && stage.key(key("\r", 36)) && behind.stringValue.isEmpty)
        // 焦点停在面板的按钮上（系统开了键盘导航）：空格照样归按钮，回车不落到后面
        #expect(w.makeFirstResponder(stage.subviews.first) && !stage.key(key(" ", 49)) && stage.key(key("\r", 36)) && stage.key(key("\r", 76)))
        app.ui.sheet = nil; stage.show(nil); #expect(at() === behind)
        // 框里原来有字：关上以后光标、选中的几个字还在原处，不是全选（全选的话接着打字就盖掉了）
        behind.stringValue = "交易讨论"
        for r in [NSRange(location: 4, length: 0), NSRange(location: 1, length: 2)] {
            w.makeFirstResponder(behind); (w.firstResponder as? NSTextView)?.setSelectedRange(r)
            app.ui.sheet = .about; stage.show(.about); try await until { at() !== behind }
            app.ui.sheet = nil; stage.show(nil); #expect(at() === behind && (w.firstResponder as? NSTextView)?.selectedRange() == r)
        }
        stage.stop()
    }
    @Test func 名字来回转不丢() { for p in [CoverPage.person("folder:x"), .info("person:@TGS#1"), .info(""), .folders, .folder("a:b"), .person("")] { #expect(CoverPage(key: p.key) == p) } }

    private func ready() async -> AppModel {
        setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1)
        let app = AppModel(); await app.store.start(); return app
    }
    @Test func 盖着时打开会话就收起来() async throws {
        let app = await ready(), ui = app.ui, ids = app.store.groups.map(\.id)
        await app.store.open(ids[0]); ui.openFolders("a")
        // 点的就是现在这个会话，选中没变，也要收
        app.openFromList(ids[0]); #expect(ui.pages.isEmpty)
        ui.openFolders(); app.activate(.chat(ids[1])); #expect(ui.pages.isEmpty)
        for _ in 0..<100 where app.store.selected != ids[1] { try await Task.sleep(for: .milliseconds(10)) }
        #expect(app.store.selected == ids[1])
        ui.openFolders(); app.activate(.person("demo-2001")); #expect(ui.pages == [.folders, .person("demo-2001")])
        app.activate(.message(chat: ids[1], seq: 1)); #expect(ui.pages.isEmpty)
        // 盖着的时候上下键不换后面的会话
        #expect(ChatListKeys.quiet(app)); ui.openFolders(); #expect(!ChatListKeys.quiet(app))
        // 要用到聊天区的命令先把它露出来
        for c in ["write", "find"] { ui.openFolders("a"); AppCommands.run(c, app); #expect(ui.pages.isEmpty, "\(c)") }
        // 群资料自己也是一页：换成它，不叠在分组页上
        ui.openFolders("a"); AppCommands.run("info", app); #expect(ui.pages == [.info(ids[1])]); ui.closePages()
        ui.openFolders("a"); AppCommands.run("escape", app); #expect(ui.pages == [.folders]); AppCommands.run("escape", app); #expect(ui.pages.isEmpty)
        AppCommands.run("settings:folders", app); #expect(ui.tab == .settings && ui.pages == [.folders])
    }
    @Test func 新建和删除分组() async {
        let app = await ready(), ui = app.ui, id = app.store.groups[0].id
        FolderActions.create(app, chats: [id])
        guard let f = app.local.data.folders.first else { Issue.record("没建出来"); return }
        #expect(f.name == "新分组" && f.chats == [id] && ui.pages == [.folders, .folder(f.id)])
        #expect(ui.newFolder == f.id, "带着会话建的（右键那条路）也算刚建的：编辑页要选中名字")
        ui.folder = f.id
        FolderActions.askRemove(f, app); #expect(ConfirmCenter.shared.current != nil && app.local.data.folders.count == 1, "先问一句")
        ConfirmCenter.shared.accept(); #expect(app.local.data.folders.isEmpty && ui.pages == [.folders] && ui.folder == "all")
    }
    @Test func 分组栏放哪和标签开关() {
        setenv("AVE_CHAT_DO", "", 1); let app = AppModel(), set = app.settings
        #expect(!set.foldersOnTop && !set.folderTags && AppShell.rail(app) == AppShell.railWidth)
        set.foldersOnTop = true; #expect(AppShell.rail(app) == 0); set.foldersOnTop = false; #expect(AppShell.rail(app) == AppShell.railWidth)
        // 存得住
        let name = "ave-folder-test-\(UUID().uuidString)", d = UserDefaults(suiteName: name)!; defer { d.removePersistentDomain(forName: name) }
        let a = AppSettings(d); a.foldersOnTop = true; a.folderTags = true
        let b = AppSettings(d); #expect(b.foldersOnTop && b.folderTags)
    }
}

@Suite struct 未读分组和排序 {
    private let groups = [chat("a", at: 100), chat("b", at: 400), chat("c", at: 300), chat("d", at: 200, direct: true)]

    @Test func 未读分组按有没有新消息算() {
        var x = L.Input(unread: ["b": 3, "d": 1]); x.data.unreadMarks = ["a"]; x.data.archivedChats = ["d"]; x.data.mutedChats = ["a", "b"]
        let f = L.addUnread(&x.data.folders)!
        #expect(f.name == "未读" && f.kind == .unread && f.chats.isEmpty)
        #expect(L.arrange(groups, folder: f.id, x).map(\.id) == ["b", "a"], "手动标的算，归档的不算")
        #expect(L.badge(groups, folder: f.id, x) == (2, true)); #expect(L.count(f, groups, x) == 2)
        x.unread = [:]; x.data.unreadMarks = []; #expect(L.arrange(groups, folder: f.id, x).isEmpty && L.badge(groups, folder: f.id, x).count == 0)
        // 只加一个；删了又能加
        #expect(L.addUnread(&x.data.folders) == nil && x.data.folders.count == 1)
        L.remove(f.id, &x.data.folders); #expect(L.addUnread(&x.data.folders) != nil)
        // 不能手动往里塞会话，也不出标签
        L.toggle("a", in: x.data.folders[0].id, &x.data.folders); #expect(x.data.folders[0].chats.isEmpty && L.tags(x.data.folders).isEmpty)
    }
    @Test func 会话数和标签() {
        let l: [LocalData.Folder] = [.init(id: "1", name: "重点", chats: ["a", "b", "退掉的群"]), .init(id: "2", name: " ", chats: ["b"]), .init(id: "3", name: "未读", kind: .unread)]
        #expect(L.count(l[0], groups, .init()) == 2)
        #expect(L.tags(l)["b"] == ["重点", "未命名"] && L.tags(l)["a"] == ["重点"] && L.tags(l)["c"] == nil)
    }
    @Test func 拖到第几个() {
        #expect(L.slot(1, moved: 0, row: 46, count: 4) == 1 && L.slot(1, moved: 24, row: 46, count: 4) == 2 && L.slot(1, moved: 22, row: 46, count: 4) == 1)
        #expect(L.slot(1, moved: 900, row: 46, count: 4) == 3 && L.slot(1, moved: -900, row: 46, count: 4) == 0)
        // 从第 0 个拖到第 2 个：中间两个往上让，其余不动；反过来往下让
        #expect((0..<4).map { L.gap($0, from: 0, to: 2) } == [0, -1, -1, 0]); #expect((0..<4).map { L.gap($0, from: 3, to: 1) } == [0, 1, 1, 0]); #expect((0..<4).allSatisfy { L.gap($0, from: 2, to: 2) == 0 })
        var l: [LocalData.Folder] = ["a", "b", "c", "d"].map { .init(id: $0, name: $0) }
        L.place("a", at: 2, &l); #expect(l.map(\.id) == ["b", "c", "a", "d"]); L.place("d", at: 0, &l); #expect(l.map(\.id) == ["d", "b", "c", "a"])
        L.place("d", at: 9, &l); L.place("没有", at: 0, &l); #expect(l.map(\.id) == ["d", "b", "c", "a"])
        L.move("d", by: 1, &l); L.move("a", by: 1, &l); #expect(l.map(\.id) == ["b", "d", "c", "a"], "读屏的上移 / 下移，到头不动")
    }
    @Test func 编辑页里来了新消息不挪位置() {
        // a、d 在分组里：排前面；其余按最新消息
        let order = L.editOrder(groups, pinned: [], first: ["a", "d"]); #expect(order == ["d", "a", "b", "c"])
        // c 来了新消息，会话列表里它到最上面了；编辑页里还在原来那一行。新出现的接在末尾，退掉的拿走
        let now = [chat("a", at: 100), chat("c", at: 900), chat("z", at: 999), chat("y", at: 1), chat("d", at: 200, direct: true)]
        #expect(L.sort(now, pinned: []).first?.id == "z"); #expect(L.keep(order, now).map(\.id) == ["d", "a", "c", "y", "z"])
    }
    @Test func 名字框里留的和存下来的一样长() {
        for s in ["一二三四五六七八九十甲乙丙丁", "  一二三四五六七八九十甲乙丙丁", "重点", "", "   ", "重点 "] { #expect(L.tidyName(L.clipName(s)) == L.tidyName(s) && L.clipName(L.clipName(s)) == L.clipName(s), "\(s)") }
        #expect(L.clipName("一二三四五六七八九十甲乙丙丁") == "一二三四五六七八九十甲乙" && L.clipName("重点 ") == "重点 ", "正在打的空格不去动它")
    }
    @Test func 图标都有名字() { for i in L.folderIcons { #expect(L.iconName(i) != i && NSImage(systemSymbolName: i, accessibilityDescription: nil) != nil, "\(i)") } }
}

@MainActor @Suite struct 叠两层的滑动 {
    private final class Plain: NSView {}
    private func make() -> (SlideView, NSWindow) {
        func slide(_ v: NSView) -> SlideView { SlideView(below: v) { key in let p = Plain(); p.identifier = .init(key); return slide(p) } }
        let s = slide(Plain()), w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 500), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView!.wantsLayer = true; s.frame = w.contentView!.bounds; s.autoresizingMask = [.width, .height]; w.contentView!.addSubview(s)
        return (s, w)
    }
    private func moving(_ s: SlideView) -> Int { s.subviews.filter { $0.layer?.animation(forKey: SlideView.key) != nil }.count }
    /// 这一点上收点击的是哪一页
    private func hit(_ s: SlideView, _ w: NSWindow) -> String { w.contentView!.hitTest(NSPoint(x: 400, y: 250)).map { ($0 as? Plain)?.identifier?.rawValue ?? ($0 is SlideView ? "谁也不收" : "聊天") } ?? "-" }
    private func inner(_ s: SlideView) -> SlideView? { s.page as? SlideView }
    private func until(_ done: () -> Bool) async throws { for _ in 0..<120 where !done() { try await Task.sleep(for: .milliseconds(20)) }; #expect(done()) }

    @Test func 一层一层进_一层一层退() async throws {
        Motion.forced = false; let (s, w) = make()
        s.follow(stack: ["分组"]); try await until { s.page != nil && s.spring == nil && s.cover == 1 }; #expect(hit(s, w) == "分组" && s.top === s)
        let page = try #require(inner(s)); #expect(page.depth == 1)
        s.follow(stack: ["分组", "编辑"]); try await until { page.spring != nil }
        #expect(moving(page) == 4 && moving(s) == 0 && s.page === page, "只有上面那层在动，分组页没重建"); #expect(s.top === page && hit(s, w) == "编辑")
        try await until { page.spring == nil }; #expect(page.cover == 1)
        s.follow(stack: ["分组"]); #expect(hit(s, w) == "分组", "一退就点得到分组页")
        try await until { page.page == nil }; #expect(s.cover == 1 && s.top === s)
        s.follow(stack: []); #expect(hit(s, w) == "聊天"); try await until { s.page == nil }; #expect(moving(s) == 0)
    }
    @Test func 两层一起收只滑一次() async throws {
        Motion.forced = false; let (s, w) = make()
        // 直接打开到编辑页：里面那层不用再滑一遍
        s.follow(stack: ["分组", "编辑"]); try await until { s.cover == 1 && s.spring == nil }
        let page = try #require(inner(s)); #expect(page.cover == 1 && page.spring == nil && hit(s, w) == "编辑")
        s.follow(stack: []); try await until { s.spring != nil }
        #expect(page.cover == 1 && moving(page) == 0 && hit(s, w) == "聊天", "编辑页跟着外面那层一起走")
        try await until { s.page == nil }
    }
    @Test func 乱点一通最后停在该停的地方() async throws {
        Motion.forced = false; let (s, w) = make()
        let steps: [[String]] = [["分组"], ["分组", "编辑"], [], ["分组"], ["分组", "资料"], ["分组"], [], ["资料"], ["资料", "分组"], ["资料", "分组", "编辑"], [], ["分组", "编辑"]]
        for (i, p) in steps.enumerated() { s.follow(stack: p); if i % 2 == 1 { try await Task.sleep(for: .milliseconds([15, 60, 120][i % 3])) } }
        try await until { s.spring == nil && s.cover == 1 && (inner(s)?.cover ?? 0) == 1 && inner(s)?.spring == nil }
        #expect(hit(s, w) == "编辑" && s.target == "分组" && s.subviews.count == 4 && inner(s)?.subviews.count == 4, "没有叠出多余的层")
        s.follow(stack: []); s.follow(stack: ["分组"]); s.follow(stack: [])
        try await until { s.page == nil && s.spring == nil }; #expect(moving(s) == 0 && hit(s, w) == "聊天" && s.subviews.count == 3)
    }
    @Test func 减弱动态效果时直接到位() {
        Motion.forced = true; defer { Motion.forced = false }; let (s, w) = make()
        s.follow(stack: ["分组"]); #expect(hit(s, w) == "分组"); s.follow(stack: ["分组", "编辑"]); #expect(hit(s, w) == "编辑" && inner(s)?.cover == 1)
        s.follow(stack: ["分组"]); #expect(hit(s, w) == "分组"); s.follow(stack: []); #expect(hit(s, w) == "聊天" && s.page == nil)
    }
    @Test func 触控板拖的是最上面那层() async throws {
        Motion.forced = false; let (s, _) = make(); s.follow(stack: ["分组", "编辑"], animated: false)
        let page = s.top; #expect(page !== s && page.depth == 1)
        page.grab(); page.drag(600); #expect(abs(page.cover - 0.25) < 1e-6 && s.cover == 1)
        // 拖着的时候这一页在别处被关了：后面的拖动、松手都不算数
        s.follow(stack: ["分组"]); let at = page.cover; page.drag(10); #expect(page.cover <= at + 0.01 && !page.letGo(700, speed: 900, cancelled: false))
        let ui = UIState(); ui.openFolders("a"); ui.keepPages(1); #expect(ui.pages == [.folders]); ui.keepPages(0); #expect(ui.pages.isEmpty)
    }
    @Test func 盖住的那层改大小要等停下来() async throws {
        Motion.forced = false; let (s, _) = make(), below = s.subviews[0]; s.follow(stack: ["分组"], animated: false)
        for w in stride(from: 800, through: 860, by: 10) { s.setFrameSize(NSSize(width: w, height: 500)) }
        #expect(below.frame.width == 800 && s.page?.frame.width == 860, "看得见的马上跟，盖住的先不动")
        try await until { below.frame.width == 860 }
        // 还没跟上就要露出来：先跟上再滑
        s.setFrameSize(NSSize(width: 700, height: 500)); s.follow(stack: []); #expect(below.frame.width == 700)
    }
}

@MainActor @Suite struct 分组栏换位置 {
    /// 排好以后：内容区从 317 开始（分组栏收到左边外面），列表上沿 132，标签在它上面 40 点里
    private func step(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, dx: CGFloat = 72, lift: CGFloat = -40) -> RailSlide.Step? {
        RailSlide.step(CGRect(x: x, y: y, width: w, height: h), edge: 317, list: 132, dx: dx, lift: lift, whole: 1180)
    }
    @Test func 每一块从原来的地方挪过来() {
        #expect(step(0, 0, 1180, 780) == nil, "铺满窗口的底不动")
        #expect(step(317, 0, 863, 780) == .init(x: 36), "内容区居中的东西只差一半")
        #expect(step(-72, 0, 72, 780) == .init(x: 72) && step(0, 0, 316, 780) == .init(x: 72) && step(316, 0, 1, 780) == .init(x: 72) && step(12, 52, 292, 32) == .init(x: 72))
        #expect(step(0, 132, 316, 648) == .init(x: 72, y: -40), "列表还要跟着往下让"); #expect(step(0, 92, 276, 36) == .init(x: 72, fade: true) && step(53, 718, 210, 50) == .init(x: 72))
        // 通讯录、设置页没有那排标签：只左右挪
        #expect(step(0, 132, 316, 648, lift: 0) == .init(x: 72) && step(0, 92, 276, 36, lift: 0) == .init(x: 72)); #expect(step(100, 300, 600, 300) == nil, "跨在两边的（面板、提示条）不动")
    }
    @Test func 量不出来就直接到位() {
        setenv("AVE_CHAT_DO", "", 1); let app = AppModel(); var ran = 0
        RailSlide.run(in: nil) { ran += 1 }; #expect(ran == 1)
        FolderActions.place(true, app, still: true); #expect(app.settings.foldersOnTop); FolderActions.place(true, app, still: true); FolderActions.place(false, app, still: true); #expect(!app.settings.foldersOnTop)
    }
}

@MainActor @Suite struct 分组页画得出来 {
    /// 按这个宽度排一遍：回排出来多大
    private func labels(_ v: some View, _ app: AppModel, _ size: NSSize = NSSize(width: 800, height: 1000)) async throws -> NSSize {
        let h = NSHostingView(rootView: v.environment(app).environment(\.imageLoader, app.loader).frame(width: size.width))
        h.layoutSubtreeIfNeeded(); return h.fittingSize
    }
    /// 按这个宽度画出来，标签占到了多宽（一个都没画是 0）
    private func inked(_ names: [String], _ width: CGFloat) -> CGFloat {
        let h = NSHostingView(rootView: FolderTagLine(names: names, on: false, spare: true).frame(width: width, height: 20, alignment: .leading)); h.sizingOptions = []
        h.frame = NSRect(x: 0, y: 0, width: width, height: 20); h.layoutSubtreeIfNeeded()
        guard let r = h.bitmapImageRepForCachingDisplay(in: h.bounds) else { return -1 }
        h.cacheDisplay(in: h.bounds, to: r)
        let last = (0..<r.pixelsWide).last { x in (0..<r.pixelsHigh).contains { (r.colorAt(x: x, y: $0)?.alphaComponent ?? 0) > 0.05 } }
        return last.map { CGFloat($0 + 1) / CGFloat(r.pixelsWide) * width } ?? 0
    }
    @Test func 紧凑列表里第一个名字很长也有标签() {
        let long = ["一二三四五六七八九十甲乙", "工作"]
        for w in [230, 100, 70, 45, 36] as [CGFloat] { let x = inked(long, w); #expect(x > 20 && x <= w, "\(w)：\(x)") }
        #expect(inked(long, 20) == 0, "实在太窄才不画，不去压名字"); #expect(inked(["重点"], 45) > 20)
    }
    @Test func 会话行开了标签不变高() async throws {
        setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1); let app = AppModel(); await app.store.start()
        let g = app.store.groups[0], many = ["重点", "一二三四五六七八九十甲乙", "合作方", "海外", "活动"]
        for compact in [false, true] {
            app.settings.compactList = compact
            let plain = try await labels(ChatListRow(group: g, unread: 3, mention: true, on: false, draft: ""), app, NSSize(width: 304, height: 0))
            let tagged = try await labels(ChatListRow(group: g, unread: 3, mention: true, on: false, draft: "", tags: many), app, NSSize(width: 304, height: 0))
            #expect(plain.height == tagged.height && plain.height == (compact ? 60 : 76))
        }
    }
    @Test func 分组页和编辑页都排得出来() async throws {
        setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1); let app = AppModel(); await app.store.start()
        app.local.data.folders = [.init(id: "a", name: "重点", chats: [app.store.groups[0].id]), .init(id: "u", name: "未读", icon: "envelope", kind: .unread)]
        app.settings.foldersOnTop = true
        // 上面那排标签是固定高的一条，分组再多也只横着滚，不把列表往下挤
        let one = try await labels(FolderTabs(), app, NSSize(width: 316, height: 0)).height
        app.local.data.folders += (0..<12).map { .init(id: "x\($0)", name: "分组\($0)") }
        let more = try await labels(FolderTabs(), app, NSSize(width: 316, height: 0)).height; #expect(one > 30 && one == more)
        // 每多一个分组，分组页那张卡多一行
        #expect(try await labels(FolderRows(), app).height > 14 * 40)
    }
}

@MainActor @Suite(.serialized) struct 盖着时的焦点 {
    /// 真的把内容区放进窗口：聊天区在下面，页面盖在上面
    private func stage() async throws -> (AppModel, NSWindow, SlideView) {
        setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1); Motion.forced = true
        let app = AppModel(); await app.store.start(); await app.store.open(try #require(app.store.groups.first).id)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 760), styleMask: [.titled], backing: .buffered, defer: false); w.isReleasedWhenClosed = false
        let h = NSHostingView(rootView: SlideStage().environment(app).environment(\.imageLoader, app.loader).frame(width: 1000, height: 760)); h.sizingOptions = []; w.contentView = h
        w.alphaValue = 0; w.ignoresMouseEvents = true; w.orderFrontRegardless()
        try await until { all(h, SlideView.self).count == 1 && !all(h, ComposerTextView.self).isEmpty }
        return (app, w, try #require(all(h, SlideView.self).first))
    }
    private func all<T: NSView>(_ v: NSView, _ t: T.Type) -> [T] { (v as? T).map { [$0] } ?? v.subviews.flatMap { all($0, t) } }
    private func until(_ done: () -> Bool) async throws { for _ in 0..<150 where !done() { try await Task.sleep(for: .milliseconds(20)) }; #expect(done()) }
    /// 焦点在哪个框里（单行框打字时，焦点其实在它借来的编辑器上）
    private func box(_ w: NSWindow) -> NSView? { let r = w.firstResponder; if let t = r as? NSTextView, t.isFieldEditor { return t.delegate as? NSView }; return r as? NSView }

    @Test func 名字框里按Tab不会跑到盖住的输入框里() async throws {
        let (app, w, s) = try await stage(); defer { w.orderOut(nil); Motion.forced = false }
        app.local.data.folders = [.init(id: "a", name: "重点")]; app.ui.openFolders("a")
        try await until { s.top !== s && !(s.top.page.map { all($0, NSTextField.self) } ?? []).isEmpty }
        let page = try #require(s.top.page), name = try #require(all(page, NSTextField.self).first)
        for back in [false, true] {
            #expect(w.makeFirstResponder(name)); #expect(box(w) === name)
            for i in 0..<4 {
                // 和真的按 Tab 走一样的路：先问正在打字的框，没有框就问窗口
                if let t = w.firstResponder as? NSTextView { t.doCommand(by: back ? #selector(NSResponder.insertBacktab(_:)) : #selector(NSResponder.insertTab(_:))) }
                else if back { w.selectPreviousKeyView(nil) } else { w.selectNextKeyView(nil) }
                try await Task.sleep(for: .milliseconds(30))
                let at = box(w); #expect(at == nil || at!.isDescendant(of: page), "第 \(i + 1) 下 Tab 落在了 \(String(describing: at))")
            }
        }
        // 别处硬要把焦点给下面的输入框，也留不住
        let input = try #require(all(w.contentView!, ComposerTextView.self).first)
        w.makeFirstResponder(input); try await Task.sleep(for: .milliseconds(30)); #expect(w.firstResponder !== input)
        // 正在页面外面的框里打字才算「旁边」：里面的、空的都不算
        #expect(w.makeFirstResponder(name) && !PageFocus.typingBeside(w))
        // 收起来以后照样能用
        app.ui.closePages(); try await until { s.page == nil }
        w.makeFirstResponder(input); try await Task.sleep(for: .milliseconds(60)); #expect(w.firstResponder === input)
    }
    @Test func 刚建的才选中名字() async throws {
        let (app, w, s) = try await stage(); defer { w.orderOut(nil); Motion.forced = false }
        // 右键「新建分组…」那条路：分组里已经放进了一个会话
        FolderActions.create(app, chats: [try #require(app.store.selected)])
        try await until { self.box(w).map { b in b is NSTextField && s.top !== s && b.isDescendant(of: s.top.page!) } ?? false }
        app.ui.closePages(); try await until { s.page == nil }
        // 以前建的空分组，名字也叫「新分组」：点开只是看看，不抢焦点
        app.local.data.folders = [.init(id: "old", name: "新分组 2")]; app.ui.openFolders("old")
        try await Task.sleep(for: .milliseconds(900)); #expect(!(box(w) is NSTextField))
    }
    @Test func 盖上来时焦点还在下面就拿走() async throws {
        let (app, w, _) = try await stage(); defer { w.orderOut(nil); Motion.forced = false }
        let input = try #require(all(w.contentView!, ComposerTextView.self).first); #expect(w.makeFirstResponder(input))
        app.ui.openFolders(); try await until { w.firstResponder !== input }
    }
    @Test func 在左边搜索框里打着字Esc先归它() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 300), styleMask: [.titled], backing: .buffered, defer: false); w.isReleasedWhenClosed = false
        let below = NSView(), s = SlideView(below: below) { _ in NSView() }, list = NSTextField(frame: NSRect(x: 0, y: 0, width: 100, height: 22)), inside = NSTextField(frame: NSRect(x: 0, y: 0, width: 100, height: 22))
        s.frame = NSRect(x: 200, y: 0, width: 400, height: 300); w.contentView!.addSubview(s); w.contentView!.addSubview(list); below.addSubview(inside)
        #expect(!PageFocus.typingBeside(w))
        w.makeFirstResponder(list); #expect(!PageFocus.typingBeside(w), "空的：直接退整页")
        list.currentEditor()?.insertText("老周"); #expect(PageFocus.typingBeside(w)); w.makeFirstResponder(inside); inside.currentEditor()?.insertText("字"); #expect(!PageFocus.typingBeside(w), "内容区里面的不算")
        #expect(!SlideView.covers(inside) && SlideView.holds(inside) && !SlideView.holds(list)); s.follow("页", animated: false); #expect(SlideView.covers(inside) && SlideView.covers(below) && !SlideView.covers(s.page!) && !SlideView.covers(list))
    }
}

@MainActor @Suite(.serialized) struct 盖着时换宽度 {
    private func rows(_ n: Int) -> [Row] {
        (1...n).map { i in
            let text = String(repeating: "示例文字", count: 1 + i * 7 % 40)
            return .message(ChatMessage(try! JSONValue(data: Data(#"{"msg_seq":\#(i),"sender_user_id":"b","sent_at":5,"body":[{"type":"text","text":"x"}]}"#.utf8))), mine: false, joined: false, time: text, atMe: false)
        }
    }
    private func driver(_ n: Int) -> MessageTableDriver {
        let d = MessageTableDriver(); d.view = { r in if case let .message(_, _, _, t, _) = r { return AnyView(Text(t).font(.system(size: 14)).padding(8)) }; return AnyView(EmptyView()) }
        d.update(rows(n), toEnd: 0); return d
    }
    private func heights(_ d: MessageTableDriver) -> [CGFloat] { (0..<d.rows.count).map { d.table.rect(ofRow: $0).height } }
    private func stage(_ n: Int) -> (SlideView, MessageTableDriver, NSWindow) {
        let d = driver(n), below = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 500)); d.scroll.frame = below.bounds; d.scroll.autoresizingMask = [.width, .height]; below.addSubview(d.scroll)
        let s = SlideView(below: below) { _ in NSView() }, w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 500), styleMask: [.borderless], backing: .buffered, defer: false); w.isReleasedWhenClosed = false
        s.frame = NSRect(x: 0, y: 0, width: 600, height: 500); w.contentView!.addSubview(s); w.contentView!.layoutSubtreeIfNeeded(); return (s, d, w)
    }
    private func until(_ done: () -> Bool) async throws { for _ in 0..<300 where !done() { try await Task.sleep(for: .milliseconds(10)) }; #expect(done()) }

    @Test func 分批补量_量完和一次量的一样_正看着的不动() async throws {
        Motion.forced = false
        // 直接按新宽度量一遍当标准答案
        let (_, right, w0) = stage(200); right.scroll.superview!.setFrameSize(NSSize(width: 420, height: 500)); right.scroll.layoutSubtreeIfNeeded(); let want = heights(right); _ = w0
        for bottom in [false, true] {
            let (s, d, w) = stage(200), old = heights(d); #expect(old != want)
            func y(_ i: Int) -> CGFloat { d.table.rect(ofRow: i).minY - d.scroll.contentView.bounds.minY }
            if !bottom { d.scroll.contentView.scroll(to: NSPoint(x: 0, y: d.table.rect(ofRow: 90).minY + 7)) }
            s.follow("页", animated: false); let before = y(90)
            s.setFrameSize(NSSize(width: 420, height: 500)); #expect(heights(d) == old, "盖着：先不动")
            try await until { d.batches > 0 && !d.catchingUp }; #expect(d.batches > 2, "分了好几批，不是一口气量完"); #expect(heights(d) == want)
            if bottom { #expect(d.atBottom && abs(d.table.rect(ofRow: 199).maxY + MessageTableDriver.foot - d.scroll.contentView.bounds.maxY) < 1) } else { #expect(abs(y(90) - before) < 1) }
            #expect(s.easing == 0); _ = w
        }
    }
    @Test func 量到一半就露出来_看得见的马上是对的() async throws {
        Motion.forced = false
        let (_, right, w0) = stage(400), wide = heights(right); right.scroll.superview!.setFrameSize(NSSize(width: 420, height: 500)); right.scroll.layoutSubtreeIfNeeded(); _ = w0
        // 行多，露着时是等宽度停下来才量的
        try await until { heights(right) != wide }
        let (s, d, w) = stage(400); s.follow("页", animated: false); s.setFrameSize(NSSize(width: 420, height: 500))
        // 还没轮到它跟就返回：跟上的那一下先把看得见的量好，别的照样分批
        s.follow(stack: []); try await until { d.scroll.contentView.bounds.width == 420 }
        for i in 390..<400 { #expect(d.table.rect(ofRow: i).height == right.table.rect(ofRow: i).height) }
        try await until { !d.catchingUp }; for i in stride(from: 0, to: 400, by: 13) { #expect(d.table.rect(ofRow: i).height == right.table.rect(ofRow: i).height) }
        #expect(d.atBottom && s.easing == 0, "停在 \(d.scroll.contentView.bounds.minY)，底是 \(d.lowest)，表高 \(d.table.frame.height)"); _ = w
    }
}
