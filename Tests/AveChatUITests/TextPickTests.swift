import AppKit
import SwiftUI
import Testing
@testable import ChatCore
@testable import AveChatUI

private let evm = "0x00000000000000000000000000000000000000d3"
private let family = "👨‍👩‍👧‍👦"

/// 选词、选段、拖着扩：只看字，不看画在哪
@Suite struct 选字范围 {
    private func word(_ s: String, _ of: String) -> String { let n = s as NSString; return n.substring(with: PickLogic.word(s, at: n.range(of: of).location)) }
    private func spot(_ caret: Int, _ char: Int? = nil) -> PickSpot { PickSpot(caret: caret, char: char ?? caret, onText: true) }

    @Test func 双击选一个词() {
        #expect(word("will there be a recording?", "cording") == "recording")
        #expect(word("今天下班前给我们就行", "们") == "我们", "中文按系统分词")
        #expect(word("合约 \(evm) 对吧", "00d3") == evm, "整个地址是一个词")
        #expect(word("好的👍收到", "👍") == "👍" && word("一家\(family)人", family) == family, "emoji 是完整的一个")
        #expect(word("cafe\u{301} ok", "caf") == "cafe\u{301}", "带声调的字母不切开")
        #expect(PickLogic.word("", at: 0).length == 0 && PickLogic.word("好", at: 9) == NSRange(location: 0, length: 1))
    }
    @Test func 三击选一段() {
        let s = "第一段\n\n第二段很长很长\r\n第三段"
        func line(_ of: String) -> String { let n = s as NSString; return n.substring(with: PickLogic.line(s, at: n.range(of: of).location + 1)) }
        #expect(line("第一") == "第一段" && line("第二") == "第二段很长很长" && line("第三") == "第三段", "不带换行符")
        #expect(PickLogic.line("只有一段", at: 2) == NSRange(location: 0, length: 4), "只有一段就是整条")
        #expect(PickLogic.line(s, at: 4).length == 0, "空的一段")
    }
    @Test func 拖着扩() {
        let s = "一二三\(family)四五", n = s as NSString
        #expect(PickLogic.span(s, .char, from: NSRange(location: 1, length: 0), to: spot(3)) == NSRange(location: 1, length: 2))
        #expect(PickLogic.span(s, .char, from: NSRange(location: 3, length: 0), to: spot(1)) == NSRange(location: 1, length: 2), "往回拖也一样")
        // 停在 emoji 中间（正常不会）：扩到完整的一个
        #expect(n.substring(with: PickLogic.span(s, .char, from: NSRange(location: 2, length: 0), to: spot(5))) == "三\(family)")
        let w = "will there be a recording", from = PickLogic.word(w, at: 6)
        #expect((w as NSString).substring(with: PickLogic.span(w, .word, from: from, to: spot(15, 15 + 2))) == "there be a recording", "双击不放再拖：整个词整个词地扩")
        #expect((w as NSString).substring(with: PickLogic.span(w, .word, from: from, to: spot(1))) == "will there")
        let p = "第一段\n第二段\n第三段"
        #expect((p as NSString).substring(with: PickLogic.span(p, .line, from: PickLogic.line(p, at: 5), to: spot(9))) == "第二段\n第三段", "三击再拖按段扩")
    }
    @Test func 画出来的字对回原文_垫的不算() {
        let s = "@我 看 \(evm)。", t = PickText(s, RichText.tokens(s, me: ["我"]))
        #expect(t.shown == "\u{202F}@我\u{202F} 看 \u{202F}\(evm)\u{202F}。")
        #expect(t.original(0) == 0 && t.original(1) == 0 && t.original(3) == 2 && t.original(4) == 2)
        #expect(t.original((t.shown as NSString).length) == (s as NSString).length && t.original(9999) == (s as NSString).length)
        for (r, k) in zip(t.ranges, t.tokens) { #expect((s as NSString).substring(with: r) == k.string) }
    }
    @Test func 一行里第几个字_每段从头数的换成从头到尾数的() {
        // 系统报的：第一段两行（0…2、3…4），空的一段，第三段又从 0 数起
        #expect(PickBlock.bases([[0, 1, 2], [3, 4], [], [0, 1], [2]], "一二三四五\n\n六七八") == [0, 0, 6, 7, 7])
        #expect(PickBlock.bases([[], [0], [0]], "\n甲\n乙") == [0, 1, 3], "开头就是空行")
        #expect(PickBlock.bases([[0], [], [], [0]], "甲\n\n\n乙") == [0, 2, 3, 4])
        #expect(PickBlock.bases([[0], [0]], "甲\r\n乙") == [0, 3])
    }
}

/// 真的摆一张消息列表，用鼠标的动作去选
@MainActor @Suite(.serialized) struct 正文选字 {
    @MainActor private final class Bench {
        let d = MessageTableDriver(), w: NSWindow, app: AppModel
        var copied: [String] = [], tapped: [RichText.Token] = [], replied: [String] = [], can = true
        init(_ rows: [Row]) {
            setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1)
            app = AppModel()
            w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            d.view = { [app] r in AnyView(RowView(row: r, chat: "g").environment(app).environment(\.imageLoader, app.loader)) }
            d.picker.hooks = .init(can: { [unowned self] in can }, tap: { [unowned self] in tapped.append($0) }, copy: { [unowned self] in copied.append($0) })
            d.onDouble = { [unowned self] in replied.append($0.id) }
            d.scroll.frame = w.contentView!.bounds; d.scroll.autoresizingMask = [.width, .height]; w.contentView!.addSubview(d.scroll); w.contentView!.layoutSubtreeIfNeeded()
            set(rows)
        }
        func set(_ rows: [Row]) { d.update(rows, toEnd: 0); w.contentView!.layoutSubtreeIfNeeded() }
        var picked: String? { d.picker.picked?.string }
        /// 第 row 行里这几个字画在窗口哪里：回头一个字的左边、最后一个字的右边
        func at(_ row: Int, _ s: String) -> (from: NSPoint, to: NSPoint, mid: NSPoint) {
            let r = d.rows[row], l = d.picker.layout(r)!, o = d.table.rect(ofRow: row).origin
            let f = l.frames((PickSource.joined(r) as NSString).range(of: s))
            func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint { d.table.convert(NSPoint(x: o.x + x, y: o.y + y), to: nil) }
            return (p(f[0].minX + 1, f[0].midY), p(f.last!.maxX - 1, f.last!.midY), p(f[0].midX, f[0].midY))
        }
        func click(_ p: NSPoint, _ n: Int = 1, shift: Bool = false) { for i in 1...n { if d.picker.down(p, clicks: i, shift: shift) { d.picker.up(p) } } }
        func drag(_ a: NSPoint, _ b: NSPoint, clicks: Int = 1) {
            if clicks > 1 { click(a, clicks - 1) }
            #expect(d.picker.down(a, clicks: clicks, shift: false)); d.picker.drag(NSPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)); d.picker.drag(b); d.picker.up(b)
        }
    }
    private func message(_ n: Int, _ text: String, mine: Bool = false, more: [String] = []) -> Row {
        func part(_ t: String) -> String { let s = String(data: try! JSONEncoder().encode(t), encoding: .utf8)!; return #"{"MsgType":"TIMTextElem","MsgContent":{"Text":\#(s)}}"# }
        let m = ChatMessage(try! JSONValue(data: Data(#"{"msg_seq":\#(n),"sender_user_id":"b","sender_nickname":"甲","sent_at":5,"body":[\#(([text] + more).map(part).joined(separator: ","))]}"#.utf8)))
        return .message(m, mine: mine, joined: false, time: "12:0\(n % 10)", atMe: false)
    }
    private let long = "Demo 今晚八点直播，合约地址是 \(evm) 先核对再转，别点陌生人发的链接\n\n第二段\(family)家庭表情 cafe\u{301} 和 https://example.com/demo 都要能选，这一段写长一点让它自己折行"

    @Test func 拖着选一段_复制出来和原文一样() {
        let b = Bench([message(1, "前面一条"), message(2, long)])
        b.drag(b.at(1, "今晚").from, b.at(1, "直播").to); #expect(b.picked == "今晚八点直播")
        b.drag(b.at(1, "都要能选").to, b.at(1, "地址是").from)
        let all = long as NSString, from = all.range(of: "地址是").location
        #expect(b.picked == all.substring(with: NSRange(location: from, length: NSMaxRange(all.range(of: "都要能选")) - from)), "跨行、跨段、带地址和网址，往回拖")
        #expect(b.picked?.contains("\u{202F}") == false && b.picked?.contains("\u{00A0}") == false)
        d(b, all: long)
        #expect(b.tapped.isEmpty && b.replied.isEmpty)
        b.d.picker.copy(); #expect(b.copied == [long])
    }
    /// 从第一个字之前拖到最后一个字之后（时间上面）：正好是原文，不带时间、不带留位置的空白
    private func d(_ b: Bench, all: String) {
        let r = b.d.table.rect(ofRow: 1), l = b.d.picker.layout(b.d.rows[1])!.blocks[0].frame
        let to = b.d.table.convert(NSPoint(x: l.maxX, y: r.minY + l.maxY - 1), to: nil)
        b.drag(b.at(1, "Demo").from, to); #expect(b.picked == all)
    }
    @Test func 每个字都问得到_一个不多一个不少() {
        for (s, mine) in [("好", false), (long, false), (long, true), ("@所有人 开会\n\n\n结尾 office 👍🏽", true), ("שלום עולם abc", false), ("甲\r\n乙", false)] {
            for old in [false, true] {
                let b = Bench([message(1, s, mine: mine)]), l = b.d.probe(b.d.rows[0], old: old)!
                let cells = l.blocks[0].lines.flatMap { $0.cells.sorted { $0.range.location < $1.range.location } }
                let got = cells.map { (s as NSString).substring(with: $0.range) }.joined()
                #expect(got == s.components(separatedBy: .newlines).joined(), "\(old ? "老系统的排法" : "") \(s.prefix(6))")
                #expect(cells.allSatisfy { (s as NSString).rangeOfComposedCharacterSequences(for: $0.range) == $0.range }, "没有半个字")
            }
        }
    }
    @Test func 老系统自己排的和系统画的对得上() {
        for s in ["我三点半才结束上一个会，晚到一会", "yes, the link goes up in the announcement channel afterwards so check it there", long] {
            let b = Bench([message(1, s)]), new = b.d.probe(b.d.rows[0])!.blocks[0].lines, old = b.d.probe(b.d.rows[0], old: true)!.blocks[0].lines
            #expect(new.map { $0.cells.map(\.range) } == old.map { $0.cells.map(\.range) }, "折行一样")
            for (x, y) in zip(new, old) {
                #expect(abs(x.top - y.top) < 3 && abs(x.bottom - y.bottom) < 4)
                for (p, q) in zip(x.cells, y.cells) { #expect(abs(p.minX - q.minX) < 1.5 && abs(p.maxX - q.maxX) < 1.5) }
            }
        }
    }
    @Test func 双击选词三击选段_不触发回复也不动剪贴板() {
        let b = Bench([message(1, "yes, the link goes up\n第二段 再见")])
        b.click(b.at(0, "link").mid, 2); #expect(b.picked == "link")
        b.click(b.at(0, "link").mid, 3); #expect(b.picked == "yes, the link goes up")
        b.click(b.at(0, "再见").mid, 3); #expect(b.picked == "第二段 再见")
        b.drag(b.at(0, "the").mid, b.at(0, "goes").mid, clicks: 2); #expect(b.picked == "the link goes")
        b.drag(b.at(0, "the").mid, b.at(0, "再见").mid, clicks: 3); #expect(b.picked == "yes, the link goes up\n第二段 再见")
        #expect(b.replied.isEmpty && b.copied.isEmpty)
    }
    @Test func 点在空处_双击还是回复() {
        let b = Bench([message(1, "很长的第一行很长的第一行很长\n短")]), p = b.at(0, "短").to
        // 正文里、短的那一行右边的空处：归选字接手，双击替它回复
        b.click(NSPoint(x: p.x + 60, y: p.y), 2)
        #expect(b.replied == ["m1"] && b.picked == nil)
        // 离正文远的（气泡外面）：不接，交给表格原来的双击
        #expect(!b.d.picker.down(NSPoint(x: p.x + 420, y: p.y), clicks: 2, shift: false) && !b.d.picker.pressing)
        // 名字那一行也不接
        #expect(!b.d.picker.down(NSPoint(x: p.x, y: b.at(0, "很长").mid.y + 20), clicks: 1, shift: false))
    }
    @Test func 网址和地址_点一下照旧_拖就是选字() {
        let b = Bench([message(1, "看 https://example.com/demo 和 \(evm)")])
        b.click(b.at(0, "example").mid); b.click(b.at(0, "00d3").mid)
        #expect(b.tapped == [.link("https://example.com/demo", URL(string: "https://example.com/demo")!), .address(evm)] && b.picked == nil)
        b.drag(b.at(0, "example").from, b.at(0, "demo").to); #expect(b.picked == "example.com/demo" && b.tapped.count == 2)
        b.click(b.at(0, "看").mid); #expect(b.tapped.count == 2, "点普通的字什么都不做")
    }
    @Test func 点的时候手抖了一下_没真选到字就还是点() {
        let b = Bench([message(1, "看 https://example.com/demo 和 \(evm)")]), link = b.at(0, "example").from, addr = b.at(0, "00d3").mid
        // 触控板用力按、鼠标轻轻一滑，挪个三四点很常见：横着、竖着、斜着都算点
        for (x, y) in [(1.0, 3.0), (3, 0), (-2, -3), (4, 0)] { b.tapped = []; b.drag(link, NSPoint(x: link.x + x, y: link.y + y)); #expect(b.tapped.count == 1 && b.picked == nil, "\(x),\(y)") }
        b.tapped = []; b.drag(addr, NSPoint(x: addr.x + 2, y: addr.y - 3)); #expect(b.tapped == [.address(evm)] && b.picked == nil)
        // 松手时已经不在那个网址上了，或者拖出去选到过字、又拖回来：都不算点
        b.tapped = []; b.drag(link, NSPoint(x: link.x, y: link.y + 60)); #expect(b.tapped.isEmpty)
        #expect(b.d.picker.down(link, clicks: 1, shift: false))
        b.d.picker.drag(b.at(0, "demo").to); #expect(b.picked == "example.com/demo")
        b.d.picker.drag(link); b.d.picker.up(link); #expect(b.tapped.isEmpty && b.picked == nil, "拖回原处是不选了，不是要打开")
        // 普通的字上照旧：挪出两三点就开始选
        let word = b.at(0, "和"); b.drag(word.from, word.to); #expect(b.picked == "和")
    }
    @Test func 空处双击手抖了一下_还是回复() {
        let b = Bench([message(1, "很长的第一行很长的第一行很长\n短")]), p = b.at(0, "短").to, q = NSPoint(x: p.x + 60, y: p.y)
        b.drag(q, NSPoint(x: q.x + 2, y: q.y + 3), clicks: 2)
        #expect(b.replied == ["m1"] && b.picked == nil)
        // 双击不放、拖着选到了字：不回复
        b.drag(q, b.at(0, "第一行").from, clicks: 2); #expect(b.picked != nil && b.replied == ["m1"])
    }
    private func press(_ b: Bench, _ at: NSPoint, _ type: NSEvent.EventType = .leftMouseDown, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: at, modifierFlags: flags, timestamp: 0, windowNumber: b.w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
    @Test func 按住Control点等于右键_只弹菜单() {
        let b = Bench([message(1, "看 https://example.com/demo 和 \(evm)"), message(2, "另一条")])
        var menus: [String] = []; b.d.onMenu = { r, _ in menus.append(r.id) }
        b.drag(b.at(0, "看").from, b.at(0, "和").to); let was = b.picked
        #expect(was != nil)
        for at in [b.at(0, "看").mid, b.at(0, "example").mid, b.at(0, "00d3").mid, b.at(1, "另一").mid] {
            // 照系统的顺序：先问菜单，再照常发按下、松开
            let e = press(b, at, .leftMouseDown, .control)
            #expect(b.d.table.menu(for: e) == nil && b.d.picker.wants(e), "表格自己接，不漏给网址上的按钮")
            b.d.picker.outside(e); b.d.table.mouseDown(with: e); #expect(!b.d.picker.pressing); b.d.table.mouseUp(with: press(b, at, .leftMouseUp, .control))
            #expect(b.picked == was && b.tapped.isEmpty)
        }
        #expect(menus == ["m1", "m1", "m1", "m2"])
    }
    @Test func 输入框里选着字_到消息里选_输入框那边就不选了() {
        let b = Bench([message(1, "消息里的字")]), t = ComposerTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        b.w.contentView!.addSubview(t); t.string = "一段草稿"; #expect(b.w.makeFirstResponder(t))
        t.setSelectedRange(NSRange(location: 0, length: 4))
        b.click(b.at(0, "消息").mid); #expect(t.selectedRange().length == 4, "只点了一下、没选到字：不动它")
        b.click(b.at(0, "消息").mid, 2); #expect(b.picked == "消息" && t.selectedRange() == NSRange(location: 4, length: 0) && t.string == "一段草稿")
        // 反过来：又去输入框里选（⌘A、按住 Shift 按方向键，都不经过鼠标），消息里的就清掉
        t.setSelectedRange(NSRange(location: 1, length: 0)); #expect(b.picked == "消息", "挪光标不算")
        t.selectAll(nil); #expect(b.picked == nil && t.selectedRange().length == 4)
    }
    @Test func 面板盖着时_在面板里点和选字_不清掉消息里选中的() {
        let b = Bench([message(1, "消息里的字")]), t = ComposerTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 24)), was = SheetStage.covering
        defer { SheetStage.covering = was }
        b.w.contentView!.addSubview(t); t.string = "面板里的框"; #expect(b.w.makeFirstResponder(t))
        b.click(b.at(0, "消息").mid, 2); #expect(b.picked == "消息")
        SheetStage.covering = b.w
        b.d.picker.outside(press(b, NSPoint(x: 5, y: 5))); #expect(b.picked == "消息", "点的是面板")
        t.selectAll(nil); #expect(b.picked == "消息" && t.selectedRange().length == 5, "在面板的框里 ⌘A")
        // 面板关上以后照旧：点别处就清掉
        SheetStage.covering = nil
        b.d.picker.outside(press(b, NSPoint(x: 5, y: 5))); #expect(b.picked == nil)
    }
    /// 鼠标移到这个视图的某一点上时是什么光标。窗口不在前台，系统不会自己来问，这里照它的步骤替它走一遍
    @available(macOS 15, *)
    private func cursor(_ h: NSView, _ at: NSPoint, tries: Int = 6) async -> NSCursor {
        func move(_ at: NSPoint) async {
            let e = NSEvent.mouseEvent(with: .mouseMoved, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: h.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
            for a in h.trackingAreas { if let o = a.owner as? NSObject, o !== h, o.responds(to: #selector(NSResponder.mouseMoved(with:))) { o.perform(#selector(NSResponder.mouseMoved(with:)), with: e) } }
            try? await Task.sleep(for: .milliseconds(120)); h.cursorUpdate(with: e)
        }
        NSCursor.arrow.set()
        // 刚摆好的视图头一次会慢一拍：换了光标就停，一直是箭头就多等几拍再算数。
        // 光标全系统只有一个，同时跑的别的测试会把它换掉，而系统以为设过了不再设：先移开再移回来
        for i in 0..<tries where NSCursor.current == .arrow { if i > 0, i % 3 == 0 { await move(NSPoint(x: -200, y: -200)) }; await move(at) }
        return NSCursor.current
    }
    @Test func 能选的字上才是I形光标() async {
        guard #available(macOS 15, *) else { return }
        _ = NSApplication.shared
        let s = "看这里 https://example.com/demo 说一句", b = Bench([message(1, "一段普通的字"), message(2, s)])
        func row(_ i: Int) -> NSView { b.d.table.view(atColumn: 0, row: i, makeIfNecessary: true)! }
        // 要变的多等几拍：机器忙时慢，变了就停
        #expect(await cursor(row(0), b.at(0, "普通").mid, tries: 25) == .iBeam)
        #expect(await cursor(row(1), b.at(1, "看这里").mid, tries: 25) == .iBeam)
        let link = await cursor(row(1), b.at(1, "example").mid, tries: 25); #expect(link != .iBeam && link != .arrow, "网址上还是手形")
        // 合并转发面板里的字不能选：还是箭头
        for text in ["一段普通的字", "说一句话给 @甲 听"] {
            let h = NSHostingView(rootView: PieceView(piece: .text(text), ctx: PieceContext(chat: "g", title: "甲", inPanel: true)).environment(b.app).environment(\.imageLoader, b.app.loader).frame(width: 300, height: 60))
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 60), styleMask: [.borderless], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false; w.contentView = h; h.layoutSubtreeIfNeeded()
            #expect(await cursor(h, NSPoint(x: 150, y: 30)) == .arrow)
        }
    }
    @Test func 正在拼字_不碰输入框() {
        let b = Bench([message(1, "消息里的字")]), t = ComposerTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        b.w.contentView!.addSubview(t); #expect(b.w.makeFirstResponder(t))
        t.setMarkedText("ni hao", selectedRange: NSRange(location: 0, length: 6), replacementRange: NSRange(location: NSNotFound, length: 0))
        let was = t.selectedRange()
        b.click(b.at(0, "消息").mid, 2); #expect(b.picked == "消息" && t.hasMarkedText() && t.selectedRange() == was)
        t.setMarkedText("ni hao a", selectedRange: NSRange(location: 0, length: 8), replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(b.picked == "消息", "拼字时选着的是拼音，不算在输入框里选字")
    }
    @Test func 按住Shift再点是扩() {
        let b = Bench([message(1, "一二三四五六七八")])
        b.click(b.at(0, "三").from); b.click(b.at(0, "六").to, shift: true); #expect(b.picked == "三四五六")
        b.click(b.at(0, "一").from, shift: true); #expect(b.picked == "一二", "从原来的起点往另一边扩")
    }
    @Test func 几段正文连着选() {
        let b = Bench([message(1, "第一截", more: ["第二截"])])
        b.drag(b.at(0, "一截").from, b.at(0, "第二").to); #expect(b.picked == "一截\n第二")
    }
    @Test func 只记在那一条上_重画复用都不丢_换一条就换过去() {
        let rows = (1...60).map { message($0, "第 \($0) 条消息，内容不一样") }, b = Bench(rows)
        let last = rows.count - 1
        b.drag(b.at(last, "内容").from, b.at(last, "不一样").to); #expect(b.picked == "内容不一样")
        func marked() -> [String] { b.d.rows.filter { b.d.picker.mark($0) != nil }.map(\.id) }
        #expect(marked() == ["m60"])
        // 滚走、滚回来（行视图拿去画别的行了）
        b.d.scroll.contentView.scroll(to: .zero); b.w.contentView!.layoutSubtreeIfNeeded(); #expect(marked() == ["m60"])
        // 上面加了更早的、下面来了新的
        b.set((61...63).map { message($0, "新的 \($0)") }.reduce(rows) { $0 + [$1] }); #expect(b.picked == "内容不一样" && marked() == ["m60"])
        // 换一条选：原来的那条不再有底色
        b.d.scroll.contentView.scroll(to: .zero); b.w.contentView!.layoutSubtreeIfNeeded()
        b.click(b.at(1, "消息").mid, 2); #expect(marked() == ["m2"] && b.picked == "消息")
    }
    @Test func 撤回_改了字_开始多选_都清掉() {
        let b = Bench([message(1, "甲乙丙丁"), message(2, "戊己庚辛")])
        func pick() { b.click(b.at(0, "乙").mid, 3); #expect(b.picked == "甲乙丙丁") }
        pick(); b.set([message(1, "甲乙丙丁"), message(2, "别的消息变了")]); #expect(b.picked != nil, "别的消息变了不影响")
        b.set([message(1, "甲乙丙丁改"), message(2, "戊己庚辛")]); #expect(b.picked == nil, "字变了")
        b.set([message(1, "甲乙丙丁"), message(2, "戊己庚辛")]); pick()
        b.set([.tip(seq: 1, text: "甲 撤回了一条消息", time: ""), message(2, "戊己庚辛")]); #expect(b.picked == nil, "撤回了")
        b.set([message(1, "甲乙丙丁"), message(2, "戊己庚辛")]); pick()
        b.can = false; b.set(b.d.rows); #expect(b.picked == nil, "开始多选")
        #expect(!b.d.picker.down(b.at(0, "乙").mid, clicks: 1, shift: false), "多选时点的是整条")
    }
    @Test func 自己刚发的也能选_换成正式消息以后还在() {
        let o = Outgoing(id: "x", text: "刚发出去的 \(evm)", state: .sending, at: Date(), after: 1)
        let b = Bench([message(1, "前一条"), .outgoing(o, joined: false, time: "12:00")])
        b.drag(b.at(1, "发出").from, b.at(1, "去的").to); #expect(b.picked == "发出去的")
        b.set([message(1, "前一条"), message(2, "刚发出去的 \(evm)", mine: true)])
        #expect(b.d.picker.picked?.row == "m2" && b.picked == "发出去的" && b.d.picker.mark(b.d.rows[1]) != nil)
    }
    @Test func 不多占地方_行高一点不变() {
        for s in ["一句话", long] {
            let b = Bench([message(1, s)]), h = b.d.table.rect(ofRow: 0).height
            b.click(b.at(0, String(s.prefix(1))).mid, 3); #expect(b.picked != nil)
            for mark in [nil, b.d.picker.mark(b.d.rows[0]), PickMark(.probe(PickProbe())), PickMark(.probe(PickProbe(old: true)))] {
                let host = NSHostingController(rootView: b.d.view(b.d.rows[0]).environment(\.pickMark, mark).frame(width: 480))
                #expect(host.sizeThatFits(in: CGSize(width: 480, height: CGFloat.greatestFiniteMagnitude)).height.rounded(.up) == h)
            }
        }
    }
    @Test func 同一时间只有一处() {
        let a = Bench([message(1, "这边的字")]), b = Bench([message(1, "那边的字")])
        a.click(a.at(0, "这边").mid, 3); #expect(TextPicker.live === a.d.picker)
        b.click(b.at(0, "那边").mid, 3); #expect(a.picked == nil && TextPicker.live === b.d.picker)
        b.d.picker.clear(); #expect(TextPicker.live == nil && b.d.picker.mark(b.d.rows[0]) == nil)
    }
}

/// ⌘C、Esc、右键菜单、菜单栏
@MainActor @Suite struct 选中的字归谁管 {
    private func decide(_ key: String, code: UInt16 = 0, command: Bool = false, typing: Bool = true, textPicked: Bool = false, listOpen: Bool = false, picked: Bool = true, composing: Bool = false) -> ChatKeys.Move? {
        ChatKeys.decide(key: key, code: code, command: command, plain: !command, typing: typing, textPicked: textPicked, selecting: false, canUndo: false, listOpen: listOpen, picked: picked, composing: composing)
    }
    @Test func 快捷键() {
        #expect(decide("c", command: true) == .copyPicked, "焦点在输入框里，也复制消息里选中的")
        #expect(decide("c", command: true, textPicked: true) == nil, "输入框自己选了字：归输入框")
        #expect(decide("c", command: true, picked: false) == nil && decide("c") == nil)
        #expect(decide("\u{1b}", code: 53) == .clearPicked)
        #expect(decide("\u{1b}", code: 53, composing: true) == nil, "正在拼字：Esc 归输入法")
        #expect(decide("\u{1b}", code: 53, picked: false) == nil)
        #expect(decide("\u{1b}", code: 53, listOpen: true) == .closePinList, "一次只收一层")
    }
    @Test func 右键菜单多一项_原来的还在() {
        let m = ChatMessage(try! JSONValue(data: Data(#"{"msg_seq":1,"sender_user_id":"b","sent_at":5,"body":[{"MsgType":"TIMTextElem","MsgContent":{"Text":"示例"}}]}"#.utf8)))
        let off = MenuBuilder.items(m, mine: false, MenuContext(now: 10)), on = MenuBuilder.items(m, mine: false, MenuContext(picked: true, now: 10))
        #expect(!off.contains { $0.action == .copyPicked })
        #expect(on.map(\.action).filter { $0 != .copyPicked } == off.map(\.action))
        let i = on.firstIndex { $0.action == .copyPicked }!
        #expect(on[i].title == "复制选中的文字" && on[i + 1].action == .copyText && on[i].group == on[i + 1].group)
        #expect(MenuBuilder.item(forKey: "c", in: on)?.action == .copyPicked && on[i + 1].key == nil, "快捷键只标在一项上")
    }
    @Test func 菜单栏里找得到拷贝() {
        let main = NSMenu(), edit = NSMenu(), top = NSMenuItem()
        edit.addItem(NSMenuItem(title: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")); top.submenu = edit; main.addItem(top)
        #expect(CopyMenu.find(main, #selector(NSText.copy(_:)))?.title == "拷贝" && CopyMenu.find(main, #selector(CopyMenu.copyPicked)) == nil)
    }
}
