import SwiftUI
import AppKit
import ScreenCaptureKit

/// 截图检查：拍屏幕上真正合成出来的窗口（液态玻璃的折射、高光离屏画不出来）。
/// 用的是系统专门给应用拍自己窗口的接口，只看得到本进程的窗口，不需要、也不会去要录屏权限。要 macOS 14.4
///   winshot:图片路径          主窗口连同它的面板
///   burst:图片前缀,张数,毫秒   隔这么久拍一张，看动画中间的样子。后面接「|命令:参数」：一边做这个命令一边拍，能拍到动画的头几帧
extension Probe {
    /// 系统自己画的按钮、开关、滑杆不看 SwiftUI 的环境，只问窗口是不是在最前：不在就退成灰的。
    /// 截图检查不能去抢用户的焦点，就让窗口照「在最前」回答。只在截图检查时用；AVE_CHAT_INACTIVE=1 看退到后面的样子
    static func lookActive(_ w: NSWindow) {
        guard ProcessInfo.processInfo.environment["AVE_CHAT_INACTIVE"] == nil else { return }
        let yes: @convention(block) (AnyObject) -> Bool = { _ in true }
        for n in ["hasKeyAppearance", "hasMainAppearance", "_hasActiveAppearance", "_hasActiveControls", "_hasActiveAppearanceIgnoringKeyFocus", "_hasKeyAppearance", "_hasMainAppearance"] { if let m = class_getInstanceMethod(NSWindow.self, NSSelectorFromString(n)) { method_setImplementation(m, imp_implementationWithBlock(yes)) } }
        for n in ["acquireKeyAppearance", "acquireMainAppearance"] where w.responds(to: NSSelectorFromString(n)) { w.perform(NSSelectorFromString(n)) }
        func redraw(_ v: NSView) { v.needsDisplay = true; v.needsLayout = true; v.subviews.forEach(redraw) }
        w.contentView.map(redraw)
    }
    static func winShot(_ path: String) async {
        guard let img = await grab() else { print("PROBE winshot：没有拍到"); return }
        save(img, path)
    }
    static func burst(_ all: String, _ app: AppModel) async {
        let two = all.split(separator: "|", maxSplits: 1).map(String.init), arg = two[0]
        if two.count > 1 { let c = two[1].split(separator: ":", maxSplits: 1).map(String.init); Task { await exec(c[0], c.count > 1 ? c[1] : "", app) } }
        let p = arg.split(separator: ",").map(String.init), n = max(1, Int(p.count > 1 ? p[1] : "") ?? 6), gap = Double(p.count > 2 ? p[2] : "") ?? 40
        // 先全拍下来再存：存图慢，会把动画错过去
        var got: [CGImage] = []
        for _ in 0..<n { if let i = await grab() { got.append(i) }; try? await Task.sleep(for: .milliseconds(gap)) }
        for (i, img) in got.enumerated() { save(img, "\(p[0])-\(i).png") }
    }
    private static func save(_ img: CGImage, _ path: String) { try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path)) }
    /// 看大图时：大图窗口叠在主窗口上面（检查时两个窗口的左上角对齐），飞到一半的样子才看得全
    private static func grab() async -> CGImage? {
        guard let v = ViewerStage.shared.window, v.isVisible, let w = window else { return await grab(window) }
        guard let top = await grab(v) else { return nil }
        guard let under = await grab(w), let c = CGContext(data: nil, width: top.width, height: top.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return top }
        c.setFillColor(CGColor(gray: 0.45, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: top.width, height: top.height))
        c.draw(under, in: CGRect(x: 0, y: top.height - under.height, width: under.width, height: under.height))
        c.draw(top, in: CGRect(x: 0, y: 0, width: top.width, height: top.height))
        return c.makeImage()
    }
    private static func grab(_ w: NSWindow?) async -> CGImage? {
        guard #available(macOS 14.4, *), let w, let all = try? await SCShareableContent.currentProcess,
              let mine = all.windows.first(where: { Int($0.windowID) == w.windowNumber }) else { return nil }
        let c = SCStreamConfiguration()
        c.width = Int(w.frame.width * 2); c.height = Int(w.frame.height * 2); c.showsCursor = false; c.includeChildWindows = true; c.ignoreShadowsSingleWindow = true
        return try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: mine), configuration: c)
    }
}

/// 截图检查全程待在后台，不能碍着用电脑的人：不进程序坞、不会成为当前应用、不接真鼠标；
/// 窗口一出生就压在所有窗口底下，而且只有两个点搭在屏幕右下角。拍图照样拍得到整个窗口。
/// AVE_CHAT_BACK=under：整个窗口留在屏幕里（还是压在最底下），量动画、量滚动时用，完全挪出去系统会停掉刷新
public enum Backstage {
    static let on = ProcessInfo.processInfo.environment["AVE_CHAT_DO"] != nil
    private static let under = ProcessInfo.processInfo.environment["AVE_CHAT_BACK"] == "under"
    /// 要赶在建窗口之前（main.swift 里最先调）
    @MainActor public static func enter() {
        guard on else { return }
        NSApplication.shared.setActivationPolicy(.accessory)
        for n in [NSWindow.didMoveNotification, NSWindow.didResizeNotification, NSWindow.didUpdateNotification, NSWindow.didChangeOcclusionStateNotification] {
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: nil) { note in MainActor.assumeIsolated { if let w = note.object as? NSWindow { place(w) } } }
        }
    }
    /// 这么大的窗口挪到哪儿：只剩两个点搭在屏幕角上
    @MainActor static func corner(_ s: NSSize) -> NSPoint? { NSScreen.screens.max(by: { $0.frame.maxX < $1.frame.maxX }).map { NSPoint(x: $0.frame.maxX - 2, y: $0.frame.minY - s.height + 2) } }
    @MainActor static func place(_ w: NSWindow) {
        guard on, !(w.className.contains("StatusBar")) else { return }
        if w.level.rawValue != -1 { w.level = NSWindow.Level(rawValue: -1) }
        if !w.ignoresMouseEvents { w.ignoresMouseEvents = true }
        let b: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        if w.collectionBehavior != b { w.collectionBehavior = b }
        // 最右边那块屏幕的右下角：往右、往下都没有别的屏幕，不会露到旁边去。弹窗（sheet）跟着主窗口走，不用管
        // 看大图的窗口有整块屏幕那么大：不管哪种检查都挪出去，留在屏幕里会把桌面盖住
        guard (!under && w.canBecomeMain) || w is ViewerWindow, !w.isSheet, w.parent == nil, let o = corner(w.frame.size) else { return }
        if abs(w.frame.minX - o.x) > 0.5 || abs(w.frame.minY - o.y) > 0.5 { w.setFrameOrigin(o) }
    }
}
/// 挂在窗口内容上：视图一进窗口（这时窗口还没露面）就把它压下去
struct BackstageHook: NSViewRepresentable {
    final class V: NSView {
        override func viewWillMove(toWindow w: NSWindow?) { super.viewWillMove(toWindow: w); if let w { Backstage.place(w) } }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> V { V() }
    func updateNSView(_ v: V, context: Context) {}
}
