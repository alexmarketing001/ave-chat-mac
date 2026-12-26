import AppKit
import SwiftUI
import Testing
@testable import ChatCore
@testable import AveChatUI

private final class Clock { var t: CFTimeInterval = 5000 }
private func said(_ n: Int, _ s: String = "示例的一句话", from: String = "b", at: Int = 5) -> ChatMessage {
    ChatMessage(try! JSONValue(data: Data(#"{"msg_seq":\#(n),"sender_user_id":"\#(from)","sender_nickname":"甲","sent_at":\#(at),"body":[{"MsgType":"TIMTextElem","MsgContent":{"Text":"\#(s)"}}]}"#.utf8)))
}
func row(_ n: Int, _ s: String = "示例的一句话", mine: Bool = false, joined: Bool = false, from: String = "b") -> Row { .message(said(n, s, from: from), mine: mine, joined: joined, time: "12:00", atMe: false) }

/// 一张真的消息列表，底下有一个真的输入框。窗口从头到尾不露出来
@MainActor final class Stand {
    let d = MessageTableDriver(), w: NSWindow, app: AppModel, tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 24)), box = NSScrollView(frame: NSRect(x: 60, y: 14, width: 400, height: 24))
    var t: CFTimeInterval = 5000
    init(_ rows: [Row], height: CGFloat = 500) {
        setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1); Motion.forced = false
        app = AppModel()
        w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView!.wantsLayer = true
        d.clock = { [unowned self] in t }; d.canGlide = { true }
        d.view = { [app] r in
            if let h = ConversationLayout.gapHeight(r) { return AnyView(Color.clear.frame(height: h)) }
            return AnyView(RowView(row: r, chat: "g").environment(app).environment(\.imageLoader, app.loader))
        }
        d.scroll.frame = w.contentView!.bounds; d.scroll.autoresizingMask = [.width, .height]; w.contentView!.addSubview(d.scroll)
        tv.font = .systemFont(ofSize: 14); tv.textContainerInset = .zero; tv.textContainer?.lineFragmentPadding = 0; box.documentView = tv; w.contentView!.addSubview(box); w.contentView!.addSubview(FlightDeck.Deck(frame: w.contentView!.bounds))
        w.contentView!.layoutSubtreeIfNeeded(); set(rows); t += 5
    }
    func set(_ rows: [Row]) { d.update([ConversationLayout.gap(.top, 44)] + rows + [ConversationLayout.gap(.bottom, 54)], toEnd: 0); w.contentView!.layoutSubtreeIfNeeded(); d.table.layoutSubtreeIfNeeded() }
    func out(_ id: String, _ s: String) -> Row { .outgoing(Outgoing(id: id, text: s, quote: nil, state: .sending, at: Date(), after: 0), joined: false, time: "12:01") }
    func scroll(_ y: CGFloat) { d.scroll.contentView.scroll(to: NSPoint(x: 0, y: y)); d.scroll.reflectScrolledClipView(d.scroll.contentView); d.table.layoutSubtreeIfNeeded() }
    func at(_ id: String, _ x: CGFloat, _ dy: CGFloat? = nil) -> NSPoint {
        let r = d.table.rect(ofRow: d.rows.firstIndex { $0.id == id }!); return d.table.convert(NSPoint(x: x, y: dy.map { r.minY + $0 } ?? r.midY), to: nil)
    }
}

@MainActor @Suite(.serialized) struct 发送时文字飞进气泡 {
    private let old = (1...30).map { row($0) }
    @Test func 字从输入框飞到气泡里_真的那一行等着() throws {
        let s = Stand(old); s.tv.string = "  收到，我看一下 "
        SendFlight.lift(s.tv, "收到，我看一下"); let src = try #require(SendFlight.waiting)
        #expect(src.lines == 1 && src.words.width > 60 && src.field.contains(src.words) && src.words.minX > 60, "拍的是去掉头尾空白的那几个字")
        s.set(old + [s.out("a", "收到，我看一下")])
        #expect(s.d.sends.rows == ["oa"] && SendFlight.waiting == nil)
        let f = try #require(s.d.rowFlights["oa"]); #expect(f.dy == 0 && f.alpha == 0 && f.start > s.t + SendFlight.Pace.across && f.opacity(s.t) == 0, "真的那一行不升，先藏着")
        let v = try #require(s.d.sends.stages.first); #expect(v.superview === FlightDeck.Deck.of(s.w) && v.hitTest(NSPoint(x: 260, y: 250)) == nil, "不挡鼠标")
        let l = try #require(v.layer?.sublayers); #expect(l.count == 2 && l.allSatisfy { $0.animation(forKey: "ave.position.x") != nil && $0.animation(forKey: "ave.position.y") is CASpringAnimation })
        #expect(l[0].animation(forKey: "ave.position.x")!.beginTime < l[0].animation(forKey: "ave.position.y")!.beginTime, "竖着的晚一点")
        // 终点就是气泡在窗口里的位置
        let i = s.d.rows.firstIndex { $0.id == "oa" }!, b = try #require(s.d.bubble(s.d.rows[i])), r = s.d.table.rect(ofRow: i)
        let goal = s.d.table.convert(b.offsetBy(dx: r.minX, dy: r.minY), to: nil); #expect(abs(l[0].frame.minX - goal.minX) < 1 && abs(l[0].frame.maxY - goal.maxY) < 1)
        s.d.sends.cancel(); #expect(s.d.sends.rows.isEmpty && v.superview == nil && s.d.rowFlights["oa"] == nil)
    }
    @Test func 走完自己收掉() async throws {
        let s = Stand(old); s.tv.string = "好"; SendFlight.lift(s.tv, "好"); s.set(old + [s.out("a", "好")]); let v = try #require(s.d.sends.stages.first)
        for _ in 0..<400 where v.superview != nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(v.superview == nil && s.d.sends.rows.isEmpty)
    }
    @Test func 正式消息换上来_又发一条_都接得上() {
        let s = Stand(old); s.tv.string = "好的"; SendFlight.lift(s.tv, "好的"); s.set(old + [s.out("a", "好的")])
        s.tv.string = "再一条"; SendFlight.lift(s.tv, "再一条"); s.t += 0.1; s.set(old + [s.out("a", "好的"), s.out("b", "再一条")])
        #expect(s.d.sends.rows == ["oa", "ob"] && s.d.rowFlights["oa"]?.alpha == 0 && s.d.rowFlights["ob"]?.alpha == 0)
        s.d.sends.rename(["oa": "m31"]); #expect(s.d.sends.rows == ["m31", "ob"]); s.d.sends.cancel()
    }
    @Test func 飞到一半气泡变了大小_马上露出真的那一行() {
        let s = Stand(old); s.tv.string = "好的"; SendFlight.lift(s.tv, "好的"); s.set(old + [s.out("a", "好的")]); s.t += 0.1
        s.set(old + [s.out("a", "好的，后面又多出来一大截，气泡宽了很多")]); #expect(s.d.sends.rows.isEmpty)
        #expect((s.d.rowFlights["oa"]?.start ?? 0) < s.t + 0.05, "不再等原来那么久")
    }
    @Test func 不该飞的照旧升上来() {
        let s = Stand(old)
        func fly(_ typed: String, _ sent: String) -> Bool { s.d.sends.cancel(); s.set(old); s.t += 5; s.tv.string = typed; SendFlight.lift(s.tv, typed); s.set(old + [s.out("z\(sent.count)", sent)]); return !s.d.sends.rows.isEmpty }
        #expect(!fly("甲", "乙丙"), "不是刚才那几个字")
        Motion.forced = true; #expect(!fly("好", "好"), "减弱动态效果"); Motion.forced = false
        s.tv.string = (1...8).map { "第 \($0) 行" }.joined(separator: "\n"); s.tv.frame.size.height = 200; s.box.frame.size.height = 200
        SendFlight.lift(s.tv, s.tv.string); #expect(SendFlight.waiting == nil, "超过六行")
        s.set(old); s.scroll(0); s.t += 5; s.tv.string = "好"; SendFlight.lift(s.tv, "好"); s.set(old + [s.out("q", "好")]); #expect(s.d.sends.rows.isEmpty, "没在底下：看不到那一行")
        SendFlight.waiting = nil
    }
    @Test func 自己滚了就不飞了() {
        let s = Stand(old); s.tv.string = "好"; SendFlight.lift(s.tv, "好"); s.set(old + [s.out("a", "好")]); #expect(!s.d.sends.rows.isEmpty)
        s.d.pushed(by: -5); #expect(s.d.sends.rows.isEmpty && s.d.rowFlights["oa"] == nil)
    }
}

@MainActor @Suite(.serialized) struct 头像吸底 {
    @Test func 停在哪() {
        // 组从 100 到 400，头像 34
        #expect(FloatingAvatar.place(top: 100, end: 400, line: 300) == 300, "中间：停在线上")
        #expect(FloatingAvatar.place(top: 100, end: 400, line: 110) == 134, "只露出头一条的一点：不跑到这一组上面去")
        #expect(FloatingAvatar.place(top: 100, end: 400, line: 900) == 400, "最后一条都露出来了：原位")
    }
    @Test func 一组从哪到哪() {
        let r = [row(1), row(2, joined: true), row(3, joined: true), row(4, mine: true), row(5, from: "c")]
        #expect(FloatingAvatar.group(r, at: 1).map { [$0.from, $0.to, $0.last.seq] } == [0, 2, 3] && FloatingAvatar.group(r, at: 0) == FloatingAvatar.group(r, at: 2))
        #expect(FloatingAvatar.group(r, at: 3) == nil && FloatingAvatar.group(r, at: 4).map { [$0.from, $0.to] } == [4, 4] && FloatingAvatar.group(r, at: 9) == nil)
    }
    @Test func 滚动时跟着_落回去时让位() async throws {
        let rows = (1...5).map { row($0, from: "a") } + [row(6, from: "x")] + (7...26).map { row($0, joined: $0 > 7, from: "c") } + [row(27, from: "d")]
        let s = Stand(rows); s.d.faces.hooks = .init(chat: "g", draw: { _ in AnyView(Color.red) })
        let i = s.d.rows.firstIndex { $0.id == "m26" }!, end = s.d.table.rect(ofRow: i), high = s.d.scroll.contentView.bounds.height, seat = AvatarSeat.of("g", 26)
        // 这一组的最后一条还在下面
        s.scroll(end.minY - high - 60); let f = try #require(s.d.faces.frame), line = s.d.scroll.contentView.bounds.maxY - 54 - MessageTableDriver.foot
        #expect(s.d.faces.who == "c" && abs(f.maxY - line) < 1 && f.minX == 20 && seat.away, "停在线上，那一行自己的让开 \(f) \(line)")
        s.scroll(end.minY - high - 20); #expect(abs(try #require(s.d.faces.frame).maxY - (s.d.scroll.contentView.bounds.maxY - 54 - MessageTableDriver.foot)) < 1, "跟着滚")
        s.scroll(end.maxY - high + 200); #expect(s.d.faces.frame == nil && !seat.away, "最后一条露出来了：落回去")
        s.scroll(end.minY - high - 20); #expect(seat.away && s.d.faces.frame != nil, "马上又盖回来")
        try await Task.sleep(for: .milliseconds(120)); #expect(seat.away && s.d.faces.frame != nil, "前一次收尾不会把新的收掉")
        s.d.faces.clear(); #expect(!seat.away)
    }
}

@MainActor @Suite(.serialized) struct 拖动连选 {
    @MainActor private final class Hand { var on = false, picked: Set<Int> = [], tapped: [Int] = [], ended: [Int?] = [], replied: [String] = [] }
    private func make(_ n: Int = 40) -> (Stand, Hand) {
        let s = Stand((1...n).map { row($0, $0 % 4 == 0 ? "自己说的一句" : "示例的一句话", mine: $0 % 4 == 0) }, height: 900), h = Hand()
        s.d.sweep.hooks = .init(can: { true }, selecting: { h.on }, picked: { h.picked }, able: { $0.seq != 33 }, set: { h.on = true; h.picked = $0 }, end: { h.ended.append($0); if $0 == nil { h.on = false } }, tap: { m, _ in h.tapped.append(m.seq) })
        s.d.picker.hooks = .init(can: { !h.on }); s.d.onDouble = { h.replied.append($0.id) }
        return (s, h)
    }
    @Test func 按第一条来_往回拖恢复() {
        #expect(DragPick.sweep([], [3, 4, 5]) == [3, 4, 5] && DragPick.sweep([4, 9], [4, 5]) == [9] && DragPick.sweep([5], [4, 5, 6]) == [4, 5, 6] && DragPick.sweep([1], []) == [1])
    }
    @Test func 空白处拖过十点才开始_跳过不能选的() {
        let (s, h) = make(), a = s.at("m31", 480), b = s.at("m35", 480)
        #expect(s.d.sweep.down(a, clicks: 1, shift: false)); s.d.sweep.drag(NSPoint(x: a.x - 6, y: a.y)); #expect(!h.on && !s.d.sweep.dragging)
        s.d.sweep.drag(b); #expect(h.on && h.picked == [31, 32, 34, 35], "\(h.picked.sorted())")
        s.d.sweep.drag(s.at("m32", 480)); #expect(h.picked == [31, 32])
        s.d.sweep.up(b); #expect(h.ended == [32] && !s.d.sweep.pressing && !s.d.sweep.scrolling)
    }
    @Test func 多选时从选中的那条拖是去掉() {
        let (s, h) = make(); h.on = true; h.picked = [35, 36, 38]
        #expect(s.d.sweep.down(s.at("m35", 100), clicks: 1, shift: false), "多选时按在字上也算"); s.d.sweep.drag(s.at("m37", 100)); s.d.sweep.up(s.at("m37", 100)); #expect(h.picked == [38])
        #expect(s.d.sweep.down(s.at("m36", 100), clicks: 1, shift: false)); s.d.sweep.up(s.at("m36", 100)); #expect(h.tapped == [36], "没拖就是点一下")
    }
    @Test func 正文上还是选字_头像上还是点头像() {
        let (s, _) = make(), r = s.d.rows[s.d.rows.firstIndex { $0.id == "m35" }!], t = s.d.picker.layout(r)!.blocks[0].frame
        #expect(!s.d.sweep.wants(s.at("m35", t.midX, t.midY)) && s.d.picker.down(s.at("m35", t.midX, t.midY), clicks: 1, shift: false)); s.d.picker.up(s.at("m35", t.midX, t.midY))
        let b = s.d.bubble(r)!; #expect(!s.d.sweep.wants(s.at("m35", b.maxX - 3, b.midY)) && s.d.sweep.wants(s.at("m35", b.maxX + 30, b.midY)), "气泡外面一点就是空白")
        #expect(!s.d.sweep.wants(s.at("m35", 37)), "头像")
        let mine = s.d.rows[s.d.rows.firstIndex { $0.id == "m36" }!], c = s.d.bubble(mine)!; #expect(c.maxX == 500 && s.d.sweep.wants(s.at("m36", c.minX - 30)) && !s.d.sweep.wants(s.at("m36", c.midX)))
    }
    @Test func 空白处双击还是回复() {
        let (s, h) = make(), p = s.at("m35", 480)
        for k in 1...2 { #expect(s.d.sweep.down(p, clicks: k, shift: false)); s.d.sweep.up(p) }
        #expect(h.replied == ["m35"] && !h.on)
    }
    @Test func 靠边自己滚_松手就停() {
        #expect(DragPick.speed(300, top: 44, bottom: 446) == 0 && DragPick.speed(50, top: 44, bottom: 446) < 0 && DragPick.speed(440, top: 44, bottom: 446) > 0 && DragPick.speed(900, top: 44, bottom: 446) == DragPick.pace)
        let (s, h) = make(), a = s.at("m35", 480); #expect(s.d.sweep.down(a, clicks: 1, shift: false))
        let top = s.w.contentView!.bounds.height - 46; s.d.sweep.drag(NSPoint(x: 480, y: top)); #expect(s.d.sweep.scrolling)
        let y = s.d.scroll.contentView.bounds.minY, n = h.picked.count; for _ in 0..<20 { s.d.sweep.tick() }
        #expect(s.d.scroll.contentView.bounds.minY < y - 100 && h.picked.count > n, "往上滚，露出来的也选上")
        s.d.sweep.up(NSPoint(x: 480, y: top)); #expect(!s.d.sweep.scrolling && !s.d.sweep.dragging)
    }
}
