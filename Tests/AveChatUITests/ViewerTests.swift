import Testing
import AppKit
import SwiftUI
@testable import AveChatUI
@testable import ChatCore

private func near(_ a: CGFloat, _ b: CGFloat, _ e: CGFloat = 0.01) -> Bool { abs(a - b) <= e }

/// 看大图：摆多大、缩放、旋转、翻页、按键、菜单里有什么
@MainActor struct ViewerMathTests {
    private let screen = CGSize(width: 1512, height: 982)
    @Test func 图居中不拉糊不压到底下那一排() {
        let b = ViewerMath.box(screen)
        #expect(near(b.midX, 756) && near(b.maxY, 982 - ViewerMath.strip) && near(b.minX, ViewerMath.edge))
        #expect(ViewerMath.fit(CGSize(width: 640, height: 640), in: b.size) == CGSize(width: 640, height: 640), "放得下就按原图大小")
        #expect(ViewerMath.fit(CGSize(width: 180, height: 120), in: b.size) == CGSize(width: 180, height: 120), "小图不拉大")
        let tall = ViewerMath.fit(CGSize(width: 720, height: 1280), in: b.size)
        #expect(near(tall.height, b.height) && near(tall.width / tall.height, 720 / 1280), "大图缩到放得下，比例不变")
        #expect(ViewerMath.fit(CGSize(width: 96, height: 96), in: b.size, floor: 108) == CGSize(width: 108, height: 108), "头像点开不比原来那颗小")
        #expect(near(ViewerMath.fit(CGSize(width: 360, height: 640), in: b.size, stretch: true).height, b.height), "视频撑满")
        // 横过来以后按横过来的宽高放
        let turned = ViewerMath.fit(CGSize(width: 720, height: 1280), turns: 1, in: b.size)
        #expect(turned.height <= b.width + 0.01 && turned.width <= b.height + 0.01 && turned.height > tall.height)
        #expect(ViewerMath.fit(.zero, in: b.size).width > 0, "不知道多大也有个样子")
    }
    @Test func 放大以鼠标为中心() {
        let mouse = CGSize(width: 120, height: -80), before = CGSize(width: 10, height: 20)
        let after = ViewerMath.zoom(before, at: mouse, from: 1.5, to: 4)
        // 鼠标底下那一点在图上的位置，放大前后一样
        #expect(near((mouse.width - before.width) / 1.5, (mouse.width - after.width) / 4) && near((mouse.height - before.height) / 1.5, (mouse.height - after.height) / 4))
        #expect(ViewerMath.clampZoom(0.3) == 1 && ViewerMath.clampZoom(20) == ViewerMath.most)
        #expect(ViewerMath.softZoom(0.5) > 0.5 && ViewerMath.softZoom(0.5) < 1 && ViewerMath.softZoom(10) > 8 && ViewerMath.softZoom(10) < 10, "捏过头手感变重")
    }
    @Test func 拖动不会把图拖丢() {
        let box = CGSize(width: 1000, height: 700)
        let r = ViewerMath.reach(CGSize(width: 1600, height: 500), in: box)
        #expect(r == CGSize(width: 300, height: 0), "横着能拖，竖着放得下就不能拖")
        #expect(ViewerMath.clamp(CGSize(width: 900, height: -50), r) == CGSize(width: 300, height: 0))
        #expect(near(ViewerMath.soft(400, 300), 335) && near(ViewerMath.soft(-400, 300), -335) && ViewerMath.soft(100, 300) == 100)
    }
    @Test func 滑多远才翻页() {
        #expect(ViewerMath.turnPage(moved: -400, speed: 0, width: 1000) == 1 && ViewerMath.turnPage(moved: 400, speed: 0, width: 1000) == -1)
        #expect(ViewerMath.turnPage(moved: -300, speed: 0, width: 1000) == 0, "没到三分之一多一点：弹回来")
        #expect(ViewerMath.turnPage(moved: -60, speed: -800, width: 1000) == 1, "甩得快，短短一下也翻")
        #expect(ViewerMath.turnPage(moved: -500, speed: 800, width: 1000) == 0, "松手前往回甩：不翻")
        #expect(ViewerMath.glide(0) == 0 && ViewerMath.glide(1) == 1 && (1..<20).allSatisfy { ViewerMath.glide(Double($0) / 20) < 1.0001 }, "不会冲过头")
    }
    @Test func 每个键做什么() {
        func k(_ code: UInt16, _ s: String = "", _ f: NSEvent.ModifierFlags = [], video: Bool = false, again: Bool = false) -> ViewerKey? { ViewerKey.of(code: code, chars: s, flags: f, video: video, again: again) }
        #expect(k(53) == .close && k(49, " ") == .close && k(49, " ", video: true) == .playPause && k(53, video: true) == .close)
        #expect(k(49, " ", again: true) == .swallow, "按住不放不连着算")
        #expect(k(123) == .back && k(124) == .forward && k(24, "=") == .zoomIn && k(24, "+", .shift) == .zoomIn && k(27, "-") == .zoomOut && k(29, "0") == .actualSize)
        #expect(k(8, "c", .command) == .copy && k(1, "s", .command) == .saveAs && k(15, "r", .command) == .rotate)
        #expect(k(13, "w", .command) == nil && k(12, "q", .command) == nil && k(4, "h", .command) == nil, "关窗、退出、隐藏照常")
        #expect(k(0, "a") == .swallow && k(36, "\r") == .swallow, "别的键不会打进后面看不见的输入框")
    }
    @Test func 菜单里有哪些项() {
        let pic = Viewing(thumb: nil, full: "/m?u=a", title: "示例", from: ViewSource(chat: "c", seq: 7))
        #expect(ViewerAction.items(pic) == [.locate, .forward, .copy, .save, .saveAs, .hide])
        #expect(ViewerAction.items(Viewing(thumb: nil, full: "/m?u=a&t=video", title: "示例", from: ViewSource(chat: "c", seq: 7))) == [.locate, .save, .saveAs, .hide], "视频没有复制图片")
        #expect(ViewerAction.items(FacePeek.viewing("/m?u=a", ViewSource(uid: "u", name: "示例"))) == [.copy, .save, .saveAs], "头像不在哪条消息里")
        #expect(ViewerAction.items(Viewing(thumb: nil, full: "/m?u=a", title: "示例")) == [.copy, .save, .saveAs], "合并转发里的图也是")
        #expect(ViewerAction.allCases.filter(\.asks) == [.hide])
        // 菜单不出屏幕
        let s = ViewerMenuSize.size(ViewerAction.items(pic))
        for p in [CGPoint(x: 1500, y: 970), CGPoint(x: 2, y: 2), CGPoint(x: 1402, y: 874)] { for up in [true, false] { #expect(CGRect(origin: .zero, size: screen).contains(ViewerMenuSize.place(p, s, in: screen, up: up))) } }
    }
}

/// 头像能不能点
@MainActor struct FacePeekTests {
    @Test func 没有图的头像不能点() {
        #expect(FacePeek.ready(nil, got: nil, loader: nil) == nil, "没有头像地址")
        #expect(FacePeek.ready("/m?u=a", got: nil, loader: nil) == nil, "有地址，图还没到或者取不到")
        #expect(FacePeek.ready("/m?u=a", got: "/m?u=b", loader: nil) == nil, "到的是上一个人的")
        #expect(FacePeek.ready("/m?u=a", got: "/m?u=a", loader: nil) == "/m?u=a")
        let v = FacePeek.viewing("/m?u=a", ViewSource(uid: "u", name: "示例"))
        #expect(v.from.face && v.full == "/m?u=a" && v.from.avatar == "/m?u=a" && v.title == "示例" && MediaGallery.index(v, in: [v]) == nil, "头像单独一张")
    }
}

/// 画布：缩放、旋转、滑动连起来对不对
@MainActor @Suite(.serialized) struct ViewerCanvasTests {
    private func make(_ size: CGSize = CGSize(width: 1200, height: 720)) -> ViewerCanvas {
        let c = ViewerCanvas(frame: NSRect(x: 0, y: 0, width: 1512, height: 982))
        c.show(nil, size: size); c.enter(from: nil, corner: 0) {}; c.finish(); return c
    }
    @Test func 放大时鼠标下那一点不动而且夹在边里() {
        let c = make(), p = CGPoint(x: 1000, y: 300)
        func onImage() -> CGPoint { let r = c.rest.rect; return CGPoint(x: (p.x - r.minX) / r.width, y: (p.y - r.minY) / r.height) }
        let a = onImage(); c.setZoom(3, at: p, 0.01); c.finish(); let b = onImage()
        #expect(c.zoom == 3 && near(a.x, b.x) && near(a.y, b.y))
        c.setZoom(100, at: p, 0.01); c.finish(); #expect(c.zoom == ViewerMath.most)
        // 在角上放大：图的边不会跑进来
        c.setZoom(1, 0.01); c.finish(); #expect(c.offset == .zero, "回到一倍就居中")
        c.setZoom(2, at: CGPoint(x: 90, y: 90), 0.01); c.finish()
        let r = c.rest.rect; #expect(r.minX <= c.box.minX + 0.01 && r.maxX >= c.box.maxX - 0.01 && r.minY <= c.box.minY + 0.01 && r.maxY >= c.box.maxY - 0.01)
        c.setZoom(0.2, 0.01); c.finish(); #expect(c.zoom == 1 && c.pose == c.rest)
    }
    @Test func 旋转一直累加换图清零() {
        let c = make()
        for n in 1...5 { c.rotate(); #expect(c.turns == n) }
        c.finish(); #expect(near(c.pose.angle, -5 * .pi / 2) && c.pose.rect.height <= c.box.height + 0.01, "转五下是一圈多一点，不倒回去；横竖对调后还放得下")
        c.setZoom(2, 0.01); c.show(nil, size: CGSize(width: 300, height: 200))
        #expect(c.turns == 0 && c.zoom == 1 && c.offset == .zero && c.pose.angle == 0)
    }
    @Test func 双指滑动翻页到头变重放大后改成平移() {
        let c = make(); var paged: [Int] = []
        c.paged = { paged.append($0) }; c.beside = { $0 == 1 ? (nil, CGSize(width: 100, height: 100), false) : nil }
        func swipe(_ x: CGFloat, _ y: CGFloat = 0, end: TimeInterval = 1) { c.scroll(.zero, phase: .began, at: 0); for i in 1...10 { c.scroll(CGSize(width: x / 10, height: y / 10), phase: .changed, at: Double(i) * 0.5) }; c.scroll(.zero, phase: .ended, at: 5 + end) }
        swipe(-800); c.finish(); #expect(paged == [1])
        c.show(nil, size: CGSize(width: 1200, height: 720))
        swipe(-200); c.finish(); #expect(paged == [1] && c.drag == 0, "滑得不够：弹回来")
        c.scroll(.zero, phase: .began, at: 0); for i in 1...10 { c.scroll(CGSize(width: 80, height: 0), phase: .changed, at: Double(i) * 0.5) }
        #expect(near(c.drag, 800 * ViewerMath.resist, 0.5), "前面没有了：拖得动但很重"); c.scroll(.zero, phase: .ended, at: 9); c.finish(); #expect(paged == [1] && c.drag == 0)
        swipe(-100, 700); c.finish(); #expect(paged == [1] && c.drag == 0, "竖着滑不翻页")
        c.setZoom(3, 0.01); c.finish(); swipe(-150); c.finish(); #expect(near(c.offset.width, -150) && paged == [1], "放大着：滑动是平移")
        swipe(-9000); c.finish(); #expect(near(c.rest.rect.maxX, c.box.maxX), "拖过头弹回边上")
    }
    @Test func 关掉时飞回原处圆角接上() {
        let c = make(); var done = 0
        c.leave(to: CGRect(x: 100, y: 200, width: 108, height: 108), corner: 54) { done += 1 }
        c.finish(); #expect(done == 1)
        #expect(c.pose.back == 0, "黑底退干净")
        c.setZoom(3, 0.01); #expect(c.zoom == 1, "正在关：不再理缩放")
    }
}

/// 窗口：盖多大、开关、焦点还回去。窗口都不上屏幕
@MainActor @Suite(.serialized) struct ViewerStageTests {
    private final class Box { var back: [NSWindow] = [] }
    private func make() async throws -> (AppModel, ViewerStage, NSWindow, Box) {
        setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1)
        let app = AppModel(); await app.store.start(); app.store.stop()
        let g = try #require(app.store.groups.first { $0.name.contains("新人问答") }); await app.store.open(g.id)
        let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled], backing: .buffered, defer: true); host.isReleasedWhenClosed = false
        let s = ViewerStage(live: false), box = Box()
        s.mainWindow = { host }; s.giveBack = { box.back.append($0) }; s.attach(app); return (app, s, host, box)
    }
    private func until(_ f: () -> Bool) async { for _ in 0..<200 where !f() { try? await Task.sleep(for: .milliseconds(20)) } }

    @Test func 窗口盖满整块屏幕又不当主窗口() async throws {
        let (app, s, host, _) = try await make(); let v = try #require(MediaGallery.items(app).first { !MediaGallery.isVideo($0) })
        app.ui.viewer = v; s.sync()
        let w = try #require(s.window), screen = ViewerStage.screen(of: host)
        #expect(w.frame.size == screen.size && screen == (host.screen ?? NSScreen.main ?? NSScreen.screens.first)?.frame ?? screen)
        #expect(!w.canBecomeMain && w.canBecomeKey && w.isExcludedFromWindowsMenu && w.styleMask == [.borderless] && w.collectionBehavior.contains(.ignoresCycle))
        #expect(ViewerWindow.high.rawValue > NSWindow.Level.mainMenu.rawValue && ViewerWindow.high.rawValue < NSWindow.Level.popUpMenu.rawValue, "压住菜单栏和程序坞，让开弹出菜单和提示")
        #expect(Backstage.on || w.frame.origin == screen.origin)
        w.setFrame(NSRect(x: 0, y: 0, width: 400, height: 300), display: false); s.fitScreen(); #expect(w.frame.size == screen.size, "屏幕变了重新盖满")
        #expect(!w.isVisible && !ViewerStage.covering, "测试里不上屏幕")
        s.drop(); #expect(s.window == nil && app.ui.viewer == nil)
    }
    @Test func 关掉以后焦点还回去() async throws {
        let (app, s, host, box) = try await make()
        app.ui.viewer = try #require(MediaGallery.items(app).first); s.sync(); #expect(s.open && box.back.isEmpty)
        app.ui.viewer = nil; s.sync()
        #expect(!s.open && box.back.count == 1 && box.back.first === host, "一开始关就还，不等动画走完")
        await until { s.window == nil }; #expect(s.window == nil && box.back.count == 1)
        // 关到一半又点开一张
        app.ui.viewer = try #require(MediaGallery.items(app).first); s.sync(); app.ui.viewer = nil; s.sync()
        app.ui.viewer = try #require(MediaGallery.items(app).last); s.sync(); #expect(s.open); try? await Task.sleep(for: .milliseconds(700)); #expect(s.open && s.window != nil, "上一次的收尾不会把新开的关掉"); s.drop()
    }
    @Test func 关到一半又点开同一张照样关得掉() async throws {
        let (app, s, _, _) = try await make(); let v = try #require(MediaGallery.items(app).first { !MediaGallery.isVideo($0) })
        app.ui.viewer = v; s.sync(); app.ui.viewer = nil; s.sync(); #expect(!s.open && s.window != nil, "还在往回飞")
        app.ui.viewer = v; s.sync(); #expect(s.open && app.ui.viewer == v, "窗口开着，状态就得在")
        s.canvas?.blank(); #expect(!s.open && app.ui.viewer == nil, "点一下空白就开始关，不等下一拍")
        await until { s.window == nil }; #expect(s.window == nil)
    }
    /// 时刻从七百万数起：「这一下已经有人收了」是全局记的，别的测试按过时刻 1 的键，这里再用 1 就会被当成同一下
    private func key(_ code: UInt16, _ w: NSWindow, again: Bool = false, up: Bool = false, at t: TimeInterval) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: up ? .keyUp : .keyDown, location: .zero, modifierFlags: [], timestamp: 7_000_000 + t, windowNumber: w.windowNumber, context: nil, characters: code == 49 ? " " : "\u{1b}", charactersIgnoringModifiers: code == 49 ? " " : "\u{1b}", isARepeat: again, keyCode: code))
    }
    @Test func 飞到一半取图没到都能按Esc关掉() async throws {
        let (app, s, _, _) = try await make()
        // 取不到的图、只有地址的图、还在飞的时候：一按就关，窗口收干净
        for v in [Viewing(thumb: nil, full: "/api/media?u=nothing", title: "示例"), try #require(MediaGallery.items(app).first)] {
            app.ui.viewer = v; s.sync(); let w = try #require(s.window), c = try #require(s.canvas); #expect(c.locked, "还在飞进来")
            s.press(.close, app); #expect(!s.open && app.ui.viewer == nil); s.press(.close, app)
            await until { s.window == nil }; #expect(s.window == nil && !w.isVisible && w.contentView?.subviews.isEmpty != false)
        }
        // 退出登录
        app.ui.viewer = try #require(MediaGallery.items(app).first); s.sync(); await app.store.signOut(); s.sync(); #expect(!s.open && app.ui.viewer == nil)
        await until { s.window == nil }; #expect(s.window == nil)
    }
    @Test func 主窗口关掉最小化大图一起没() async throws {
        for n in [NSWindow.willCloseNotification, NSWindow.willMiniaturizeNotification] {
            let (app, s, host, _) = try await make(); app.ui.viewer = try #require(MediaGallery.items(app).first); s.sync(); #expect(s.open)
            NotificationCenter.default.post(name: n, object: NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: true)); #expect(s.open, "别的窗口关了不算")
            NotificationCenter.default.post(name: n, object: host); #expect(s.window == nil && app.ui.viewer == nil)
        }
    }
    @Test func 按住不放的空格和Esc不落到后面() async throws {
        let (app, s, _, _) = try await make(); app.ui.viewer = try #require(MediaGallery.items(app).first { !MediaGallery.isVideo($0) }); s.sync(); let w = try #require(s.window)
        #expect(EscCatcher.elsewhere(w), "资料页点开头像后按 Esc：关的是大图，不是后面的资料页")
        let down = try key(49, w, at: 1); try #require(down.window === w)
        #expect(s.key(down) && !s.open && s.held == 49)
        let more = try [2, 3].map { try key(49, w, again: true, at: $0) }, up = try key(49, w, up: true, at: 4), fresh = try key(49, w, at: 5)
        #expect(more.allSatisfy { s.eats($0) }, "重复的吃掉")
        #expect(!s.eats(up) && s.held == nil && !s.eats(fresh), "松开以后再按就是新的一下"); s.drop()
    }
    @Test func 飞的时候藏起来的那张总会放出来() async throws {
        let (app, s, host, _) = try await make(); let v = try #require(MediaGallery.items(app).first { !MediaGallery.isVideo($0) })
        defer { Motion.forced = nil }
        // 「减弱动态效果」的开关是全局的，别的用例等着的时候可能正开着它：每次要飞之前定成关。
        // 图在手里才会真的飞。缓存是系统管的，内存紧的时候刚取来的也会被它清掉：每次要飞之前都看一眼，没了就再取
        func inHand() async throws { for _ in 0..<20 where app.loader.cached(v.full) == nil { app.loader.forget(v.full); _ = await app.loader.load(v.full) }; try #require(app.loader.cached(v.full) != nil); Motion.forced = false }
        host.setFrameOrigin(NSPoint(x: -20000, y: -20000)); host.level = NSWindow.Level(rawValue: -1); host.orderBack(nil); defer { host.orderOut(nil) }
        let a = NSView(frame: NSRect(x: 40, y: 40, width: 200, height: 150)); host.contentView?.addSubview(a)
        let spot = FlightBook.Spot(a, corner: 14); var gone = false; spot.hide = { gone = $0 }
        FlightBook.shared.add(v.spot, spot); defer { FlightBook.shared.remove(v.spot, a) }
        try #require(FlightBook.shared.find(v.spot) != nil)
        try await inHand()
        app.ui.viewer = v; s.sync(); #expect(gone, "飞出来时原来那张藏着")
        s.drop(); #expect(!gone, "飞到一半主窗口收起来")
        app.ui.viewer = v; s.sync(); #expect(gone); s.closePlainly(app); #expect(!gone && !s.open, "飞到一半去别处，不飞回去")
        await until { s.window == nil }; try await inHand()
        app.ui.viewer = v; s.sync(); s.canvas?.finish(); #expect(!gone, "到位了")
        app.ui.viewer = nil; s.sync(); #expect(gone, "往回飞"); s.drop(); #expect(!gone)
    }
    @Test func 滑过去那张没了就滑回来() async throws {
        let (app, s, _, _) = try await make(); let all = MediaGallery.items(app); try #require(all.count > 1)
        app.ui.viewer = all[all.count - 1]; s.sync(); let c = try #require(s.canvas); c.finish()
        c.scroll(.zero, phase: .began, at: 0); for i in 1...10 { c.scroll(CGSize(width: 90, height: 0), phase: .changed, at: Double(i) * 0.5) }
        // 正看着的这张这时候被删了
        app.local.hide(app.store.selected ?? "", [all[all.count - 1].from.seq]); defer { MenuActions.unhide(app.local, app.store.selected ?? "", [all[all.count - 1].from.seq]) }
        c.scroll(.zero, phase: .ended, at: 9); c.finish(); c.finish(); #expect(c.drag == 0, "不停在半路")
        s.recount(); #expect(s.model?.hasPrev == false && s.model?.total == 0); s.drop()
    }
    @Test func 保存面板挂着时收场面板一起收() async throws {
        let (app, s, _, _) = try await make(); app.ui.viewer = try #require(MediaGallery.items(app).first); s.sync(); let w = try #require(s.window)
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: true); p.alphaValue = 0; p.isReleasedWhenClosed = false
        var got: NSApplication.ModalResponse?
        w.setFrame(NSRect(x: -20000, y: -20000, width: 300, height: 200), display: false); w.beginSheet(p) { got = $0 }; try #require(w.attachedSheet === p)
        s.drop(); await until { got != nil }; #expect(got == .cancel && !p.isVisible && s.window == nil)
    }
    @Test func 反复开关二十次都释放() async throws {
        let (app, s, _, _) = try await make(); let all = MediaGallery.items(app)
        final class Seen { weak var w: NSWindow?; weak var c: NSView?; weak var m: AnyObject? }
        var seen: [Seen] = []
        for i in 0..<20 {
            autoreleasepool { app.ui.viewer = all[i % all.count]; s.sync(); let x = Seen(); x.w = s.window; x.c = s.canvas; x.m = s.model; seen.append(x) }
            if i % 2 == 0 { app.ui.viewer = nil; s.sync(); await until { s.window == nil } } else { s.drop() }
        }
        await until { seen.allSatisfy { $0.w == nil && $0.c == nil && $0.m == nil } }
        #expect(seen.filter { $0.c != nil }.count == 0 && seen.filter { $0.m != nil }.count == 0 && seen.filter { $0.w != nil }.count == 0)
    }
    @Test func 翻页换来源旋转清零到头不动() async throws {
        let (app, s, _, _) = try await make(); let all = MediaGallery.items(app); try #require(all.count > 1)
        app.ui.viewer = all[0]; s.sync(); let m = try #require(s.model), c = try #require(s.canvas); c.finish()
        #expect(m.index == 0 && m.total == all.count && !m.hasPrev && m.hasNext && m.item.from.seq > 0 && !m.item.from.name.isEmpty)
        s.press(.back, app); #expect(app.ui.viewer == all[0])
        s.press(.rotate, app); s.press(.zoomIn, app); #expect(m.isVideo || (c.turns == 1 && c.zoom == 1.5))
        s.press(.forward, app); s.sync(); #expect(m.index == 1 && c.turns == 0 && c.zoom == 1 && m.item == all[1])
        for _ in 0..<(all.count + 2) { s.press(.forward, app); s.sync() }; #expect(m.index == all.count - 1 && !m.hasNext)
        // 只给了地址的（老写法）：补得出是谁、第几张
        app.ui.viewer = Viewing(thumb: nil, full: all[0].full, title: "示例"); s.sync(); #expect(m.item == all[0] && m.index == 0)
        s.press(.close, app); #expect(app.ui.viewer == nil); s.drop()
    }
    @Test func 合并转发里的图单独一张() async throws {
        let (app, s, _, _) = try await make(); let id = try #require(app.store.selected)
        let v = MediaGallery.viewing(PieceContext(chat: id, title: "示例成员", inPanel: true, sender: "u", at: 100), thumb: nil, full: "/m?u=a", app)
        app.ui.viewer = v; s.sync(); let m = try #require(s.model)
        #expect(m.total == 0 && !m.hasPrev && !m.hasNext && m.item.from.name == "示例成员" && ViewerAction.items(m.item) == [.copy, .save, .saveAs])
        s.press(.forward, app); #expect(app.ui.viewer == v); s.drop()
    }
    @Test func 换会话出面板都先收掉大图() async throws {
        let (app, s, _, _) = try await make(); let v = try #require(MediaGallery.items(app).first)
        app.ui.viewer = v; s.sync(); app.ui.sheet = .shortcuts; s.sync(); #expect(!s.open && app.ui.viewer == nil); s.drop(); app.ui.sheet = nil
        app.ui.viewer = v; s.sync(); let other = try #require(app.store.groups.first { $0.id != app.store.selected }); await app.store.open(other.id); s.sync()
        #expect(!s.open && app.ui.viewer == nil); s.drop()
    }
    @Test func 点名字去资料页删掉回聊天能撤销() async throws {
        let (app, s, _, _) = try await make(); let v = try #require(MediaGallery.items(app).first { !MediaGallery.isVideo($0) })
        app.ui.viewer = v; ViewerActions.openSource(v, app); #expect(app.ui.viewer == nil && app.ui.profile == v.from.uid); app.ui.profile = nil
        app.ui.viewer = v; s.sync(); let m = try #require(s.model)
        m.menu = (.zero, true); s.choose(.hide); #expect(m.asking == .hide && !app.local.isHidden(v.from.chat, v.from.seq), "先问一次")
        ViewerActions.run(.hide, v, app, video: nil, window: nil)
        #expect(app.ui.viewer == nil && app.local.isHidden(v.from.chat, v.from.seq) && !MediaGallery.items(app).contains { $0.from.seq == v.from.seq })
        MenuActions.undoHide(app); #expect(MediaGallery.items(app).contains(v)); s.drop()
    }
}

/// 从哪儿飞出来
@MainActor struct FlightTests {
    @Test func 看得见才算数拆掉就注销() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.borderless], backing: .buffered, defer: false); w.isReleasedWhenClosed = false
        let v = NSView(frame: NSRect(x: 20, y: 30, width: 100, height: 100)); w.contentView?.addSubview(v)
        let key = "t|\(UUID().uuidString)", spot = FlightBook.Spot(v, corner: 14)
        FlightBook.shared.add(key, spot); #expect(FlightBook.shared.find(key) == nil, "窗口没露面")
        #expect(spot.rect.map { near($0.width, 100) } == true)
        FlightBook.shared.remove(key, v); #expect(FlightBook.shared.find(key) == nil)
        #expect(Viewing(thumb: nil, full: "/a", title: "").spot != Viewing(thumb: nil, full: "/a", title: "", from: ViewSource(chat: "c", seq: 3)).spot)
    }
}
