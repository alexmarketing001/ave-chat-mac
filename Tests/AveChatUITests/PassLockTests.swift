import AppKit
import SwiftUI
import Testing
@testable import ChatCore
@testable import AveChatUI

// 密码锁。密码只放内存、指纹是假的：不碰钥匙串，不弹系统窗口。数据全是编的

@MainActor private func ready() async -> AppModel { setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1); let app = AppModel(); await app.store.start(); return app }
private func key(_ code: UInt16, _ s: String = "", _ m: NSEvent.ModifierFlags = [], at: TimeInterval = 1, again: Bool = false) -> NSEvent {
    NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: m, timestamp: at, windowNumber: 0, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: again, keyCode: code)!
}
/// 界面上读得到的字
@MainActor private func words(_ v: NSView) -> String {
    var out: [String] = []
    func walk(_ e: Any?, _ depth: Int) {
        guard depth < 60, let e = e as? NSAccessibilityProtocol else { return }
        out += [e.accessibilityLabel(), e.accessibilityValue() as? String, e.accessibilityTitle()].compactMap { $0 }
        e.accessibilityChildren()?.forEach { walk($0, depth + 1) }
    }
    walk(v, 0); return out.joined(separator: "\n")
}

@MainActor @Suite(.serialized) struct 密码锁 {
    private final class Clock { var t = Date(timeIntervalSince1970: 1_000_000), idle = 0.0 }
    private func made(_ word: String? = "1234abcd", _ s: AppSettings? = nil, finger: FingerReader = .none) -> (PassLock, MemoryPassVault, Clock) {
        let v = MemoryPassVault(word.flatMap { PassSeal($0, rounds: 1000) }), l = PassLock(vault: v, settings: s ?? AppSettings(nil), finger: finger, rounds: 1000), c = Clock()
        l.now = { c.t }; l.idle = { c.idle }; return (l, v, c)
    }

    @Test func 默认不开_设了才锁得上() async {
        let (l, v, _) = made(nil)
        #expect(!l.on && !l.locked); l.lock(); #expect(!l.locked, "没设密码锁不上")
        #expect(await l.put("1234abcd")); #expect(l.on && !l.locked && v.exists)
        l.lock(); #expect(l.locked)
        await l.unlock("不对"); #expect(l.locked && l.shakes == 1 && l.note == "密码不对"); l.hush(); #expect(l.note.isEmpty)
        await l.unlock("1234abcd"); #expect(!l.locked && l.note.isEmpty)
    }
    @Test func 锁上先写好再通知() async {
        final class Box: @unchecked Sendable { var on = false }
        let (l, _, _) = made(), got = Box(); await l.unlock("1234abcd")
        withObservationTracking { _ = l.locked } onChange: { MainActor.assumeIsolated { got.on = l.locked } }
        l.lock(); #expect(got.on, "通知到的那一刻就读得到「锁了」")
    }
    @Test func 重新打开应用先锁着() { let (l, _, _) = made(); #expect(l.on && l.locked) }
    @Test func 新密码行不行() {
        #expect(PassLock.flaw("123", again: "123") != nil && PassLock.flaw("1234", again: "12345") != nil && PassLock.flaw("1234", again: "1234") == nil)
    }
    @Test func 错五次等三十秒_退出重开也绕不过去() async {
        let s = AppSettings(nil), (l, v, c) = made("1234abcd", s)
        for i in 1...4 { await l.unlock("x\(i)"); #expect(l.wait() == 0) }
        #expect(l.note.contains("再错 1 次"))
        await l.unlock("x5"); #expect(l.wait() == 30 && l.note.isEmpty)
        await l.unlock("1234abcd"); #expect(l.locked, "等的时候对的也不收")
        let again = PassLock(vault: v, settings: s, rounds: 1000); again.now = { c.t }; #expect(again.wait() == 30)
        c.t += 29.5; #expect(l.wait() == 1); c.t += 1; #expect(l.wait() == 0)
        await l.unlock("错"); #expect(l.wait() == 0 && l.note == "密码不对", "等完了重新数")
        await l.unlock("1234abcd"); #expect(!l.locked && s.extra[PassLock.wrongKey] == nil && s.extra[PassLock.untilKey] == nil)
        // 电脑的钟往回拨过：最多也只等 30 秒
        l.lock(); s.extra[PassLock.untilKey] = "\(c.t.timeIntervalSince1970 + 9999)"; #expect(l.wait() == 30)
    }
    @Test func 钥匙串读不出来时不放行也不算错() async {
        struct Broken: PassVault { var exists: Bool { true }; func load() -> PassSeal? { nil }; func save(_ s: PassSeal) -> Bool { false }; func clear() -> Bool { false } }
        let s = AppSettings(nil), l = PassLock(vault: Broken(), settings: s, rounds: 1000)
        await l.unlock("随便什么"); #expect(l.locked && l.note.contains("钥匙串") && s.extra[PassLock.wrongKey] == nil)
        #expect(await !l.put("1234")); #expect(!l.remove() && l.on && l.locked, "没删掉就还锁着")
    }
    @Test func 离开够久才锁() async {
        let (l, _, c) = made(); await l.unlock("1234abcd")
        #expect(l.after == 300, "默认 5 分钟")
        c.idle = 299; l.tick(); #expect(!l.locked); c.idle = 300; l.tick(); #expect(l.locked)
        await l.unlock("1234abcd"); c.idle = 0
        // 切到别的应用：从切走那一刻算，不看键盘鼠标；回来时先看够不够久
        l.left(); c.t += 200; l.came(); #expect(!l.locked && l.away == nil)
        l.left(); c.t += 301; l.came(); #expect(l.locked)
        await l.unlock("1234abcd"); l.after = 60; l.left(); c.t += 61; l.tick(); #expect(l.locked)
        await l.unlock("1234abcd"); l.after = 0; c.idle = 1e6; l.left(); c.t += 1e6; l.came(); #expect(!l.locked, "选了不自动")
        #expect(PassLock.spans.map(\.id) == [60, 300, 3600, 18000, 0])
    }
    @Test func 不开的时候什么都不听() async {
        let (l, _, _) = made(nil); l.listens = true; defer { l.unwatch() }
        l.watch(); #expect(!l.watching && !l.planned)
        #expect(await l.put("1234abcd")); #expect(l.watching && l.planned)
        l.after = 0; #expect(!l.planned, "不自动锁就不排定时器"); l.after = 300; #expect(l.planned)
        l.lock(); #expect(!l.planned, "锁着时也不用排"); await l.unlock("1234abcd"); #expect(l.planned)
        #expect(l.remove()); #expect(!l.watching && !l.planned && !l.on)
    }
    @Test func 指纹() async {
        final class Box { var asked = 0, says = true }
        let b = Box(), (l, _, _) = made(finger: FingerReader(ready: { true }, ask: { b.asked += 1; return b.says }))
        await l.press(); #expect(l.locked && b.asked == 0, "没打开这个开关：不问")
        l.touch = true; await l.press(); #expect(b.asked == 0, "还没看过这台电脑有没有指纹"); l.look()
        b.says = false; await l.press(auto: true); await l.press(auto: true); #expect(b.asked == 1 && l.locked, "取消过就不再自己问")
        b.says = true; await l.press(); #expect(b.asked == 2 && !l.locked, "自己点的照样问")
        await l.press(); #expect(b.asked == 2, "没锁着不问")
        l.lock(); await l.press(auto: true); #expect(b.asked == 3 && !l.locked, "下一次锁上又能问一回")
        #expect(l.remove() && !l.touch)
    }
}

@MainActor @Suite(.serialized) struct 锁着的时候 {
    private func locked() async -> AppModel {
        let app = await ready(); #expect(await app.lock.put("1234abcd")); return app
    }

    @Test func 停已读_收掉小层() async throws {
        let app = await locked(), id = try #require(app.store.groups.dropFirst().first?.id)
        app.store.viewing = true
        ChatPeek.shared.open(id, app); app.ui.menu = nil; app.ui.toast = "刚收到一句"; QuickSwitcher.shared.press(back: false, Array(app.store.groups.prefix(3)))
        Confirm.ask("要不要", "", ok: "好") {}; app.ui.sheet = .passcode(.change)
        app.lock.lock()
        #expect(!app.store.viewing && ChatPeek.shared.chat == nil && !QuickSwitcher.shared.open && ConfirmCenter.shared.current == nil && app.ui.toast == nil && app.ui.sheet == nil)
    }
    @Test func 提示条不出也不补弹() async throws {
        let app = await locked()
        // 上锁时公用的那份要忘掉记着的
        BannerCenter.shared.preview(app); app.lock.lock(); #expect(BannerCenter.shared.current == nil); await app.lock.unlock("1234abcd")
        // 下面用自己一份：公用的那份别的测试也在用。解锁那一步清的是公用的，这里照着清一次
        let b = BannerCenter(), box = DemoBackend.sandbox(), store = ChatStore(api: ChatAPI(base: box.base, protocols: [DemoBackend.self]), vault: MemoryVault("demo"))
        await store.start(); store.stop(); defer { box.close() }
        b.check(app, store); let id = try #require(store.groups.first { $0.id != store.selected && !app.local.isMuted($0.id) }?.id)
        func come(_ s: String) async { box.host.say(s, in: id); await store.refreshGroups(); b.check(app, store) }
        app.lock.lock(); await come("锁着时来的"); #expect(b.current == nil)
        await app.lock.unlock("1234abcd"); b.forget(); b.check(app, store); #expect(b.current == nil, "打开以后从现在记起")
        await come("打开以后来的"); #expect(b.current?.chat == id)
    }
    @Test func 快捷键和命令都不做() async {
        let app = await locked(), was = app.store.selected; app.lock.lock()
        for c in ["search", "write", "next", "prev", "folder:2", "chat:3", "settings", "saved", "info", "find", "readall", "refresh", "logout-ask", "shortcuts", "about", "compact", "lock"] { #expect(!AppCommands.allowed(c, ready: true, sheet: nil, locked: true), "\(c)") }
        for c in ["window", "hide-window", "appearance:dark"] { #expect(AppCommands.allowed(c, ready: true, sheet: nil, locked: true), "\(c)") }
        AppCommands.run("chat:3", app); AppCommands.run("next", app); AppCommands.run("settings", app); #expect(app.store.selected == was && app.ui.tab == .chats)
        let m = StatusItemController.entries(StatusModel(chats: [.init(id: "g", name: "示例群", unread: 3)]), ready: true, locked: true)
        #expect(m == [.open, .line, .note("已锁定"), .line, .quit])
    }
    @Test func 按键只给密码框() {
        #expect(AppLifecycle.whileLocked(key(0, "a")) != nil)
        var done = false; Confirm.ask("忘记密码？", "", ok: "退出并清空") { done = true }
        #expect(AppLifecycle.whileLocked(key(0, "a")) == nil, "问着的时候别把字打进密码框"); #expect(AppLifecycle.whileLocked(key(53)) == nil && ConfirmCenter.shared.current == nil && !done)
        Confirm.ask("忘记密码？", "", ok: "退出并清空") { done = true }; let now = ProcessInfo.processInfo.systemUptime
        #expect(AppLifecycle.whileLocked(key(36, "\r", at: now)) == nil && AppLifecycle.whileLocked(key(36, "\r", at: now + 1, again: true)) == nil && !done, "刚弹出来就按的、按住不放的：吃掉，但不算确认")
        #expect(AppLifecycle.whileLocked(key(36, "\r", at: now + 1)) == nil); #expect(done && ConfirmCenter.shared.current == nil)
    }
    @Test func 忘了密码_退出登录并清掉本机数据() async throws {
        let app = await locked(), id = try #require(app.store.groups.first?.id)
        app.local.data.pinnedChats = [id]; app.local.data.remarks = ["demo-2001": "示例备注"]; SearchHistory.add("搜过的词", app); app.settings.extra["list.recent"] = id; app.settings.allowSend = true
        app.lock.lock(); app.forgetPass()
        #expect(app.lock.locked && ConfirmCenter.shared.current?.danger == true, "先问一次"); #expect(AppModel.forgetNote.contains("退出登录") && AppModel.forgetNote.contains("不能恢复"))
        ConfirmCenter.shared.accept(); #expect(app.lock.leaving && app.lock.locked, "没清完之前一直锁着")
        for _ in 0..<200 where app.lock.on { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(!app.lock.on && !app.lock.locked); if case .loggedOut = app.store.phase {} else { Issue.record("应该已经退出登录") }
        #expect(app.local.data == LocalData() && SearchHistory.all(app).isEmpty && app.settings.extra["list.recent"] == nil && !app.settings.allowSend && app.store.groups.isEmpty)
    }
    @Test func 快捷键没有撞() {
        #expect(CommandCatalog.spec("lock").keys == ["⌃", "⌘", "L"])
        #expect(CommandCatalog.shortcutGroups(sendWithEnter: true).flatMap(\.lines).contains { $0.title == "锁上" })
    }
    @Test func 没设密码时按锁会带到设置() async {
        let app = await ready(); AppCommands.run("lock", app)
        #expect(!app.lock.locked && app.ui.tab == .settings && app.ui.settingsPage == "privacy")
    }
}
