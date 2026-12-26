import SwiftUI
import AppKit
import ChatCore

/// 大图从哪儿飞出来、关掉飞回哪儿：屏幕上画着的缩略图、头像各在这里登记一个点。
/// 只是一张表，不是可观察的状态：登记、注销、查位置都不会让哪个界面重画；飞的时候把原来那张藏起来，也只重画它自己
@MainActor final class FlightBook {
    static let shared = FlightBook()
    @MainActor final class Spot {
        weak var view: NSView?
        var corner: CGFloat
        /// 藏起来 / 放出来
        var hide: (Bool) -> Void = { _ in }
        init(_ v: NSView, corner: CGFloat) { view = v; self.corner = corner }
        /// 在屏幕上的位置（屏幕坐标，左下角为原点）
        var rect: CGRect? { view.flatMap { v in v.window.map { $0.convertToScreen(v.convert(v.bounds, to: nil)) } } }
        /// 现在看不看得见：滚出去的、被整页盖着的、窗口收起来了的都不算。露出不到三分之一也不算，飞回去会像撞进墙里
        var seen: Bool {
            guard let v = view, let w = v.window, w.isVisible, !v.isHiddenOrHasHiddenAncestor, v.bounds.width > 1, v.bounds.height > 1, !SlideView.covers(v) else { return false }
            let r = v.visibleRect.intersection(v.bounds)
            return !r.isNull && r.width * r.height >= v.bounds.width * v.bounds.height / 3
        }
    }
    private var spots: [String: [ObjectIdentifier: Spot]] = [:]
    var count: Int { spots.values.reduce(0) { $0 + $1.count } }
    func add(_ key: String, _ s: Spot) { if let v = s.view { spots[key, default: [:]][ObjectIdentifier(v)] = s } }
    func remove(_ key: String, _ v: NSView) { spots[key]?[ObjectIdentifier(v)] = nil; if spots[key]?.isEmpty == true { spots[key] = nil } }
    /// 这张图现在看得见的那一处。同一张图画了好几处（聊天里、旁边的资料里）时先挑 first（打开时就是从它飞出来的），再挑鼠标点着的，都不是就随便一处
    func find(_ key: String, first v: NSView? = nil, near p: NSPoint? = nil) -> Spot? {
        let l = (spots[key] ?? [:]).values.filter { $0.seen }
        if let v, let s = l.first(where: { $0.view === v }) { return s }
        return p.flatMap { p in l.first { $0.rect?.contains(p) == true } } ?? l.first
    }
}

extension Viewing {
    /// 登记表里认图用的名字
    static func spot(face path: String) -> String { "face|" + path }
    static func spot(chat: String, seq: Int, piece: Int) -> String { "\(chat)|\(seq)|\(piece)" }
    static func spot(full: String) -> String { "full|" + full }
    var spot: String { from.face ? Self.spot(face: full) : from.seq > 0 ? Self.spot(chat: from.chat, seq: from.seq, piece: from.piece) : Self.spot(full: full) }
}

/// 垫在图底下的一个看不见的点：只管报位置
private struct FlightAnchor: NSViewRepresentable {
    let key: String, corner: CGFloat, hide: (Bool) -> Void
    final class V: NSView {
        var key = "", spot: FlightBook.Spot?
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); enroll() }
        func set(_ k: String, _ corner: CGFloat, _ hide: @escaping (Bool) -> Void) {
            if k != key { leave(); key = k }
            let s = spot ?? FlightBook.Spot(self, corner: corner)
            s.corner = corner; s.hide = hide; spot = s
            enroll()
        }
        private func enroll() { guard let spot, !key.isEmpty else { return }; if window != nil { FlightBook.shared.add(key, spot) } else { leave() } }
        func leave() { if !key.isEmpty { FlightBook.shared.remove(key, self) } }
    }
    func makeNSView(context: Context) -> V { V() }
    func updateNSView(_ v: V, context: Context) { v.set(key, corner, hide) }
    static func dismantleNSView(_ v: V, coordinator: ()) { v.leave() }
}
private struct Flies: ViewModifier {
    let key: String?, corner: CGFloat
    @State private var gone = false
    func body(content: Content) -> some View {
        content.opacity(gone ? 0 : 1).background { if let key { FlightAnchor(key: key, corner: corner) { h in gone = h } } }
    }
}
extension View {
    /// 加在缩略图、头像上：点开的大图从这里飞出来，关掉飞回这里。key 用 Viewing.spot(…)；corner 是这张图现在的圆角
    func flies(_ key: String?, corner: CGFloat) -> some View { modifier(Flies(key: key, corner: corner)) }
}

// ---- 头像点开看大图 ----

/// 加在一颗大头像上：有图才能点（手型、提示也只有那时才有），点了看大图。
/// 只有字的头像（没有地址，或者有地址但图取不到）什么都不加，点了没反应
struct FacePeek: ViewModifier {
    let path: String?, size: CGFloat
    let from: ViewSource
    @Environment(AppModel.self) private var app
    @Environment(\.imageLoader) private var loader
    /// 哪个地址的图已经到了
    @State private var got: String?
    /// 能点的地址；nil = 不能点
    static func ready(_ path: String?, got: String?, loader: ImageLoader?) -> String? { path.flatMap { $0 == got || loader?.cached($0) != nil ? $0 : nil } }
    static func viewing(_ path: String, _ from: ViewSource) -> Viewing { var f = from; f.face = true; f.avatar = path; return Viewing(thumb: path, full: path, title: from.name, from: f) }
    func body(content: Content) -> some View {
        content.flies(path.map { Viewing.spot(face: $0) }, corner: size / 2)
            .overlay {
                if let p = Self.ready(path, got: got, loader: loader) {
                    Button { app.ui.viewer = Self.viewing(p, from) } label: { Color.clear.contentShape(.circle) }.buttonStyle(.plain).handPointer().help("点开看大图").accessibilityLabel("看大图：\(from.name)的头像")
                }
            }
            // 和头像自己取的是同一张：同时只会取一次
            .task(id: path) { if let path, await loader?.load(path) != nil, !Task.isCancelled { got = path } }
    }
}
private struct HandPointer: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15, *) { content.pointerStyle(.link) }
        else { content.onContinuousHover { if case .active = $0 { NSCursor.pointingHand.set() } else { NSCursor.arrow.set() } } }
    }
}
/// 一个人的大头像。单独一层：要按账号去查头像地址
private struct PersonPeek: ViewModifier {
    @Environment(AppModel.self) private var app
    let uid: String, name: String, url: String, size: CGFloat
    func body(content: Content) -> some View {
        content.modifier(FacePeek(path: app.store.mediaPath(url.isEmpty ? (app.store.people[uid]?.avatarURL ?? "") : url), size: size, from: ViewSource(uid: uid, name: app.name(of: uid, fallback: name))))
    }
}
private struct GroupPeek: ViewModifier {
    @Environment(AppModel.self) private var app
    let group: ChatGroup, size: CGFloat
    func body(content: Content) -> some View { content.modifier(FacePeek(path: app.store.mediaPath(group.avatarURL), size: size, from: ViewSource(group: group.id, name: group.name))) }
}
extension View {
    func handPointer() -> some View { modifier(HandPointer()) }
    /// 加在 PersonAvatar 后面，参数和它一样：点开看这个人的头像大图
    func peeks(person uid: String, name: String = "", url: String = "", size: CGFloat) -> some View { modifier(PersonPeek(uid: uid, name: name, url: url, size: size)) }
    /// 加在群头像后面：点开看群头像大图
    func peeks(group: ChatGroup, size: CGFloat) -> some View { modifier(GroupPeek(group: group, size: size)) }
}
