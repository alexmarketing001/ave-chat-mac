import Foundation
import Testing
@testable import ChatCore

private func msg(_ seq: Int, _ from: String = "u2", _ text: String? = "hi", at: Int? = nil, extra: String = "") -> ChatMessage {
    let body = text.map { #"[{"MsgType":"TIMTextElem","MsgContent":{"Text":"\#($0)"}}]"# } ?? "null"
    return parse(#"{"msg_seq":\#(seq),"sender_user_id":"\#(from)","sender_nickname":"N\#(from)","recalled":false,"sent_at":\#(at ?? 1_797_000_000 + seq * 10),"body":\#(body)\#(extra)}"#)
}
private func parse(_ s: String) -> ChatMessage { ChatMessage(try! JSONValue(data: Data(s.utf8))) }
private func custom(_ data: String, desc: String = "") -> ChatMessage {
    let d = String(data: try! JSONSerialization.data(withJSONObject: ["msg_seq": 1, "sender_user_id": "administrator", "sent_at": 1, "body": [["MsgType": "TIMCustomElem", "MsgContent": ["Data": data, "Desc": desc]]]]), encoding: .utf8)!
    return parse(d)
}

@Suite struct 解析 {
    @Test func 图片取中图预览取原图() {
        let m = parse(#"{"msg_seq":1,"body":[{"MsgType":"TIMImageElem","MsgContent":{"ImageInfoArray":[{"Type":1,"URL":"https://a/1","Width":1200,"Height":800},{"Type":3,"URL":"https://a/3","Width":1,"Height":1},{"Type":2,"URL":"https://a/2","Width":2,"Height":2}]}}]}"#)
        #expect(m.pieces == [.image(thumb: "https://a/2", full: "https://a/1", width: 1200, height: 800, small: "https://a/3")])
    }
    @Test func 自定义消息() {
        #expect(custom(#"{"type":"red_packet_notice","notice":"claimed_by","actor":{"nickname":"mika"}}"#).isTip)
        #expect(custom(#"{"type":"red_packet_notice","notice":"claimed_by","actor":{"nickname":"mika"}}"#).summary == "mika 领取了红包")
        #expect(custom(#"{"businessID":"user_typing_status"}"#).hidden)
        #expect(custom(#"{"businessID":"ave_card_v2","type":"live","summary":{"zh":"[直播] 示例"}}"#).pieces == [.card(kind: "直播", title: "示例", detail: "")])
        #expect(custom("不是 JSON", desc: "摘要").pieces == [.unknown("摘要")])
    }
    @Test func 字段缺了或类型不对不出错() {
        let m = parse(#"{"msg_seq":"7","sender_user_id":123,"body":[{"MsgType":5},"x",{}]}"#)
        #expect(m.seq == 7 && m.senderID == "123" && m.pieces.count == 3)
        #expect(parse(#"{"msg_seq":1,"body":null}"#).recalled)
    }
    @Test func 表情代码换掉认不出的留着() { #expect(msg(1, "a", "好[TUIEmoji_Like][TUIEmoji_Nope]").plainText == "好\u{1F44D}[TUIEmoji_Nope]") }
}

@Suite struct 合并 {
    @Test func 轮询从最新往回五十条取() {
        #expect(Sync.query(have: (1...80).map { msg($0) }) == .after(30))
        #expect(Sync.query(have: (1...50).map { msg($0) }) == .latest(limit: 100))
        #expect(PageQuery.after(30).string == "after=30&limit=100")
    }
    @Test func 晚到的补上撤回的更新没变化不重画() {
        let have = [msg(60), msg(62)]
        guard case let .merged(l, added) = Sync.merge(have, .init(messages: [msg(61), msg(62, "u2", nil), msg(63)], hasMore: false), query: .after(12)) else { Issue.record("该合并"); return }
        #expect(l.map(\.seq) == [60, 61, 62, 63] && added == 2 && l[2].recalled)
        #expect(Sync.merge(l, .init(messages: [msg(63), msg(62)], hasMore: false), query: .after(12)) == .unchanged, "撤回了不会变回来")
    }
    @Test func 断档要换成最新一页() {
        #expect(Sync.merge([msg(100)], .init(messages: [msg(51)], hasMore: true), query: .after(50)) == .gap)
        #expect(Sync.merge([msg(10)], .init(messages: [msg(120), msg(121)], hasMore: true), query: .latest(limit: 100)) == .gap)
        #expect(Sync.merge([msg(120)], .init(messages: [msg(120), msg(121)], hasMore: true), query: .latest(limit: 100)) != .gap)
    }
    @Test func 发出去的和镜像对上才收起() {
        func out(_ id: String, _ s: Outgoing.State, seq: Int? = nil) -> Outgoing { Outgoing(id: id, text: "hi", state: s, at: Date(), after: 5, seq: seq) }
        let list = [msg(4, "me"), msg(6, "me")]
        #expect(Sync.settle([out("a", .sent, seq: 9)], with: list, me: "me").count == 1, "有序号只按序号对")
        #expect(Sync.settle([out("a", .unknown), out("b", .unknown)], with: list, me: "me").map(\.id) == ["b"], "一条真消息只抵一条")
        #expect(Sync.settle([out("a", .failed("x"))], with: list, me: "me").count == 1)
    }
}

@Suite struct 时间线 {
    var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Shanghai")!; return c }
    @Test func 连着说撤回合并未读线() {
        let t = Timeline(calendar: cal, now: Date(timeIntervalSince1970: 1_797_000_900))
        let b = 1_797_000_000
        let rows = t.rows([msg(1, "a", at: b), msg(2, "a", at: b + 60), msg(3, "a", nil, at: b + 61), msg(4, "a", nil, at: b + 62), msg(5, "b", at: b + 63), msg(6, "b", at: b + 400)], me: "me", unread: (4, 6))
        #expect(rows.map(\.id) == ["d20261211", "m1", "m2", "t3", "unread", "m5", "m6"])
        guard case let .message(_, _, joined, _) = rows[2], case let .tip(_, text, _) = rows[3], case let .message(_, _, far, _) = rows[6] else { Issue.record("类型不对"); return }
        #expect(joined && !far && text == "Na 撤回了 2 条消息")
    }
    @Test func 行编号不重复() {
        let t = Timeline(calendar: cal, now: Date(timeIntervalSince1970: 1_797_000_900))
        let rows = t.rows([msg(1, at: 1_797_000_000), msg(2, at: 1_796_900_000), msg(3, at: 1_797_000_100)], me: "me")
        #expect(Set(rows.map(\.id)).count == rows.count)
    }
    @Test func 日期写法() {
        let t = Timeline(calendar: cal, now: Date(timeIntervalSince1970: 1_797_000_900))
        #expect(t.dayLabel(1_797_000_000) == "今天" && t.dayLabel(1_797_000_000 - 86400) == "昨天" && t.dayLabel(1_797_000_000 - 86400 * 3) == "12/8 周二")
        #expect(t.shortTime(0) == "" && t.shortTime(1_797_000_000 - 86400 * 400).hasPrefix("2025/"))
    }
}

@Suite struct 节奏 {
    @Test func 后台不取消息失败会退避() {
        #expect(PollPace.pace(.active, quiet: 0, failures: 0) == PollPace(messages: 3, groups: 30))
        #expect(PollPace.pace(.active, quiet: 600, failures: 0).messages == 6)
        #expect(PollPace.pace(.hidden, quiet: 0, failures: 0) == PollPace(messages: nil, groups: 60))
        #expect(PollPace.pace(.active, quiet: 0, failures: 1).messages == 6 && PollPace.pace(.active, quiet: 0, failures: 9).messages == 60)
    }
}
