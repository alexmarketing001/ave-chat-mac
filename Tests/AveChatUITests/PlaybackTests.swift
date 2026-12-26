import AppKit
import AVFoundation
import SwiftUI
import Testing
@testable import ChatCore
@testable import AveChatUI

// 图片淡入、带按钮的提示、视频记住倍速音量和位置、看视频时的按键。数据全是编的

@MainActor private func ready() async -> AppModel { setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1); let app = AppModel(); await app.store.start(); return app }
@MainActor private func until(_ seconds: Double = 4, _ done: () -> Bool) async throws { for _ in 0..<Int(seconds * 100) where !done() { try await Task.sleep(for: .milliseconds(10)) }; #expect(done()) }

@MainActor @Suite struct 图片淡入 {
    private func dot(_ c: NSColor) -> NSImage { NSImage(size: NSSize(width: 4, height: 4), flipped: false) { c.setFill(); $0.fill(); return true } }
    @Test func 换地址时画哪张() {
        let a = ImageHeld(path: "/a", owner: "u1", image: dot(.red)), hit = dot(.blue)
        #expect(ImageHeld.pick(nil, owner: "u1", held: a, cached: hit) == nil, "没有地址就是占位")
        #expect(ImageHeld.pick("/a", owner: "u1", held: a, cached: nil) == a)
        #expect(ImageHeld.pick("/b", owner: "u1", held: a, cached: nil) == a, "同一个人换了头像：旧的画到新的到")
        #expect(ImageHeld.pick("/b", owner: "u2", held: a, cached: nil) == nil, "这一格拿去画别人了：不能还挂着上一个人的脸")
        #expect(ImageHeld.pick("/b", owner: "u1", held: a, cached: hit)?.image === hit, "手里有的直接用")
        var plain = a; plain.owner = nil; #expect(ImageHeld.pick("/b", owner: nil, held: plain, cached: nil) == nil && ImageHeld.pick("/a", owner: nil, held: plain, cached: nil) == plain)
    }
    /// 真的画：占位是绿的，图是现取的。看中间那一点的颜色怎么变
    private func green(_ w: NSWindow) -> CGFloat {
        guard let v = w.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return -1 }
        v.cacheDisplay(in: v.bounds, to: r); let c = r.colorAt(x: r.pixelsWide / 2, y: r.pixelsHigh / 2)?.usingColorSpace(.deviceRGB)
        return c.map { $0.greenComponent - max($0.redComponent, $0.blueComponent) } ?? -1
    }
    private func window(_ v: some View, _ app: AppModel) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 60, height: 60), styleMask: [.borderless], backing: .buffered, defer: false); w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: v.environment(\.imageLoader, app.loader).frame(width: 60, height: 60)); w.alphaValue = 0; w.ignoresMouseEvents = true; w.orderFrontRegardless(); return w
    }
    /// 只有占位时读出来是多少（屏幕的色彩空间不同，读数不一样）
    private func plain(_ app: AppModel) -> CGFloat { let w = window(Color(red: 0, green: 1, blue: 0), app); defer { w.orderOut(nil) }; return green(w) }
    @Test func 现取的淡进来_手里有的直接画() async throws {
        let app = await ready(), raw = "https://\(DemoMsg.mediaHost)/fade\(UUID().uuidString.prefix(5))_64x64.png", path = try #require(app.store.mediaPath(raw))
        let w = window(RemoteImage(path: path) { Color(red: 0, green: 1, blue: 0) }, app); defer { w.orderOut(nil) }
        let base = plain(app); #expect(base > 0.3 && abs(green(w) - base) < 0.02, "还没到：占位")
        try await until { app.loader.cached(path) != nil }
        try await until { green(w) < base * 0.5 }
        try await Task.sleep(for: .milliseconds(350)); let settled = green(w)
        // 手里已经有了：第一眼就是图，不从占位淡过去
        let again = window(RemoteImage(path: path) { Color(red: 0, green: 1, blue: 0) }, app); defer { again.orderOut(nil) }
        #expect(abs(green(again) - settled) < 0.05)
    }
    @Test func 取不到还是占位() async throws {
        let app = await ready(), w = window(RemoteImage(path: "/social/api/chat/media?u=https%3A%2F%2Fexample.com%2Fno.png") { Color(red: 0, green: 1, blue: 0) }, app); defer { w.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(400)); #expect(abs(green(w) - plain(app)) < 0.02)
    }
}

@MainActor @Suite struct 带按钮的提示 {
    @Test func 存好了带在访达中显示_别的提示不带() async throws {
        let app = await ready(), f = FileManager.default.temporaryDirectory.appendingPathComponent("AveChatTest-\(UUID().uuidString).txt"); try Data("a".utf8).write(to: f); defer { try? FileManager.default.removeItem(at: f) }
        app.toast("已存到「下载」：a.png", saved: [f]); #expect(app.ui.toast == "已存到「下载」：a.png" && app.ui.toastButton?.title == "在访达中显示")
        app.ui.toastButton?.run(); #expect(app.ui.toast?.contains("截图检查中") == true && app.ui.toastButton == nil, "检查时不真的打开访达")
        // 别处直接写 ui.toast 换掉了这句：按钮跟着没
        app.toast("已存到「下载」：b.png", saved: [f]); app.ui.toast = "账号已复制"; #expect(app.ui.toastButton == nil)
        app.toast("已存到「下载」：c.png", saved: []); #expect(app.ui.toast == "已存到「下载」：c.png" && app.ui.toastButton == nil)
        // 同一句话不带按钮再说一遍，不能还挂着上次的
        app.toast("好了", button: "撤销") {}; app.toast("好了"); #expect(app.ui.toastButton == nil)
    }
    @Test func 带按钮的停四秒_不带的照旧() async throws {
        #expect(ToastView.stay == 3.2 && ToastView.stayWithButton == 4)
        let app = await ready(), w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 80), styleMask: [.borderless], backing: .buffered, defer: false); w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: ToastHost().environment(app)); w.alphaValue = 0; w.orderFrontRegardless(); defer { w.orderOut(nil) }
        let from = Date(); app.toast("已存到「下载」：a.png", button: "在访达中显示") {}
        // 主线程忙时这一觉可能睡过四秒，那时已经收了是对的；没过四秒就必须还在
        try await Task.sleep(for: .seconds(3.5)); #expect(app.ui.toast != nil || Date().timeIntervalSince(from) >= 4)
        try await until { app.ui.toast == nil }; #expect(Date().timeIntervalSince(from) > 3.9)
    }
    private struct ToastHost: View { @Environment(AppModel.self) private var app; var body: some View { ZStack { if let t = app.ui.toast { ToastView(text: t) } }.frame(width: 500, height: 80) } }
}

@MainActor @Suite(.serialized) struct 播放记忆 {
    @Test func 倍速一档一档走不出头尾() {
        #expect(PlayMemory.stepped(1, by: 1) == 1.25 && PlayMemory.stepped(1, by: -1) == 0.75 && PlayMemory.stepped(2, by: 1) == 2 && PlayMemory.stepped(0.5, by: -1) == 0.5)
        #expect(PlayMemory.text(1) == "1" && PlayMemory.text(1.25) == "1.25" && PlayMemory.text(0.5) == "0.5")
    }
    @Test func 存在设置里_乱写的不认_没变不写() {
        let s = AppSettings(nil); #expect(PlayMemory.rate(s) == 1 && PlayMemory.volume(s) == 1 && PlayMemory.voiceRate(s) == 1)
        PlayMemory.save(1, PlayMemory.rateKey, s); #expect(s.extra.isEmpty, "本来就是 1 倍，不写")
        PlayMemory.save(1.5, PlayMemory.rateKey, s); PlayMemory.save(0.3, PlayMemory.volumeKey, s); PlayMemory.save(0, PlayMemory.volumeKey, s)
        #expect(PlayMemory.rate(s) == 1.5 && PlayMemory.volume(s) == 0)
        s.extra[PlayMemory.rateKey] = "88"; s.extra[PlayMemory.volumeKey] = "大声"; #expect(PlayMemory.rate(s) == 1 && PlayMemory.volume(s) == 1)
    }
    @Test func 过了十秒才记_快完了从头来() {
        #expect(PlayMemory.worth(9.9, of: 60) == nil && PlayMemory.worth(10.1, of: 60) == 10.1 && PlayMemory.worth(58, of: 60) == nil && PlayMemory.worth(.nan, of: 60) == nil && PlayMemory.worth(12, of: .nan) == nil)
        PlayMemory.note("/v1", at: 20, of: 60); #expect(PlayMemory.spots["/v1"] == 20); PlayMemory.note("/v1", at: 59, of: 60); #expect(PlayMemory.spots["/v1"] == nil)
    }
    @Test func 语音倍速记住() {
        let s = AppSettings(nil), p = VoicePlayer(); p.nextRate(); #expect(p.rate == 1.5)
        p.remember(in: s); #expect(p.rate == 1); p.nextRate(); #expect(p.rate == 1.5 && PlayMemory.voiceRate(s) == 1.5)
        let next = VoicePlayer(); next.remember(in: s); #expect(next.rate == 1.5); next.nextRate(); next.nextRate(); #expect(PlayMemory.voiceRate(s) == 1)
    }
    @Test func 看视频时的按键() {
        func k(_ code: UInt16, _ s: String = "", _ f: NSEvent.ModifierFlags = [], video: Bool = true) -> ViewerKey? { ViewerKey.of(code: code, chars: s, flags: f, video: video) }
        #expect(k(123, "", .option) == .skip(-1) && k(124, "", [.option, .numericPad, .function]) == .skip(1), "方向键自带的标记不算")
        #expect(k(27, "-", [.command, .option]) == .faster(-1) && k(24, "=", [.command, .option]) == .faster(1))
        #expect(k(43, ",") == .frame(-1) && k(47, ".") == .frame(1))
        // 图片上这些键照旧；视频上左右翻页、空格也照旧
        #expect(k(123, "", .option, video: false) == nil && k(27, "-", [.command, .option], video: false) == nil && k(43, ",", video: false) == .swallow)
        #expect(k(123) == .back && k(124) == .forward && k(49, " ") == .playPause && k(12, "q", .command) == nil && k(13, "w", .command) == nil)
    }
    /// 演示数据现做一段 16 秒的视频，真的放（静音）
    @Test func 真放一遍_倍速位置下次接上() async throws {
        let app = await ready(), raw = "https://\(DemoMsg.mediaHost)/memo\(UUID().uuidString.prefix(5))_160x90_16s.mp4", path = try #require(app.store.mediaPath(raw, kind: .video)), prefs = AppSettings(nil)
        let s = VideoSession(); s.prefs = prefs; s.open(path: path, api: app.store.api, muted: true)
        try await until(30) { s.phase == .ready }
        s.player.pause(); #expect(s.faster(1) == 1.25 && s.player.rate == 0, "停着的时候只改倍速，不开始放"); #expect(PlayMemory.rate(prefs) == 1.25)
        func now() -> Double { s.player.currentTime().seconds }
        s.skip(-15); try await until { now() < 0.01 }
        s.frame(1); try await until { abs(now() - 1.0 / 30) < 0.01 }
        s.skip(11); try await until { abs(now() - 11 - 1.0 / 30) < 0.05 }
        s.skip(15); try await until { now() > 15 }; s.skip(-4.5); try await until { now() < 12 }
        let at = now(), file = s.file
        s.close(); #expect(PlayMemory.spots[path] == at && s.file == nil && !FileManager.default.fileExists(atPath: file!.path))
        let again = Date(); s.open(path: path, api: app.store.api, muted: true); #expect(s.player.defaultRate == 1.25)
        // 打开就接着放：主线程忙时看到它已经晚了，这段时间里放过去的要算上
        try await until(30) { s.phase == .ready && now() > 10 }; let at2 = now(); #expect(at2 > at - 0.5 && at2 < at + Date().timeIntervalSince(again) * 1.25 + 0.5, "接着上次的地方")
        // 开了画中画：播放器和文件交出去，这边关掉碰不到它们
        s.player.pause(); let p = s.player, got = s.release(); #expect(got.player === p && s.player !== p && s.phase == .loading)
        s.close(); #expect(p.currentItem != nil && FileManager.default.fileExists(atPath: got.file!.path)); p.replaceCurrentItem(with: nil); MediaFile.remove(got.file)
    }
    /// 小窗自己不去开（会露到屏幕上），只查交接和收场
    @Test func 画中画交接和收场() async throws {
        let app = await ready(), raw = "https://\(DemoMsg.mediaHost)/pip\(UUID().uuidString.prefix(5))_160x90_3s.mp4", path = try #require(app.store.mediaPath(raw, kind: .video)), pip = FloatingVideo.shared
        func surface(_ s: VideoSession) -> VideoSurfaceView { let v = VideoSurfaceView(); v.player = s.player; v.session = s; v.app = app; v.item = Viewing(thumb: nil, full: path, title: "示例"); return v }
        let s = VideoSession(); s.open(path: path, api: app.store.api, muted: true); try await until(30) { s.phase == .ready }
        let v = surface(s), file = try #require(s.file); pip.take(v)
        #expect(pip.held?.path == path && pip.held?.file == file && v.window != nil && v.window?.isVisible == false && v.session == nil && s.file == nil)
        s.close(); #expect(pip.held?.player.currentItem != nil, "大图关了，小窗还在放")
        // 从小窗回来：重新打开同一个，文件直接接过去，不用再取
        pip.playerView(v, restoreUserInterfaceForPictureInPictureStopWithCompletionHandler: { #expect($0) }); #expect(app.ui.viewer?.full == path); app.ui.viewer = nil
        s.open(path: path, api: app.store.api, muted: true); #expect(s.file == file && pip.held == nil); try await until { s.phase == .ready }
        // 小窗自己关掉：停下、删文件
        let again = surface(s); pip.take(again); let p = pip.held?.player; pip.playerViewDidStopPicture(inPicture: again)
        #expect(pip.held == nil && p?.currentItem == nil && !FileManager.default.fileExists(atPath: file.path))
        pip.end()
    }
}
