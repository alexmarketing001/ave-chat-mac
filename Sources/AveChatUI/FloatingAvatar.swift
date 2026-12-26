import SwiftUI
import AppKit
import ChatCore

/// 一个人连着说了好几条，最后一条还在屏幕下面时，头像停在输入区上面一点，跟着这一组走；
/// 滚到这一组的头一条了就停在它旁边，不会跑到别人那里去；最后一条露出来了就落回原位。
/// 位置跟着滚动直接改视图的坐标，不经过 SwiftUI。同一时间只可能有一组跨着那条线，另一块留给正在落回原位的那个

/// 列表里那一行自己画的头像要不要让开。一行一个：浮着的那个换人时，只有这一行的头像重画
@MainActor @Observable final class AvatarSeat {
    var away = false
    @MainActor private final class Weak { weak var it: AvatarSeat?; init(_ s: AvatarSeat) { it = s } }
    @ObservationIgnored private static var all: [String: Weak] = [:]
    /// 行还画着它才在，滚走了自己没
    static func of(_ chat: String, _ seq: Int) -> AvatarSeat {
        let key = "\(chat)|\(seq)"
        if let s = all[key]?.it { return s }
        if all.count > 400 { all = all.filter { $0.value.it != nil } }
        let s = AvatarSeat(); all[key] = Weak(s); return s
    }
}

/// 消息旁边的头像。滚动时每一屏要画十来个，所以挑最省的画法：
/// 取到过的图用事先裁好的小圆图；没有头像的直接写名字的第一个字；只有头一回见、图还没到的才走「先占位、取到了再换」
struct RowFace: View {
    let m: ChatMessage, seat: AvatarSeat
    @Environment(AppModel.self) private var app
    @Environment(\.imageLoader) private var loader
    var body: some View {
        let path = app.store.mediaPath(m.avatarURL)
        Button { app.ui.profile = m.senderID } label: {
            if let path {
                if let round = loader?.cached(path).flatMap({ RowAvatar.round($0, key: path) }) { Image(decorative: round, scale: RowAvatar.scale) }
                else { Avatar(name: m.name, key: m.senderID, path: path, size: RowStyle.avatar) }
            } else {
                let c = RowAvatar.colors(m.senderID)
                Text(RowAvatar.letter(m.name)).font(.system(size: RowStyle.avatar * 0.38, weight: .medium)).foregroundStyle(c.ink).frame(width: RowStyle.avatar, height: RowStyle.avatar).background(c.bg, in: .circle)
            }
        }.buttonStyle(.plain).help("看 \(m.name) 的资料").accessibilityLabel("\(m.name) 的头像").opacity(seat.away ? 0 : 1)
    }
}

@MainActor final class FloatingAvatar {
    struct Hooks {
        var chat = ""
        /// 画头像；空的 = 不要这个功能（测试里别的列表）
        var draw: ((ChatMessage) -> AnyView)?
        /// 右键：点了谁、点在窗口里哪（左上角为原点）
        var menu: (ChatMessage, CGPoint) -> Void = { _, _ in }
        /// 现在点它不算（多选中）：点到底下那一行去
        var idle: () -> Bool = { false }
    }
    static let side = RowStyle.avatar
    /// 一组不到这么高就不浮：短短一条，头像本来就挨着，浮起来只挪一点点；平常聊天每滚过一条都要换一个，滚动会变慢
    static let least: CGFloat = 110
    /// 一组：从第几行到第几行，最后一条是谁的
    struct Group: Equatable { var from: Int, to: Int, last: ChatMessage }
    var hooks = Hooks()
    private unowned let d: MessageTableDriver
    private var pair = [Box(), Box()]
    private var known: Group?
    /// 行刚变过：位置挪了就滑过去，不是跟着手指的那种
    private var changed = false

    init(_ d: MessageTableDriver) { self.d = d }

    /// 头像的底边放在哪：不低过这一组最后一条，不高过头一条，中间停在 line 上。都是列表内容的坐标，y 朝下
    static func place(top: CGFloat, end: CGFloat, line: CGFloat) -> CGFloat { min(end, max(top + side, line)) }
    /// 浮着的那个在列表内容里的位置、是谁（测试、截图检查用）
    var frame: CGRect? { pair.first { $0.group != nil && !$0.leaving }.map { b in b.frame.offsetBy(dx: 0, dy: d.scroll.contentView.bounds.minY - d.scroll.contentView.frame.minY) } }
    var who: String? { pair.first { $0.group != nil && !$0.leaving }?.group?.last.senderID }

    /// 第 i 行所在的那一组；不是别人的消息回 nil。「接着同一个人的」看的是下面那一行的 joined
    static func group(_ rows: [Row], at i: Int) -> Group? {
        guard rows.indices.contains(i), case let .message(_, mine, _, _, _) = rows[i], !mine else { return nil }
        func joined(_ k: Int) -> Bool { if rows.indices.contains(k), case let .message(_, mine, j, _, _) = rows[k] { return j && !mine }; return false }
        var a = i, b = i
        while joined(a), a > 0 { a -= 1 }
        while joined(b + 1) { b += 1 }
        guard case let .message(m, _, _, _, _) = rows[b] else { return nil }
        return Group(from: a, to: b, last: m)
    }

    func rowsChanged() { known = nil; changed = true }
    /// 列表的位置变了、行变了
    func moved() {
        guard hooks.draw != nil else { return }
        let b = d.scroll.contentView.bounds, line = b.maxY - d.covered.bottom - MessageTableDriver.foot, slide = changed
        changed = false
        // 行变了以后，还在往回落的那个记的行号就不对了
        if slide { for x in pair where x.leaving { x.clear() } }
        var g: Group?
        if d.width > 0, line > b.minY {
            let i = d.table.row(at: NSPoint(x: 1, y: line - 0.5))
            if let k = known, k.from <= i, i <= k.to { g = k } else { g = Self.group(d.rows, at: i); known = g }
            if let x = g { let end = d.table.rect(ofRow: x.to).maxY; if end <= line || end - d.table.rect(ofRow: x.from).minY < Self.least { g = nil } }
        }
        for x in pair where x.group != nil && !x.leaving && x.group?.last.seq != g?.last.seq { dock(x) }
        if let g {
            let x = pair.first { !$0.leaving && $0.group?.last.seq == g.last.seq } ?? pair.first { $0.group == nil } ?? pair[0]
            let new = x.group?.last.seq != g.last.seq || x.leaving
            if new { x.clear(); x.fill(hooks.draw?(g.last), g, AvatarSeat.of(hooks.chat, g.last.seq)); x.onMenu = { [weak self] m, p in self?.hooks.menu(m, p) }; x.idle = { [weak self] in self?.hooks.idle() ?? true } } else { x.group = g }
            put(x, line, b, slide: slide && !new)
        }
        for x in pair where x.leaving { put(x, line, b, slide: false) }
    }
    private func put(_ x: Box, _ line: CGFloat, _ b: CGRect, slide: Bool) {
        guard let g = x.group, g.to < d.table.numberOfRows else { x.clear(); return }
        let first = d.table.rect(ofRow: g.from), end = d.table.rect(ofRow: g.to).maxY
        // 一组头一条的上面空着 9 点（见 MessageRow）
        let y = Self.place(top: first.minY + 9, end: end, line: line) - Self.side
        if x.superview == nil { d.scroll.addSubview(x, positioned: .above, relativeTo: d.scroll.contentView) }
        let at = NSPoint(x: MessageTableDriver.side, y: y - b.minY + d.scroll.contentView.frame.minY), old = x.frame.origin
        guard old != at else { return }
        x.setFrameOrigin(at)
        guard slide, !Motion.reduced, abs(old.y - at.y) > 1, let l = x.layer else { return }
        let a = CABasicAnimation(keyPath: "transform.translation.y"); a.fromValue = (old.y - at.y) * (x.superview?.isFlipped == false ? -1 : 1); a.toValue = 0; a.isAdditive = true
        a.duration = Motion.Time.row; a.timingFunction = RowMotion.timing(RowMotion.settling); l.add(a, forKey: "ave.face")
    }
    /// 落回原位：先让那一行自己的头像画出来，这一块再多留一小会儿才收，中间不会闪一下空的
    private func dock(_ x: Box) {
        x.leaving = true; x.seat?.away = false
        let mark = x.turn
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { MainActor.assumeIsolated { if x.leaving, x.turn == mark { x.clear() } } }
    }
    /// 列表收起来了：让开的都放回去
    func clear() { pair.forEach { $0.clear() }; known = nil }

    private final class Box: NSView {
        var group: Group?, leaving = false, turn = 0
        var seat: AvatarSeat?
        var onMenu: (ChatMessage, CGPoint) -> Void = { _, _ in }
        var idle: () -> Bool = { false }
        private var host: NSHostingView<AnyView>?
        init() { super.init(frame: NSRect(x: 0, y: 0, width: side, height: side)); wantsLayer = true; isHidden = true }
        required init?(coder: NSCoder) { fatalError() }
        override var isFlipped: Bool { true }
        override func hitTest(_ p: NSPoint) -> NSView? { idle() || leaving ? nil : super.hitTest(p) }
        func fill(_ v: AnyView?, _ g: Group, _ s: AvatarSeat) {
            guard let v else { return }
            let h = host ?? { let n = NSHostingView(rootView: v); n.sizingOptions = []; n.frame = bounds; addSubview(n); host = n; return n }()
            // 换人时整个换掉：上一个人的图不能还留着
            h.rootView = AnyView(v.id(g.last.senderID)); group = g; seat = s; s.away = true; isHidden = false; turn += 1
        }
        func clear() {
            guard group != nil else { return }
            // 正在落回去的早就放出来了；这时又有一块重新盖上去的话，不能把它那边再放出来
            if !leaving { seat?.away = false }
            seat = nil; group = nil; leaving = false; isHidden = true; turn += 1; layer?.removeAllAnimations()
        }
        override func rightMouseDown(with e: NSEvent) { if let m = group?.last, let h = window?.contentView?.bounds.height { onMenu(m, CGPoint(x: e.locationInWindow.x, y: h - e.locationInWindow.y)) } }
        override func menu(for event: NSEvent) -> NSMenu? { rightMouseDown(with: event); return nil }
    }
}
