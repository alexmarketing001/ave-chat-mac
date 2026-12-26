import AppKit
import SwiftUI
import Testing
@testable import ChatCore
@testable import AveChatUI

private func row(_ n: Int, _ extra: String = "") -> Row {
    .message(ChatMessage(try! JSONValue(data: Data(#"{"msg_seq":\#(n),"sender_user_id":"b","sent_at":5,"body":[{"type":"text","text":"x"}]\#(extra)}"#.utf8))), mine: false, joined: false, time: "", atMe: false)
}

@Suite struct 左滑认手势 {
    private typealias S = SwipeBack.Sample
    /// 每一步：手指横着、竖着各走多少（往左是负的 dx）
    private func run(_ s: inout SwipeLeft, _ steps: [(CGFloat, CGFloat)], end: SwipeBack.Kind? = .ended, can: Bool = true) -> [SwipeBack.Verdict] {
        var out: [SwipeBack.Verdict] = [], t = 1.0
        for (i, x) in steps.enumerated() { t += 0.01; out.append(s.feed(S(dx: x.0, dy: x.1, kind: i == 0 ? .began : .changed, at: t), can: { can })) }
        if let end { out.append(s.feed(S(dx: 0, dy: 0, kind: end, at: t + 0.01), can: { can })) }
        return out
    }
    @Test func 往左滑接管_松手报走了多远() {
        var s = SwipeLeft()
        #expect(run(&s, [(-2, 0), (-6, 1), (-60, 0), (-50, 3)]) == [.hold, .grab(8), .drag(68), .drag(118), .release(118, speed: 0, cancelled: false)])
        #expect(s.feed(S(dx: -9, dy: 0, kind: .momentum, at: 2), can: { true }) == .swallow, "惯性不能再滚列表")
        #expect(s.feed(S(dx: 0, dy: 0, kind: .momentumEnded, at: 3), can: { true }) == .swallow && !s.coasting)
    }
    @Test func 竖着滑一下都不扣() {
        var s = SwipeLeft(); #expect(run(&s, [(0, 3), (-1, 20), (-40, 0)]) == [.pass, .pass, .pass, .pass])
        #expect(run(&s, [(-1, 0), (-1, 9), (-30, 0)]) == [.hold, .giveBack, .pass, .pass], "头一下看不清，第二下认出是竖的就还回去")
        #expect(run(&s, [(-1, 0)]) == [.hold, .giveBack], "点了一下就抬手")
    }
    @Test func 往右滑不管_那是返回上一页() {
        var s = SwipeLeft(); #expect(run(&s, [(3, 0), (30, 0)]) == [.pass, .pass, .pass])
        #expect(run(&s, [(-1, 0), (12, 0)]) == [.hold, .giveBack, .pass])
    }
    @Test func 不让滑的时候全放行_取消不算松手() {
        var s = SwipeLeft(); #expect(run(&s, [(-5, 0), (-80, 0)], can: false) == [.pass, .pass, .pass])
        #expect(run(&s, [(-9, 0), (-9, 0), (-110, 0)], end: .cancelled).last == .release(128, speed: 0, cancelled: true))
    }
    @Test func 过了线越拉越紧_最多一百二() {
        #expect(SwipeLeft.pull(-5) == 0 && SwipeLeft.pull(40) == 40 && SwipeLeft.pull(100) == 100)
        let v = stride(from: 100.0, through: 600, by: 20).map { SwipeLeft.pull($0) }
        #expect(zip(v, v.dropFirst()).allSatisfy { $0 < $1 } && v.last! < 120 && v.last! > 119)
    }
}

@MainActor @Suite struct 左滑回复 {
    private func make() -> (MessageTableDriver, NSWindow) {
        Motion.forced = false
        let d = MessageTableDriver(); d.view = { _ in AnyView(Color.gray.frame(height: 60)) }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView!.wantsLayer = true; d.scroll.frame = w.contentView!.bounds; w.contentView!.addSubview(d.scroll); w.contentView!.layoutSubtreeIfNeeded()
        d.update((1...5).map { row($0) }, toEnd: 0); w.contentView!.layoutSubtreeIfNeeded(); d.table.layoutSubtreeIfNeeded(); return (d, w)
    }
    @Test func 行跟着手走_箭头在露出来的那块正中_松手回去() throws {
        let (d, w) = make(); for i in 0..<5 { _ = d.table.rowView(atRow: i, makeIfNecessary: true) }; d.swipe.begin("m3"); d.swipe.drag(60)
        let v = try #require(d.table.rowView(atRow: 2, makeIfNecessary: false)), b = try #require(d.swipe.badge)
        let a = try #require(v.layer?.animation(forKey: SwipeReply.key) as? CABasicAnimation); #expect(a.toValue as? CGFloat == -60 && a.isAdditive)
        #expect(b.superview === d.table && abs(b.frame.midX - (520 - 30)) < 0.5 && abs(b.frame.midY - d.table.rect(ofRow: 2).midY) < 0.5 && b.frame.width == 33 && b.hitTest(.zero) == nil)
        #expect(d.table.rowView(atRow: 1, makeIfNecessary: false)?.layer?.animation(forKey: SwipeReply.key) == nil, "别的行不动")
        d.swipe.release(cancelled: false)
        let back = try #require(v.layer?.animation(forKey: SwipeReply.key) as? CABasicAnimation); #expect(back.fromValue as? CGFloat == -60 && back.toValue as? CGFloat == 0 && back.duration == 0.2)
        #expect(d.swipe.badge == nil && d.swipe.row == nil && d.swipe.offset == 0); _ = w
    }
    @Test func 过线才算_来回过线各震一次() {
        let (d, w) = make(); var ticks = 0; d.swipe.hooks.tick = { ticks += 1 }
        d.swipe.begin("m2"); d.swipe.drag(99); #expect(!d.swipe.ready && ticks == 0)
        d.swipe.drag(101); d.swipe.drag(140); #expect(d.swipe.ready && ticks == 1)
        d.swipe.drag(80); #expect(!d.swipe.ready); d.swipe.drag(105); #expect(ticks == 2); _ = w
    }
    @Test func 真的手势走一遍() throws {
        let (d, w) = make(); var got: [Int] = [], can = true; d.swipe.hooks = .init(can: { can }, reply: { got.append($0.seq) }, tick: {})
        func swipe(_ dx: Int32, _ n: Int, up: CGFloat = 0) -> [Bool] {
            func e(_ dx: Int32, _ phase: Int64) -> NSEvent {
                let c = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: dx, wheel3: 0)!
                c.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1); c.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
                // 没有窗口的事件给的是屏幕坐标：对准第 3 条
                let r = d.table.convert(d.table.rect(ofRow: 2), to: nil), p = w.convertPoint(toScreen: NSPoint(x: r.midX, y: r.midY)); c.location = CGPoint(x: p.x, y: NSScreen.screens[0].frame.maxY - p.y); return NSEvent(cgEvent: c)!
            }
            func hand(_ e: NSEvent) -> Bool { ScrollTurns.hand(e, to: [d.swipe]) }
            return [hand(e(dx, 1))] + (1..<n).map { _ in hand(e(dx, 2)) } + [hand(e(0, 4))]
        }
        #expect(swipe(-15, 10).allSatisfy { $0 } && got == [3])
        #expect(swipe(-15, 5).allSatisfy { $0 } && got == [3], "没到线就松手：只是弹回去")
        can = false; #expect(swipe(-15, 10).allSatisfy { !$0 } && got == [3]); _ = w
    }
    @Test func 能回复的才让滑() {
        #expect(SwipeReply.target(row(3))?.seq == 3)
        #expect(SwipeReply.target(.day(key: 1, label: "今天")) == nil && SwipeReply.target(nil) == nil && SwipeReply.target(.tip(seq: 3, text: "撤回", time: "")) == nil)
        let gone = ChatMessage(try! JSONValue(data: Data(#"{"msg_seq":3,"sender_user_id":"b","sent_at":5,"recalled":true}"#.utf8)))
        #expect(SwipeReply.target(.message(gone, mine: false, joined: false, time: "", atMe: false)) == nil)
    }
    @Test func 滑着的那条没了就收掉_还在就跟过去() {
        let (d, w) = make(); d.swipe.begin("m3"); d.swipe.drag(50)
        d.update((2...5).map { row($0) }, toEnd: 0); #expect(d.swipe.row == "m3" && abs(d.swipe.badge!.frame.midY - d.table.rect(ofRow: 1).midY) < 0.5)
        d.update((4...5).map { row($0) }, toEnd: 0); #expect(d.swipe.row == nil && d.swipe.badge == nil); _ = w
    }
    @Test func 离开窗口就不听了() {
        let n = SwipeReply.alive, (d, w) = make(); #expect(SwipeReply.alive == n + 1)
        d.scroll.removeFromSuperview(); #expect(SwipeReply.alive == n); _ = w
    }
}
