import AppKit
import SwiftUI
import Testing
@testable import ChatCore
@testable import AveChatUI

private func row(_ n: Int) -> Row {
    .message(ChatMessage(try! JSONValue(data: Data(#"{"msg_seq":\#(n),"sender_user_id":"b","sent_at":5,"body":[{"type":"text","text":"x"}]}"#.utf8))), mine: false, joined: false, time: "", atMe: false)
}
private final class Clock { var t: CFTimeInterval = 1000 }

@MainActor @Suite struct 浮动日期 {
    /// 三天，每天 20 条、每条 40 高；日期行 38 高
    private func make() -> (MessageTableDriver, NSWindow, Clock) {
        Motion.forced = false
        let d = MessageTableDriver(), k = Clock(); d.clock = { k.t }
        d.view = { r in AnyView(Color.gray.frame(height: ConversationLayout.gapHeight(r) ?? { if case .day = r { return 38 }; return 40 }())) }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; d.scroll.frame = w.contentView!.bounds; w.contentView!.addSubview(d.scroll); w.contentView!.layoutSubtreeIfNeeded()
        var l: [Row] = [ConversationLayout.gap(.top, 44)]
        for (i, s) in ["12月24日", "昨天", "今天"].enumerated() { l.append(.day(key: 100 + i, label: s)); l += (1...20).map { row(i * 20 + $0) } }
        l.append(ConversationLayout.gap(.bottom, 54))
        d.update(l, toEnd: 0); w.contentView!.layoutSubtreeIfNeeded(); return (d, w, k)
    }
    private func scroll(_ d: MessageTableDriver, _ y: CGFloat) {
        d.scroll.contentView.scroll(to: NSPoint(x: 0, y: y)); d.scroll.reflectScrolledClipView(d.scroll.contentView); d.table.layoutSubtreeIfNeeded()
        NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: d.scroll)
    }
    private func top(_ d: MessageTableDriver, _ label: String) -> CGFloat { let i = d.rows.firstIndex { if case let .day(_, l) = $0 { return l == label }; return false }!; return d.table.rect(ofRow: i).minY }

    @Test func 停在哪_被推走多少_遮不遮原位那个() {
        #expect(FloatingDay.place(line: 100, own: 20, next: 400) == (100, false))
        #expect(FloatingDay.place(line: 100, own: 90, next: nil) == (100, true), "原位那个还露着一截：藏起来，看着就是同一个")
        #expect(FloatingDay.place(line: 100, own: 20, next: 118) == (118 - 28, false), "下一天顶上来：留 4 点缝往上推")
    }
    @Test func 滚动时出来_写的是看着的那天_不接鼠标() throws {
        let (d, w, _) = make(); #expect(!d.floating.shown)
        scroll(d, top(d, "昨天") + 300); let f = try #require(d.floating.frame)
        #expect(d.floating.label == "昨天" && abs(f.minY - 48) < 1 && abs(f.midX - 260) < 1 && f.height == 24)
        #expect(d.scroll.hitTest(d.scroll.superview!.convert(NSPoint(x: 260, y: 400 - 60), from: nil))?.isDescendant(of: d.table) == true)
        scroll(d, top(d, "今天") + 200); #expect(d.floating.label == "今天")
        scroll(d, 0); #expect(!d.floating.shown && d.floating.hidden == nil, "到顶了：原位那个就在眼前"); _ = w
    }
    @Test func 下一天顶上来时推走_交接时不跳() throws {
        let (d, w, _) = make(), next = top(d, "今天") + FloatingDay.lead
        scroll(d, next - 48 - 40); let still = try #require(d.floating.frame); #expect(d.floating.label == "昨天" && abs(still.minY - 48) < 1)
        scroll(d, next - 48 - 14); let pushed = try #require(d.floating.frame); #expect(d.floating.label == "昨天" && abs(pushed.minY - (48 + 14 - 28)) < 1)
        // 换成下一天的那一刻：浮着的和原位的正好叠在一起，原位的藏起来
        scroll(d, next - 48 + 1); let i = d.rows.firstIndex { $0.id == d.floating.hidden }
        #expect(d.floating.label == "今天" && i != nil && d.table.rowView(atRow: i!, makeIfNecessary: false)?.alphaValue == 0)
        scroll(d, next + 100); #expect(d.floating.hidden == nil && d.table.rowView(atRow: i!, makeIfNecessary: false)?.alphaValue != 0); _ = w
    }
    @Test func 停手两秒后收起_期间又滚就重新数() async throws {
        let (d, w, k) = make(); scroll(d, top(d, "昨天") - 30)
        let i = d.rows.firstIndex { $0.id == d.floating.hidden }; #expect(i != nil)
        // 到点来看时（真的过了 2 秒，表上只走了 1 秒）还没停够：接着等
        k.t += 1; try await Task.sleep(for: .seconds(2.2)); #expect(d.floating.shown)
        k.t += 5; for _ in 0..<80 where d.floating.shown { try await Task.sleep(for: .milliseconds(50)) }
        #expect(!d.floating.shown && d.floating.frame == nil && d.floating.hidden == nil)
        try await Task.sleep(for: .milliseconds(350)); #expect(d.table.rowView(atRow: i!, makeIfNecessary: false)?.alphaValue == 1, "原位那个放回来了"); _ = w
    }
    @Test func 不是手滚的不出来_删掉一整天也跟得上() {
        let (d, w, _) = make(); d.scroll.contentView.scroll(to: NSPoint(x: 0, y: 500)); #expect(!d.floating.shown, "程序挪的位置")
        scroll(d, top(d, "昨天") + 300); let gone = d.rows.filter { r in !(21...40).contains { r.id == "m\($0)" } && r.id != d.rows.first { if case let .day(_, l) = $0 { return l == "昨天" }; return false }!.id }
        d.update(gone, toEnd: 0); #expect(d.floating.label == "今天" || d.floating.label == "12月24日"); _ = w
    }
}
