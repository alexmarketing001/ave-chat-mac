import Testing
import AppKit
@testable import AveChatUI

@MainActor @Suite struct 面板从按钮长出来 {
    private var steps: [Double] { stride(from: 0, through: 0.7, by: 0.005).map { $0 } }

    @Test func 从零开始_到点就到位_宽高稍微冲过一点() {
        #expect(SheetGrow.stage(0) == .init(place: 0, width: 0, height: 0, fade: 0) && SheetGrow.stage(SheetGrow.open) == .init())
        let l = steps.map(SheetGrow.stage)
        #expect(l.map(\.width).max()! > 1.005 && l.map(\.width).max()! < 1.06 && l.map(\.height).max()! < 1.06 && l.map(\.place).max()! < 1.03)
        #expect(l.map(\.fade).max()! <= 1, "淡入不回弹")
        // 换到「到位」的那一刻看不出跳
        let end = SheetGrow.stage(SheetGrow.open - 0.0001); #expect(abs(end.width - 1) < 0.002 && abs(end.height - 1) < 0.002 && abs(end.place - 1) < 0.002)
    }
    @Test func 关掉只往回走_不回弹_最后收干净() {
        for from in [1.0, 0.12] {
            let a = SheetGrow.stage(from), l = stride(from: 0, through: SheetGrow.close, by: 0.005).map { SheetGrow.back(a, $0) }
            #expect(SheetGrow.back(a, 0) == a && SheetGrow.back(a, SheetGrow.close) == .init(place: 0, width: 0, height: 0, fade: 0))
            #expect(zip(l, l.dropFirst()).allSatisfy { $0.width >= $1.width && $0.place >= $1.place && $0.fade >= $1.fade && $1.width >= 0 }, "开到一半关也接得上")
        }
    }
    @Test func 大小从按钮到面板() {
        let b = CGSize(width: 36, height: 36), p = CGSize(width: 420, height: 560)
        #expect(SheetGrow.size(.init(place: 0, width: 0, height: 0, fade: 0), from: b, last: p) == b && SheetGrow.size(.init(), from: b, last: p) == p)
    }
    @Test func 只有刚点的那一下算来源() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: .borderless, backing: .buffered, defer: false), other = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; other.isReleasedWhenClosed = false
        func click(_ t: NSEvent.EventType, _ w: NSWindow) -> NSEvent { NSEvent.mouseEvent(with: t, location: NSPoint(x: 100, y: 500), modifierFlags: [], timestamp: 10, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
        #expect(SheetSource.now(in: w, event: nil) == nil && SheetSource.now(in: nil, event: click(.leftMouseUp, w)) == nil)
        #expect(SheetSource.now(in: w, event: click(.rightMouseDown, w), at: 10.1) == nil, "右键菜单里的不算")
        #expect(SheetSource.now(in: w, event: click(.leftMouseUp, w), at: 12) == nil, "早就过去的不算")
        let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 10, windowNumber: w.windowNumber, context: nil, characters: "n", charactersIgnoringModifiers: "n", isARepeat: false, keyCode: 45)
        #expect(SheetSource.now(in: w, event: key, at: 10.1) == nil)
        // 假事件不一定找得到自己的窗口：找得到时才比位置
        let e = click(.leftMouseUp, w); if e.window === w { #expect(SheetSource.now(in: w, event: e, at: 10.1) == CGRect(x: 82, y: 82, width: 36, height: 36) && SheetSource.now(in: other, event: e, at: 10.1) == nil) }
    }
}
