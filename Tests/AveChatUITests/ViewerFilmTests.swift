import AppKit
import SwiftUI
import Testing
import ChatCore
@testable import AveChatUI

@MainActor @Suite(.serialized) struct 大图下面的缩略图条和字 {
    private func until(_ f: () -> Bool) async { for _ in 0..<150 where !f() { try? await Task.sleep(for: .milliseconds(10)) } }
    @Test func 正看着的在正中别的一个挨一个() {
        let w: CGFloat = 400, r = FilmMath.range(10, total: 40, width: w)
        #expect(FilmMath.center(0) == 0 && FilmMath.center(1) == 28 / 2 + 4 + 28 && FilmMath.center(-1) == -FilmMath.center(1) && FilmMath.center(3) - FilmMath.center(2) == 32)
        #expect(r.contains(10) && r.count < 16 && w / 2 + FilmMath.center(r.last! - 10) - 14 >= w - 32, "只画看得见的几张，铺到头")
        #expect(FilmMath.range(0, total: 3, width: w) == 0..<3 && FilmMath.range(5, total: 3, width: w).isEmpty && FilmMath.range(0, total: 0, width: w).isEmpty)
        #expect(FilmMath.width(700) == nil && FilmMath.width(1512)! > 300 && FilmMath.width(5000) == 900, "窄屏不画")
    }
    @Test func 点哪张到哪张拖着一张张过() {
        let w: CGFloat = 400
        #expect(ViewerFilm.hit(200, index: 10, total: 40, width: w) == 10 && ViewerFilm.hit(200 + 46, index: 10, total: 40, width: w) == 11 && ViewerFilm.hit(200 - 78, index: 10, total: 40, width: w) == 8)
        #expect(ViewerFilm.hit(20, index: 0, total: 40, width: w) == nil, "前面没有图的地方")
        #expect(FilmMath.scrub(10, -64, total: 40) == 12 && FilmMath.scrub(10, 32, total: 40) == 9 && FilmMath.scrub(1, 900, total: 40) == 0 && FilmMath.scrub(38, -900, total: 40) == 39)
    }
    @Test func 字什么时候收什么时候露() async {
        let c = CaptionClock(); var asked: [Double] = [], open = false
        c.sleep = { s in asked.append(s); while !open, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(2)) } }
        c.fresh(); await until { asked.count == 1 }; #expect(asked == [5] && c.shown && c.waiting)
        c.moved(.inside); #expect(asked.count == 1, "在图里怎么晃都不重新计时")
        c.moved(.outside); await until { asked.count == 2 }; #expect(asked.last == 1.5)
        open = true; await until { !c.shown }; #expect(!c.shown && !c.waiting, "收了以后不留定时")
        c.moved(.inside); #expect(!c.shown && !c.waiting, "收了以后，回到图上不会又冒出来")
        c.moved(.near); #expect(c.shown && !c.waiting, "靠近底下：露出来一直在")
        open = false; c.moved(.inside); #expect(c.waiting); c.stop(); #expect(!c.waiting)
        let pic = CGRect(x: 100, y: 50, width: 400, height: 500)
        #expect(CaptionClock.spot(CGPoint(x: 200, y: 100), picture: pic, height: 800) == .inside && CaptionClock.spot(CGPoint(x: 20, y: 100), picture: pic, height: 800) == .outside && CaptionClock.spot(CGPoint(x: 200, y: 660), picture: pic, height: 800) == .near)
    }
    @Test func 真的一串图翻到哪跟到哪关了不留() async throws {
        setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1)
        let app = AppModel(); await app.store.start(); app.store.stop()
        var found: (all: [Viewing], i: Int)?
        for g in app.store.groups { await app.store.open(g.id); let a = MediaGallery.items(app); if a.count > 2, let i = a.firstIndex(where: { !ViewerCaption.text($0, app).isEmpty && !MediaGallery.isVideo($0) }) { found = (a, i); break } }
        let f = try #require(found, "演示数据里有带字的图")
        let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled], backing: .buffered, defer: true); host.isReleasedWhenClosed = false
        let s = ViewerStage(live: false); s.mainWindow = { host }; s.giveBack = { _ in }; s.attach(app)
        app.ui.viewer = f.all[f.i]; s.sync()
        let m = try #require(s.model); #expect(m.around.count == f.all.count && m.index == f.i && !m.caption.isEmpty && m.clock.shown && m.clock.waiting)
        let other = try #require(f.all.indices.first { $0 != f.i && ViewerCaption.text(f.all[$0], app).isEmpty }, "也有不带字的")
        app.ui.viewer = f.all[other]; s.sync(); #expect(m.index == other && m.caption.isEmpty && !m.clock.waiting, "没有字的图不计时")
        #expect(ViewerCaption.text(FacePeek.viewing("/m?u=a", ViewSource(uid: "u", name: "示例")), app).isEmpty)
        app.ui.viewer = f.all[f.i]; s.sync(); s.closePlainly(app); #expect(!m.clock.waiting, "关了不留定时")
    }
    @Test func 转发开的是选会话那个面板() async throws {
        setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1)
        let app = AppModel(); await app.store.start(); app.store.stop()
        let g = try #require(app.store.groups.first { $0.name.contains("新人问答") }); await app.store.open(g.id)
        let v = try #require(MediaGallery.items(app).first { !MediaGallery.isVideo($0) }); app.ui.viewer = v
        ViewerActions.run(.forward, v, app, video: nil, window: nil)
        #expect(app.ui.viewer == nil)
        guard case let .forward(chat, seqs)? = app.ui.sheet else { Issue.record("没有打开转发面板"); return }
        #expect(chat == g.id && seqs == [v.from.seq], "和右键菜单里的转发是同一个面板，能不能发由它那道只读检查管")
    }
}
