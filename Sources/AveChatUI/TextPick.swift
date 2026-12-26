import SwiftUI
import AppKit
import ChatCore

// 消息正文选字（照 Telegram）：按住拖动选一段、双击选词、三击选一段、⌘C 复制。
// 没有用系统的 .textSelection：它给每段字都垫一个文本视图，在消息列表里还收不到鼠标、右键会弹系统菜单。
// 这里平时什么都不挂：鼠标按下去的那一刻，才把那一行在屏幕外照原样再排一遍，问出每个字画在哪；
// 选中的底色由那一行自己垫在字的下面，别的行一概不动。
// 这个文件是「选到哪」：纯逻辑和鼠标的处理；字画在哪、底色怎么画在 TextPickLayout.swift

/// 一次扩多大：拖 = 按字，双击 = 按词，三击 = 按段
enum PickUnit: Equatable { case char, word, line }

enum PickLogic {
    /// 第 i 个字所在的词。中文按系统分词；emoji、组合字符不会切成半个
    static func word(_ s: String, at i: Int) -> NSRange {
        let n = s as NSString
        guard n.length > 0 else { return NSRange(location: 0, length: 0) }
        return whole(n, NSAttributedString(string: s).doubleClick(at: min(max(0, i), n.length - 1)))
    }
    /// 第 i 个字所在的那一段（按换行分，折行不算断），不带换行符
    static func line(_ s: String, at i: Int) -> NSRange {
        let n = s as NSString
        var from = 0, end = 0
        n.getLineStart(&from, end: nil, contentsEnd: &end, for: NSRange(location: min(max(0, i), n.length), length: 0))
        return NSRange(location: from, length: end - from)
    }
    /// 两头往外扩到完整的一个字：emoji、带声调的字母都由好几个编码拼成
    static func whole(_ n: NSString, _ r: NSRange) -> NSRange {
        guard r.length > 0, NSMaxRange(r) <= n.length else { return r }
        return n.rangeOfComposedCharacterSequences(for: r)
    }
    static func unit(_ u: PickUnit, _ s: String, at i: Int) -> NSRange {
        switch u { case .char: return NSRange(location: i, length: 0); case .word: return word(s, at: i); case .line: return line(s, at: i) }
    }
    /// 从按下的地方（start）拖到 spot：按字时到光标为止，按词、按段时整个词、整段地扩
    static func span(_ s: String, _ u: PickUnit, from start: NSRange, to spot: PickSpot) -> NSRange {
        let r = u == .char ? NSUnionRange(start, NSRange(location: spot.caret, length: 0)) : NSUnionRange(start, unit(u, s, at: spot.char))
        return whole(s as NSString, r)
    }
}

/// 鼠标指着正文的哪里
struct PickSpot: Equatable {
    /// 离得最近的两个字之间的空当（拖着选时用）
    var caret: Int
    /// 指着的那个字（选词、选段时用）
    var char: Int
    /// 真的点在字上。false：点在正文旁边的空处（行尾、气泡的边）
    var onText: Bool
}

/// 一行消息里能选的字：几段正文用换行接成一串。位置都按这一串的 UTF-16 数。
/// 卡片、引用、名字、图片里的字不算；单独几个大表情也不算（那是当贴纸看的）
enum PickSource {
    static func texts(_ r: Row) -> [(block: Int, text: String)] {
        switch r {
        case let .message(m, _, _, _, _): return m.pieces.enumerated().compactMap { i, p in if case let .text(s) = p { return (i, s) }; return nil }
        case let .outgoing(o, _, _): return o.image == nil && !o.text.isEmpty ? [(0, o.text)] : []
        default: return []
        }
    }
    static func joined(_ r: Row) -> String { texts(r).map(\.text).joined(separator: "\n") }
}

/// 一张消息列表里的选字。换会话时表格连同它一起是新的，所以选中的字不会带到别的会话
@MainActor final class TextPicker {
    /// 选中了什么：按行（消息的 id）和字的范围记，不记在视图上（行视图会被复用、随时重建）
    struct Picked: Equatable {
        var row: String
        /// 这条消息能选的全部的字：内容变了就对不上，靠它发现
        var text: String
        var range: NSRange
        var string: String { (text as NSString).substring(with: range) }
    }
    /// 外面给的几个动作。复制、开链接都走应用的公共入口：截图检查时不动剪贴板、不开浏览器
    struct Hooks {
        /// 现在让不让选（多选时不让）
        var can: () -> Bool = { true }
        /// 右键菜单正开着：点菜单不算「点别处」
        var menuOpen: () -> Bool = { false }
        var tap: (RichText.Token) -> Void = { _ in }
        var copy: (String) -> Void = { _ in }
    }
    /// 按下以后、松开之前
    private struct Press { var row: String, at: NSPoint, clicks: Int, token: RichText.Token?, onText: Bool
        /// 挪出去过、开始选字了
        var moved = false
        /// 这一下里真的选到过字：松手时就不是「点」了，哪怕又拖回了原处
        var chose = false
    }
    /// 从哪开始选的。单击一下也记着：接着按住 Shift 再点就从这里扩过去
    private struct Start { var row: String, text: String, unit: PickUnit, range: NSRange }

    /// 选着字的那张列表：⌘C、Esc、右键菜单、菜单栏都来问它
    private static weak var latest: TextPicker?
    static var live: TextPicker? { latest.flatMap { $0.picked != nil && $0.driver?.table.window != nil ? $0 : nil } }

    private weak var driver: MessageTableDriver?
    var hooks = Hooks()
    private(set) var picked: Picked?
    private var press: Press?
    private var start: Start?
    private var monitor: Any?, watcher: NSObjectProtocol?
    /// 最近排过的那一行：拖着选时鼠标每动一下都要问，不能每次重排
    private var known: (row: Row, key: String, layout: PickLayout)?
    /// 拖出去这么远才算在选字，手抖不算
    static let slack: CGFloat = 2.5
    /// 按在网址、地址上时要拖得更远：多半是想点开它，触控板用力按常常会挪三四点，正好越过一个字的中线就会变成选中半个网址
    static let tokenSlack: CGFloat = 5

    init(_ d: MessageTableDriver) { driver = d }
    deinit { if let monitor { NSEvent.removeMonitor(monitor) }; if let watcher { NotificationCenter.default.removeObserver(watcher) } }

    // ---- 问位置 ----
    func layout(_ r: Row) -> PickLayout? {
        guard let d = driver, !PickSource.texts(r).isEmpty else { return nil }
        let key = d.pickKey(r)
        if let k = known, k.key == key, k.row == r { return k.layout }
        guard let l = d.probe(r) else { return nil }
        known = (r, key, l); return l
    }
    /// 窗口里的这个点落在哪一行正文上。离正文远（头像、卡片、气泡外面）的回 nil
    private func find(_ at: NSPoint) -> (row: Row, layout: PickLayout, point: CGPoint)? {
        guard let d = driver, hooks.can(), let (r, p) = d.row(under: at), let l = layout(r), l.near(p) else { return nil }
        return (r, l, p)
    }
    /// 这一下该不该归选字：表格据此决定自己接鼠标，还是照旧交给行里的按钮
    func wants(_ e: NSEvent) -> Bool { find(e.locationInWindow) != nil }

    // ---- 鼠标 ----
    /// 回 false：不归这里，照原来的走
    func down(_ at: NSPoint, clicks: Int, shift: Bool) -> Bool {
        guard let (r, l, p) = find(at) else { press = nil; return false }
        let spot = l.spot(p), id = r.id
        press = Press(row: id, at: at, clicks: clicks, token: spot.onText ? l.token(at: spot.char) : nil, onText: spot.onText)
        if shift, let s = start, s.row == id, s.text == l.text {
            press!.moved = true; press!.chose = true
            set(id, l.text, PickLogic.span(l.text, s.unit, from: s.range, to: spot)); return true
        }
        // 双击、三击要真的点在字上；点在空处的双击还是「回复这条」，松手时再说
        let unit: PickUnit = !spot.onText || clicks <= 1 ? .char : clicks == 2 ? .word : .line
        start = Start(row: id, text: l.text, unit: unit, range: PickLogic.unit(unit, l.text, at: unit == .char ? spot.caret : spot.char))
        set(id, l.text, start!.range)
        return true
    }
    func drag(_ at: NSPoint) {
        guard var p = press, let s = start, s.row == p.row else { return }
        if !p.moved, hypot(at.x - p.at.x, at.y - p.at.y) < (p.token != nil && p.clicks == 1 ? Self.tokenSlack : Self.slack) { return }
        p.moved = true; press = p
        guard let d = driver, let r = d.rows.first(where: { $0.id == p.row }), let l = layout(r), l.text == s.text, let q = d.point(at, in: r) else { return }
        set(p.row, s.text, PickLogic.span(s.text, s.unit, from: s.range, to: l.spot(q)))
        if picked != nil { press?.chose = true }
    }
    func up(_ at: NSPoint) {
        guard let p = press else { return }
        press = nil
        // 看的是有没有真选到字，不是鼠标动没动过：点的时候手抖一下很常见，那样什么都不发生最让人莫名其妙。
        // 挪开过的，松手时还得在同一个网址（同一条消息）上才算，和普通按钮一样
        guard !p.chose, let d = driver, let r = d.rows.first(where: { $0.id == p.row }) else { return }
        if p.clicks == 1, let t = p.token {
            if p.moved { guard let f = find(at), f.row.id == p.row else { return }; let s = f.layout.spot(f.point); guard s.onText, f.layout.token(at: s.char) == t else { return } }
            hooks.tap(t)
        } else if p.clicks == 2, !p.onText, d.row(under: at)?.0.id == p.row { d.onDouble(r) }
    }
    var pressing: Bool { press != nil }
    /// 手里记着某一行的东西：列表换行时要跟着核对
    var holding: Bool { picked != nil || start != nil }

    // ---- 选中的 ----
    private func set(_ row: String, _ text: String, _ range: NSRange) {
        let now = range.length > 0 ? Picked(row: row, text: text, range: range) : nil
        guard now != picked else { return }
        // 别的列表里还选着：同一时间只留一处
        if now != nil, let o = Self.latest, o !== self { o.clear() }
        if now != nil, picked == nil { dropField() }
        let old = picked?.row; picked = now
        if now != nil { Self.latest = self }
        listen(now != nil)
        if let old, old != row { driver?.repaint(old) }
        driver?.repaint(row)
    }
    func clear() { start = nil; press = nil; if let p = picked { set(p.row, "", NSRange(location: 0, length: 0)) } }
    func copy() { if let p = picked { hooks.copy(p.string) } }
    /// 列表要换成这些行了：选中的那条不在了（撤回、本机删除）、字变了，就清掉。
    /// 自己刚发的那条被正式消息换下来时换了 id，字没变：选中的跟过去
    func follow(_ rows: [Row], renamed: [String: String]) {
        guard let id = picked?.row ?? start?.row else { return }
        let to = renamed[id] ?? id, text = picked?.text ?? start?.text ?? ""
        guard hooks.can(), let r = rows.last(where: { $0.id == to }), PickSource.joined(r) == text else { clear(); return }
        guard to != id else { return }
        picked?.row = to; start?.row = to; if press?.row == id { press?.row = to }
    }
    /// 这一行现在该垫哪些底色；没选中它回 nil
    func mark(_ r: Row) -> PickMark? {
        guard let p = picked, p.row == r.id, let l = layout(r), l.text == p.text else { return nil }
        return PickMark(.shown(l.boxes(p.range)))
    }

    /// 输入框、搜索框里原来选着的字收成光标：不然两处都亮着，⌘C 复制的还是那边的旧字。正在拼字时不碰，会打断输入法
    private func dropField() {
        guard let t = driver?.table.window?.firstResponder as? NSTextView, !t.hasMarkedText(), t.selectedRange().length > 0 else { return }
        t.setSelectedRange(NSRange(location: NSMaxRange(t.selectedRange()), length: 0))
    }
    /// 反过来，又去输入框里选了字（⌘A、Shift + 方向键都不经过鼠标）：消息里的清掉。拼字时选着的是拼音，不算
    private func fieldPicked(_ n: Notification) {
        guard let t = n.object as? NSTextView, t.window != nil, t.window === driver?.table.window, t.window !== SheetStage.covering, t.window?.firstResponder === t, !t.hasMarkedText(), t.selectedRange().length > 0 else { return }
        clear()
    }

    /// 选着字的时候才听：点到别处就清掉。点在正文上的归 down 管，滚动条、右键菜单不算别处
    private func listen(_ on: Bool) {
        if !on {
            if let m = monitor { NSEvent.removeMonitor(m) }; if let w = watcher { NotificationCenter.default.removeObserver(w) }
            monitor = nil; watcher = nil; return
        }
        guard monitor == nil else { return }
        watcher = NotificationCenter.default.addObserver(forName: NSTextView.didChangeSelectionNotification, object: nil, queue: nil) { [weak self] n in MainActor.assumeIsolated { self?.fieldPicked(n) } }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] e in MainActor.assumeIsolated { self?.outside(e) }; return e }
    }
    func outside(_ e: NSEvent) {
        // 按住 Control 点就是右键：和右键一样留着选中的，菜单里才有「复制选中的文字」
        if e.modifierFlags.contains(.control) { return }
        guard let t = driver?.table, let w = t.window else { clear(); return }
        // 面板盖在这个窗口上时，点的是面板，不是「点到别处」
        guard e.window === w, SheetStage.covering !== w, !hooks.menuOpen(), let root = w.contentView?.superview else { return }
        let hit = root.hitTest(root.convert(e.locationInWindow, from: nil))
        if hit is NSScroller || (hit === t && wants(e)) { return }
        clear()
    }
}

/// 菜单栏「编辑 › 拷贝」。那一项平时发给有焦点的输入框，输入框里没选字时是灰的；
/// 消息里选着字、输入框自己没选时，在菜单打开的那段时间里把它接过来，关上就还回去
@MainActor final class CopyMenu: NSObject, NSMenuItemValidation {
    static let shared = CopyMenu()
    private weak var main: NSMenu?
    private var on = false, busy = false
    func watch() {
        guard !on else { return }
        on = true
        for (n, s) in [(NSMenu.didBeginTrackingNotification, #selector(opened)), (NSMenu.didEndTrackingNotification, #selector(closed)),
                       (NSMenu.didAddItemNotification, #selector(rebuilt)), (NSMenu.didChangeItemNotification, #selector(rebuilt))] { NotificationCenter.default.addObserver(self, selector: s, name: n, object: nil) }
    }
    @objc private func opened(_ n: Notification) { if let m = n.object as? NSMenu, m === NSApp.mainMenu, Self.wins { main = m; take() } }
    /// 展开「编辑」的那一刻，SwiftUI 会把里面的项换成新的：换完再接一次
    @objc private func rebuilt(_ n: Notification) { if main != nil, !busy { take() } }
    @objc private func closed(_ n: Notification) {
        guard let m = n.object as? NSMenu, m === main else { return }
        // 选中某一项时，系统先说菜单关了、再去执行：晚一拍再还
        DispatchQueue.main.async { self.giveBack() }
    }
    private func take() { swap(#selector(NSText.copy(_:)), to: #selector(copyPicked), target: self) }
    private func giveBack() { swap(#selector(copyPicked), to: #selector(NSText.copy(_:)), target: nil); main = nil }
    private func swap(_ a: Selector, to b: Selector, target: AnyObject?) {
        guard let main, let it = Self.find(main, a) else { return }
        busy = true; it.target = target; it.action = b; busy = false
    }
    static func find(_ m: NSMenu, _ a: Selector) -> NSMenuItem? {
        for i in m.items { if i.action == a { return i }; if let s = i.submenu, let hit = find(s, a) { return hit } }
        return nil
    }
    /// 输入框里自己选着字的归输入框
    static var wins: Bool { TextPicker.live != nil && ((NSApp.keyWindow?.firstResponder as? NSTextView)?.selectedRange().length ?? 0) == 0 }
    @objc func copyPicked() { TextPicker.live?.copy() }
    func validateMenuItem(_ i: NSMenuItem) -> Bool { TextPicker.live != nil }
}
