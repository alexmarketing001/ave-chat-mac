import AppKit

/// 整页盖着时，键盘焦点该在哪。
/// 盖住的那层一直留在窗口里（藏起来的话消息表格会把行全拆掉，返回时要重建），鼠标点不到它，但按 Tab 照样会走进它的输入框：
/// 接着打的字就进了看不见的草稿。这里盯着窗口的焦点，一落进被盖住的那层就挪走
@MainActor final class PageFocus {
    private enum Landing { case none, first, last }
    private weak var slide: SlideView?, window: NSWindow?
    private var watch: NSKeyValueObservation?, keys: Any?
    private var landing = Landing.none

    func start(_ s: SlideView) {
        slide = s
        guard let w = s.window else {
            // 整页重建（换主色）时还没放进窗口：等一拍再听
            DispatchQueue.main.async { [weak self, weak s] in MainActor.assumeIsolated { if let self, let s, self.slide === s, s.window != nil { self.start(s) } } }
            return
        }
        // 盖上来的那一刻焦点还在下面的输入框里：拿走
        DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.fix() } }
        guard window !== w else { return }
        unhook(); window = w
        watch = w.observe(\.firstResponder) { [weak self] _, _ in MainActor.assumeIsolated { self?.moved() } }
        // 焦点是晚一拍才挪的。按 Tab 以后紧跟着的那个字可能已经排在队里了，等不到那一拍：每次按键之前再看一眼
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in MainActor.assumeIsolated { if let self, e.window === self.window { self.fix() } }; return e }
    }
    func stop() { slide = nil; unhook() }
    private func unhook() { watch = nil; window = nil; landing = .none; if let keys { NSEvent.removeMonitor(keys) }; keys = nil }

    private func moved() {
        guard strayed else { return }
        // 按 Tab 走过来的：绕回页面里的第一个框（Shift+Tab 是最后一个）。别处硬塞过来的：只拿走，不自作主张给谁
        let e = NSApp?.currentEvent, tab = e?.type == .keyDown && e?.keyCode == 48
        landing = !tab ? .none : e?.modifierFlags.contains(.shift) == true ? .last : .first
        // 这时窗口还在换焦点的半路上，不能当场再换一次
        DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.fix() } }
    }
    private var strayed: Bool { window.flatMap(Self.view).map(SlideView.covers) ?? false }
    private func fix() {
        guard strayed, let window else { return }
        let l = slide?.top.page.map(Self.boxes) ?? []
        let to = landing == .first ? l.first : landing == .last ? l.last : nil
        landing = .none; window.makeFirstResponder(to)
    }

    /// 焦点在哪个框里。单行的框打字时，焦点其实在窗口借给它的编辑器上
    static func view(_ w: NSWindow) -> NSView? {
        let r = w.firstResponder
        if let t = r as? NSTextView, t.isFieldEditor { return t.delegate as? NSView ?? t }
        return r as? NSView
    }
    /// 正在整页以外的框里打字，并且已经有字了（会话列表、通讯录的搜索框）：这时 Esc 先归它，清空以后再按才退整页
    static func typingBeside(_ w: NSWindow?) -> Bool {
        guard let w, let v = view(w), let t = w.firstResponder as? NSTextView, t.isFieldEditor, !t.string.isEmpty else { return false }
        return !SlideView.holds(v)
    }
    /// 这一页里按 Tab 能走到的框
    private static func boxes(_ v: NSView) -> [NSView] { v is NSTextField || v is NSTextView ? (v.canBecomeKeyView ? [v] : []) : v.subviews.flatMap(boxes) }
}
