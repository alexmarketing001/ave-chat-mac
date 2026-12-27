import AppKit
import SwiftUI
import Testing
@testable import ChatCore
@testable import AveChatUI

// 右键菜单这一块的逻辑：有哪些项、摆在哪、复制和转发出去的文字、置顶条、快捷键。数据全是编的

private func text(_ s: String) -> [String: Any] { ["MsgType": "TIMTextElem", "MsgContent": ["Text": s]] }
private let picture: [String: Any] = ["MsgType": "TIMImageElem", "MsgContent": ["ImageInfoArray": [["URL": "https://demo.rich.my-imcloud.com/fake/a_40x30.png", "Type": 1, "Width": 40, "Height": 30]]]]
private let notice: [String: Any] = ["MsgType": "TIMCustomElem", "MsgContent": ["Data": #"{"type":"red_packet_notice","notice":"finished"}"#, "Desc": ""]]
/// body 传 nil = 已撤回
private func message(_ seq: Int, _ body: [[String: Any]]?, sender: String = "demo-2001", name: String = "示例用户 甲", at: Int = 1_000_000) -> ChatMessage {
    let o: [String: Any] = ["msg_seq": seq, "sender_user_id": sender, "sender_nickname": name, "sent_at": at, "body": body as Any? ?? NSNull(), "recalled": body == nil]
    return ChatMessage(try! JSONValue(data: JSONSerialization.data(withJSONObject: o)))
}
private func group(_ id: String, _ name: String) -> ChatGroup {
    ChatGroup(try! JSONValue(data: JSONSerialization.data(withJSONObject: ["group_id": id, "name": name, "member_count": 3])), me: "me")
}
private let now = 1_000_600
private func ctx(canWrite: Bool = true, pinned: Bool = false, saved: Bool = false, selected: Bool = false, reactions: Int = 0, mineReacted: Bool = false, now n: Int = now) -> MenuContext {
    MenuContext(canWrite: canWrite, pinned: pinned, saved: saved, selected: selected, reactions: reactions, mineReacted: mineReacted, now: n)
}
private func actions(_ m: ChatMessage, mine: Bool, _ c: MenuContext = ctx()) -> [MenuAction] { MenuBuilder.items(m, mine: mine, c).map(\.action) }

/// 只看字的那几条测试用
private extension ForwardLogic {
    static func payloads(_ ms: [ChatMessage], note: String = "", limit: Int = limit, timeline: Timeline = Timeline()) -> [String] {
        plan(ms, note: note, limit: limit, timeline: timeline).map { if case let .text(s) = $0 { return s }; return "（图）" }
    }
}
@MainActor private extension MenuActions {
    static func forward(_ texts: [String], to chats: [String], store: ChatStore) async -> Forwarded { await forward(texts.map { .text($0) }, to: chats, store: store) }
}

@Suite struct 菜单项 {
    @Test func 别人发的文字() {
        let items = MenuBuilder.items(message(1, [text("你好")]), mine: false, ctx())
        #expect(items.map(\.action) == [.reply, .copyText, .pin, .forward, .select, .save, .profile, .report, .hideLocal])
        #expect(items.map(\.group) == [0, 1, 2, 2, 2, 2, 3, 4, 4])
        #expect(items.allSatisfy { $0.blocked == nil })
    }
    @Test func 自己发的能撤回不能举报() {
        let a = actions(message(1, [text("你好")], sender: "me"), mine: true)
        #expect(a == [.reply, .copyText, .pin, .forward, .select, .save, .recall, .reedit, .hideLocal])
    }
    @Test func 撤回超过七天或只读时不可用并说明原因() {
        let m = message(1, [text("你好")], sender: "me", at: now - 100)
        func recall(_ c: MenuContext, _ msg: ChatMessage = m) -> MenuItem { MenuBuilder.items(msg, mine: true, c).first { $0.action == .recall }! }
        #expect(recall(ctx()).blocked == nil)
        let readOnly = recall(ctx(canWrite: false))
        #expect(readOnly.blocked?.hasPrefix("现在不能") == true && readOnly.note == "不能发")
        let old = message(2, [text("很早")], sender: "me", at: now - MenuBuilder.recallWindow - 1)
        #expect(recall(ctx(), old).blocked?.contains("7 天") == true)
        // 两个原因都占：先说改不了的那个
        #expect(recall(ctx(canWrite: false), old).note == "超过 7 天")
        // 刚好 7 天还能撤
        #expect(recall(ctx(), message(3, [text("边界")], sender: "me", at: now - MenuBuilder.recallWindow)).blocked == nil)
        // 只读时回复照样在：点了由 app.reply 给提示
        #expect(MenuBuilder.items(m, mine: true, ctx(canWrite: false)).first?.action == .reply)
    }
    @Test func 图片和链接各有各的复制() {
        let pic = MenuBuilder.items(message(1, [picture]), mine: false, ctx())
        #expect(!pic.contains { $0.action == .copyText })
        #expect(pic.first { $0.action == .copyImage }?.key == "c")
        let both = MenuBuilder.items(message(2, [text("看这张"), picture]), mine: false, ctx())
        #expect(both.first { $0.action == .copyText }?.key == "c")
        #expect(both.first { $0.action == .copyImage }?.key == nil)
        let link = message(3, [text("规则在 https://example.com/rule 这里，别信 https://a.com@evil.test/x")])
        #expect(MenuBuilder.links(link) == ["https://example.com/rule"])
        #expect(actions(link, mine: false).contains(.copyLink))
        #expect(!actions(message(4, [text("没有网址")]), mine: false).contains(.copyLink))
        // 只有合约地址的消息没有「复制链接」：地址在气泡里能点，但那是点一下复制，不是网址
        let addr = message(6, [text("合约是 0x00000000000000000000000000000000fa4e0001 对吧")])
        #expect(RichText.cached(addr.plainText).contains { if case .address = $0 { return true }; return false })
        #expect(MenuBuilder.links(addr).isEmpty && !actions(addr, mine: false).contains(.copyLink))
        let mixed = message(7, [text("0x00000000000000000000000000000000fa4e0001 的规则见 https://example.com/rule")])
        #expect(MenuBuilder.links(mixed) == ["https://example.com/rule"])
        #expect(MenuBuilder.image(message(5, [picture]))?.full.hasSuffix("a_40x30.png") == true)
    }
    @Test func 状态不同名字跟着变() {
        let m = message(1, [text("你好")])
        let on = MenuBuilder.items(m, mine: false, ctx(pinned: true, saved: true, selected: true, reactions: 4))
        #expect(on.first { $0.action == .pin }?.title == "取消置顶")
        #expect(on.first { $0.action == .save }?.title == "取消收藏")
        #expect(on.first { $0.action == .select }?.title == "取消选中")
        #expect(on.first { $0.action == .reactions }?.note == "4 个")
        let off = MenuBuilder.items(m, mine: false, ctx())
        #expect(off.first { $0.action == .pin }?.title == "置顶")
        #expect(!off.contains { $0.action == .reactions })
    }
    @Test func 撤回了的和提示没有菜单() {
        #expect(actions(message(1, nil), mine: true).isEmpty)
        #expect(actions(message(2, [notice]), mine: false).isEmpty)
    }
    @Test func 三类功能标清楚() {
        let items = MenuBuilder.items(message(1, [text("你好")], sender: "me"), mine: true, ctx()) + MenuBuilder.items(message(2, [text("你好")]), mine: false, ctx())
        func mark(_ a: MenuAction) -> MenuMark? { items.first { $0.action == a }?.mark }
        #expect(mark(.pin) == .local && mark(.save) == .local)
        #expect(mark(.report) == .demo)
        #expect(mark(.reply) == .real && mark(.recall) == .real && mark(.forward) == .real)
        #expect(items.filter(\.needsConfirm).map(\.action).sorted { $0.rawValue < $1.rawValue } == [.hideLocal, .hideLocal, .recall])
        #expect(items.filter(\.danger).allSatisfy { $0.action == .recall || $0.action == .hideLocal })
    }
    @Test func 快捷键对得上() {
        let items = MenuBuilder.items(message(1, [text("你好")]), mine: false, ctx())
        #expect(MenuBuilder.item(forKey: "R", in: items)?.action == .reply)
        #expect(MenuBuilder.item(forKey: "c", in: items)?.action == .copyText)
        #expect(MenuBuilder.item(forKey: "d", in: items)?.action == .save)
        #expect(MenuBuilder.item(forKey: "delete", in: items)?.action == .hideLocal)
        #expect(MenuBuilder.item(forKey: "k", in: items) == nil)
        #expect(items.first { $0.action == .hideLocal }?.shortcut == "⌘⌫")
        #expect(items.first { $0.action == .reply }?.shortcut == "⌘R")
        // 一个键只对应一项
        let keys = items.compactMap(\.key)
        #expect(Set(keys).count == keys.count)
    }
    @Test func 最下面的小字() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        // 2026-12-25 23:41 UTC 发的，现在是当天 23:50
        let sent = Int(cal.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 23, minute: 41))!.timeIntervalSince1970)
        let t = Timeline(calendar: cal, now: Date(timeIntervalSince1970: TimeInterval(sent + 540)))
        let m = message(1, [text("你好")], at: sent)
        let plain = MenuBuilder.footer(m, ctx(), timeline: t)
        #expect(plain.time == "今天 23:41 发送" && plain.local == nil)
        let marked = MenuBuilder.footer(m, ctx(pinned: true, mineReacted: true), timeline: t)
        #expect(marked.local == "已置顶、点过表情（仅本机，别人看不到）")
    }
    @Test func 高度按项数算得出来() {
        let items = MenuBuilder.items(message(1, [text("你好")]), mine: false, ctx())
        #expect(MenuMetrics.dividers(items) == 4)
        let one = MenuMetrics.panel(items, footerLines: 1), two = MenuMetrics.panel(items, footerLines: 2)
        #expect(one.width == MenuMetrics.width)
        #expect(one.height == MenuMetrics.pad * 2 + 9 * MenuMetrics.row + 5 * MenuMetrics.rule + MenuMetrics.footer(lines: 1))
        #expect(two.height > one.height)
    }
}

@Suite struct 菜单位置 {
    let bar = MenuMetrics.bar(7), panel = CGSize(width: MenuMetrics.width, height: 400), win = CGSize(width: 1180, height: 780)
    @Test func 地方够时面板左上角贴着鼠标() {
        let p = MenuLayout.place(point: CGPoint(x: 500, y: 200), in: win, bar: bar, panel: panel)
        #expect(!p.flippedX && !p.flippedY)
        #expect(p.panel.origin == CGPoint(x: 500, y: 200))
        #expect(p.bar.minX == 500 - MenuLayout.lead && p.bar.maxY + MenuLayout.gap == p.panel.minY)
    }
    @Test func 靠右往左翻靠下往上翻() {
        let right = MenuLayout.place(point: CGPoint(x: 1150, y: 200), in: win, bar: bar, panel: panel)
        #expect(right.flippedX && !right.flippedY && right.panel.maxX == 1150)
        let low = MenuLayout.place(point: CGPoint(x: 500, y: 700), in: win, bar: bar, panel: panel)
        #expect(low.flippedY && !low.flippedX && low.panel.maxY == 700)
        let corner = MenuLayout.place(point: CGPoint(x: 1170, y: 770), in: win, bar: bar, panel: panel)
        #expect(corner.flippedX && corner.flippedY && corner.panel.maxX == 1170 && corner.panel.maxY == 770)
    }
    @Test func 只有表情条放不下时不翻只挪表情条() {
        // 面板放得下，表情条比面板宽、右边会出去一点
        let p = MenuLayout.place(point: CGPoint(x: 900, y: 200), in: win, bar: bar, panel: panel)
        #expect(!p.flippedX && p.panel.minX == 900)
        #expect(p.bar.maxX == win.width - MenuLayout.margin)
    }
    @Test func 上下都放不下就不翻整体挪进来() {
        let tall = CGSize(width: MenuMetrics.width, height: 440)
        let p = MenuLayout.place(point: CGPoint(x: 500, y: 380), in: win, bar: bar, panel: tall)
        #expect(!p.flippedY)
        #expect(p.panel.maxY == win.height - MenuLayout.margin && p.bar.minY >= MenuLayout.margin)
    }
    @Test func 点在哪里整个菜单都在窗口里() {
        for size in [CGSize(width: 1180, height: 780), CGSize(width: 920, height: 560), CGSize(width: 1600, height: 1000)] {
            for h in [150.0, 330, 440] as [CGFloat] {
                let panel = CGSize(width: MenuMetrics.width, height: h)
                let safe = CGRect(origin: .zero, size: size).insetBy(dx: MenuLayout.margin, dy: MenuLayout.margin)
                for x in stride(from: 0.0, through: size.width, by: 37) {
                    for y in stride(from: 0.0, through: size.height, by: 29) {
                        let p = MenuLayout.place(point: CGPoint(x: x, y: y), in: size, bar: bar, panel: panel)
                        #expect(safe.contains(p.bar) && safe.contains(p.panel), "窗口 \(size) 面板高 \(h) 点 (\(x), \(y))")
                        #expect(p.bar.maxY + MenuLayout.gap == p.panel.minY)
                        #expect(p.bar.size == bar && p.panel.size == panel)
                    }
                }
            }
        }
    }
    @Test func 展开的表情格也挪进窗口() {
        let r = MenuLayout.fit(CGRect(origin: CGPoint(x: 1100, y: 700), size: MenuMetrics.grid), in: win)
        #expect(r.maxX == win.width - MenuLayout.margin && r.maxY == win.height - MenuLayout.margin && r.size == MenuMetrics.grid)
        let ok = CGRect(x: 300, y: 200, width: 100, height: 100)
        #expect(MenuLayout.fit(ok, in: win) == ok)
    }
}

@Suite struct 表情条 {
    @Test func 先放最近用的再用默认的补齐() {
        #expect(MenuEmoji.strip(recent: []) == MenuEmoji.defaults)
        let s = MenuEmoji.strip(recent: ["🚀", "❤️", "", "🚀"])
        #expect(s.count == 7 && Array(s.prefix(2)) == ["🚀", "❤️"])
        #expect(Set(s).count == 7)
        #expect(s[2] == "👍" && !s.dropFirst(2).contains("❤️"))
        #expect(MenuEmoji.strip(recent: (0..<20).map { "e\($0)" }) == (0..<7).map { "e\($0)" })
    }
    @Test func 大格子里没有重复的() {
        #expect(MenuEmoji.defaults.count == 7)
        #expect(Set(MenuEmoji.all).count == MenuEmoji.all.count)
        #expect(MenuEmoji.all.count % MenuMetrics.columns == 0)
        #expect(MenuEmoji.defaults.allSatisfy(MenuEmoji.all.contains))
    }
}

@Suite struct 复制和转发的文字 {
    var t: Timeline { var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!; return Timeline(calendar: cal, now: Date(timeIntervalSince1970: 1_800_000_000)) }
    // 2026-12-25 14:03 UTC
    let base = 1_798_207_380

    @Test func 多选复制按时间先后() {
        let a = message(5, [text("第二句")], name: "乙", at: base + 60), b = message(3, [text("第一句")], name: "甲", at: base), c = message(6, [picture], name: "丙", at: base + 60)
        #expect(MenuText.transcript([a, c, b], timeline: t) == "甲 2026-12-25 14:03\n第一句\n\n乙 2026-12-25 14:04\n第二句\n\n丙 2026-12-25 14:04\n[图片]")
        #expect(MenuText.transcript([], timeline: t) == "")
    }
    @Test func 正文里图片写成说明() {
        #expect(MenuText.body(message(1, [text("看图"), picture])) == "看图\n[图片]")
        #expect(MenuText.body(message(2, nil)) == "（已撤回）")
        #expect(!ForwardLogic.asWords([message(1, [text("字")]), message(2, [picture])]), "图片是真的转图片")
    }
    @Test func 转发一条() {
        let m = message(1, [text("活动 14:00 开始")], name: "甲", at: base)
        #expect(ForwardLogic.payloads([m], timeline: t) == ["转发自 甲：\n活动 14:00 开始"])
        #expect(ForwardLogic.payloads([m], note: "  大家看一下 \n", timeline: t) == ["大家看一下\n\n转发自 甲：\n活动 14:00 开始"])
        #expect(ForwardLogic.payloads([], note: "只有附言", timeline: t).isEmpty)
    }
    @Test func 转发多条装得下合成一条装不下按条拆() {
        let ms = (1...3).map { message($0, [text("第 \($0) 句")], name: "甲", at: base + $0 * 60) }
        let one = ForwardLogic.payloads(ms, timeline: t)
        #expect(one == ["转发 3 条消息\n甲 2026-12-25 14:04\n第 1 句\n\n甲 2026-12-25 14:05\n第 2 句\n\n甲 2026-12-25 14:06\n第 3 句"])
        let long = (1...4).map { message($0, [text(String(repeating: "字", count: 400))], name: "甲", at: base + $0) }
        let parts = ForwardLogic.payloads(long, note: "附言", limit: 1000, timeline: t)
        #expect(parts.count == 2)
        #expect(parts.allSatisfy { $0.unicodeScalars.count <= 1000 })
        #expect(parts[0].hasPrefix("附言\n\n转发 4 条消息\n"))
        // 一个字都没丢
        #expect(parts.joined().filter { $0 == "字" }.count == 1600)
    }
    @Test func 单独一条就超长的截断() {
        let m = message(1, [text(String(repeating: "长", count: 3000))], name: "甲", at: base)
        let p = ForwardLogic.payloads([m], limit: 1000, timeline: t)
        #expect(p.count == 1 && p[0].unicodeScalars.count == 1000 && p[0].hasSuffix("…"))
    }
    @MainActor @Test func 字数上限和发送接口一致() { #expect(ForwardLogic.limit == ChatStore.maxText) }
    @Test func 选会话置顶的在前按名字过滤() {
        let gs = [group("a", "示例群 · 新人问答"), group("b", "示例群 · 活动通知"), group("c", "Sample Group")]
        #expect(ForwardLogic.candidates(gs, query: "").map(\.id) == ["a", "b", "c"])
        #expect(ForwardLogic.candidates(gs, query: "", pinned: ["c", "不存在", "b"]).map(\.id) == ["c", "b", "a"])
        #expect(ForwardLogic.candidates(gs, query: " sample ", pinned: ["b"]).map(\.id) == ["c"])
        #expect(ForwardLogic.candidates(gs, query: "没有这个群").isEmpty)
    }
    @Test func 发完的提示() {
        #expect(ForwardLogic.result(sent: 3, failed: 0) == "已转发到 3 个会话")
        #expect(ForwardLogic.result(sent: 2, failed: 1).hasPrefix("2 个会话转发出去了，1 个没有发成"))
        #expect(ForwardLogic.result(sent: 0, failed: 2).hasPrefix("没有转发出去"))
    }
}

@Suite struct 置顶条 {
    @Test func 默认停在最新一条点一次往前走() {
        #expect(PinLogic.index(nil, count: 3) == 2)
        #expect(PinLogic.index(1, count: 3) == 1)
        // 取消置顶以后存的位置超了：收回来
        #expect(PinLogic.index(5, count: 2) == 1 && PinLogic.index(-1, count: 2) == 0 && PinLogic.index(nil, count: 0) == 0)
        #expect(PinLogic.next(2, count: 3) == 1 && PinLogic.next(1, count: 3) == 0 && PinLogic.next(0, count: 3) == 2)
        #expect(PinLogic.next(0, count: 1) == 0 && PinLogic.next(0, count: 0) == 0)
    }
    @Test func 小竖条最多四段() {
        func seg(_ count: Int, _ current: Int) -> [Int] { let s = PinLogic.segments(count: count, current: current); return [s.total, s.lit] }
        #expect(seg(1, 0) == [1, 0])
        #expect(seg(3, 2) == [3, 2])
        #expect(seg(9, 0) == [4, 0])
        #expect(seg(9, 8) == [4, 3])
        let mid = PinLogic.segments(count: 9, current: 4)
        #expect(mid.total == 4 && (1...2).contains(mid.lit))
    }
    @MainActor @Test func 不在手里的消息如实写() {
        #expect(PinnedBar.summary(nil) == "较早的消息")
        #expect(PinnedBar.summary(message(1, [text("第一行\n第二行")], name: "甲")) == "甲：第一行 第二行")
    }
}

@MainActor @Suite struct 聊天区快捷键和撤销 {
    private func decide(_ key: String, code: UInt16 = 0, command: Bool = false, typing: Bool = false, textPicked: Bool = false, selecting: Bool = false, canUndo: Bool = false, listOpen: Bool = false, fieldEmpty: Bool = false) -> ChatKeys.Move? {
        ChatKeys.decide(key: key, code: code, command: command, plain: !command, typing: typing, textPicked: textPicked, selecting: selecting, canUndo: canUndo, listOpen: listOpen, fieldEmpty: fieldEmpty)
    }
    @Test func 多选时复制和退出() {
        #expect(decide("c", command: true, selecting: true) == .copySelection)
        #expect(decide("\u{1b}", code: 53, selecting: true) == .stopSelecting)
        // 没在多选：都不管，照常交给系统
        #expect(decide("c", command: true) == nil)
        #expect(decide("\u{1b}", code: 53) == nil)
        // 搜索框里选了字：复制的是字；正在打字：Esc 归搜索框
        #expect(decide("c", command: true, typing: true, textPicked: true, selecting: true) == nil)
        #expect(decide("c", command: true, typing: true, selecting: true) == .copySelection)
        #expect(decide("\u{1b}", code: 53, typing: true, selecting: true) == nil)
        #expect(decide("c", selecting: true) == nil)
    }
    @Test func 撤销本机删除和收起置顶列表() {
        #expect(decide("z", command: true, canUndo: true) == .undoHide)
        #expect(decide("z", command: true) == nil)
        // 焦点在输入框（平时一直在）：里面有字，⌘Z 是撤销打字；空着就是撤销删除
        #expect(decide("z", command: true, typing: true, canUndo: true) == nil)
        #expect(decide("z", command: true, typing: true, canUndo: true, fieldEmpty: true) == .undoHide)
        #expect(decide("z", command: true, typing: true, fieldEmpty: true) == nil)
        // 输入框空着也不抢 Esc：多选时搜索框里的 Esc 还是先归搜索框
        #expect(decide("\u{1b}", code: 53, typing: true, selecting: true, fieldEmpty: true) == nil)
        // 置顶列表开着时 Esc 先收它，再按一次才退出多选
        #expect(decide("\u{1b}", code: 53, selecting: true, listOpen: true) == .closePinList)
    }
    @Test func 本机删除可以原样撤回() {
        let local = LocalState(file: nil), before = local.data
        local.hide("g", [3, 4, 5])
        #expect(local.isHidden("g", 4))
        MenuActions.unhide(local, "g", [4])
        #expect(!local.isHidden("g", 4) && local.isHidden("g", 3) && local.isHidden("g", 5))
        MenuActions.unhide(local, "g", [3, 5])
        #expect(local.data == before)
        MenuActions.unhide(local, "没有这个群", [1])
        #expect(local.data == before)
    }
    @Test func 每次删除记一笔新的() {
        let c = MenuCenter()
        c.noteHidden("g", [1]); let first = c.undo
        c.noteHidden("g", [1])
        #expect(first != c.undo && c.undo?.seqs == [1])
    }
}

/// 菜单项点下去以后的状态变化、转发的发送。用「截图检查」那种模式建一套应用状态：演示数据，设置和本机状态只放内存，不碰用户自己的东西。
/// 进程里的演示服务器只有一份，所以用到它的测试都放在这一个套件里挨个跑
@MainActor @Suite(.serialized) struct 菜单动作 {
    private func make() async throws -> (AppModel, String, ChatMessage, ChatMessage) {
        setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1)
        let app = AppModel()
        try #require(app.probing && app.demo)
        app.store.afterSend = []
        await app.store.start(); app.store.stop()
        let chat = try #require(app.store.selected)
        let ms = (app.store.conversations[chat]?.messages ?? []).filter { !$0.recalled && !$0.isTip && !$0.hidden }
        let other = try #require(ms.last { $0.senderID != app.store.me }), mine = try #require(ms.last { $0.senderID == app.store.me })
        MenuCenter.shared.undo = nil; MenuCenter.shared.pinIndex = [:]; MenuCenter.shared.pinList = nil
        return (app, chat, other, mine)
    }
    private func target(_ chat: String, _ m: ChatMessage, mine: Bool = false) -> MenuTarget { MenuTarget(chat: chat, message: m, mine: mine, point: CGPoint(x: 400, y: 300)) }

    @Test func 每个选中的会话都发一遍() async {
        DemoBackend.reset(live: false)
        let store = ChatStore(api: ChatAPI(base: DemoBackend.base, protocols: [DemoBackend.self]), vault: MemoryVault("demo"))
        store.afterSend = []
        // 取到群以后就停掉轮询：下面只看每一条发没发出去
        await store.start(); store.stop()
        #expect(store.canWrite && store.groups.count >= 2)
        let targets = Array(store.groups.prefix(2).map(\.id))
        let stamp = "转发自 示例用户 甲：\n测试转发 \(UUID().uuidString.prefix(8))"
        let r = await MenuActions.forward([stamp, "第二段"], to: targets, store: store)
        #expect(r.sent == 2 && r.failed == 0)
        for id in targets {
            // 两段都发出去了、服务器给了序号，而且第一段在前
            let out = (store.conversations[id]?.outgoing ?? []).filter { $0.state == .sent && $0.seq != nil }
            #expect(out.map(\.text) == [stamp, "第二段"], "会话 \(id)")
        }
        // 演示服务器约定：「失败」开头的发不出去
        let bad = await MenuActions.forward(["失败的一条"], to: targets, store: store)
        #expect(bad.sent == 0 && bad.failed == 2)
        // 不存在的会话算没发成
        let ghost = await MenuActions.forward(["你好"], to: ["没有这个群"], store: store)
        #expect(ghost.sent == 0 && ghost.failed == 1)
    }
    @Test func 复制图片放进剪贴板() async {
        DemoBackend.reset(live: false)
        let api = ChatAPI(base: DemoBackend.base, protocols: [DemoBackend.self]); api.setToken("demo")
        let store = ChatStore(api: api, vault: MemoryVault("demo"))
        await store.start()
        let m = message(1, [picture])
        let path = MenuActions.imagePath(m, store: store)
        #expect(path != nil)
        // 用一块临时的剪贴板，不动用户自己正在用的那块
        let board = NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
        let loader = ImageLoader(api: api)
        #expect(await MenuActions.copyImage(at: path ?? "", loader: loader, to: board))
        #expect(board.canReadObject(forClasses: [NSImage.self], options: nil))
        // 取不到的图：如实说没复制成，剪贴板不动
        board.clearContents()
        #expect(!(await MenuActions.copyImage(at: "/social/api/chat/media?u=https%3A%2F%2Fevil.test%2Fa.png", loader: loader, to: board)))
        #expect(!board.canReadObject(forClasses: [NSImage.self], options: nil))
        #expect(MenuActions.imagePath(message(2, [text("没有图")]), store: store) == nil)
        store.stop()
    }
    @Test func 只读时一条都不发() async {
        // 正式站地址 + 数据层锁着 = 只读。请求全部交给进程里的假服务器，保证什么都不会真的发出去
        let store = ChatStore(api: ChatAPI(base: .production, protocols: [DemoBackend.self]), vault: MemoryVault())
        #expect(!store.canWrite)
        let r = await MenuActions.forward(["你好"], to: ["a", "b"], store: store)
        #expect(r.sent == 0 && r.failed == 2)
    }

    @Test func 置顶收藏多选() async throws {
        let (app, chat, m, _) = try await make(); let t = target(chat, m)
        MenuActions.run(.pin, t, app)
        #expect(app.local.isPinned(chat, m.seq) && app.ui.toast?.contains("只保存在这台电脑上") == true)
        #expect(MenuCenter.shared.pinIndex[chat] == 0)
        #expect(MenuActions.context(t, app).pinned)
        MenuActions.run(.pin, t, app)
        #expect(!app.local.isPinned(chat, m.seq) && app.ui.toast == "已取消置顶")

        MenuActions.run(.save, t, app)
        #expect(app.local.isSaved(chat, m.seq) && app.ui.toast?.contains("只保存在这台电脑上") == true)
        #expect(app.local.data.saved.first?.text == m.summary && app.local.data.saved.first?.at == m.sentAt)
        MenuActions.run(.save, t, app)
        #expect(!app.local.isSaved(chat, m.seq) && app.ui.toast == "已取消收藏")

        MenuActions.run(.select, t, app)
        #expect(app.ui.selecting && app.ui.selection == [m.seq] && MenuActions.context(t, app).selected)
        // 取消最后一条选中：直接退出多选
        MenuActions.run(.select, t, app)
        #expect(!app.ui.selecting && app.ui.selection.isEmpty)
    }
    @Test func 转发举报表情资料回复() async throws {
        let (app, chat, m, _) = try await make(); let t = target(chat, m)
        MenuActions.run(.forward, t, app); #expect(app.ui.sheet == .forward(chat: chat, seqs: [m.seq]))
        MenuActions.run(.reactions, t, app); #expect(app.ui.sheet == .reactions(chat: chat, seq: m.seq))
        MenuActions.run(.report, t, app); #expect(app.ui.toast?.contains("演示功能") == true)
        MenuActions.run(.profile, t, app); #expect(app.ui.profile == m.senderID)
        MenuActions.run(.reply, t, app); #expect(app.store.quotes[chat]?.seq == m.seq)
    }
    @Test func 点表情只记在本机第一次才提示() async throws {
        let (app, chat, m, _) = try await make()
        let before = app.local.reactions(chat, m.seq).reduce(0) { $0 + $1.count }
        MenuActions.react("🚀", chat: chat, seq: m.seq, app)
        #expect(app.local.myReactions(chat, m.seq) == ["🚀"] && app.ui.toast?.contains("表情回应") == true)
        #expect(app.local.data.recentEmoji.first == "🚀" && MenuEmoji.strip(recent: app.local.data.recentEmoji).first == "🚀")
        let c = MenuActions.context(target(chat, m), app)
        #expect(c.mineReacted && c.reactions == before + 1)
        app.ui.toast = nil
        MenuActions.react("🚀", chat: chat, seq: m.seq, app)
        #expect(app.local.myReactions(chat, m.seq).isEmpty && app.ui.toast == nil)
    }
    @Test func 在本机删除可以撤销() async throws {
        let (app, chat, m, _) = try await make()
        MenuActions.run(.hideLocal, target(chat, m), app)
        #expect(app.local.isHidden(chat, m.seq) && MenuCenter.shared.undo?.seqs == [m.seq] && MenuCenter.shared.undo?.chat == chat)
        MenuActions.undoHide(app)
        #expect(!app.local.isHidden(chat, m.seq) && MenuCenter.shared.undo == nil && app.ui.toast == "已恢复 1 条消息")
        // 没有可撤销的：什么都不做
        app.ui.toast = nil; MenuActions.undoHide(app); #expect(app.ui.toast == nil)
    }
    @Test func 多选条的几个操作() async throws {
        let (app, chat, a, b) = try await make()
        // 选中的里面混着一条不存在的：不算
        app.ui.apply("selecting", "\(a.seq),\(b.seq),999999")
        #expect(MenuActions.chosen(chat, app).map(\.seq) == [a.seq, b.seq].sorted())
        MenuActions.forwardSelection(chat, app)
        // 面板开了，多选还留着：关掉不发的话不用重选
        #expect(app.ui.sheet == .forward(chat: chat, seqs: [a.seq, b.seq].sorted()) && app.ui.selecting && app.ui.selection.contains(a.seq))
        app.ui.sheet = nil
        // 从右键菜单单独转发了其中一条：多选不动
        MenuActions.forwarded(chat, [a.seq], app); #expect(app.ui.selecting)
        // 选中的这几条真的发出去了：多选结束
        MenuActions.forwarded(chat, [b.seq, a.seq], app); #expect(!app.ui.selecting && app.ui.selection.isEmpty)

        app.ui.apply("selecting", "\(a.seq),\(b.seq)")
        MenuActions.saveSelection(chat, app)
        #expect(app.local.isSaved(chat, a.seq) && app.local.isSaved(chat, b.seq) && !app.ui.selecting)
        // 已经收藏过的再收藏一遍：不会变成取消
        app.ui.apply("selecting", "\(a.seq)")
        MenuActions.saveSelection(chat, app)
        #expect(app.local.isSaved(chat, a.seq))

        app.ui.apply("selecting", "\(a.seq),\(b.seq)")
        MenuActions.hideSelection(chat, app)
        #expect(app.local.isHidden(chat, a.seq) && app.local.isHidden(chat, b.seq) && !app.ui.selecting)
        #expect(Set(MenuCenter.shared.undo?.seqs ?? []) == [a.seq, b.seq])
        // 删掉的不再算选中
        app.ui.apply("selecting", "\(a.seq)")
        #expect(MenuActions.chosen(chat, app).isEmpty)
        MenuActions.undoHide(app)
        #expect(MenuActions.chosen(chat, app).map(\.seq) == [a.seq])
    }
    @Test func 菜单里上下键走动危险项要点两次() async throws {
        let (app, chat, m, _) = try await make(); let t = target(chat, m)
        let s = MenuSession(); s.attach(app); defer { s.detach() }
        app.ui.menu = t
        let items = MenuBuilder.items(m, mine: false, MenuActions.context(t, app))
        s.sync(items: items, frames: [])
        s.move(1); #expect(s.hot == items.first?.id)
        s.move(-1); #expect(s.hot == items.last?.id)
        s.move(1); #expect(s.hot == items.first?.id)
        // 在本机删除：第一次只是变成「再点一次」，菜单不收、消息还在
        let del = try #require(items.last { $0.action == .hideLocal })
        s.activate(del)
        #expect(s.confirming == .hideLocal && app.ui.menu != nil && !app.local.isHidden(chat, m.seq))
        // 走到别的项上：确认状态作废
        s.move(1); #expect(s.confirming == nil)
        s.activate(del); s.activate(del)
        #expect(app.ui.menu == nil && app.local.isHidden(chat, m.seq))
    }
    @Test func 不可用的项点了说明原因() async throws {
        let (app, chat, _, mine) = try await make(); let t = target(chat, mine, mine: true)
        let s = MenuSession(); s.attach(app); defer { s.detach() }
        app.ui.menu = t
        var c = MenuActions.context(t, app); c.canWrite = false
        let items = MenuBuilder.items(mine, mine: true, c)
        s.sync(items: items, frames: [])
        // 上下键跳过不可用的项
        for _ in items { s.move(1); #expect(s.hot != MenuAction.recall.rawValue) }
        s.activate(try #require(items.first { $0.action == .recall }))
        #expect(app.ui.menu == nil && app.ui.toast?.contains("现在不能") == true)
        #expect(app.store.conversations[chat]?.messages.first { $0.seq == mine.seq }?.recalled == false)
    }
    private func press(_ chars: String, code: UInt16, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
    }
    @Test func 菜单开着时的按键() async throws {
        let (app, chat, m, _) = try await make(); let t = target(chat, m)
        let s = MenuSession(); s.attach(app); defer { s.detach() }
        func open() { app.ui.menu = t; s.open(t, calm: true); s.sync(items: MenuBuilder.items(m, mine: false, MenuActions.context(t, app)), frames: []) }
        // 菜单没开：不管
        #expect(!s.key(press("\u{1b}", code: 53)))
        open()
        // 单个字母吃掉（不打进输入框），菜单还在
        #expect(s.key(press("a", code: 0)) && app.ui.menu != nil)
        // 下、回车 = 执行第一项（回复）
        #expect(s.key(press("", code: 125)) && s.key(press("\r", code: 36)))
        #expect(app.ui.menu == nil && app.store.quotes[chat]?.seq == m.seq)
        app.store.quotes[chat] = nil
        // ⌘R 直接回复
        open(); #expect(s.key(press("r", code: 15, .command)) && app.ui.menu == nil && app.store.quotes[chat]?.seq == m.seq)
        // ⌘D 收藏
        open(); #expect(s.key(press("d", code: 2, .command)) && app.local.isSaved(chat, m.seq))
        // ⌘⌫ 要按两次
        open(); #expect(s.key(press("\u{7f}", code: 51, .command)) && app.ui.menu != nil && !app.local.isHidden(chat, m.seq))
        #expect(s.key(press("\u{7f}", code: 51, .command)) && app.ui.menu == nil && app.local.isHidden(chat, m.seq))
        // 别的组合键：菜单让开，按键照常往下传
        open(); #expect(!s.key(press("k", code: 40, .command)) && app.ui.menu == nil)
        // 点在菜单外面、滚动消息列表：收起
        let click = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 5, y: 5), modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        open(); s.mouse(click); #expect(app.ui.menu == nil)
        let wheel = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 30, wheel2: 0, wheel3: 0).flatMap(NSEvent.init(cgEvent:)))
        open(); s.scrolled(wheel); #expect(app.ui.menu == nil)
        // Esc 收起，而且同一次按键不会再被聊天区拿去退出多选
        app.ui.apply("selecting", "\(m.seq)")
        open(); let esc = press("\u{1b}", code: 53)
        #expect(s.key(esc) && app.ui.menu == nil)
        // 聊天区看到是同一次：吞掉（不漏给搜索框），多选不动
        #expect(ChatKeys.handle(esc, app, chat: chat) && app.ui.selecting)
        // 再按一次 Esc 才退出多选；这一次是聊天区处理的，也记下来
        let again = press("\u{1b}", code: 53)
        #expect(ChatKeys.handle(again, app, chat: chat) && !app.ui.selecting && MenuCenter.shared.handledKey == again.timestamp)
        // 反过来：别的层先处理了这次 Esc（比如确认框被取消），菜单后收到时不跟着收
        open(); let taken = press("\u{1b}", code: 53); MenuCenter.shared.handledKey = taken.timestamp
        #expect(s.key(taken) && app.ui.menu != nil)
        #expect(s.key(press("\u{1b}", code: 53)) && app.ui.menu == nil)
        // 菜单让开的组合键只记「放行」不记「已处理」：按键照常往下传，但聊天区不接手（刚删的消息不会被这次 ⌘Z 撤回来）
        MenuActions.hide(chat, [m.seq], app)
        open(); let z = press("z", code: 6, .command)
        #expect(!s.key(z) && app.ui.menu == nil && MenuCenter.shared.handledKey != z.timestamp)
        #expect(!ChatKeys.handle(z, app, chat: chat) && app.local.isHidden(chat, m.seq))
        MenuActions.undoHide(app)
    }
    @Test func 聊天区按键只在该管的时候管() async throws {
        let (app, chat, m, _) = try await make()
        let esc = { self.press("\u{1b}", code: 53) }
        #expect(!ChatKeys.handle(esc(), app, chat: chat))
        app.ui.apply("selecting", "\(m.seq)")
        // 弹出面板、资料卡开着，或者不在这个会话：不碰
        app.ui.sheet = .about; #expect(!ChatKeys.handle(esc(), app, chat: chat)); app.ui.sheet = nil
        app.ui.profile = "demo-2001"; #expect(!ChatKeys.handle(esc(), app, chat: chat)); app.ui.profile = nil
        #expect(!ChatKeys.handle(esc(), app, chat: "别的会话"))
        // 合并转发面板、确认框开着：Esc 归它们
        RowPanelState.shared.open(.repeats([m], chat: chat)); #expect(!ChatKeys.handle(esc(), app, chat: chat)); RowPanelState.shared.close()
        Confirm.ask("示例", "示例说明", ok: "好") {}; #expect(!ChatKeys.handle(esc(), app, chat: chat)); ConfirmCenter.shared.cancel()
        #expect(app.ui.selecting)
        #expect(ChatKeys.handle(esc(), app, chat: chat) && !app.ui.selecting)
        // ⌘Z 撤销刚才的本机删除
        MenuActions.hide(chat, [m.seq], app)
        #expect(ChatKeys.handle(press("z", code: 6, .command), app, chat: chat) && !app.local.isHidden(chat, m.seq))
        #expect(!ChatKeys.handle(press("z", code: 6, .command), app, chat: chat))
    }
    @Test func 置顶条不数在本机删掉的() async throws {
        let (app, chat, x, y) = try await make()
        // 置顶是按序号排的：a 在前、b 在后
        let a = x.seq < y.seq ? x : y, b = x.seq < y.seq ? y : x
        MenuActions.run(.pin, target(chat, a), app)
        MenuActions.hide(chat, [a.seq], app)
        #expect(MenuActions.shownPins(chat, app).isEmpty)
        // 前面有一条删掉的置顶：新置顶的这条在置顶条上是第 1 条，不是第 2 条
        MenuActions.run(.pin, target(chat, b), app)
        #expect(app.local.data.pinnedMessages[chat] == [a.seq, b.seq] && MenuActions.shownPins(chat, app) == [b.seq] && MenuCenter.shared.pinIndex[chat] == 0)
        MenuActions.undoHide(app)
        #expect(MenuActions.shownPins(chat, app) == [a.seq, b.seq])
    }
    @Test func 截图检查时复制图片不动系统剪贴板() async throws {
        let (app, chat, _, _) = try await make()
        // make() 建出来的就是截图检查那种运行方式（probing）
        let before = NSPasteboard.general.changeCount
        app.ui.toast = nil
        MenuActions.run(.copyImage, target(chat, message(1, [picture])), app)
        for _ in 0..<150 where app.ui.toast == nil { try await Task.sleep(for: .milliseconds(20)) }
        // 图片照常去取、提示照常给，只是没有写进用户正在用的那块剪贴板
        #expect(app.ui.toast == "图片已复制" && NSPasteboard.general.changeCount == before)
    }
    @Test func 撤回自己的消息() async throws {
        let (app, chat, _, mine) = try await make()
        MenuActions.run(.recall, target(chat, mine, mine: true), app)
        for _ in 0..<100 where app.ui.toast != "已撤回" { try await Task.sleep(for: .milliseconds(20)) }
        #expect(app.ui.toast == "已撤回")
        #expect(app.store.conversations[chat]?.messages.first { $0.seq == mine.seq }?.recalled == true)
    }
}
