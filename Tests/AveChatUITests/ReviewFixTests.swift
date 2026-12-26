import AppKit
import SwiftUI
import Testing
@testable import ChatCore
@testable import AveChatUI

// 第二批复查出来的几处。数据全是编的；话筒、指纹用假的，窗口都不显示出来

@MainActor private func ready() async -> AppModel { setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1); let app = AppModel(); await app.store.start(); return app }
private func msg(_ seq: Int, _ text: String, image: Bool = false) -> ChatMessage {
    let body = image ? #"{"MsgType":"TIMImageElem","MsgContent":{"ImageInfoArray":[{"URL":"https://demo.rich.my-imcloud.com/fake/a_800x600.png","Type":1,"Width":800,"Height":600}]}},"# : ""
    return ChatMessage(try! JSONValue(data: Data(#"{"msg_seq":\#(seq),"sender_user_id":"b","sender_nickname":"甲","sent_at":1000,"body":[\#(body){"MsgType":"TIMTextElem","MsgContent":{"Text":"\#(text)"}}]}"#.utf8)))
}
/// 挂在一个不显示的窗口里
@MainActor private final class OffStage {
    let w: NSWindow, h: NSHostingView<AnyView>
    /// numbered：要用带窗口的鼠标事件时，窗口得有编号
    init(_ v: some View, _ app: AppModel, _ size: CGSize, at: NSPoint = .zero, numbered: Bool = false) {
        w = NSWindow(contentRect: NSRect(origin: at, size: size), styleMask: [.borderless], backing: .buffered, defer: !numbered); w.isReleasedWhenClosed = false
        h = NSHostingView(rootView: AnyView(v.environment(app).environment(\.imageLoader, app.loader))); h.sizingOptions = []
        w.contentView = h; w.setFrame(NSRect(origin: at, size: size), display: false); h.layoutSubtreeIfNeeded()
    }
    func settle(_ n: Int = 15) async { for _ in 0..<n { h.layoutSubtreeIfNeeded(); try? await Task.sleep(for: .milliseconds(30)) } }
    func until(_ ok: () -> Bool) async { for _ in 0..<150 where !ok() { h.layoutSubtreeIfNeeded(); try? await Task.sleep(for: .milliseconds(20)) } }
    func find<V: NSView>(_ t: V.Type) -> V? { func f(_ v: NSView) -> V? { v as? V ?? v.subviews.lazy.compactMap(f).first }; return f(h) }
    func close() { w.contentView = nil }
}

@MainActor @Suite(.serialized) struct 睡一觉再醒 {
    private final class Clock { var t = Date(timeIntervalSince1970: 1_000_000), idle = 0.0 }
    private func made() async -> (PassLock, Clock) {
        let c = Clock(), l = PassLock(vault: MemoryPassVault(), settings: AppSettings(nil), rounds: 1000); l.now = { c.t }; l.idle = { c.idle }; l.listens = true
        #expect(await l.put("2468")); return (l, c)
    }
    private func post(_ n: Notification.Name) { NSWorkspace.shared.notificationCenter.post(name: n, object: nil) }
    /// 应用一直在最前面。睡 slept 秒，醒来的那一下动了键盘鼠标
    private func nap(_ l: PassLock, _ c: Clock, rested: Double, slept: Double) { c.idle = rested; post(NSWorkspace.willSleepNotification); c.t += slept; c.idle = 1; post(NSWorkspace.didWakeNotification) }

    @Test func 在最前面睡过去_够久就锁() async {
        let (l, c) = await made(); defer { l.unwatch() }
        nap(l, c, rested: 0, slept: 3 * 3600); #expect(l.locked)
    }
    @Test func 睡之前没动的那几分钟也算() async {
        let (l, c) = await made(); defer { l.unwatch() }
        nap(l, c, rested: 200, slept: 101); #expect(l.locked)
    }
    @Test func 睡得不够久不锁_醒来动过就从头算() async {
        let (l, c) = await made(); defer { l.unwatch() }
        nap(l, c, rested: 0, slept: 200); #expect(!l.locked)
        // 醒了一直没人动：睡的那 200 秒接着算
        c.t += 99; c.idle = 100; l.tick(); #expect(!l.locked); c.t += 2; c.idle = 102; l.tick(); #expect(l.locked)
        await l.unlock("2468"); c.idle = 0
        nap(l, c, rested: 0, slept: 200); c.t += 150; c.idle = 10; l.tick(); #expect(!l.locked, "醒来以后动过，只看最后一次动到现在"); c.t += 280; c.idle = 290; l.tick(); #expect(!l.locked)
        c.t += 10; c.idle = 300; l.tick(); #expect(l.locked)
    }
    @Test func 选了不自动_睡多久都不锁() async {
        let (l, c) = await made(); defer { l.unwatch() }
        l.after = 0; nap(l, c, rested: 0, slept: 1e6); #expect(!l.locked)
    }
}

@MainActor @Suite(.serialized) struct 听写条看不见了 {
    @Test(arguments: [NSWindow.didMiniaturizeNotification, NSApplication.didHideNotification]) func 窗口收起来_话筒也关(note: Notification.Name) async {
        let app = await ready(), d = Dictation(), e = StagedDictation(); d.make = { e }
        await d.toggle("g", app) { _, _ in true }; #expect(d.state == .on)
        NotificationCenter.default.post(name: note, object: nil); #expect(d.state == .off && e.stopped == 1)
        // 停了就不再听这些通知；再开一次照样管用
        NotificationCenter.default.post(name: note, object: nil); #expect(e.stopped == 1)
        await d.toggle("g", app) { _, _ in true }; #expect(d.state == .on); NotificationCenter.default.post(name: note, object: nil); #expect(d.state == .off && e.stopped == 2)
    }
}

@MainActor @Suite struct 几样手势排队 {
    /// 扣两下、第三下看清了：要就归它，不要就全还回去
    private final class Taker: ScrollTaker {
        let wants: Bool; var got = 0, held: [NSEvent] = []; var home: NSWindow? { nil }
        init(_ w: Bool) { wants = w }
        func hear(_ e: NSEvent) -> ScrollSay { got += 1; if got < 3 { held.append(e); return .mine }; if wants { return .mine }; let l = held; held = []; return got == 3 ? .back(l) : .pass }
    }
    @Test func 前一个还回来的从头给后一个() throws {
        let e = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: 0, wheel3: 0).flatMap(NSEvent.init(cgEvent:)))
        let no = Taker(false), yes = Taker(true)
        #expect((0..<5).allSatisfy { _ in ScrollTurns.hand(e, to: [no, yes]) } && no.got == 5 && yes.got == 5, "一下都没漏")
        let first = Taker(true), later = Taker(false); #expect((0..<5).allSatisfy { _ in ScrollTurns.hand(e, to: [first, later]) } && later.got == 0)
        let a = Taker(false), b = Taker(false); #expect((0..<5).map { _ in ScrollTurns.hand(e, to: [a, b]) } == [true, true, false, false, false], "都不要：看清以后就还给窗口")
        #expect(!ScrollTurns.hand(e, to: []))
    }
}

@MainActor @Suite(.serialized) struct 看历史时转发 {
    /// 往群里摆一段很早以前的；回最新那条的编号
    private func aside(_ app: AppModel) async throws -> (chat: String, last: Int) {
        let id = try #require(app.store.groups.first?.id); await app.store.open(id)
        let last = try #require(app.store.conversations[id]?.messages.last { !$0.recalled && !$0.isTip }?.seq)
        app.store.setAside(id, MessagePage(messages: [msg(-20, "很早以前的话"), msg(-19, "跟着图的一句话", image: true)], hasMore: true)); return (id, last)
    }
    @Test func 新旧一起选_一条都不少() async throws {
        let app = await ready(), (id, last) = try await aside(app)
        func got(_ seqs: [Int]) -> [Int] { ForwardSheet.messages(id, seqs, app).map(\.seq) }
        #expect(got([last]) == [last], "没在看的那段也找得到"); #expect(got([last, -20]) == [-20, last]); #expect(got([-999]).isEmpty)
    }
    @Test func 大图上的字_回到最新以前以后都在() async throws {
        let app = await ready(), id = try #require(app.store.groups.first?.id); await app.store.open(id)
        let new = try #require(app.store.conversations[id]?.messages.last { !$0.recalled && !$0.isTip && !$0.plainText.isEmpty })
        func text(_ seq: Int) -> String { ViewerCaption.text(Viewing(thumb: nil, full: "x", title: "", from: ViewSource(chat: id, seq: seq)), app) }
        let was = text(new.seq); #expect(!was.isEmpty && new.seq > 1)
        app.store.setAside(id, MessagePage(messages: [msg(1, "跟着图的一句话", image: true)], hasMore: true))
        #expect(text(1) == "跟着图的一句话" && text(new.seq) == was)
    }
}

@MainActor @Suite(.serialized) struct 退出并清空 {
    @Test func 背景照片_转发记录_都不留() async throws {
        let app = await ready(), id = try #require(app.store.groups.first?.id)
        await WallpaperPhoto.use(try #require(ProbePictures.one), app); ForwardTargets.used([id], app)
        let style = app.settings.wallpaper; #expect(WallpaperPhoto.shared.image(style) != nil && app.settings.extra[ForwardTargets.recentKey] != nil)
        await app.eraseAll()
        #expect(app.settings.wallpaper == "pattern" && app.settings.extra[WallpaperPhoto.idKey] == nil && app.settings.extra[ForwardTargets.recentKey] == nil)
        #expect(WallpaperPhoto.shared.image(style) == nil, "内存里那张也不留")
    }
}
@MainActor private enum ProbePictures { static var one: Data? { Probe.sample(0)?.data } }

@MainActor @Suite(.serialized) struct 窄窗口里改图 {
    private func size(_ v: some View, _ room: CGSize, _ app: AppModel) -> CGSize {
        let c = NSHostingController(rootView: v.environment(app).environment(\.imageLoader, app.loader)); return c.sizeThatFits(in: room)
    }
    /// 面板四周各留 20：窗口最窄 460 × 560 时给它的是 420 × 520。里面有哪一行放不下，整块就会比给的宽
    @Test(arguments: [CGSize(width: 420, height: 520), CGSize(width: 500, height: 560), CGSize(width: 1000, height: 900)]) func 跟着窗口收(room: CGSize) async throws {
        let app = await ready(), img = try #require(Probe.sample(0)); app.ui.frame.measured(room.width + 40, rail: AppShell.railWidth)
        for v in [AnyView(PhotoCrop(image: img, done: { _ in })), AnyView(PhotoPaint(image: img, done: { _ in }))] {
            let s = size(v, room, app)
            #expect(s.width <= min(room.width, PhotoSheet.wide) + 0.5 && s.height <= room.height + 0.5, "给 \(room)，要 \(s)")
            if room.width >= PhotoSheet.wide { #expect(s.width == PhotoSheet.wide, "放得下就照原来那么宽") }
        }
    }
    @Test func 图摆多大() {
        #expect(EditorSize.room(CGSize(width: 580, height: 404)) == EditorSize.stage && EditorSize.room(CGSize(width: 420, height: 304)) == CGSize(width: 372, height: 280))
        #expect(EditorSize.fit(CGSize(width: 1200, height: 800), in: CGSize(width: 372, height: 280)) == CGSize(width: 372, height: 248)); #expect(EditorSize.fit(.zero, in: EditorSize.stage) == .zero)
        #expect(EditorSize.wide(window: 460) == 420 && EditorSize.wide(window: 1180) == 580 && EditorSize.wide(window: 0) == 580)
    }
}

// 要把主界面挂起来的，排进这个一个个跑的套件（见 ShellTests）。它在老系统的样子下还会再跑一遍
extension 会话列表回到原处 {
    @Test func 听写时盖上整页就停() async throws {
        let app = await ready(), id = try #require(app.store.groups.first?.id), other = try #require(app.store.groups.dropFirst().first?.id); await app.store.open(id)
        let s = OffStage(AppShell(), app, CGSize(width: 1180, height: 780)), d = Dictation.shared; defer { s.close(); d.stop() }
        await s.settle()
        func hear() async { let f = StagedDictation(); d.stop(); d.make = { f }; await d.toggle(id, app) { t, _ in app.store.drafts[id] = t; return true }; f.heard("自己说的", false) }
        await hear(); #expect(d.state == .on)
        app.ui.openInfo(id); await s.until { d.state == .off }; #expect(d.state == .off, "群资料盖着：话筒不能还开着"); #expect(app.store.drafts[id] == "自己说的", "已经写进去的留着")
        app.ui.closePages(); await s.settle(); await hear()
        app.ui.viewer = Viewing(thumb: nil, full: "sample", title: "示例"); await s.until { d.state == .off }; #expect(d.state == .off, "大图盖着"); app.ui.viewer = nil
        await s.settle(); await hear(); app.ui.tab = .settings; await s.until { d.state == .off }; #expect(d.state == .off, "换到别的页")
        app.ui.tab = .chats; await s.settle(); await hear(); await app.store.open(other); await s.until { d.state == .off }; #expect(d.state == .off)
        app.store.drafts[id] = ""
    }

    // ---- 单栏里左滑、右滑 ----
    /// 一次两指横滑，走应用平时收事件的那条路：谁先挂上监听谁先收到，和真的用起来一样。zero：手指刚放上去的那一下没有位移
    private func swipe(_ s: OffStage, _ at: NSPoint, _ step: Double, zero: Bool) {
        func e(_ dx: Double, _ phase: Int64) -> NSEvent {
            let c = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: 0, wheel3: 0)!
            c.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1); c.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            c.setDoubleValueField(.scrollWheelEventPointDeltaAxis2, value: dx); c.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: dx)
            // 没有窗口的事件给的是屏幕坐标
            let p = s.w.convertPoint(toScreen: at); c.location = CGPoint(x: p.x, y: NSScreen.screens[0].frame.maxY - p.y); return NSEvent(cgEvent: c)!
        }
        let app = NSApplication.shared
        app.sendEvent(e(zero ? 0 : step, 1)); for _ in 0..<25 { app.sendEvent(e(step, 2)) }; app.sendEvent(e(0, 4))
    }
    @Test func 单栏里左滑回复_右滑返回_谁先挂上都成() async throws {
        Motion.forced = true; defer { Motion.forced = false }
        let app = await ready(), ids = app.store.groups.prefix(2).map(\.id); try #require(ids.count == 2)
        // 放到很远的地方：别的测试的窗口都在原点，同一个位置上的会一起收到
        let s = OffStage(AppShell(), app, CGSize(width: 700, height: 720), at: NSPoint(x: -6000, y: -6000)); defer { s.close() }
        await s.settle(5); #expect(app.ui.frame.single)
        /// 正看得见的一条能回复的消息，在窗口里的位置
        func spot() throws -> NSPoint {
            let t = try #require(MenuAnchor.table(in: s.w)), d = try #require(t.dataSource as? MessageTableDriver), see = d.scroll.contentView.bounds
            let i = try #require(d.rows.indices.last { SwipeReply.target(d.rows[$0]) != nil && see.insetBy(dx: 0, dy: 90).contains(CGPoint(x: see.midX, y: t.rect(ofRow: $0).midY)) })
            let r = t.rect(ofRow: i); return t.convert(NSPoint(x: r.midX, y: r.midY), to: nil)
        }
        // 刚打开；换过一个会话（消息列表后挂上）；开关过一次群资料
        for way in ["刚打开", "换过会话", "开关过资料"] {
            for zero in [false, true] {
                for left in [true, false] {
                    app.ui.toList(); await s.until { app.store.selected == nil }; app.open(ids[0]); await s.until { MenuAnchor.table(in: s.w) != nil && app.store.selected == ids[0] }; await s.settle(8)
                    if way == "换过会话" { app.open(ids[1]); await s.until { app.store.selected == ids[1] }; await s.settle(8) }
                    if way == "开关过资料" { app.ui.openInfo(ids[0]); await s.settle(8); app.ui.closePages(); await s.settle(8) }
                    let id = try #require(app.store.selected), at = try spot(); app.store.quotes[id] = nil
                    swipe(s, at, left ? -15 : 15, zero: zero)
                    #expect((app.store.quotes[id] != nil) == left, "\(way) 首个位移为零=\(zero) 往左=\(left)"); #expect(app.ui.frame.detail == left, "\(way) 首个位移为零=\(zero) 往左=\(left)")
                    app.store.quotes[id] = nil
                }
            }
        }
    }

    // ---- 头像列里展开的搜索 ----
    @Test func 展开着换标签_列表收回去() async throws {
        let app = await ready(), f = app.ui.frame, state = ChatListState.shared; state.clear(); await app.store.open(try #require(app.store.groups.first?.id))
        let s = OffStage(AppShell(), app, CGSize(width: 725, height: 560)); defer { s.close(); state.clear(); state.focused = false }
        await s.settle(8); #expect(f.slim)
        for t in [Tab.contacts, .settings, .chats] {
            app.ui.tab = .chats; await s.settle(6); app.ui.searchTick += 1; await s.until { f.peeking }; #expect(f.peeking); state.query = "示例"; await s.settle(4)
            if t == .chats { app.ui.tab = .contacts; await s.settle(6) }
            app.ui.tab = t; #expect(!f.peek, "\(t)"); await s.settle(6); #expect(f.slim && !state.seeking, "\(t)：收成头像列，也不再停在搜索里")
        }
        // 人在通讯录里按 ⌘K：先换回聊天页再展开，不能被收掉
        app.ui.tab = .contacts; await s.settle(6); AppCommands.run("search", app); await s.settle(10); #expect(app.ui.tab == .chats && f.peeking)
    }

    @Test func 展开着点到列表外面_收回去() async throws {
        let app = await ready(), f = app.ui.frame, state = ChatListState.shared; state.clear(); await app.store.open(try #require(app.store.groups.first?.id))
        let s = OffStage(AppShell(), app, CGSize(width: 725, height: 560), numbered: true); defer { s.close(); state.clear(); state.focused = false }
        func press(_ x: CGFloat) { if let e = NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: x, y: 300), modifierFlags: [], timestamp: 1, windowNumber: s.w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { #expect(e.window === s.w); s.find(PeekEnds.V.self)?.press(e) } }
        await s.settle(8); #expect(f.slim && s.find(PeekEnds.V.self) == nil, "没展开时不听")
        app.ui.searchTick += 1; await s.until { f.peeking && s.find(PeekEnds.V.self) != nil }; state.query = "示例"; await s.settle(4)
        press(AppShell.rail(app) + 200); await s.settle(3); #expect(f.peeking, "点在展开的列表里：不收")
        app.ui.sheet = .about; press(600); await s.settle(3); #expect(f.peeking, "上面开着面板：那一下归面板"); app.ui.sheet = nil
        press(600); await s.until { !f.peek }; await s.settle(6); #expect(f.slim && !state.seeking && state.query.isEmpty); await s.until { s.find(PeekEnds.V.self) == nil }; #expect(s.find(PeekEnds.V.self) == nil, "收了就不听了")
        // 通讯录、设置也一样
        for t in [Tab.contacts, .settings] {
            app.ui.tab = t; await s.settle(6); #expect(f.slim); f.peek = true; await s.until { s.find(PeekEnds.V.self) != nil }; press(600); await s.until { !f.peek }; #expect(f.slim, "\(t)")
        }
    }

    // ---- 老系统的弹窗 ----
    @Test func 发图预览里按Esc() async throws {
        let app = await ready(), id = try #require(app.store.groups.first?.id); await app.store.open(id)
        let draft = ComposerMemory.draft(id, store: app.store), desk = PhotoDesk.shared; draft.images = (0..<2).compactMap(Probe.sample); defer { draft.images = []; desk.editing = nil }
        var closed = 0
        let s = OffStage(PhotoSheet(chat: id).environment(\.closeSheet) { closed += 1 }, app, CGSize(width: 320, height: 520)); defer { s.close() }; await s.settle(6)
        let v = try #require(s.find(NSTextView.self)); v.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        // 新系统里按键先归面板那一层（SheetStage），落不到输入框；真落到了也不在这里关，免得一次关两层
        #expect(closed == (GlassLook.native ? 0 : 1))
    }
}
