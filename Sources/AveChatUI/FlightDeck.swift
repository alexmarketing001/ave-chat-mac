import SwiftUI
import AppKit

/// 盖在整个窗口最上面的一层空的：飞着的字、飞着的表情都放在这里。不接鼠标，读屏看不见，没东西飞时什么都不画。
/// 不能直接加在窗口的内容视图上：那是 SwiftUI 的，它只认自己摆的，外面塞进去的不会画出来
struct FlightDeck: NSViewRepresentable {
    final class Deck: NSView {
        private struct Weak { weak var it: Deck? }
        private static var all: [Weak] = []
        override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true; setAccessibilityElement(false); Self.all = Self.all.filter { $0.it != nil } + [Weak(it: self)] }
        required init?(coder: NSCoder) { fatalError() }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        static func of(_ w: NSWindow?) -> Deck? { w.flatMap { w in all.lazy.compactMap(\.it).first { $0.window === w } } }
        /// 放上去的一块，和这一层一样大
        func stage() -> Stage {
            let v = Stage(frame: bounds); v.autoresizingMask = [.width, .height]; v.wantsLayer = true; v.setAccessibilityElement(false); addSubview(v); return v
        }
    }
    /// 坐标左下角为原点，和窗口一样
    final class Stage: NSView { override func hitTest(_ p: NSPoint) -> NSView? { nil } }
    func makeNSView(context: Context) -> Deck { Deck(frame: .zero) }
    func updateNSView(_ v: Deck, context: Context) {}
}
