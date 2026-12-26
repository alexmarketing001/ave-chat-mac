import AppKit
import SwiftUI
import Testing
import ChatCore
@testable import AveChatUI

@MainActor @Suite struct 分段切换的透镜 {
    private let l = [CGRect(x: 0, y: 0, width: 60, height: 26), CGRect(x: 62, y: 0, width: 100, height: 26), CGRect(x: 164, y: 0, width: 60, height: 26)]
    @Test func 落在哪一段() {
        #expect(LensMath.nearest(10, l) == 0 && LensMath.nearest(63, l) == 1 && LensMath.nearest(400, l) == 2 && LensMath.nearest(-9, l) == 0 && LensMath.nearest(5, []) == nil)
        #expect(LensMath.clamp(-50, l) == 30 && LensMath.clamp(999, l) == 194 && LensMath.clamp(100, l) == 100)
        #expect(LensMath.width(30, l) == 60 && LensMath.width(112, l) == 100 && LensMath.width(71, l) == 80 && LensMath.width(194, l) == 60 && LensMath.width(0, l) == 60, "两段之间慢慢变宽")
    }
    @Test func 点得快的等滑到再落() {
        #expect(abs(LensMath.rest(gone: 0.1, moved: true) - 0.4) < 0.001 && LensMath.rest(gone: 2, moved: true) == 0 && LensMath.rest(gone: 2, moved: false) == 0)
        #expect(LensMath.big == 1.12 && LensMath.lift == 0.3 && LensMath.wait == 0.1 && LensMath.slide == 0.4 && LensMath.land == 0.45)
    }
}

/// 用真的鼠标事件按一遍：点别的一段、按住拖过去、按下又反悔
@MainActor @Suite(.serialized) struct 分段切换按得动 {
    @MainActor @Observable final class Box { var pick = 0 }
    private struct Host: View { let box: Box; var body: some View { @Bindable var b = box; GlassSegments(options: [(0, "回车发送"), (1, "另一种发送"), (2, "都不要")], selection: $b.pick).frame(width: 420, height: 80) } }
    private func stage() async -> (NSWindow, Box) {
        _ = NSApplication.shared
        let box = Box(), w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 80), styleMask: .borderless, backing: .buffered, defer: false); w.isReleasedWhenClosed = false
        let v = NSHostingView(rootView: Host(box: box)); v.sizingOptions = []; w.contentView = v; w.alphaValue = 0; w.ignoresMouseEvents = true; w.orderFrontRegardless()
        for _ in 0..<8 { v.layoutSubtreeIfNeeded(); try? await Task.sleep(for: .milliseconds(15)) }
        return (w, box)
    }
    private func send(_ w: NSWindow, _ t: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat = 40) async {
        w.sendEvent(NSEvent.mouseEvent(with: t, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        try? await Task.sleep(for: .milliseconds(20))
    }
    private func until(_ f: () -> Bool) async { for _ in 0..<60 where !f() { try? await Task.sleep(for: .milliseconds(10)) } }
    @Test func 点一下换过去() async {
        let (w, box) = await stage(); defer { w.orderOut(nil) }
        await send(w, .leftMouseDown, 210); await send(w, .leftMouseUp, 210); await until { box.pick == 1 }; #expect(box.pick == 1)
    }
    @Test func 按住拖到头() async {
        guard GlassLook.native, !Motion.reduced else { return }
        let (w, box) = await stage(); defer { w.orderOut(nil) }
        await send(w, .leftMouseDown, 120); for x in stride(from: 130, through: 330, by: 20) { await send(w, .leftMouseDragged, CGFloat(x)) }
        #expect(box.pick == 0, "没松手不算"); await send(w, .leftMouseUp, 330); await until { box.pick == 2 }; #expect(box.pick == 2)
    }
}
