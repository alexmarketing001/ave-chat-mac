import AppKit
import SwiftUI
import Testing
@testable import ChatCore
@testable import AveChatUI

@MainActor @Suite(.serialized) struct 删除碎成小点 {
    init() { Motion.forced = false }
    @Test func 只有自己删的_不太高_不太多才碎() {
        let d = Dust(); var t = 100.0; d.clock = { t }
        #expect(d.take("g", [("m1", 40)]).isEmpty, "别人撤回的")
        d.expect("g", [1, 2, 3]); #expect(d.take("h", [("m1", 40)]).isEmpty && d.take("g", [("m1", 40), ("m2", 400), ("m9", 40)]) == ["m1"], "太高的、别的会话的不算")
        #expect(d.take("g", [("m1", 40)]).isEmpty, "用过就没了")
        d.forget("g", [3]); #expect(d.take("g", [("m3", 40)]).isEmpty, "撤回没成")
        d.expect("g", [5]); t += 11; #expect(d.take("g", [("m5", 40)]).isEmpty, "过期了")
        d.expect("g", Array(1...11)); #expect(d.take("g", (1...11).map { ("m\($0)", 40) }).isEmpty, "一次太多")
        d.expect("g", [1]); Motion.forced = true; #expect(d.take("g", [("m1", 40)]).isEmpty); Motion.forced = false
    }
    private func block(_ w: Int, _ h: Int) -> CGImage {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h)); return c.makeImage()!
    }
    @Test func 只留画着东西的那一段() {
        let c = CGContext(data: nil, width: 800, height: 80, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1)); c.fill(CGRect(x: 40, y: 0, width: 200, height: 80))
        let t = DustView.trim(c.makeImage()!, NSRect(x: 0, y: 10, width: 400, height: 40), 2)
        #expect(t.frame == NSRect(x: 18, y: 10, width: 104, height: 40) && t.image.width == 208, "\(t.frame)")
        let full = NSRect(x: 0, y: 0, width: 200, height: 40); #expect(DustView.trim(block(400, 80), full, 2).frame == full)
    }
    /// 需要显卡：没有的机器上这几条跳过
    @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil)) func 一开始和原来一样_从左往右散_最后什么都不剩() throws {
        let k = try #require(Dust.build(), "着色器编不过"), v = try #require(DustView([(block(400, 80), NSRect(x: 0, y: 100, width: 200, height: 40))], scale: 2, k)); defer { v.leave() }
        #expect(v.frame == NSRect(x: -70, y: 30, width: 340, height: 180))
        func ink(_ t: Double) throws -> (all: Double, left: Double, right: Double, inside: Double) {
            let s = try #require(v.still(t)); var a = 0.0, l = 0.0, r = 0.0, i = 0.0
            for y in 0..<s.height { for x in 0..<s.width { let p = Double(s.bytes[(y * s.width + x) * 4 + 3]) / 255; a += p; if y >= 140, y < 220 { i += p; if x >= 140, x < 240 { l += p } else if x >= 440, x < 540 { r += p } } } }
            return (a, l, r, i)
        }
        let full = 400.0 * 80, a = try ink(0), b = try ink(0.45), c = try ink(1.2), e = try ink(Dust.sweep + Dust.life.1)
        #expect(abs(a.all - full) < full * 0.02 && abs(a.inside - full) < full * 0.02, "头一格严丝合缝 \(a.all)")
        #expect(b.left < b.right * 0.8 && b.all < a.all && b.all > full * 0.2, "左边先散 \(b)"); #expect(c.all < b.all); #expect(e.all == 0, "走完一点不剩 \(e.all)")
    }
    @Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil)) func 列表里删一条_盖一层碎屑_到点收掉() async throws {
        let s = Stand((1...20).map { row($0) }), n = DustView.alive; s.d.faces.hooks.chat = "g"
        Dust.shared.warm(); for _ in 0..<500 where Dust.shared.kit == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(Dust.shared.kit != nil)
        Dust.shared.expect("g", [18]); s.set((1...20).filter { $0 != 18 }.map { row($0) })
        let v = try #require(s.d.table.subviews.compactMap { $0 as? DustView }.first); #expect(DustView.alive == n + 1 && v.hitTest(.zero) == nil)
        for _ in 0..<500 where v.superview != nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(v.superview == nil && DustView.alive == n, "没有漏收")
        s.set((1...19).filter { $0 != 18 }.map { row($0) }); #expect(!s.d.table.subviews.contains { $0 is DustView }, "不是自己删的照旧淡出")
    }
}

@MainActor @Suite(.serialized) struct 表情飞过去 {
    init() { Motion.forced = false }
    private func window() -> NSWindow { let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.borderless], backing: .buffered, defer: false); w.isReleasedWhenClosed = false; w.contentView!.wantsLayer = true; w.contentView!.addSubview(FlightDeck.Deck(frame: w.contentView!.bounds)); return w }
    @Test func 远近时间_弧线往上拱() {
        #expect(EmojiFlight.time(.zero, .zero) == EmojiFlight.quick && EmojiFlight.time(.zero, CGPoint(x: 3000, y: 0)) == EmojiFlight.slow)
        let c = EmojiFlight.bend(CGPoint(x: 100, y: 300), CGPoint(x: 200, y: 80)); #expect(c.x == 150 && c.y > 300)
    }
    @Test func 等落点_到了叫一声_不留东西() async {
        let f = EmojiFlight(), w = window(), spot = NSView(frame: NSRect(x: 40, y: 40, width: 16, height: 16)); w.contentView!.addSubview(spot); var done = 0
        f.aim("g", 7, "👍", from: NSPoint(x: 300, y: 200), in: w); #expect(f.expects("g", 7, "👍") && !f.expects("g", 8, "👍") && !f.expects("g", 7, "🔥"))
        #expect(f.land(on: spot, EmojiFlight.key("g", 7, "👍")) { done += 1 } && f.flying == 1 && !f.expects("g", 7, "👍") && FlightDeck.Deck.of(w)!.subviews.count == 1)
        for _ in 0..<200 where done == 0 || !FlightDeck.Deck.of(w)!.subviews.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(done == 1 && f.flying == 0 && FlightDeck.Deck.of(w)!.subviews.isEmpty)
    }
    @Test func 等太久_减弱动态_不在屏幕上都不飞() {
        let f = EmojiFlight(), w = window(); var t = 10.0; f.clock = { t }
        f.aim("g", 7, "👍", from: .zero, in: w); t += 1; #expect(!f.expects("g", 7, "👍"))
        Motion.forced = true; f.aim("g", 7, "👍", from: .zero, in: w); #expect(!f.expects("g", 7, "👍")); Motion.forced = false
        f.aim("g", 7, "👍", from: .zero, in: w); #expect(!f.land(on: NSView(frame: NSRect(x: 0, y: 0, width: 9, height: 9)), EmojiFlight.key("g", 7, "👍")) {})
    }
}
