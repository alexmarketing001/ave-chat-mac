import AppKit
import SwiftUI
import Testing
@testable import ChatCore
@testable import AveChatUI

// 几样功能碰到一起时：看历史和列表、相册和窄窗口、密码锁和听写与菜单、Esc 归谁、转发等着时换会话。数据全是编的

@MainActor private func ready() async -> AppModel { setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1); let app = AppModel(); await app.store.start(); return app }
private func msg(_ seq: Int, _ text: String, at: Int = 1000) -> ChatMessage {
    ChatMessage(try! JSONValue(data: Data(#"{"msg_seq":\#(seq),"sender_user_id":"b","sender_nickname":"甲","sent_at":\#(at),"body":[{"MsgType":"TIMTextElem","MsgContent":{"Text":"\#(text)"}}]}"#.utf8)))
}
private func photos(_ n: Int, text: String? = nil) -> ChatMessage {
    let one = #"{"MsgType":"TIMImageElem","MsgContent":{"ImageInfoArray":[{"URL":"https://demo.rich.my-imcloud.com/fake/a_1200x800.png","Type":1,"Width":1200,"Height":800}]}}"#
    let all = Array(repeating: one, count: n) + (text.map { [#"{"MsgType":"TIMTextElem","MsgContent":{"Text":"\#($0)"}}"#] } ?? [])
    return ChatMessage(try! JSONValue(data: Data(#"{"msg_seq":1,"sender_user_id":"b","sender_nickname":"甲","sent_at":5,"body":[\#(all.joined(separator: ","))]}"#.utf8)))
}

@MainActor @Suite(.serialized) struct 看着历史时别处不受影响 {
    @Test func 列表_预览_搜索看的还是最新那些() async throws {
        let app = await ready(), id = try #require(app.store.groups.first?.id); await app.store.open(id)
        let last = try #require(app.store.conversations[id]?.messages.last?.seq)
        app.store.setAside(id, MessagePage(messages: [msg(-20, "很早以前的话"), msg(-19, "也很早")], hasMore: true))
        let c = try #require(app.store.conversations[id])
        #expect(c.aside && c.messages.count == 2 && c.newest.last?.seq == last && c.held.first?.seq == -20 && c.held.last?.seq == last)
        #expect(Set(c.held.map(\.seq)).count == c.held.count, "同一条不会数两遍")
        #expect(ChatPeek.shared.rows(app) == nil); ChatPeek.shared.open(id, app, from: nil); defer { ChatPeek.shared.close() }
        let shown = (ChatPeek.shared.rows(app) ?? []).compactMap { r -> Int? in if case let .message(m, _, _, _, _) = r { return m.seq }; return nil }
        #expect(shown.contains(last) && !shown.contains(-20), "预览给的是最近的，不是正在看的那段历史")
        #expect(app.chatSearchResults("很早以前的话").messages.contains { $0.seq == -20 }, "正看着的那段也搜得到")
        app.store.backToNewest(id); #expect(app.store.conversations[id]?.held.count == app.store.conversations[id]?.messages.count)
    }
}

@MainActor @Suite struct 相册在窄窗口里 {
    private func size(_ m: ChatMessage, _ width: CGFloat, _ app: AppModel) -> CGSize {
        let spy = BubbleSpy(); RowAlign.spy = spy; defer { RowAlign.spy = nil }
        let h = NSHostingView(rootView: RowView(row: .message(m, mine: false, joined: false, time: "12:00", atMe: false), chat: "g").environment(app).environment(\.imageLoader, app.loader).frame(width: width))
        h.frame = CGRect(x: 0, y: 0, width: width, height: 900); h.layoutSubtreeIfNeeded()
        return spy.at?.size ?? .zero
    }
    @Test func 整块跟着缩_不伸到气泡外面() async {
        let app = await ready()
        for (w, m) in [(356, photos(4)), (356, photos(4, text: "好看")), (420, photos(3, text: "好看")), (356, photos(1)), (356, photos(1, text: "好看"))] as [(CGFloat, ChatMessage)] {
            let s = size(m, w, app); #expect(s.width > 150 && s.width <= RowStyle.bubbleWidth(row: w) + 0.5, "\(m.pieces.count) 段，行宽 \(w)：\(s)")
        }
        #expect(abs(size(photos(4), 700, app).width - AlbumGrid.side) < 1, "放得下就照原样")
        #expect(size(photos(4), 356, app).height < size(photos(4), 700, app).height, "高跟着一起缩，不变形")
    }
    @Test func 缩多少() {
        let s = CGSize(width: 320, height: 240)
        #expect(FitCells.scale(s, in: 400) == 1 && FitCells.scale(s, in: 160) == 0.5 && FitCells.scale(s, in: nil) == 1 && FitCells.scale(s, in: .infinity) == 1 && FitCells.scale(s, in: 0) == 0 && FitCells.scale(.zero, in: 10) == 1)
    }
}

@MainActor @Suite(.serialized) struct 锁上以后 {
    private func locked() async -> AppModel { let a = await ready(); _ = await a.lock.put("2468"); return a }
    @Test func 话筒关掉() async {
        let app = await locked(), d = Dictation.shared, fake = StagedDictation(); d.stop(); d.make = { fake }
        await d.toggle("g", app) { _, _ in true }; #expect(d.hearing("g") && fake.started == 1)
        app.lock.lock(); #expect(d.state == .off && fake.stopped == 1, "锁着时不能还在听")
        await app.lock.unlock("2468"); #expect(d.state == .off, "开锁了也不会自己接着听")
    }
    @Test func 菜单栏里不列分组名() async {
        let app = await locked(); #expect(!NumberItems.folders(app).isEmpty)
        app.lock.lock(); #expect(NumberItems.folders(app).isEmpty); await app.lock.unlock("2468"); #expect(!NumberItems.folders(app).isEmpty)
    }
}

@MainActor @Suite(.serialized) struct 几处都在听时 {
    @Test func 预览开着_Esc先归它() async throws {
        let app = await ready(), id = try #require(app.store.groups.first?.id)
        ChatPeek.shared.close(); RowReveal.shared.close(animated: false); ChatCarry.shared.cancel(); #expect(!AppLifecycle.listTakesEsc(menu: false))
        ChatPeek.shared.open(id, app, from: nil); #expect(AppLifecycle.listTakesEsc(menu: false) && !AppLifecycle.listTakesEsc(menu: true), "上面还有右键菜单：先收菜单")
        ChatPeek.shared.close(); #expect(!AppLifecycle.listTakesEsc(menu: false))
        let r = RowReveal.shared; r.begin(id, width: 300, acts: RevealAct.pair(id, app)); r.drag(-80); r.release(speed: 0, cancelled: false); #expect(AppLifecycle.listTakesEsc(menu: false)); r.close(animated: false)
    }
    @Test func 转发等着时换会话_单栏来回_撤销条还在() async throws {
        let app = await ready(), ids = app.store.groups.prefix(3).map(\.id), line = SendLine(), l = ForwardLater(line: line, confirm: ConfirmCenter())
        app.store.allowSend = true; #expect(l.start([.text("甲")], count: 1, to: [ids[2]], app, wait: 600))
        await app.store.open(ids[0]); await app.store.open(ids[1]); app.ui.toList()
        #expect(l.item != nil && line.left == 1, "换会话、回列表都不算取消，也不会提前发"); l.undo(app); #expect(l.item == nil && line.left == 0)
    }
}

/// 问它多大时记一笔
private final class Asked { var times = 0 }
private struct Counted: Layout {
    let asked: Asked
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { asked.times += 1; return proposal.replacingUnspecifiedDimensions() }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {}
}

@MainActor @Suite(.serialized) struct 合起来以后不变慢 {
    @Test func 锁屏那一层填满窗口_重排时不去量里面() {
        let asked = Asked(), h = NSHostingView(rootView: FillLayout { Counted(asked: asked) { Color.red } }.frame(minWidth: 460, minHeight: 560))
        h.frame = CGRect(x: 0, y: 0, width: 900, height: 700); h.layoutSubtreeIfNeeded()
        let once = asked.times
        for _ in 0..<5 { _ = h.fittingSize }
        #expect(asked.times == once, "窗口问要多大，不传到里面去")
        #expect(h.fittingSize.width <= 1180 && h.fittingSize.height <= 780)
    }
    /// 图里从上往下哪几行格子有颜色。垫白底：什么都没有的画面渲染出来会带着上一张的残影
    private func rows(_ v: some View, count: Int, row: CGFloat) -> [Int] {
        let r = ImageRenderer(content: v.frame(width: 300, height: CGFloat(count) * row, alignment: .top).background(.white)); r.scale = 1
        guard let c = r.cgImage, let x = CGContext(data: nil, width: c.width, height: c.height, bitsPerComponent: 8, bytesPerRow: c.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
        x.draw(c, in: CGRect(x: 0, y: 0, width: c.width, height: c.height))
        guard let p = x.data?.assumingMemoryBound(to: UInt8.self) else { return [] }
        return (0..<count).filter { i in (Int(CGFloat(i) * row)..<Int(CGFloat(i + 1) * row)).contains { y in stride(from: 0, to: c.width, by: 4).contains { p[(y * c.width + $0) * 4 + 1] < 235 } } }
    }
    @Test func 圆钮只画在滑开的那一行() async throws {
        let app = await ready(), ids = Array(app.store.groups.prefix(5).map(\.id)), r = RowReveal.shared; r.close(animated: false)
        #expect(rows(RevealUnder(ids: ids, row: 76), count: 5, row: 76).isEmpty)
        r.begin(ids[2], width: 300, acts: RevealAct.pair(ids[2], app)); r.drag(-120); defer { r.close(animated: false) }
        #expect(rows(RevealUnder(ids: ids, row: 76), count: 5, row: 76) == [2])
        #expect(rows(RevealUnder(ids: ids.filter { $0 != ids[2] }, row: 76), count: 5, row: 76).isEmpty, "这一行不在列表里了：不画到别的行上")
    }
}
