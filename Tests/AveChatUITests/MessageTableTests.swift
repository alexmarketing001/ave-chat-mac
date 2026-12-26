import AppKit
import SwiftUI
import Testing
@testable import ChatCore
@testable import AveChatUI

/// 每条消息长短不一，量的是同一条在屏幕上的位置
@MainActor @Suite struct 消息列表 {
    private func rows(_ r: ClosedRange<Int>) -> [Row] {
        r.map { n in
            let text = String(repeating: "示例文字", count: 1 + n * 7 % 40)
            let m = ChatMessage(try! JSONValue(data: Data(#"{"msg_seq":\#(n),"sender_user_id":"b","sent_at":5,"body":[{"type":"text","text":"\#(text)"}]}"#.utf8)))
            return .message(m, mine: false, joined: false, time: text, atMe: false)
        }
    }
    private func make(_ r: [Row]) -> (MessageTableDriver, NSWindow) {
        let d = MessageTableDriver()
        d.view = { r in if case let .message(_, _, _, t, _) = r { return AnyView(Text(t).font(.system(size: 14)).padding(8)) }; return AnyView(EmptyView()) }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 600), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = d.scroll; w.layoutIfNeeded(); d.update(r, toEnd: 0); return (d, w)
    }
    private func y(_ d: MessageTableDriver, _ seq: Int) -> CGFloat { d.table.rect(ofRow: d.rows.firstIndex { $0.id == "m\(seq)" }!).minY - d.scroll.contentView.bounds.minY }
    private func scroll(_ d: MessageTableDriver, to seq: Int) { d.scroll.contentView.scroll(to: NSPoint(x: 0, y: d.table.rect(ofRow: d.rows.firstIndex { $0.id == "m\(seq)" }!).minY + 7)) }
    private func gapToEnd(_ d: MessageTableDriver) -> CGFloat { d.table.rect(ofRow: d.rows.count - 1).maxY + MessageTableDriver.foot - d.scroll.contentView.bounds.maxY }

    @Test func 打开就在最新一条() { let (d, _) = make(rows(101...150)); #expect(d.atBottom && abs(gapToEnd(d)) < 1) }
    @Test func 往上加更早的画面不动() {
        let (d, _) = make(rows(101...150)); scroll(d, to: 103)
        #expect(!d.atBottom)
        for from in [51, 1] { let before = y(d, 103); d.update(rows(from...150), toEnd: 0); #expect(abs(y(d, 103) - before) < 1, "加到 \(from)") }
    }
    @Test func 消息很多时往上加更早的画面也不动() {
        let (d, _) = make(rows(1001...2500))
        for (seq, from) in [(1003, 951), (1700, 901), (2300, 851)] {
            scroll(d, to: seq); d.scroll.layoutSubtreeIfNeeded(); let before = y(d, seq)
            d.update(rows(from...2500), toEnd: 0); d.scroll.layoutSubtreeIfNeeded()
            #expect(abs(y(d, seq) - before) < 1, "看着 \(seq)")
        }
        d.update(d.rows, toEnd: 1); d.scroll.contentView.scroll(to: NSPoint(x: 0, y: d.table.rect(ofRow: d.rows.count - 1).maxY)); #expect(gapToEnd(d) <= MessageTableDriver.foot)
    }
    @Test func 看旧消息时来新的不动贴底时跟到底() {
        let (d, _) = make(rows(1...50)); scroll(d, to: 20); let before = y(d, 20)
        d.update(rows(1...55), toEnd: 0); #expect(abs(y(d, 20) - before) < 1 && !d.atBottom)
        let (e, _) = make(rows(1...50)); e.update(rows(1...55), toEnd: 0); #expect(e.atBottom && abs(gapToEnd(e)) < 1)
    }
    @Test func 改窗口宽度最上面那条还在() {
        let (d, w) = make(rows(1...50)); scroll(d, to: 20); let before = y(d, 20), h = d.table.rect(ofRow: 19).height
        w.setContentSize(NSSize(width: 340, height: 600)); w.layoutIfNeeded()
        #expect(d.table.rect(ofRow: 19).height > h && abs(y(d, 20) - before) < 1)
    }
    /// 聊天区实际给列表的样子：最前面垫一行空白（借「日期」这种行），后面是日期行，再是消息
    private func framed(_ r: ClosedRange<Int>) -> [Row] { [ConversationLayout.gap(.top, 44), .day(key: 1, label: "今天")] + rows(r) + [ConversationLayout.gap(.bottom, 54)] }
    @Test func 滚到最顶再取更早的_不停在顶上接着取() {
        // 以前拿顶上那行空白当「最上面看得见的」：取完更早的一页画面还在最顶，又触发取下一页，一直取到整个群取完
        let (d, _) = make(framed(101...150)); var asked = 0; d.onNearTop = { asked += 1 }
        d.scroll.contentView.scroll(to: .zero); d.scroll.reflectScrolledClipView(d.scroll.contentView)
        let before = y(d, 101)
        d.update(framed(51...150), toEnd: 0)
        #expect(abs(y(d, 101) - before) < 1, "原来最上面那条消息留在原处")
        #expect(d.scroll.contentView.bounds.minY > d.scroll.contentView.bounds.height, "画面不在顶上了，不会接着往前取")
    }
    @Test func 不满一屏时主动问更早的_同一个开头只问一次() async throws {
        let (d, _) = make(framed(149...150)); var asked = 0; d.onNearTop = { asked += 1 }
        d.update(framed(149...150), toEnd: 0)
        try await Task.sleep(for: .milliseconds(30)); #expect(asked == 1, "滚不动，也要去取更早的")
        // 取失败：界面重画、行没变，不能连着重试
        d.update(framed(149...150), toEnd: 0); d.update(framed(149...150), toEnd: 0)
        try await Task.sleep(for: .milliseconds(30)); #expect(asked == 1)
        // 取到的那一页一行都画不出来（全是「正在输入」这类）：行没变，但手里最早一条变了，接着问
        d.update(framed(149...150), toEnd: 0, reach: 99)
        try await Task.sleep(for: .milliseconds(30)); #expect(asked == 2)
        // 取到了、还是不满一屏：接着问；满了就不问了
        d.update(framed(147...150), toEnd: 0, reach: 99)
        try await Task.sleep(for: .milliseconds(30)); #expect(asked == 3)
        d.update(framed(51...150), toEnd: 0, reach: 51)
        try await Task.sleep(for: .milliseconds(30)); #expect(asked == 3)
    }
    @Test func 还没量出宽度时的跳转留着_量出来再跳() {
        // 表格刚建出来（还没放进窗口）就带着跳转：以前这一次被白白记掉，随后滚到最底
        let d = MessageTableDriver()
        d.view = { r in if case let .message(_, _, _, t, _) = r { return AnyView(Text(t).font(.system(size: 14)).padding(8)) }; return AnyView(EmptyView()) }
        d.update(rows(1...80), toEnd: 0); d.jump(to: "m20", tick: 1)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 600), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = d.scroll; w.layoutIfNeeded()
        let b = d.scroll.contentView.bounds, r = d.table.rect(ofRow: 19)
        #expect(!d.atBottom && abs(r.midY - b.midY) < 1, "第 20 条在中间")
        // 同一次跳转不重复跳
        scroll(d, to: 60); let before = y(d, 60); d.jump(to: "m20", tick: 1); #expect(abs(y(d, 60) - before) < 1)
    }
    @Test func 找不到的那一行也算跳过了_清掉以后次数可以从头数() {
        let (d, _) = make(rows(1...80))
        d.jump(to: "m120", tick: 1)
        // 这一行后来出现了：不能突然跳过去
        d.update(rows(1...200), toEnd: 0); d.jump(to: "m120", tick: 1); #expect(d.atBottom)
        // 外面清掉跳转后，下一次又是第 1 次：照样要跳
        d.jumpCleared(); d.jump(to: "m120", tick: 1)
        #expect(!d.atBottom && abs(d.table.rect(ofRow: 119).midY - d.scroll.contentView.bounds.midY) < 1)
    }
    @Test func 系统要把滚动条改成占地方的_不跟着变窄() {
        let (d, _) = make(rows(1...80)), wide = d.scroll.contentView.bounds.width
        // 插上鼠标、应用第一次开窗口时系统会这样改
        d.scroll.scrollerStyle = .legacy; d.scroll.layoutSubtreeIfNeeded()
        #expect(d.scroll.scrollerStyle == .overlay && d.scroll.contentView.bounds.width == wide)
    }
    @Test func 行很多时改宽度_等宽度停下来只量一次() async throws {
        // 第 180 条是很长的一段：变窄以后一定会多折几行
        let (d, w) = make(rows(1...(MessageTableDriver.measureNow + 100))); scroll(d, to: 180)
        let before = y(d, 180), h = d.table.rect(ofRow: 179).height
        for width in [480, 420, 340] { w.setContentSize(NSSize(width: width, height: 600)); w.layoutIfNeeded() }
        #expect(d.table.rect(ofRow: 179).height == h, "宽度还在变：先不量")
        // 别的测试占着主线程时会晚一点：一小段一小段地等，最多 3 秒
        for _ in 0..<60 where d.table.rect(ofRow: 179).height == h { try await Task.sleep(for: .milliseconds(50)) }
        #expect(d.table.rect(ofRow: 179).height > h && abs(y(d, 180) - before) < 1, "停下来以后按新宽度量，最上面那条还在原处")
    }
}

/// 量过的行高跨会话留着：只有内容、宽度、附带的数都没变才用
@MainActor @Suite(.serialized) struct 行高缓存 {
    private func row(_ n: Int, _ text: String = "示例") -> Row {
        // 和上面一样把文字放在 time 里（这份假数据的正文解析不出文字），行的内容不同就靠它
        let m = ChatMessage(try! JSONValue(data: Data(#"{"msg_seq":\#(n),"sender_user_id":"b","sent_at":5,"body":[{"type":"text","text":"x"}]}"#.utf8)))
        return .message(m, mine: false, joined: false, time: text, atMe: false)
    }
    @Test func 内容宽度附带的数都一样才用() {
        RowHeightCache.clear(); defer { RowHeightCache.clear() }
        RowHeightCache.put("a", width: 600, row: row(1), extra: 0, height: 44)
        #expect(RowHeightCache.height("a", width: 600, row: row(1), extra: 0) == 44)
        #expect(RowHeightCache.height("a", width: 601, row: row(1), extra: 0) == nil, "宽度变了不用")
        #expect(RowHeightCache.height("a", width: 600, row: row(1, "改过的字"), extra: 0) == nil, "内容变了不用")
        #expect(RowHeightCache.height("a", width: 600, row: row(1), extra: 7) == nil, "表情回应变了不用")
        #expect(RowHeightCache.height("b", width: 600, row: row(1), extra: 0) == nil, "别的会话不用")
        #expect(RowHeightCache.height("", width: 600, row: row(1), extra: 0) == nil, "没给名字就不留")
        RowHeightCache.put("", width: 600, row: row(1), extra: 0, height: 44)
        #expect(RowHeightCache.chatCount == 1)
    }
    @Test func 宽度变了整份作废只留最近十二个() {
        RowHeightCache.clear(); defer { RowHeightCache.clear() }
        RowHeightCache.put("a", width: 600, row: row(1), extra: 0, height: 44)
        RowHeightCache.put("a", width: 500, row: row(2), extra: 0, height: 60)
        #expect(RowHeightCache.height("a", width: 600, row: row(1), extra: 0) == nil && RowHeightCache.height("a", width: 500, row: row(2), extra: 0) == 60)
        for i in 0..<RowHeightCache.keep { RowHeightCache.put("c\(i)", width: 500, row: row(1), extra: 0, height: 30) }
        #expect(RowHeightCache.chatCount == RowHeightCache.keep)
        #expect(RowHeightCache.height("a", width: 500, row: row(2), extra: 0) == nil, "最久没用的被挤掉")
        #expect(RowHeightCache.height("c0", width: 500, row: row(1), extra: 0) == 30)
    }
    @Test func 新建的表格直接用上次量的() {
        RowHeightCache.clear(); defer { RowHeightCache.clear() }
        var measured = 0
        func table() -> (MessageTableDriver, NSWindow) {
            let d = MessageTableDriver(); d.cacheKey = "chat"
            d.view = { r in measured += 1; if case let .message(_, _, _, t, _) = r { return AnyView(Text(t).font(.system(size: 14)).padding(8)) }; return AnyView(EmptyView()) }
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
            d.scroll.frame = w.contentView!.bounds; d.scroll.autoresizingMask = [.width, .height]; w.contentView!.addSubview(d.scroll)
            d.update((1...30).map { row($0, String(repeating: "字", count: 5 + $0 * 9 % 60)) }, toEnd: 0)
            w.contentView!.layoutSubtreeIfNeeded(); d.scroll.tile()
            NotificationCenter.default.post(name: NSView.frameDidChangeNotification, object: d.scroll.contentView)
            return (d, w)
        }
        let (a, wa) = table(); let h1 = (0..<30).map { a.tableView(a.table, heightOfRow: $0) }
        let first = measured; #expect(first >= 30)
        measured = 0
        let (b, wb) = table(); let h2 = (0..<30).map { b.tableView(b.table, heightOfRow: $0) }
        #expect(h1 == h2, "两次的行高一样")
        // 第二张表格画看得见的那几行还会调 view，但不会为了量高度把 30 行都建一遍
        #expect(measured < first, "第二次建表格少建了很多行：\(measured) 对 \(first)")
        _ = (wa, wb)
    }
}

/// 只有头尾留白变了：别的行不动
@MainActor @Suite struct 局部更新 {
    private func rows(_ n: Int, top: CGFloat = 60) -> [Row] {
        [ConversationLayout.gap(.top, top)] + (1...n).map { i in
            let m = ChatMessage(try! JSONValue(data: Data(#"{"msg_seq":\#(i),"sender_user_id":"b","sent_at":5,"body":[{"type":"text","text":"x"}]}"#.utf8)))
            return .message(m, mine: false, joined: false, time: String(repeating: "字", count: 5 + i * 9 % 60), atMe: false)
        } + [ConversationLayout.gap(.bottom, 58)]
    }
    private func window() -> NSWindow { NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 400), styleMask: [.borderless], backing: .buffered, defer: false) }
    private func mount(_ d: MessageTableDriver, _ w: NSWindow) {
        d.view = { r in if let h = ConversationLayout.gapHeight(r) { return AnyView(Color.clear.frame(height: h)) }; if case let .message(_, _, _, t, _) = r { return AnyView(Text(t).font(.system(size: 14)).padding(8)) }; return AnyView(EmptyView()) }
        d.scroll.frame = w.contentView!.bounds; d.scroll.autoresizingMask = [.width, .height]; w.contentView!.addSubview(d.scroll); w.contentView!.layoutSubtreeIfNeeded()
    }
    @Test func 只有头尾留白变了不拆别的行() {
        let d = MessageTableDriver(), w = window(); mount(d, w)
        d.update(rows(40), toEnd: 0); w.contentView!.layoutSubtreeIfNeeded()
        d.scroll.contentView.scroll(to: NSPoint(x: 0, y: 200)); d.scroll.reflectScrolledClipView(d.scroll.contentView); d.table.layoutSubtreeIfNeeded()
        let i = d.table.row(at: NSPoint(x: 1, y: d.scroll.contentView.bounds.midY)), v = d.table.view(atColumn: 0, row: i, makeIfNecessary: true)
        let before = d.table.rect(ofRow: i).minY - d.scroll.contentView.bounds.minY
        d.update(rows(40, top: 110), toEnd: 0)
        #expect(v != nil && d.table.view(atColumn: 0, row: i, makeIfNecessary: false) === v, "中间那行还是原来那个")
        #expect(d.table.rect(ofRow: 0).height == 110, "留白变高了")
        #expect(abs(d.table.rect(ofRow: i).minY - d.scroll.contentView.bounds.minY - before) < 1, "画面没有跳")
    }

    // ---- 行没变，只是附带的数变了（预览卡片到了、卡片过期、表情回应） ----
    /// 高度跟着附带的数走的行
    private final class Tall { var of: [String: CGFloat] = [:] }
    private func grown(_ d: MessageTableDriver, _ w: NSWindow, _ t: Tall) {
        mount(d, w)
        d.view = { r in if let h = ConversationLayout.gapHeight(r) { return AnyView(Color.clear.frame(height: h)) }; return AnyView(Color.gray.frame(height: 40 + (t.of[r.id] ?? 0))) }
    }
    private func extra(_ t: Tall) -> (Row) -> Int { { Int(t.of[$0.id] ?? 0) } }
    private func y(_ d: MessageTableDriver, _ seq: Int) -> CGFloat { d.table.rect(ofRow: seq).minY - d.scroll.contentView.bounds.minY }
    @Test func 顶上刚露头的那条长出卡片_正在看的不动() {
        let d = MessageTableDriver(), w = window(), t = Tall(); grown(d, w, t)
        d.update(rows(60), toEnd: 0, extra: extra(t)); w.contentView!.layoutSubtreeIfNeeded()
        // 第 20 条只露出最下面 12 点
        d.scroll.contentView.scroll(to: NSPoint(x: 0, y: d.table.rect(ofRow: 20).maxY - 12)); d.scroll.reflectScrolledClipView(d.scroll.contentView)
        let mid = d.table.row(at: NSPoint(x: 1, y: d.scroll.contentView.bounds.midY)), before = y(d, mid)
        t.of = ["m20": 295]; d.update(rows(60), toEnd: 0, extra: extra(t))
        #expect(d.table.rect(ofRow: 20).height == 335 && abs(y(d, mid) - before) < 1, "顶上那条变高")
        // 正中那条上面、看得见的一条变高：正中那条也不动
        t.of["m\(mid - 2)"] = 200; d.update(rows(60), toEnd: 0, extra: extra(t)); #expect(abs(y(d, mid) - before) < 1)
        // 同时取到更早的（行变了）：还是以最上面看得见的那条为准
        let top = d.table.row(at: NSPoint(x: 1, y: d.scroll.contentView.bounds.minY + 1)), was = y(d, top); t.of["m\(top + 1)"] = 90
        d.update(rows(60, top: 80), toEnd: 0, extra: extra(t)); #expect(abs(y(d, top) - was) < 1)
        _ = w
    }
    @Test func 贴着底时卡片到了还是贴底() {
        let d = MessageTableDriver(), w = window(), t = Tall(); grown(d, w, t)
        d.update(rows(60), toEnd: 0, extra: extra(t)); w.contentView!.layoutSubtreeIfNeeded(); #expect(d.atBottom)
        t.of = ["m58": 295]; d.update(rows(60), toEnd: 0, extra: extra(t))
        #expect(d.atBottom && abs(d.table.rect(ofRow: 61).maxY + MessageTableDriver.foot - d.scroll.contentView.bounds.maxY) < 1); _ = w
    }
    // ---- 列表底下被输入区盖住一截（输入框最高能到半屏） ----
    /// 顶上让出 top、底下让出 bottom 的列表；行高 40，tall 里的另加
    private func covered(_ top: CGFloat, _ bottom: CGFloat, _ n: Int = 60) -> [Row] { Array(rows(n, top: top).dropLast()) + [ConversationLayout.gap(.bottom, bottom)] }
    private func end(_ d: MessageTableDriver) -> CGFloat { d.table.rect(ofRow: d.rows.count).maxY - d.scroll.contentView.bounds.maxY }
    @Test func 跳到某一条_放在没被盖住的那一块中间() {
        for bottom: CGFloat in [54, 200, 260] {
            let d = MessageTableDriver(), w = window(), t = Tall(); t.of = ["m20": 20, "m40": 400]; grown(d, w, t)
            d.update(covered(60, bottom), toEnd: 0, extra: extra(t)); w.contentView!.layoutSubtreeIfNeeded()
            let h = d.scroll.contentView.bounds.height
            d.jump(to: "m20", tick: 1)
            #expect(abs(y(d, 20) + 30 - (60 + h - bottom) / 2) < 1, "底下盖住 \(bottom)：在露出来的那块正中")
            // 比露出来的那块还高：从头看起，上沿贴着顶栏下沿
            d.jump(to: "m40", tick: 2); #expect(abs(y(d, 40) - 60) < 1, "底下盖住 \(bottom)"); _ = w
        }
    }
    @Test func 刚跳过来_输入框长高时贴底的还是贴底() {
        let d = MessageTableDriver(), w = window(), t = Tall(); grown(d, w, t)
        d.update(covered(60, 54), toEnd: 0, extra: extra(t)); w.contentView!.layoutSubtreeIfNeeded()
        d.jump(to: "m59", tick: 1); #expect(d.atBottom && d.aimedAt == "m59")
        for bottom: CGFloat in [71, 200, 88, 54] { d.update(covered(60, bottom), toEnd: 0, extra: extra(t)); #expect(d.atBottom && abs(end(d)) < 1, "盖住 \(bottom)") }
        // 没贴底的：看着的不动
        d.jump(to: "m20", tick: 2); let before = y(d, 20)
        d.update(covered(60, 200), toEnd: 0, extra: extra(t)); #expect(abs(y(d, 20) - before) < 1 && !d.atBottom); _ = w
    }
    @Test func 往上翻着时末尾来了很高的一条_最底在哪当场就准() {
        // 新的一行在屏幕外面，表格先拿平均高度顶着：「回到最新」的终点会算短，滚到那里停一下再猛地跳到底
        let d = MessageTableDriver(), w = window(), t = Tall(); t.of = ["m61": 380]; grown(d, w, t)
        d.update(covered(60, 260), toEnd: 0, extra: extra(t)); w.contentView!.layoutSubtreeIfNeeded()
        d.scroll.contentView.scroll(to: NSPoint(x: 0, y: 1200)); d.scroll.reflectScrolledClipView(d.scroll.contentView); #expect(!d.atBottom)
        d.update(covered(60, 260, 61), toEnd: 0, extra: extra(t)); d.update(covered(60, 54, 61), toEnd: 0, extra: extra(t))
        let real = (0...d.rows.count).reduce(CGFloat(0)) { $0 + d.tableView(d.table, heightOfRow: $1) }
        #expect(abs(d.table.rect(ofRow: d.rows.count).maxY - real) < 1); _ = w
    }
    @Test func 一下变很多行时整个重画_少的只动那几行() {
        let d = MessageTableDriver(), w = window(), t = Tall(); grown(d, w, t)
        d.update(rows(200), toEnd: 0, extra: extra(t)); w.contentView!.layoutSubtreeIfNeeded(); d.table.layoutSubtreeIfNeeded()
        // 整个重画会把看得见的行都换成新的视图：拿一条没变的看它换没换
        let v = d.table.view(atColumn: 0, row: 198, makeIfNecessary: true)
        t.of = ["m3": 9, "m190": 9]; d.update(rows(200), toEnd: 0, extra: extra(t)); #expect(v != nil && d.table.view(atColumn: 0, row: 198, makeIfNecessary: true) === v)
        for i in 100...160 { t.of["m\(i)"] = 9 }; d.update(rows(200), toEnd: 0, extra: extra(t)); #expect(d.table.view(atColumn: 0, row: 198, makeIfNecessary: true) !== v)
        let r = (0..<202).map { d.table.rect(ofRow: $0) }; #expect(r[120].height == 49 && r[3].height == 49 && r[90].height == 40); _ = w
    }
    private func image(_ d: MessageTableDriver, _ row: Int) -> Data? {
        guard let v = d.table.view(atColumn: 0, row: row, makeIfNecessary: true) else { return nil }
        v.layoutSubtreeIfNeeded(); guard let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return nil }
        v.cacheDisplay(in: v.bounds, to: r); return r.tiffRepresentation
    }
    @Test func 看着卡片过期_画出来的跟着变() async throws {
        setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1)
        let app = AppModel(), until = (Date().timeIntervalSince1970 + 1.2) * 1000
        var card = TemplateCard(); card.title = "示例"; card.body = "示例"; card.expiresAt = until
        let shown = card
        func table(_ x: Int) -> (MessageTableDriver, NSWindow) {
            let d = MessageTableDriver(), w = window(); mount(d, w)
            d.view = { r in if let h = ConversationLayout.gapHeight(r) { return AnyView(Color.clear.frame(height: h)) }; return AnyView(TemplateCardView(card: shown).environment(app)) }
            d.update(rows(2), toEnd: 0, extra: { $0.id == "m1" ? x : 0 }); w.contentView!.layoutSubtreeIfNeeded(); return (d, w)
        }
        let (d, w) = table(0), h = d.table.rect(ofRow: 1).height, before = image(d, 1)
        try #require(Date().timeIntervalSince1970 * 1000 < until, "机器太忙，卡片还没量就过期了")
        try await Task.sleep(for: .milliseconds(1300))
        d.update(rows(2), toEnd: 0, extra: { $0.id == "m1" ? 1 : 0 }); w.contentView!.layoutSubtreeIfNeeded()
        let (e, u) = table(1)
        #expect(d.table.rect(ofRow: 1).height > h && image(d, 1) != before && image(d, 1) == image(e, 1), "和新打开时画的一样"); _ = u
    }
    /// 附带的数变了（比如点了个表情回应）只是让里面看它的那块重算：行要是整个重建，正在播的动图会从头来、高亮会重新闪一次
    @Test func 附带的数变了_行里的东西不重建() {
        final class Count { var born: [String: Int] = [:] }
        struct Cell: View { let id: String, c: Count; @State private var x = 0; var body: some View { Color.gray.frame(height: 40).onAppear { c.born[id, default: 0] += 1 } } }
        let d = MessageTableDriver(), w = window(), c = Count(); mount(d, w)
        d.view = { r in if let h = ConversationLayout.gapHeight(r) { return AnyView(Color.clear.frame(height: h)) }; return AnyView(Cell(id: r.id, c: c)) }
        w.alphaValue = 0; w.ignoresMouseEvents = true; w.orderFrontRegardless(); defer { w.orderOut(nil) }
        d.update(rows(8), toEnd: 0); w.contentView!.layoutSubtreeIfNeeded(); d.table.displayIfNeeded()
        let first = c.born; #expect(first["m5"] == 1)
        for x in 1...3 { d.update(rows(8), toEnd: 0, extra: { ["m4", "m5", "m7"].contains($0.id) ? x : 0 }); w.contentView!.layoutSubtreeIfNeeded(); d.table.displayIfNeeded() }
        #expect(c.born == first)
    }
}
