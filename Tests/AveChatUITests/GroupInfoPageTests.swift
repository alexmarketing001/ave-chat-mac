import AppKit
import SwiftUI
import Testing
@testable import ChatCore
@testable import AveChatUI

/// 群资料这一页：打开、返回、往上叠、什么时候该收
@MainActor @Suite struct 群资料整页 {
    @Test func 打开_叠一层_返回() {
        let ui = UIState()
        ui.openInfo("a"); #expect(ui.pages == [.info("a")] && ui.info == "a" && ui.infoTab == "members")
        ui.openInfo("a"); #expect(ui.pages == [.info("a")], "双击群名也只有一层")
        // 点成员：资料盖在上面，群资料还在下面
        ui.profile = "u1"; #expect(ui.pages == [.info("a"), .person("u1")] && ui.info == "a" && ui.profile == "u1")
        // 返回钮按自己是第几层退：连着来两下也只退一层
        ui.keepPages(1); ui.keepPages(1); #expect(ui.pages == [.info("a")]); ui.keepPages(0); #expect(ui.pages.isEmpty && ui.info == nil)
    }
    @Test func 再按一次收起_被盖住时先露出来() {
        let ui = UIState()
        ui.toggleInfo("a"); #expect(ui.pages == [.info("a")]); ui.toggleInfo("a"); #expect(ui.pages.isEmpty)
        ui.openInfo("a"); ui.profile = "u1"; ui.toggleInfo("a"); #expect(ui.pages == [.info("a")])
        // 看着群资料点左下角：分组页盖上去，收起来还是群资料
        ui.toggleFolders(); #expect(ui.pages == [.info("a"), .folders]); ui.toggleFolders(); #expect(ui.pages == [.info("a")])
        ui.toggleFolders(); ui.toggleInfo("a"); #expect(ui.pages == [.info("a")])
    }
    @Test func Esc先清搜索词再一层一层退() {
        let ui = UIState()
        ui.openInfo("a"); ui.infoQuery = "老"; ui.profile = "u1"
        ui.escape(); #expect(ui.pages == [.info("a")] && ui.infoQuery == "老", "上面那层先退，搜到一半的还在")
        ui.escape(); #expect(ui.pages == [.info("a")] && ui.infoQuery.isEmpty); ui.escape(); #expect(ui.pages.isEmpty)
    }
    @Test func 分栏和搜索词按会话清() {
        let ui = UIState()
        ui.openInfo("a"); ui.infoTab = "links"; ui.infoQuery = "老周"; ui.closePages()
        // 同一个群再打开：停在上次那一栏，搜索词不留
        ui.openInfo("a"); #expect(ui.infoTab == "links" && ui.infoQuery.isEmpty)
        // 上面叠了一页再露出来，不算重新打开
        ui.infoQuery = "老"; ui.profile = "u"; ui.openInfo("a"); #expect(ui.infoQuery == "老")
        ui.openInfo("b"); #expect(ui.pages == [.info("b")] && ui.infoTab == "members" && ui.infoQuery.isEmpty)
        ui.openInfo("b", "files"); #expect(ui.infoTab == "files")
        // 私聊没有「成员」：停在它的第一栏
        #expect(GroupInfoPage.tab("members", direct: true) == "media" && GroupInfoPage.tab("files", direct: true) == "files" && GroupInfoPage.tab("乱写", direct: false) == "members")
    }
    @Test func 换标签和重置都收掉() {
        let ui = UIState()
        ui.openInfo("a"); ui.tab = .contacts; #expect(ui.pages.isEmpty)
        ui.openInfo("a"); ui.openContact("saved"); #expect(ui.pages.isEmpty)
        ui.openInfo("a", "media"); ui.reset(); #expect(ui.pages.isEmpty && ui.infoTab == "members")
    }

    private func ready() async -> AppModel {
        setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1)
        let app = AppModel(); await app.store.start(); return app
    }
    private func until(_ done: () -> Bool) async throws { for _ in 0..<150 where !done() { try await Task.sleep(for: .milliseconds(20)) }; #expect(done()) }

    @Test func 从资料页搜索和回到消息() async throws {
        let app = await ready(), ui = app.ui, ids = app.store.groups.filter { !$0.isDirect }.map(\.id)
        await app.store.open(ids[0])
        ui.openInfo(ids[0]); app.find(in: ids[0]); #expect(ui.pages.isEmpty && ui.chatSearch == "" && ui.tab == .chats)
        // 搜到一半去看资料，再点搜索：词还在
        ui.chatSearch = "规则"; ui.openInfo(ids[0]); app.find(in: ids[0]); #expect(ui.chatSearch == "规则")
        // 从通讯录看别的群的资料：搜索要先换到那个群；⌘I 收的是正看着的这一页
        ui.tab = .contacts; ui.openInfo(ids[1]); AppCommands.run("info", app); #expect(ui.pages.isEmpty && ui.tab == .contacts)
        ui.openInfo(ids[1]); app.find(in: ids[1]); #expect(ui.pages.isEmpty && ui.tab == .chats && ui.chatSearch == "")
        try await until { app.store.selected == ids[1] }; #expect(ui.chatSearch == "")
        try await until { app.store.conversations[ids[1]]?.loaded == true }
        let seq = try #require(app.store.conversations[ids[1]]?.messages.last { !$0.recalled }?.seq)
        ui.openInfo(ids[1], "files"); app.locate(seq, in: ids[1]); #expect(ui.pages.isEmpty)
        try await until { ui.jump?.seq == seq }
    }

    // ---- 真的放进窗口 ----
    private func all<T: NSView>(_ v: NSView, _ t: T.Type) -> [T] { (v as? T).map { [$0] } ?? v.subviews.flatMap { all($0, t) } }
    private func stage(_ root: some View, _ app: AppModel) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 760), styleMask: [.titled], backing: .buffered, defer: false); w.isReleasedWhenClosed = false
        let h = NSHostingView(rootView: root.environment(app).environment(\.imageLoader, app.loader).frame(width: 1180, height: 760)); h.sizingOptions = []; w.contentView = h
        w.alphaValue = 0; w.ignoresMouseEvents = true; w.orderFrontRegardless(); return w
    }
    /// 会话列表右键「查看群资料」是一边换会话一边打开的：换过去以后那一页要留住；自己换群就收掉
    @Test func 换群收掉_右键打开的留住() async throws {
        let app = await ready(), ui = app.ui, ids = app.store.groups.map(\.id); await app.store.open(ids[0])
        // 只放内容区：会话列表滚到哪是全应用共用的一份，再摆一个出来会搅乱查列表的那几条
        let w = stage(SlideStage(), app); defer { w.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(100))
        app.open(ids[1]); ui.openInfo(ids[1]); try await until { app.store.selected == ids[1] }
        try await Task.sleep(for: .milliseconds(150)); #expect(ui.pages == [.info(ids[1])])
        await app.store.open(ids[2]); try await until { ui.pages.isEmpty }
    }
    /// 没取过成员的群：滑的时候不去取，停稳了再取。滑到一半时到的话会顿一下
    @Test func 滑到位才去取成员() async throws {
        let app = await ready(), ui = app.ui, id = try #require(app.store.groups.first { !$0.isDirect }?.id); await app.store.open(id)
        #expect(GroupInfoPage.fresh(app, id)); ui.infoTab = "files"; #expect(!GroupInfoPage.fresh(app, id), "消息已经在手里了"); ui.infoTab = "members"
        let w = stage(SlideStage(), app); defer { w.orderOut(nil) }
        let from = Date(); ui.openInfo(id); try await until { app.store.members[id]?.loaded == true }
        #expect(Date().timeIntervalSince(from) > GroupInfoPage.slide * 0.9); #expect(!GroupInfoPage.fresh(app, id))
    }
    @Test func 看完成员回来还在原来滚到的地方() async throws {
        let app = await ready(), ui = app.ui, id = try #require(app.store.groups.first { $0.memberCount > 1000 }?.id); await app.store.open(id)
        let w = stage(SlideStage(), app); defer { w.orderOut(nil) }
        ui.openInfo(id); await app.store.loadMembers(id)
        func slide() -> SlideView? { all(w.contentView!, SlideView.self).first }
        func scroll() -> NSScrollView? { (slide()?.page as? SlideView)?.subviews.first.flatMap { all($0, NSScrollView.self).first } }
        try await until { (scroll()?.documentView?.frame.height ?? 0) > 1200 && slide()?.spring == nil }
        let sv = try #require(scroll()), clip = sv.contentView
        clip.setBoundsOrigin(NSPoint(x: 0, y: 420)); sv.reflectScrolledClipView(clip); try await Task.sleep(for: .milliseconds(100))
        let at = clip.bounds.minY; #expect(at > 300)
        let page = slide()?.page, who = try #require(app.store.members[id]?.items.last?.id)
        ui.profile = who; try await until { (page as? SlideView)?.page != nil && (page as? SlideView)?.spring == nil }
        #expect(slide()?.page === page, "群资料没重建")
        ui.escape(); try await until { (page as? SlideView)?.page == nil }
        #expect(slide()?.page === page && scroll() === sv && abs(clip.bounds.minY - at) < 1 && ui.pages == [.info(id)])
        // 几千人的群也只排看得见的那一屏：头像没有一口气全建出来
        #expect((app.store.members[id]?.items.count ?? 0) < 500, "没滚到底就不该一直往下取")
    }
}
