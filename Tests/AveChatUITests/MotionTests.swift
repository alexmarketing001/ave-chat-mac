import AppKit
import SwiftUI
import Testing
@testable import ChatCore
@testable import AveChatUI

private func said(_ n: Int, _ text: String = "示例", mine: Bool = false) -> Row {
    let m = ChatMessage(try! JSONValue(data: Data(#"{"msg_seq":\#(n),"sender_user_id":"\#(mine ? "me" : "b")","sent_at":5,"body":[{"type":"text","text":"x"}]}"#.utf8)))
    return .message(m, mine: mine, joined: false, time: text)
}
private func sending(_ id: String, seq: Int? = nil, state: Outgoing.State = .sending) -> Row {
    var o = Outgoing(id: id, text: "示例", quote: nil, state: state, at: Date(timeIntervalSince1970: 5), after: 0); o.seq = seq
    return .outgoing(o, joined: false, time: "00:00")
}
private func framed(_ r: [Row], top: CGFloat = 44, bottom: CGFloat = 54) -> [Row] { [ConversationLayout.gap(.top, top)] + r + [ConversationLayout.gap(.bottom, bottom)] }

@Suite struct 新消息该不该动 {
    private func change(_ a: [Row], _ b: [Row]) -> RowMotion.Change? { RowMotion.change(from: framed(a), to: framed(b)) }
    private let old = (1...60).map { said($0) }
    @Test func 末尾多一到三条才算() {
        #expect(change(old, old + [said(61)])?.fresh == ["m61"])
        #expect(change(old, old + [said(61), said(62), said(63)])?.fresh.count == 3)
        #expect(change(old, old + (61...64).map { said($0) }) == nil, "一下来四条：直接到位")
        #expect(change(old, old)?.fresh == [], "没有新的")
    }
    @Test func 自己一次发好几样_一起升() {
        let mine = (0..<10).map { sending("p\($0)") }
        #expect(change(old, old + mine)?.fresh.count == 10 && change(old, old + mine + [sending("多")]) == nil)
        #expect(change(old, old + [said(61)] + mine)?.fresh.count == 11 && change(old, old + (61...64).map { said($0) } + mine) == nil, "别人的还是最多三条")
    }
    @Test func 头尾留白变了不影响判断() {
        #expect(RowMotion.change(from: framed(old), to: framed(old + [said(61)], top: 90, bottom: 58))?.fresh == ["m61"])
    }
    @Test func 往上翻_换了一批_少了几条都不动() {
        #expect(change(old, [said(-1), said(0)] + old) == nil, "前面加了更早的")
        #expect(change(old, (100...160).map { said($0) }) == nil, "换了一整页")
        #expect(change(old, Array(old.dropLast())) == nil, "少了一条")
        #expect(change([], old) == nil && RowMotion.change(from: [], to: framed([said(1)])) == nil, "第一次有内容")
        #expect(change([said(1), said(3)], [said(1), said(2), said(3)]) == nil, "中间补了一条")
    }
    @Test func 自己发的换成正式消息不算新的() {
        let c = change(old + [sending("a", seq: 61, state: .sent)], old + [said(61, mine: true)])
        #expect(c == .init(fresh: [], renamed: ["oa": "m61"]))
        // 还不知道序号：认第一条我发的
        #expect(change(old + [sending("a")], old + [said(61), said(62, mine: true)]) == .init(fresh: ["m61"], renamed: ["oa": "m62"]))
        // 状态变了还是那一条
        #expect(change(old + [sending("a")], old + [sending("a", state: .sent)]) == .init())
        // 不发了：少了一条
        #expect(change(old + [sending("a")], old) == nil)
    }
    @Test func 别人的话插在我正在发的上面() {
        #expect(change(old + [sending("a")], old + [said(61), sending("a")]) == .init(fresh: ["m61"]))
        #expect(change(old + [sending("a")], old + [sending("a"), sending("b")]) == .init(fresh: ["ob"]))
    }
    @Test func 曲线先快后慢不回头() {
        let v = stride(from: 0.0, through: 1, by: 0.02).map(RowMotion.eased)
        #expect(v.first == 0 && v.last == 1 && zip(v, v.dropFirst()).allSatisfy { $0 <= $1 })
        #expect(RowMotion.eased(0.25) > 0.5, "四分之一的时间走过一半"); #expect(RowMotion.eased(-1) == 0 && RowMotion.eased(2) == 1)
        let f = RowMotion.Flight(dy: 80, alpha: 0, start: 10, duration: 0.4)
        #expect(f.shift(9) == 80 && f.opacity(9) == 0 && f.shift(10.4) == 0 && f.opacity(10.4) == 1 && f.over(10.4) && !f.over(10.3))
    }
}

/// 真的摆一张表格，看每一行「画在屏幕上哪」连不连得上
@MainActor @Suite struct 新消息升上来 {
    private final class Clock { var t: CFTimeInterval = 1000 }
    private func make(_ r: [Row], settled: Bool = true) -> (MessageTableDriver, NSWindow, Clock) {
        let d = MessageTableDriver(), k = Clock(); d.clock = { k.t }
        d.view = { r in
            if let h = ConversationLayout.gapHeight(r) { return AnyView(Color.clear.frame(height: h)) }
            if case let .message(_, _, _, t) = r { return AnyView(Text(t).font(.system(size: 14)).padding(8)) }
            return AnyView(Text("示例").font(.system(size: 14)).padding(8))
        }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView!.wantsLayer = true
        d.scroll.frame = w.contentView!.bounds; d.scroll.autoresizingMask = [.width, .height]; w.contentView!.addSubview(d.scroll); w.contentView!.layoutSubtreeIfNeeded()
        d.update(framed(r), toEnd: 0); w.contentView!.layoutSubtreeIfNeeded()
        if settled { k.t += 5 }
        return (d, w, k)
    }
    private let old = (1...40).map { said($0, String(repeating: "字", count: 5 + $0 * 9 % 60)) }
    /// 这一行此刻画在屏幕上哪（离列表顶上多少点）：位置 + 整张表格的位移 + 它自己的位移
    private func y(_ d: MessageTableDriver, _ id: String, _ t: CFTimeInterval) -> CGFloat {
        d.table.rect(ofRow: d.rows.firstIndex { $0.id == id }!).minY - d.scroll.contentView.bounds.minY + (d.tableFlight?.shift(t) ?? 0) + (d.rowFlights[id]?.shift(t) ?? 0)
    }
    private func gapToEnd(_ d: MessageTableDriver) -> CGFloat { d.table.rect(ofRow: d.rows.count - 1).maxY + MessageTableDriver.foot - d.scroll.contentView.bounds.maxY }
    private func keys(_ d: MessageTableDriver) -> Int {
        var n = (d.table.layer?.animationKeys() ?? []).filter { $0.hasPrefix("ave.") }.count
        d.table.enumerateAvailableRowViews { v, _ in n += (v.layer?.animationKeys() ?? []).filter { $0.hasPrefix("ave.") }.count }
        return n
    }

    @Test func 自己发一条_旧的从原处让位_新的从下面升上来() {
        Motion.forced = false
        let (d, w, k) = make(old), before = y(d, "m40", k.t)
        d.update(framed(old + [sending("a")]), toEnd: 0)
        #expect(d.atBottom && abs(gapToEnd(d)) < 1, "位置一步到位，动的只是画面")
        #expect(abs(y(d, "m40", k.t) - before) < 0.5, "起步时旧消息还在原来的地方")
        let h = d.table.rect(ofRow: d.rows.firstIndex { $0.id == "oa" }!).height
        #expect(abs(y(d, "m40", k.t + 1) - (before - h)) < 0.5, "走完正好让出新的一条")
        // 新的那条：起步在输入框那里、透明，走完到位
        #expect(y(d, "oa", k.t) > d.scroll.contentView.bounds.height - 54 - MessageTableDriver.foot && d.rowFlights["oa"]?.opacity(k.t) == 0)
        #expect(d.rowFlights["oa"]?.opacity(k.t + 1) == 1 && d.rowFlights["oa"]?.duration == RowMotion.mine)
        #expect(keys(d) >= 2); _ = w
    }
    @Test func 别人发的幅度小时间短() {
        Motion.forced = false
        let (d, w, k) = make(old)
        d.update(framed(old + [said(41)]), toEnd: 0)
        #expect(d.rowFlights["m41"]?.dy == RowMotion.extraOthers && d.rowFlights["m41"]?.duration == RowMotion.others); _ = (w, k)
    }
    @Test func 不该动的时候都直接到位() {
        Motion.forced = false
        func still(_ d: MessageTableDriver, _ why: Comment) { #expect(d.tableFlight == nil && d.rowFlights.isEmpty && keys(d) == 0, why) }
        let (a, wa, _) = make(old); a.update(framed(old + (41...45).map { said($0) }), toEnd: 0); still(a, "一下来五条"); #expect(abs(gapToEnd(a)) < 1)
        let (b, wb, _) = make(old); b.scroll.contentView.scroll(to: NSPoint(x: 0, y: 100)); b.scroll.reflectScrolledClipView(b.scroll.contentView)
        b.update(framed(old + [said(41)]), toEnd: 0); still(b, "正在看旧消息")
        let (c, wc, _) = make(old, settled: false); c.update(framed(old + [said(41)]), toEnd: 0); still(c, "刚打开的那一下补到的")
        let (e, we, _) = make([]); e.update(framed(old), toEnd: 0); still(e, "第一次有内容")
        let (f, wf, _) = make(old); f.update(framed([said(0)] + old), toEnd: 0); still(f, "往上取到更早的")
        Motion.forced = true; let (g, wg, _) = make(old); g.update(framed(old + [sending("a")]), toEnd: 1); still(g, "系统开了减弱动态效果"); #expect(abs(gapToEnd(g)) < 1); Motion.forced = false
        _ = (wa, wb, wc, we, wf, wg)
    }
    @Test func 连着发时从半路上接着走() {
        Motion.forced = false
        let (d, w, k) = make(old)
        d.update(framed(old + [sending("a")]), toEnd: 1); k.t += 0.09
        // 接上的那一刻是重新起步的时间：从图层走到那时的地方接
        let at = k.t + 0.01, m = y(d, "m40", at), a = y(d, "oa", at), alpha = d.rowFlights["oa"]!.opacity(at)
        d.update(framed(old + [sending("a"), sending("b")]), toEnd: 2)
        #expect(abs(y(d, "m40", at) - m) < 0.5 && abs(y(d, "oa", at) - a) < 0.5 && abs(d.rowFlights["oa"]!.opacity(at) - alpha) < 0.01, "不跳")
        #expect(d.rowFlights["ob"]?.opacity(at) == 0 && abs(y(d, "ob", k.t + 1) - (y(d, "oa", k.t + 1) + d.table.rect(ofRow: 41).height)) < 0.5); _ = w
    }
    @Test func 发送后输入框缩回一行_正在走的不跳() {
        Motion.forced = false
        let (d, w, k) = make(old)
        d.update(framed(old, bottom: 120), toEnd: 0)
        #expect(d.tableFlight == nil, "平时输入框变高：直接到位")
        d.update(framed(old + [sending("a")], bottom: 120), toEnd: 1); k.t += 0.03
        let at = k.t + 0.01, m = y(d, "m40", at), a = y(d, "oa", at)
        d.update(framed(old + [sending("a")], bottom: 54), toEnd: 1)
        #expect(abs(gapToEnd(d)) < 1 && abs(y(d, "m40", at) - m) < 0.5 && abs(y(d, "oa", at) - a) < 0.5); _ = w
    }
    @Test func 状态变了_换成正式消息_不再动一次() {
        Motion.forced = false
        let (d, w, k) = make(old)
        d.update(framed(old + [sending("a")]), toEnd: 1); k.t += 0.05
        let start = d.tableFlight?.start
        d.update(framed(old + [sending("a", seq: 41, state: .sent)]), toEnd: 1)
        #expect(d.tableFlight?.start == start, "正在走的接着走，不重来")
        d.update(framed(old + [said(41, "示例", mine: true)]), toEnd: 1)
        #expect(d.tableFlight?.start == start && d.rowFlights["m41"]?.start == start && d.rowFlights["oa"] == nil, "换了 id 还是同一条")
        #expect(keys(d) >= 2, "新的行视图挂上了同一段动画")
        // 早就停稳了才换过来：一点都不动
        let (e, we, q) = make(old); e.update(framed(old + [sending("a")]), toEnd: 1); q.t += 2
        e.update(framed(old + [said(41, "示例", mine: true)]), toEnd: 1)
        #expect(e.tableFlight == nil && e.rowFlights.isEmpty && abs(gapToEnd(e)) < 1 && e.rows.count == 43); _ = (w, we)
    }
    @Test func 别人的话插进来_我正在发的那条留在底下() {
        Motion.forced = false
        let (d, w, k) = make(old)
        d.update(framed(old + [sending("a")]), toEnd: 1); k.t += 2
        let a = y(d, "oa", k.t), m = y(d, "m40", k.t)
        d.update(framed(old + [said(41), sending("a")]), toEnd: 1)
        for t in [0.0, 0.05, 0.1, 1] { #expect(abs(y(d, "oa", k.t + t) - a) < 0.5, "一直在最底下不动") }
        #expect(abs(y(d, "m40", k.t) - m) < 0.5 && d.rowFlights["m41"]?.opacity(k.t) == 0); _ = w
    }
    /// 别人的消息插在我那条待发的上面：新气泡看得见的时候，不能压在还没让开的旧消息上
    @Test(arguments: [2, 180]) func 插进来的那条不和旧消息叠字(_ long: Int) {
        Motion.forced = false
        let mine = sending("a", state: .failed("示例")), (d, w, k) = make(old + [mine]), a = y(d, "oa", k.t)
        d.update(framed(old + [said(41, String(repeating: "长", count: long)), mine]), toEnd: 0)
        for i in 0...60 {
            let t = k.t + Double(i) * 0.005, seen = d.rowFlights["m41"]!.opacity(t)
            #expect(seen <= 0.05 || y(d, "m41", t) >= bottom(d, "m40", t) - 6, "第 \(i * 5) 毫秒，透明度 \(seen)")
            #expect(abs(y(d, "oa", t) - a) < 0.5)
        }
        #expect(d.rowFlights["m41"]!.opacity(k.t + 0.02 + RowMotion.others) == 1, "和旧消息一起走完"); _ = w
    }
    @Test func 别人的和我那条的正式消息一起回来_也不叠字() {
        Motion.forced = false
        let (d, w, k) = make(old + [sending("a", seq: 42, state: .sent)]), a = y(d, "oa", k.t), was = y(d, "m40", k.t)
        d.update(framed(old + [said(41, String(repeating: "长", count: 90)), said(42, "示例", mine: true)]), toEnd: 0)
        #expect(abs(y(d, "m40", k.t) - was) < 0.5)
        for i in 0...60 {
            let t = k.t + Double(i) * 0.005
            #expect(abs(y(d, "m42", t) - a) < 0.5 && (d.rowFlights["m41"]!.opacity(t) <= 0.05 || y(d, "m41", t) >= bottom(d, "m40", t) - 6), "第 \(i * 5) 毫秒")
        }
        _ = w
    }
    @Test func 接连插进来两条_还没露出来的那条接着等() {
        Motion.forced = false
        let mine = sending("a", state: .unknown), (d, w, k) = make(old + [mine]), tall = String(repeating: "长", count: 90)
        d.update(framed(old + [said(41, tall), mine]), toEnd: 0); k.t += 0.06
        let at = k.t + 0.01, seen = (1...40).map { "m\($0)" }.filter { bottom(d, $0, at) > 0 }, was = seen.map { y(d, $0, at) }, top = d.rows[d.table.row(at: NSPoint(x: 1, y: d.scroll.contentView.bounds.minY + 1))].id
        #expect(seen.first != top, "有几行只是被位移带下来的")
        d.update(framed(old + [said(41, tall), said(42, tall), mine]), toEnd: 0)
        for (id, w) in zip(seen, was) { #expect(abs(y(d, id, at) - w) < 0.5, "\(id) 正滑到一半，接着走不跳") }
        for i in 2...60 {
            let t = k.t + Double(i) * 0.005
            for (up, id) in [("m40", "m41"), ("m41", "m42")] { #expect(d.rowFlights[id]!.opacity(t) <= 0.05 || y(d, id, t) >= bottom(d, up, t) - 6, "\(id) 第 \(i * 5) 毫秒") }
        }
        _ = w
    }
    private func bottom(_ d: MessageTableDriver, _ id: String, _ t: CFTimeInterval) -> CGFloat { y(d, id, t) + d.table.rect(ofRow: d.rows.firstIndex { $0.id == id }!).height }
    /// 列表顶到第 40 条之间，此刻画在屏幕上的样子里最大的一段空档：那里没有行视图
    private func hole(_ d: MessageTableDriver) -> CGFloat {
        let t = d.clock(), end = d.rows.firstIndex { $0.id == "m40" }!
        var spans: [(from: CGFloat, to: CGFloat)] = []
        d.table.enumerateAvailableRowViews { _, i in if i <= end { spans.append((self.y(d, d.rows[i].id, t), self.bottom(d, d.rows[i].id, t))) } }
        var at: CGFloat = 0, most: CGFloat = 0
        for s in spans.sorted(by: { $0.from < $1.from }) where s.to > 0 { most = max(most, s.from - at); at = max(at, s.to) }
        return max(most, bottom(d, "m40", t) - at)
    }
    /// 表格要真的在排版才会回收行：窗口得显示出来（全透明、不挡鼠标）
    private func show(_ d: MessageTableDriver, _ w: NSWindow) async throws {
        w.alphaValue = 0; w.ignoresMouseEvents = true; w.orderFrontRegardless()
        d.clock = CACurrentMediaTime; for _ in 0..<60 where hole(d) >= 1 { try await Task.sleep(for: .milliseconds(20)) }; #expect(hole(d) < 1)
    }
    @Test(arguments: [false, true]) func 来一条高的_顶上原来的几条不会先消失(_ pending: Bool) async throws {
        Motion.forced = false
        let tail = pending ? [sending("a", state: .failed("示例"))] : [], (d, w, _) = make(old + tail)
        try await show(d, w); defer { w.orderOut(nil) }
        d.update(framed(old + [said(41, String(repeating: "长", count: 330))] + tail), toEnd: 0)
        #expect(d.table.rect(ofRow: 41).height > 180, "够高才看得出来")
        // 一路都看：只查起步那一刻查不出后来被回收的
        var most = hole(d)
        while d.tableFlight?.over(CACurrentMediaTime()) == false { try await Task.sleep(for: .milliseconds(8)); most = max(most, hole(d)) }
        #expect(most < 1 && d.atBottom && abs(gapToEnd(d)) < 1)
        for _ in 0..<60 where d.table.ahead != 0 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(d.table.ahead == 0 && d.table.visibleRect.height <= d.scroll.contentView.bounds.height, "走完要收回来")
    }
    @Test func 连着来几条高的_最后一次走完才收回来() async throws {
        Motion.forced = false
        let (d, w, _) = make(old), tall = String(repeating: "长", count: 230)
        try await show(d, w); defer { w.orderOut(nil) }
        var most: CGFloat = 0
        for n in 41...43 {
            d.update(framed(old + (41...n).map { said($0, tall) }), toEnd: 0)
            let t = CACurrentMediaTime(); while CACurrentMediaTime() - t < 0.12 { most = max(most, hole(d)); try await Task.sleep(for: .milliseconds(8)) }
        }
        // 第三次还在走，前两次的收尾过点了也不能把它的收回来
        while d.tableFlight?.over(CACurrentMediaTime()) == false { #expect(d.table.ahead > 0); most = max(most, hole(d)); try await Task.sleep(for: .milliseconds(8)) }
        #expect(most < 1, "空了 \(most)")
        for _ in 0..<60 where d.table.ahead != 0 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(d.table.ahead == 0)
        // 走到一半改成不动（一下来很多条）：马上收回来
        d.update(framed(old + (41...44).map { said($0, tall) }), toEnd: 0); #expect(d.table.ahead > 0)
        d.update(framed(old + (41...60).map { said($0) }), toEnd: 0); #expect(d.table.ahead == 0 && d.tableFlight == nil)
    }
    @Test func 走完不留东西_复用的行不带着旧动画() async throws {
        Motion.forced = false
        let (d, w, k) = make(old); d.clock = CACurrentMediaTime
        d.update(framed(old + [sending("a")]), toEnd: 1); #expect(keys(d) >= 2)
        // 动画走着的时候往上滚：新露出来的旧消息不能带着位移、半透明
        d.scroll.contentView.scroll(to: NSPoint(x: 0, y: 60)); d.scroll.reflectScrolledClipView(d.scroll.contentView); d.table.layoutSubtreeIfNeeded()
        d.table.enumerateAvailableRowViews { v, i in if d.rows.indices.contains(i), d.rows[i].id != "oa" { #expect(v.layer?.animation(forKey: RowMotion.fadeKey) == nil) } }
        d.scroll.contentView.scroll(to: NSPoint(x: 0, y: d.table.frame.height)); try await Task.sleep(for: .milliseconds(600))
        d.update(framed(old + [sending("a", state: .sent)]), toEnd: 1)
        #expect(d.tableFlight == nil && d.rowFlights.isEmpty); #expect(CATransform3DIsIdentity(d.table.layer?.transform ?? CATransform3DIdentity)); _ = (w, k)
    }
    @Test func 末尾加一条时别的行不拆_行高和整个重画一样() {
        Motion.forced = false
        let (d, w, _) = make(old)
        d.scroll.layoutSubtreeIfNeeded()
        let i = d.rows.firstIndex { $0.id == "m37" }!, v = d.table.view(atColumn: 0, row: i, makeIfNecessary: true)
        d.update(framed(old + [said(41, String(repeating: "长", count: 90))]), toEnd: 0)
        #expect(v != nil && d.table.view(atColumn: 0, row: i, makeIfNecessary: false) === v, "上面的还是原来那个视图")
        #expect(d.table.numberOfRows == d.rows.count + 1)
        let (e, we, _) = make(old + [said(41, String(repeating: "长", count: 90))])
        for r in 0...d.rows.count { #expect(d.table.rect(ofRow: r) == e.table.rect(ofRow: r)) }
        _ = (w, we)
    }
    @Test func 不在底部时自己发_照旧滚到底() async throws {
        Motion.forced = false
        let (d, w, _) = make(old); d.scroll.contentView.scroll(to: NSPoint(x: 0, y: 100)); d.scroll.reflectScrolledClipView(d.scroll.contentView)
        d.update(framed(old + [sending("a")]), toEnd: 0); d.update(framed(old + [sending("a")]), toEnd: 1)
        for _ in 0..<60 where abs(gapToEnd(d)) >= 1 { try await Task.sleep(for: .milliseconds(50)) }
        #expect(abs(gapToEnd(d)) < 1 && d.atBottom); _ = w
    }
}

@Suite struct 资料页怎么滑 {
    @Test func 弹簧先快后慢_不回头_按时停稳() {
        let s = SlideSpring(from: 0, to: 1, start: 0), v = stride(from: 0.0, through: 0.7, by: 0.01).map(s.cover)
        #expect(zip(v, v.dropFirst()).allSatisfy { $0 <= $1 } && v[0] == 0)
        #expect(s.cover(0.12) > 0.6 && s.cover(0.35) > 0.98 && s.cover(SlideSpring.settle) > 0.9998 && s.over(SlideSpring.settle))
    }
    @Test func 半路改主意位置和速度都接得上() {
        let a = SlideSpring(from: 0, to: 1, start: 0), t = 0.08
        let b = SlideSpring(from: a.cover(t), to: 0, start: t, speed: a.velocity(t))
        #expect(abs(b.cover(t) - a.cover(t)) < 1e-9 && abs(b.velocity(t) - a.velocity(t)) < 1e-9 && b.cover(t + 0.7) < 0.001)
        // 顺着终点甩得再快也不冲过头
        let c = SlideSpring(from: 0.6, to: 0, start: 0, speed: -50)
        #expect(abs(c.speed) <= SlideSpring.omega * 0.6 + 1e-9)
        for i in 0..<70 { let x = c.cover(Double(i) / 100); #expect(x >= 0 && x <= 0.6) }
    }
    @MainActor @Test func 松手去哪() {
        #expect(SlideView.goesBack(offset: 400, speed: 0, width: 800)); #expect(!SlideView.goesBack(offset: 200, speed: 0, width: 800))
        #expect(SlideView.goesBack(offset: 60, speed: 900, width: 800), "甩了一下"); #expect(!SlideView.goesBack(offset: 500, speed: -900, width: 800), "往回甩")
        #expect(!SlideView.goesBack(offset: -10, speed: 900, width: 800))
    }
}

@Suite struct 触控板返回 {
    private typealias S = SwipeBack.Sample
    /// 一次手势：每一下的位移，间隔 10 毫秒
    private func run(_ s: inout SwipeBack, _ steps: [(CGFloat, CGFloat)], end: SwipeBack.Kind = .ended, rest: TimeInterval = 0.01, can: Bool = true) -> [SwipeBack.Verdict] {
        var out: [SwipeBack.Verdict] = [], t = 1.0
        for (i, p) in steps.enumerated() { out.append(s.feed(S(dx: p.0, dy: p.1, kind: i == 0 ? .began : .changed, at: t), can: can)); t += 0.01 }
        out.append(s.feed(S(dx: 0, dy: 0, kind: end, at: t - 0.01 + rest), can: can)); return out
    }
    @Test func 横着往右才接管_跟着手指走() {
        var s = SwipeBack(); let v = run(&s, [(2, 0), (6, 1), (20, 0), (20, 0)])
        #expect(Array(v.prefix(4)) == [.hold, .grab(8), .drag(28), .drag(48)])
        guard case let .release(x, speed, cancelled) = v[4] else { Issue.record("没有松手"); return }
        #expect(x == 48 && !cancelled && speed > 1000)
        // 松手后的惯性吞掉，过完就放开
        #expect(s.feed(S(dx: 9, dy: 0, kind: .momentum, at: 2), can: true) == .swallow && s.coasting)
        #expect(s.feed(S(dx: 0, dy: 0, kind: .momentumEnded, at: 2), can: true) == .swallow && !s.coasting)
        #expect(s.feed(S(dx: 0, dy: 9, kind: .momentum, at: 3), can: true) == .pass)
    }
    @Test func 竖着滑_往左滑_都还给滚动区() {
        var s = SwipeBack(); #expect(run(&s, [(0, 2), (1, 9), (30, 0)]) == [.hold, .giveBack, .pass, .pass], "一开始是竖的，后面横过来也不抢")
        #expect(run(&s, [(-2, 0), (-9, 0)]) == [.hold, .giveBack, .pass]); #expect(run(&s, [(8, 8), (3, 0)])[1] == .giveBack, "斜着滑")
        #expect(run(&s, [(1, 0)]) == [.hold, .giveBack], "只碰了一下")
        #expect(run(&s, [(20, 0), (20, 0)], can: false) == [.pass, .pass, .pass], "上面盖着别的层")
        #expect(s.feed(S(dx: 0, dy: 3, kind: .other, at: 9), can: true) == .pass, "鼠标滚轮")
    }
    @Test func 停住再抬手没有速度_被系统打断要弹回() {
        var s = SwipeBack()
        if case let .release(_, speed, _) = run(&s, [(9, 0), (20, 0), (20, 0)], rest: 0.3).last! { #expect(speed == 0) } else { Issue.record("没有松手") }
        if case let .release(_, _, cancelled) = run(&s, [(9, 0), (20, 0)], end: .cancelled).last! { #expect(cancelled) } else { Issue.record("没有松手") }
    }
}

@MainActor @Suite struct 资料页的层 {
    private final class Below: NSView {}
    private func make() -> (SlideView, Below, NSWindow) {
        let b = Below(), s = SlideView(below: b) { id in let v = NSView(); v.identifier = .init(id); return v }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 500), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView!.wantsLayer = true; s.frame = w.contentView!.bounds; s.autoresizingMask = [.width, .height]; w.contentView!.addSubview(s)
        return (s, b, w)
    }
    private func moving(_ s: SlideView) -> Int { s.subviews.filter { $0.layer?.animation(forKey: SlideView.key) != nil }.count }
    private func hit(_ s: SlideView, _ w: NSWindow) -> NSView? { w.contentView!.hitTest(NSPoint(x: 400, y: 250)) }

    @Test func 滑进来滑出去_走完全拆掉() async throws {
        Motion.forced = false
        let (s, b, w) = make(); #expect(hit(s, w) === b)
        s.follow("甲"); #expect(hit(s, w) === s, "页面还没搭好：点击谁也不收，不会点到下面")
        // 别的测试占着主线程时起步会晚一点：等到真的起步了再看
        for _ in 0..<200 where s.spring == nil { try await Task.sleep(for: .milliseconds(5)) }
        #expect(moving(s) == 4 && s.cover < 1 && hit(s, w) === s.page); #expect(b.frame == s.bounds && s.page?.frame == s.bounds, "位置大小不变，只有图层在动")
        for _ in 0..<60 where s.spring != nil { try await Task.sleep(for: .milliseconds(50)) }
        #expect(moving(s) == 0 && s.cover == 1 && s.page != nil)
        s.follow(nil); #expect(hit(s, w) === b, "一关就点得到下面")
        for _ in 0..<60 where s.page != nil { try await Task.sleep(for: .milliseconds(50)) }
        #expect(s.page == nil && moving(s) == 0 && s.cover == 0 && b.superview === s && b.frame == s.bounds)
    }
    @Test func 快速开关不卡在半路() async throws {
        Motion.forced = false
        let (s, b, w) = make()
        for i in 0..<9 { s.follow(i % 2 == 0 ? "甲" : nil); if i % 3 == 0 { try await Task.sleep(for: .milliseconds(30)) } }
        s.follow(nil)
        for _ in 0..<60 where s.page != nil || s.spring != nil { try await Task.sleep(for: .milliseconds(50)) }
        #expect(s.page == nil && moving(s) == 0 && hit(s, w) === b)
        s.follow(nil); s.follow("甲"); s.follow(nil); s.follow("乙")
        try await Task.sleep(for: .milliseconds(80)); #expect(s.page?.identifier?.rawValue == "乙")
        for _ in 0..<60 where s.spring != nil { try await Task.sleep(for: .milliseconds(50)) }
        #expect(s.cover == 1 && moving(s) == 0 && hit(s, w) === s.page)
        // 盖着的时候换一个人：直接换内容
        s.follow("丙"); #expect(s.page?.identifier?.rawValue == "丙" && moving(s) == 0 && s.subviews.count == 4)
    }
    @Test func 减弱动态效果时直接到位() {
        Motion.forced = true; defer { Motion.forced = false }
        let (s, b, w) = make()
        s.follow("甲"); #expect(s.cover == 1 && s.page != nil && moving(s) == 0); s.follow(nil); #expect(s.cover == 0 && s.page == nil && hit(s, w) === b)
    }
    @Test func 手指拖着走_松手返回或弹回() async throws {
        Motion.forced = false
        let (s, _, w) = make(); s.follow("甲", animated: false)
        s.grab(); s.drag(200); #expect(abs(s.cover - 0.75) < 1e-6 && moving(s) == 4)
        #expect(!s.letGo(200, speed: 0, cancelled: false) && s.spring?.to == 1)
        // 弹回的半路上又抓住：从那儿接着
        let at = s.cover; s.grab(); #expect(abs(s.cover - at) < 0.05)
        s.drag(500); #expect(!s.letGo(500, speed: 0, cancelled: true), "被系统打断：弹回")
        s.grab(); s.drag(500); #expect(s.letGo(500, speed: 800, cancelled: false)); s.follow(nil, speed: 800)
        #expect(s.spring?.to == 0 && (s.spring?.speed ?? 0) < 0, "接着手指的速度往外走")
        for _ in 0..<60 where s.page != nil { try await Task.sleep(for: .milliseconds(50)) }
        #expect(s.page == nil && moving(s) == 0); _ = w
    }
    /// 下面那一层在窗口里这一点会冒出什么提示文字。直接问 SwiftUI 挂在跟踪区上的那个提示管理器：真的等提示条弹出来要占着鼠标，也不稳
    private func tips(_ s: SlideView, _ x: CGFloat, _ y: CGFloat) -> [String] {
        let host = s.subviews[0], ask = NSSelectorFromString("dynamicToolTipStringAtPoint:trackingRect:")
        typealias Ask = @convention(c) (AnyObject, Selector, NSPoint, UnsafeMutablePointer<NSRect>) -> Unmanaged<AnyObject>?
        return host.trackingAreas.compactMap { $0.owner as? NSObject }.filter { $0.responds(to: ask) }.compactMap { o in
            var r = NSRect.zero; let p = host.convert(NSPoint(x: x, y: s.window!.contentView!.bounds.height - y), from: nil)
            return unsafeBitCast(o.method(for: ask), to: Ask.self)(o, ask, p, &r)?.takeUnretainedValue() as? String
        }
    }
    @Test func 盖着的时候下面的按钮不冒提示文字() async throws {
        setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1); Motion.forced = false
        let app = AppModel(), ui = app.ui; await app.store.start(); await app.store.open(try #require(app.store.groups.first).id)
        let id = try #require(app.store.selected), m = try #require(app.store.conversations[id]?.messages.last { $0.senderID != app.store.me && !$0.isTip })
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 780), styleMask: [.borderless], backing: .buffered, defer: false); w.isReleasedWhenClosed = false
        let h = NSHostingView(rootView: SlideStage().environment(app).environment(\.imageLoader, app.loader).frame(width: 1180, height: 780)); h.sizingOptions = []; w.contentView = h
        w.alphaValue = 0; w.ignoresMouseEvents = true; w.orderFrontRegardless(); defer { w.orderOut(nil) }
        func find(_ v: NSView) -> SlideView? { v as? SlideView ?? v.subviews.lazy.compactMap(find).first }
        // 顶栏右上角的「更多」、输入区左边的附件钮
        func shown() async throws -> [String] { try await Task.sleep(for: .milliseconds(120)); h.layoutSubtreeIfNeeded(); let s = try #require(find(h)); return tips(s, 1144, 36) + tips(s, 32, 748) }
        var free: [String] = []
        for _ in 0..<40 where free.count < 2 { free = try await shown() }
        // 系统换了内部写法就问不出来，这一条不算数
        guard !free.isEmpty else { return }
        #expect(free.count == 2, "\(free)")
        ui.profile = m.senderID; #expect(try await shown() == [], "资料页"); ui.profile = nil; #expect(try await shown() == free, "返回后照旧")
        ui.menu = MenuTarget(chat: id, message: m, mine: false, point: .zero); #expect(try await shown() == [], "右键菜单"); ui.menu = nil
        ui.viewer = Viewing(thumb: nil, full: "sample", title: "示例"); #expect(try await shown() == [], "大图"); ui.viewer = nil
        #expect(try await shown() == free)
    }
    @Test func 监听一定拆掉() {
        let app = AppModel(), (s, _, w) = make(), n = SwipeListener.alive, l = SwipeListener()
        l.start(s, app.ui); l.start(s, app.ui); #expect(SwipeListener.alive == n + 1)
        l.stop(); l.stop(); #expect(SwipeListener.alive == n); _ = w
    }
}
