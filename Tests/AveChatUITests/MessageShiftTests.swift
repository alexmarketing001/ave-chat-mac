import AppKit
import SwiftUI
import Testing
@testable import ChatCore
@testable import AveChatUI

/// 高度写在 time 里：「h40」就是 40 点高
private func row(_ n: Int, _ h: Int = 40) -> Row {
    let m = ChatMessage(try! JSONValue(data: Data(#"{"msg_seq":\#(n),"sender_user_id":"b","sent_at":5,"body":[{"type":"text","text":"x"}]}"#.utf8)))
    return .message(m, mine: false, joined: false, time: "h\(h)", atMe: false)
}
private func day(_ k: Int, _ s: String) -> Row { .day(key: k, label: s) }
private func framed(_ r: [Row], top: CGFloat = 44, bottom: CGFloat = 54) -> [Row] { [ConversationLayout.gap(.top, top)] + r + [ConversationLayout.gap(.bottom, bottom)] }
private final class Clock { var t: CFTimeInterval = 1000 }

/// 一张摆在（没露出来的）窗口里的列表。窗口高 400
@MainActor private func make(_ r: [Row], settled: Bool = true) -> (MessageTableDriver, NSWindow, Clock) {
    let d = MessageTableDriver(), k = Clock(); d.clock = { k.t }
    d.view = { r in
        if let h = ConversationLayout.gapHeight(r) { return AnyView(Color.clear.frame(height: h)) }
        if case let .message(_, _, _, t, _) = r { return AnyView(Color.gray.frame(height: CGFloat(Int(t.dropFirst()) ?? 40))) }
        return AnyView(Color.gray.frame(height: 38))
    }
    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false; w.contentView!.wantsLayer = true
    d.scroll.frame = w.contentView!.bounds; d.scroll.autoresizingMask = [.width, .height]; w.contentView!.addSubview(d.scroll); w.contentView!.layoutSubtreeIfNeeded()
    d.update(framed(r), toEnd: 0); w.contentView!.layoutSubtreeIfNeeded(); d.table.layoutSubtreeIfNeeded()
    if settled { k.t += 5 }
    return (d, w, k)
}
/// 这一行此刻画在屏幕上哪
@MainActor private func y(_ d: MessageTableDriver, _ id: String, _ t: CFTimeInterval) -> CGFloat {
    d.table.rect(ofRow: d.rows.firstIndex { $0.id == id }!).minY - d.scroll.contentView.bounds.minY + (d.tableFlight?.shift(t) ?? 0) + (d.rowFlights[id]?.shift(t) ?? 0)
}
@MainActor private func hand(_ d: MessageTableDriver, _ to: CGFloat) {
    d.scroll.contentView.scroll(to: NSPoint(x: 0, y: to)); d.scroll.reflectScrolledClipView(d.scroll.contentView); d.table.layoutSubtreeIfNeeded()
}
@MainActor private func same(_ d: MessageTableDriver, _ r: [Row]) -> Bool {
    let (e, w, _) = make(r); defer { _ = w }
    return d.table.numberOfRows == d.rows.count + 1 && (0...d.rows.count).allSatisfy {
        // 表格自己加加减减会留下小数点后十几位的尾数
        let a = d.table.rect(ofRow: $0), b = e.table.rect(ofRow: $0); return abs(a.minY - b.minY) < 0.01 && abs(a.height - b.height) < 0.01 && a.width == b.width
    }
}

@Suite struct 哪几行要动 {
    private let old = (1...50).map { row($0) }
    @Test func 删掉中间一条只动它和上面那条() {
        var new = old; new.remove(at: 20)
        #expect(RowSteps.make(from: old, to: new) == RowSteps(removed: [20], added: [], changed: [19]))
        #expect(RowSteps.make(from: old, to: Array(old.dropFirst())) == RowSteps(removed: [0]), "上面没有了")
    }
    @Test func 插进来_变了_一起来() {
        var new = old; new[10] = row(11, 90); new.insert(row(99), at: 30); new.remove(at: 40)
        let s = RowSteps.make(from: old, to: new)
        #expect(s == RowSteps(removed: [39], added: [30], changed: [9, 10, 29, 39]))
    }
    @Test func 上面是日期行的不用重画() {
        let a = [day(1, "今天")] + old, b = [day(1, "今天")] + old.dropFirst()
        #expect(RowSteps.make(from: a, to: Array(b)) == RowSteps(removed: [1]))
    }
    @Test func 附带的数变了的也算变了_次序乱了和变太多的整个重画() {
        #expect(RowSteps.make(from: old, to: old) { $0 == "m5" } == RowSteps(changed: [3, 4]))
        #expect(RowSteps.make(from: old, to: old.reversed()) == nil)
        #expect(RowSteps.make(from: old, to: old + (51...100).map { row($0) }) == nil && RowSteps.make(from: old, to: old.map { row(Int($0.id.dropFirst())!, 50) }) == nil)
        #expect(RowSteps.make(from: [], to: []) == RowSteps())
    }
    @Test func 发出去的换成正式消息_原地重画() {
        var o = Outgoing(id: "a", text: "示例", quote: nil, state: .sent, at: Date(timeIntervalSince1970: 5), after: 0); o.seq = 51
        #expect(RowSteps.make(from: old + [.outgoing(o, joined: false, time: "")], to: old + [row(51)], renamed: ["oa": "m51"]) == RowSteps(changed: [49, 50]))
    }
}

@MainActor @Suite struct 别的行让位 {
    private let old = (1...60).map { row($0) }
    private let start = 0.01, long = Motion.Time.row
    private func without(_ ids: Int...) -> [Row] { old.filter { r in !ids.contains { r.id == "m\($0)" } } }

    @Test func 贴着底删一条_上面的落下来_下面的不动() {
        Motion.forced = false
        let (d, w, k) = make(old), a = y(d, "m56", k.t), b = y(d, "m59", k.t)
        d.update(framed(without(58)), toEnd: 0)
        #expect(d.atBottom && same(d, without(58)), "位置一步到位")
        #expect(abs(y(d, "m56", k.t) - a) < 0.5 && abs(y(d, "m56", k.t + start + long) - (a + 40)) < 0.5, "从原处走，走完正好补上空出来的")
        #expect(d.rowFlights["m59"] == nil && abs(y(d, "m59", k.t) - b) < 0.5)
        #expect(d.rowFlights["m56"]?.duration == 0.2 && d.rowFlights["m56"].map { $0.curve == RowMotion.settling } == true)
        // 先快后慢、不回头
        let v = stride(from: 0.0, through: 0.22, by: 0.01).map { y(d, "m56", k.t + $0) }
        #expect(zip(v, v.dropFirst()).allSatisfy { $0 <= $1 + 0.001 }); _ = w
    }
    @Test func 删掉的那条留在原处淡出_走完拿掉() async throws {
        Motion.forced = false
        let (d, w, k) = make(old), was = y(d, "m58", k.t)
        d.update(framed(without(58)), toEnd: 0)
        let g = try #require(d.ghosts.first)
        #expect(d.ghosts.count == 1 && g.superview === d.table && abs(g.frame.minY - d.scroll.contentView.bounds.minY - was) < 0.5 && g.frame.height == 40)
        #expect(g.layer?.opacity == 0 && g.layer?.animation(forKey: RowMotion.fadeKey) != nil && g.layer?.contents != nil && g.hitTest(.zero) == nil)
        for _ in 0..<60 where !d.ghosts.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        #expect(d.ghosts.isEmpty && g.superview == nil && d.table.ahead == 0 && d.table.behind == 0); _ = w
    }
    @Test func 往上翻着时删_看着的第一条不动_下面的补上来() {
        Motion.forced = false
        let (d, w, k) = make(old); hand(d, 600)
        let first = d.rows[d.table.row(at: NSPoint(x: 1, y: 601))].id, n = Int(first.dropFirst())!, a = y(d, first, k.t), z = y(d, "m\(n + 5)", k.t)
        d.update(framed(without(n + 2)), toEnd: 0)
        #expect(abs(y(d, first, k.t) - a) < 0.5 && d.rowFlights[first] == nil)
        #expect(abs(y(d, "m\(n + 5)", k.t) - z) < 0.5 && abs(y(d, "m\(n + 5)", k.t + 1) - (z - 40)) < 0.5)
        // 删的正好是最上面那条：下面一条留在原处
        let b = y(d, "m\(n + 1)", k.t + 1); k.t += 1
        d.update(framed(without(n, n + 2)), toEnd: 0); #expect(abs(y(d, "m\(n + 1)", k.t + 1) - b) < 0.5); _ = w
    }
    @Test func 变高的从旧高露到新高_上面的让开() {
        Motion.forced = false
        let (d, w, k) = make(old), a = y(d, "m57", k.t), b = y(d, "m58", k.t)
        var new = old; new[57] = row(58, 100); d.update(framed(new), toEnd: 0)
        #expect(same(d, new) && abs(y(d, "m57", k.t) - a) < 0.5 && abs(y(d, "m57", k.t + 1) - (a - 60)) < 0.5)
        let g = d.rowGrows["m58"]!; #expect(g.from == 40 && g.to == 100 && g.duration == 0.2)
        // 下沿一直不动：往上长出来的
        for t in stride(from: 0.0, through: 0.3, by: 0.02) { #expect(abs(y(d, "m58", k.t + t) + g.height(k.t + t) - (b + 40)) < 0.5) }
        let i = d.rows.firstIndex { $0.id == "m58" }!, v = d.table.rowView(atRow: i, makeIfNecessary: true)
        #expect(v?.layer?.mask?.name == RowMotion.growKey && v?.layer?.mask?.animation(forKey: RowMotion.growKey) != nil)
        #expect(d.ghosts.isEmpty, "只是变高，没有删"); _ = w
    }
    @Test func 走完遮罩拿掉_变矮的不用遮罩() async throws {
        Motion.forced = false
        let (d, w, k) = make(old); var new = old; new[57] = row(58, 100); d.update(framed(new), toEnd: 0)
        for _ in 0..<60 where !d.rowGrows.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        d.table.enumerateAvailableRowViews { v, _ in #expect(v.layer?.mask == nil) }
        k.t += 1; d.update(framed(old), toEnd: 0); #expect(d.rowGrows.isEmpty && d.rowFlights["m57"] != nil); _ = w
    }
    @Test func 走到一半又变一次_从屏幕上此刻的地方接着走() {
        Motion.forced = false
        let (d, w, k) = make(old)
        d.update(framed(without(58)), toEnd: 0); k.t += 0.08
        let a = y(d, "m50", k.t), b = y(d, "m56", k.t); #expect(d.rowFlights["m50"]!.shift(k.t) < -1)
        d.update(framed(without(58, 54)), toEnd: 0)
        #expect(abs(y(d, "m50", k.t) - a) < 0.5 && abs(y(d, "m56", k.t) - b) < 0.5 && abs(y(d, "m50", k.t + 1) - (y(d, "m56", k.t + 1) - 5 * 40)) < 0.5)
        // 正让着位，末尾又来了一条
        k.t += 0.05; let c = y(d, "m50", k.t + 0.01)
        d.update(framed(without(58, 54) + [row(61)]), toEnd: 0); #expect(abs(y(d, "m50", k.t + 0.01) - c) < 0.5); _ = w
    }
    @Test func 底部留白变高_整列一起让_和输入框同一档() {
        Motion.forced = false
        let (d, w, k) = make(old), a = y(d, "m58", k.t)
        d.update(framed(old, bottom: 88), toEnd: 0)
        #expect(abs(y(d, "m58", k.t) - a) < 0.5 && abs(y(d, "m58", k.t + 1) - (a - 34)) < 0.5 && d.rowFlights["m58"]?.duration == Motion.Time.row)
        // 往上翻着时：看着的不动
        let (e, v, q) = make(old); hand(e, 600); let b = y(e, "m20", q.t)
        e.update(framed(old, bottom: 88), toEnd: 0); #expect(e.rowFlights.isEmpty && abs(y(e, "m20", q.t) - b) < 0.5); _ = (w, v)
    }
    @Test func 中间插进来的等别的让开再露出来() {
        Motion.forced = false
        var less = old; less.remove(at: 55)
        let (d, w, k) = make(less), a = y(d, "m55", k.t); d.update(framed(old), toEnd: 0)
        let f = d.rowFlights["m56"]!
        #expect(f.dy == 0 && f.opacity(k.t + 0.1) < 0.01 && f.opacity(k.t + 0.3) == 1 && abs(y(d, "m55", k.t) - a) < 0.5); _ = w
    }
    @Test func 不该动的直接到位() {
        Motion.forced = false
        func still(_ d: MessageTableDriver, _ why: Comment) { #expect(d.rowFlights.isEmpty && d.rowGrows.isEmpty && d.ghosts.isEmpty, why) }
        let (a, wa, _) = make(old, settled: false); a.update(framed(without(58)), toEnd: 0); still(a, "刚打开")
        let (b, wb, _) = make(old); hand(b, 0); b.update(framed((-40...0).map { row($0) } + old), toEnd: 0); still(b, "往上取到更早的")
        let (c, wc, _) = make(old); c.update(framed((200...260).map { row($0) }), toEnd: 0); still(c, "换了一整页")
        Motion.forced = true; let (e, we, _) = make(old); e.update(framed(without(58), bottom: 90), toEnd: 0); still(e, "减弱动态效果"); #expect(same(e, without(58)) == false || e.atBottom); Motion.forced = false
        _ = (wa, wb, wc, we)
    }
    /// 来回改好多次，行的位置要和新摆的一张一样
    @Test func 随便怎么改_行都对得上() {
        Motion.forced = false
        let (d, w, k) = make(old); var g = SystemRandomNumberGenerator(), now = old, n = 100
        for _ in 0..<40 {
            switch Int.random(in: 0..<4, using: &g) {
            case 0: now.remove(at: Int.random(in: 1..<now.count, using: &g))
            case 1: n += 1; now.insert(row(n), at: Int.random(in: 1..<now.count, using: &g))
            case 2: let i = Int.random(in: 0..<now.count, using: &g); now[i] = row(Int(now[i].id.dropFirst())!, Int.random(in: 20...90, using: &g))
            default: let i = Int.random(in: 1..<(now.count - 3), using: &g); now.removeSubrange(i..<(i + 2)); n += 1; now.append(row(n))
            }
            k.t += Double.random(in: 0...0.3, using: &g); d.update(framed(now), toEnd: 0)
        }
        #expect(d.rows == framed(now) && same(d, now)); _ = w
    }
}

@MainActor @Suite struct 滚过去 {
    private let old = (1...200).map { row($0) }
    private func at(_ d: MessageTableDriver) -> CGFloat { d.scroll.contentView.bounds.minY }
    /// 时间自己拨、一格一格自己走
    private func ready() -> (MessageTableDriver, NSWindow, Clock) { let x = make(old); x.0.canGlide = { true }; return x }

    @Test func 远的先到一屏外再滚_不回弹_停在中间() {
        Motion.forced = false
        let (d, w, k) = ready(); d.jump(to: "m50", tick: 1)
        let end = d.goalY(.row("m50"))!
        #expect(abs(at(d) - (end + 400)) < 1 && d.flight?.duration == 0.35, "从下面往上：先到终点下面一屏")
        var v = [at(d)]
        for _ in 0..<40 { k.t += 0.01; d.glided(); v.append(at(d)) }
        #expect(zip(v, v.dropFirst()).allSatisfy { $0 >= $1 } && v.last == end && d.flight == nil && d.ticker == nil)
        #expect(abs(d.table.rect(ofRow: 50).midY - end - (44 + 400 - 54) / 2) < 1); _ = w
    }
    @Test func 不到一屏的从现在的地方滚_回底也一样() {
        Motion.forced = false
        let (d, w, k) = ready(), from = at(d); d.jump(to: "m192", tick: 1); #expect(at(d) == from && d.flight != nil)
        k.t += 1; d.glided(); #expect(abs(at(d) - d.goalY(.row("m192"))!) < 1)
        d.update(d.rows, toEnd: 1); #expect(d.flight?.goal == .end); k.t += 1; d.glided(); #expect(d.atBottom && at(d) == d.lowest)
        hand(d, 0); d.update(d.rows, toEnd: 2); #expect(abs(at(d) - (d.lowest - 400)) < 1); k.t += 1; d.glided(); #expect(at(d) == d.lowest); _ = w
    }
    @Test func 露出来就开始亮_只报一次() {
        Motion.forced = false
        let (d, w, k) = ready(); var lit: [String] = []; d.onArrive = { lit.append($0) }
        d.jump(to: "m50", tick: 1); #expect(lit.isEmpty, "还差一屏")
        var when = 0.0
        for i in 1...40 { k.t += 0.01; d.glided(); if !lit.isEmpty, when == 0 { when = Double(i) / 100 } }
        #expect(lit == ["m50"] && when > 0 && when < 0.3, "没等停下来就亮：第 \(when) 秒")
        // 就在眼前的马上亮；直接到位的也报
        hand(d, d.goalY(.row("m100"))!); lit = []; d.jump(to: "m101", tick: 2); #expect(lit == ["m101"]); k.t += 1; d.glided(); #expect(lit == ["m101"])
        d.canGlide = { false }; d.jump(to: "m20", tick: 3); #expect(lit == ["m101", "m20"] && d.flight == nil); _ = w
    }
    @Test func 滚轮一动马上停() {
        Motion.forced = false
        let (d, w, k) = ready(); d.jump(to: "m50", tick: 1); k.t += 0.1; d.glided(); let y = at(d)
        NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: d.scroll)
        #expect(d.flight == nil && d.ticker == nil && d.aimedAt == nil); k.t += 1; d.glided(); #expect(at(d) == y); _ = w
    }
    @Test func 半路上面的行变高_终点跟着挪() {
        Motion.forced = false
        let (d, w, k) = ready(); d.jump(to: "m50", tick: 1); k.t += 0.12; d.glided()
        let gap = d.table.rect(ofRow: 50).minY - at(d)
        var new = old; new[44] = row(45, 300); d.update(framed(new), toEnd: 0)
        #expect(abs(d.table.rect(ofRow: 50).minY - at(d) - gap) < 1 && d.flight != nil, "不跳")
        k.t += 1; d.glided(); #expect(abs(at(d) - d.goalY(.row("m50"))!) < 1); _ = w
    }
    @Test func 一格都不来也会到点收尾() async throws {
        Motion.forced = false
        let (d, w, _) = ready(); d.jump(to: "m50", tick: 1); d.ticker?.invalidate()
        for _ in 0..<60 where d.flight != nil { try await Task.sleep(for: .milliseconds(20)) }
        #expect(d.flight == nil && abs(at(d) - d.goalY(.row("m50"))!) < 1); _ = w
    }
    @Test func 减弱动态效果直接到位() {
        Motion.forced = true; defer { Motion.forced = false }
        let (d, w, _) = ready(); d.jump(to: "m50", tick: 1); #expect(d.flight == nil && abs(at(d) - d.goalY(.row("m50"))!) < 1); _ = w
    }
    @Test func 翻一屏少四十点_连着按接着数_到头为止() {
        Motion.forced = false
        let (d, w, k) = ready(), low = at(d), step: CGFloat = 400 - 44 - 54 - 40
        d.page(-1); #expect(d.flight?.duration == 0.25); d.page(-1); k.t += 1; d.glided(); #expect(abs(at(d) - (low - step * 2)) < 1)
        for _ in 0..<5 { d.page(1); k.t += 1; d.glided() }; #expect(at(d) == d.lowest && d.atBottom)
        hand(d, 50); d.page(-1); k.t += 1; d.glided(); #expect(at(d) == 0); _ = w
    }
}
