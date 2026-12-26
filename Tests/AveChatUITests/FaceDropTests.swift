import AppKit
import SwiftUI
import Testing
import ChatCore
@testable import AveChatUI

@MainActor @Suite(.serialized) struct 头像拉开变大图 {
    private func make(ready: Bool = true) -> (FaceDrop, () -> Int) {
        let d = FaceDrop(); var taps = 0
        d.ready = ready; d.dragging = { true }; d.tap = { taps += 1 }; return (d, { taps })
    }
    private func until(_ f: () -> Bool) async { for _ in 0..<150 where !f() { try? await Task.sleep(for: .milliseconds(10)) } }
    @Test func 拉过十二点震一下展开滚四点收回() async {
        let (d, taps) = make()
        d.moved(-6); #expect(d.pull == 6 && !d.open && d.wide && taps() == 0)
        d.moved(-12); d.moved(-12); await until { d.open }; #expect(d.open && d.pull == 0 && taps() == 1, "只震一下")
        d.moved(-9); d.moved(0); d.moved(4); #expect(d.open, "弹回来、只滚了一点点：还开着")
        d.moved(5); #expect(!d.open && d.wide, "正在收：大图还画着")
        await until { !d.wide }; #expect(!d.wide)
        d.moved(-12); #expect(!d.open && d.pull == 0, "收回那一下的回弹不会又拉开"); d.moved(0); d.moved(-12); await until { d.open }; #expect(d.open)
    }
    @Test func 惯性冲过头不算有人拉() async {
        let (d, taps) = make(); d.dragging = { false }
        d.moved(-12); try? await Task.sleep(for: .milliseconds(30)); #expect(!d.open && d.pull == 0 && taps() == 0)
        d.dragging = { true }; d.moved(-8); d.dragging = { false }; d.moved(-3); #expect(d.pull == 3, "松手弹回去，头像跟着变小"); d.moved(0); #expect(d.pull == 0 && !d.wide)
    }
    @Test func 图太小不展开() async {
        let (d, taps) = make(ready: false); d.moved(-12); try? await Task.sleep(for: .milliseconds(30))
        #expect(!d.open && !d.wide && d.pull == 12 && taps() == 0, "头像跟着手长一点，但不展开")
        #expect(!FaceDropMath.opens(CGSize(width: 640, height: 299)) && FaceDropMath.opens(CGSize(width: 300, height: 300)) && !FaceDropMath.opens(nil))
    }
    @Test func 展开多高() {
        #expect(FaceDropMath.height(CGSize(width: 400, height: 800)) == 300 && FaceDropMath.height(CGSize(width: 800, height: 600)) == 360, "宽的四分之三，但不超过看得见的六成")
        #expect(FaceDropMath.snap == 12 && FaceDropMath.swell == 0.15 && FaceDropMath.back == 4 && FaceDropMath.grow == 0.2 && FaceDropMath.round == 0.25)
    }
    @Test func 真的页面上撑满一条再收回去() async throws {
        setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1)
        let app = AppModel(); await app.store.start(); app.store.stop()
        // 群资料下面的名单是用到才摆的，总高会估来估去：拿整页都摆出来的个人资料量
        let g = try #require(app.store.groups.first { $0.name.contains("新人问答") }); await app.store.open(g.id)
        let who = try #require(app.store.people.values.first { $0.avatarURL.contains("640x640") })
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: .borderless, backing: .buffered, defer: false); w.isReleasedWhenClosed = false
        let v = NSHostingView(rootView: PersonPage(uid: who.id).environment(app).environment(\.imageLoader, app.loader).frame(width: 800, height: 600)); v.sizingOptions = []; w.contentView = v; defer { w.contentView = nil }
        func doc(_ v: NSView) -> NSView? { (v as? NSScrollView)?.documentView ?? v.subviews.lazy.compactMap(doc).first }
        await until { v.layoutSubtreeIfNeeded(); return FaceDrop.latest?.ready == true && FaceDrop.latest?.room.height ?? 0 > 0 }
        let d = try #require(FaceDrop.latest)
        // 下面的名单还在一段一段地摆：等高度停下来再量
        var was: CGFloat = 0, same = 0
        for _ in 0..<200 where same < 15 { v.layoutSubtreeIfNeeded(); let h = doc(v)?.frame.height ?? 0; same = h == was ? same + 1 : 0; was = h; try? await Task.sleep(for: .milliseconds(10)) }
        #expect(d.ready && d.room.width == 800)
        d.set(true); let more = FaceDropMath.height(d.room) - FaceDropMath.top - FaceDropMath.size
        await until { v.layoutSubtreeIfNeeded(); return abs((doc(v)?.frame.height ?? 0) - was - more) < 1 }; #expect(abs(doc(v)!.frame.height - was - more) < 1, "下面的内容让出一条大图的高")
        d.set(false); await until { v.layoutSubtreeIfNeeded(); return abs((doc(v)?.frame.height ?? 0) - was) < 1 }; #expect(abs(doc(v)!.frame.height - was) < 1)
    }
}
