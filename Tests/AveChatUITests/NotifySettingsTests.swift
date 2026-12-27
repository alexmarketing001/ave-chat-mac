import AppKit
import SwiftUI
import Testing
@testable import ChatCore
@testable import AveChatUI

@MainActor @Suite(.serialized) struct 通知设置 {
    private func bell(_ now: @escaping () -> Double = { 0 }) -> (NotifyBell, () -> [String]) {
        final class Log { var l: [String] = [] }
        let b = NotifyBell(), log = Log()
        b.player = { log.l.append($0) }; b.bouncer = { log.l.append("弹") }; b.clock = now
        return (b, { log.l })
    }
    @Test func 默认都不出声_同一秒只响一次() async {
        let app = await ComposerStand.ready(), set = app.settings
        var t = 100.0
        let (b, log) = bell { t }
        b.arrived(app); b.sent(app); #expect(log() == [], "刚装好：不响、不弹")
        set.extra[NotifySettings.sound] = "Glass"
        b.arrived(app); t += 0.9; b.arrived(app); #expect(log() == ["Glass"]); t += 0.2; b.arrived(app); #expect(log() == ["Glass", "Glass"])
        b.preview("Pop", app); b.preview("Ping", app); b.preview("", app); #expect(log().suffix(2) == ["Pop", "Ping"], "试听每次都响，选「无」不响")
        b.preview("Glass", app); #expect(b.trying == "Glass"); b.preview("Hero", app); #expect(b.trying == "Hero"); b.preview("", app); #expect(b.trying == nil, "图标跟着正在响的那个动")
        set.setFlag(NotifySettings.sent, true); b.sent(app); #expect(log().last == NotifySettings.sentSound)
        set.setFlag(NotifySettings.bounce, true); b.arrived(app); #expect(log().last == "弹")
        set.extra[NotifySettings.sound] = "以后没有了的"; #expect(NotifySettings.chosen(set) == "")
    }
    @Test func 用的都是系统里有的声音() {
        #expect(NotifySettings.sounds.count == 12 && Set(NotifySettings.sounds.map(\.id)).count == 12 && !NotifySettings.sounds.contains { $0.id == NotifySettings.sentSound })
        for s in NotifySettings.sounds.map(\.id) + [NotifySettings.sentSound] where !s.isEmpty { #expect(FileManager.default.fileExists(atPath: "/System/Library/Sounds/\(s).aiff") && NSSound(named: s) != nil, "\(s)") }
        // 每个都有自己的图标和一句备注，图标系统里真有
        let l = NotifySettings.sounds; #expect(Set(l.map(\.icon)).count == l.count && Set(l.map(\.name)).count == l.count && Set(l.map(\.note)).count == l.count)
        for s in l { #expect(NSImage(systemSymbolName: s.icon, accessibilityDescription: nil) != nil, "\(s.icon)"); #expect(!s.note.isEmpty && s.note.count <= 9, "\(s.note)") }
    }
    @Test func 恢复默认_免打扰和别的设置不动() async {
        let app = await ComposerStand.ready(), set = app.settings
        #expect(NotifySettings.untouched(set) && NotifySettings.summary(set) == "窗口内提示")
        set.inAppBanner = false; set.setFlag("dockBadge", false); set.extra[NotifySettings.sound] = "Pop"; set.setFlag(NotifySettings.text, false); set.setFlag("foldersOnTop", true)
        app.local.data.mutedChats = ["x"]
        #expect(!NotifySettings.untouched(set) && NotifySettings.summary(set) == "只有声音")
        NotifySettings.restore(set)
        #expect(NotifySettings.untouched(set) && NotifySettings.showsText(set) && set.foldersOnTop && app.local.data.mutedChats == ["x"])
    }
    @Test func 来了新消息_提示条关着也响_不显示内容时不露() async throws {
        let app = await ComposerStand.ready(), center = BannerCenter(), box = DemoBackend.sandbox(), keep = (NotifyBell.shared.player, NotifyBell.shared.clock)
        // 自己的一份演示数据：别的测试重置共用的那份时碰不到
        let store = ChatStore(api: ChatAPI(base: box.base, protocols: [DemoBackend.self]), vault: MemoryVault("demo"))
        await store.start(); store.stop(); defer { box.close() }
        defer { NotifyBell.shared.player = keep.0; NotifyBell.shared.clock = keep.1 }
        var rung = 0, t = 1e6
        NotifyBell.shared.player = { _ in rung += 1 }; NotifyBell.shared.clock = { t += 5; return t }
        app.settings.extra[NotifySettings.sound] = "Pop"
        center.check(app, store); #expect(rung == 0, "第一次只记下来")
        let i = try #require(store.groups.firstIndex { $0.id != store.selected && !app.local.isMuted($0.id) }), id = store.groups[i].id
        func come() async { box.host.say("机密内容", in: id); await store.refreshGroups(); center.check(app, store) }
        await come(); #expect(rung == 1 && center.current?.chat == id && center.current?.text == "机密内容" && center.current?.who.isEmpty == false)
        app.settings.setFlag(NotifySettings.text, false); await come(); #expect(rung == 2 && center.current?.who == "" && center.current?.text == "来了新消息")
        center.dismiss(); app.settings.inAppBanner = false; await come(); #expect(rung == 3 && center.current == nil)
        app.local.toggleMute(id); await come(); #expect(rung == 3, "免打扰不响")
        // 发出去以后的那一声
        app.settings.setFlag(NotifySettings.sent, true); store.afterSend = []
        await store.post("你好", to: store.selected!, quote: nil, at: [], atAll: false); #expect(rung == 4)
    }
    @Test func 免打扰名单_逐个改和全部取消() async {
        let app = await ComposerStand.ready(), g = app.store.groups.map(\.id)
        app.local.data.mutedChats = [g[3], g[1], "走了的群"]
        #expect(MutedPage.order(app) == [g[1], g[3], "走了的群"])
        app.local.toggleMute(g[1]); #expect(MutedPage.order(app) == [g[3], "走了的群"])
        MutedPage.clear(app); #expect(app.local.data.mutedChats.isEmpty)
    }
}

@MainActor @Suite(.serialized) struct 设置页切换 {
    private func all<V: NSView>(_ t: V.Type, _ v: NSView) -> [V] { (v as? V).map { [$0] } ?? v.subviews.flatMap { all(t, $0) } }
    private func until(_ v: NSView, _ ok: () -> Bool) async -> Bool { await ComposerStand.until(ok) { v.layoutSubtreeIfNeeded() } }
    @Test func 旧页淡掉后拆掉_更深一级滑进来_换页就收() async throws {
        #expect(SettingsMotion.come == 0.18 && SettingsMotion.go == 0.10 && SettingsMotion.rise == 6)
        let app = await ComposerStand.ready(); app.ui.tab = .settings; app.ui.settingsPage = "general"
        let v = NSHostingView(rootView: SettingsDetail().environment(app).environment(\.imageLoader, app.loader).frame(width: 700, height: 700))
        let w = NSWindow(contentRect: NSRect(x: -9000, y: -9000, width: 700, height: 700), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = v; defer { w.close(); SettingsDepth.shared.page = nil }
        #expect(await until(v) { all(NSScrollView.self, v).count == 1 })
        let slide = try #require(all(SlideView.self, v).first), old = try #require(all(NSScrollView.self, slide).first)
        app.ui.settingsPage = "notifications"
        #expect(await until(v) { let l = all(NSScrollView.self, slide); return l.count == 1 && l[0] !== old }, "旧页拆掉了，不留一层看不见的")
        SettingsDepth.shared.page = SettingsDepth.muted
        #expect(await until(v) { slide.target == "muted" && slide.page != nil && slide.cover == 1 && slide.spring == nil })
        app.ui.settingsPage = "privacy"
        #expect(await until(v) { SettingsDepth.shared.page == nil && slide.target == nil && slide.page == nil })
    }
}
