import Foundation
import Testing
@testable import ChatCore

// 消息格式照网页版。这里每种消息各解一遍，数据都是编的

private func element(_ type: String, _ content: [String: Any]) -> Piece? { PieceParser.parse(JSONValue(any: ["MsgType": type, "MsgContent": content])) }
private func card(_ d: [String: Any], desc: String = "") -> Piece? {
    element("TIMCustomElem", ["Data": String(data: try! JSONSerialization.data(withJSONObject: d), encoding: .utf8)!, "Desc": desc])
}
private func text(_ s: String) -> [String: Any] { ["MsgType": "TIMTextElem", "MsgContent": ["Text": s]] }
private func message(_ seq: Int, _ from: String, _ body: String?, at: Int, quote: Bool = false) -> ChatMessage {
    var j: [String: Any] = ["msg_seq": seq, "sender_user_id": from, "sender_nickname": "N\(from)", "sent_at": at, "recalled": body == nil, "body": body.map { [text($0)] as Any } ?? NSNull()]
    if quote { j["reply"] = ["msg_seq": 1, "sender_nickname": "x", "summary": "y"] }
    return ChatMessage(JSONValue(any: j))
}

@Suite struct 基本消息 {
    @Test func 文字里的表情代码整张表都认() {
        #expect(element("TIMTextElem", ["Text": "好[TUIEmoji_Celebrate][TUIEmoji_857][TUIEmoji_Bless][TUIEmoji_NoSuch]"]) == .text("好\u{1F389}\u{1F483}\u{798F}[TUIEmoji_NoSuch]"))
        #expect(Emoji.table.count == 62)
        #expect(element("TIMTextElem", [:]) == .text(""))
    }
    @Test func 图片原图没写宽高就用缩略图的() {
        let p = element("TIMImageElem", ["ImageInfoArray": [["Type": 1, "URL": "https://a/1"], ["Type": 2, "URL": "https://a/2", "Width": 300, "Height": 200]]])
        #expect(p == .image(thumb: "https://a/2", full: "https://a/1", width: 300, height: 200))
        #expect(element("TIMImageElem", ["ImageInfoArray": [["Type": 1, "URL": ""]]]) == .unknown("[图片]"))
    }
    @Test func 视频语音文件() {
        #expect(element("TIMVideoFileElem", ["ThumbUrl": "https://a/c", "VideoUrl": "https://a/v", "ThumbWidth": 360, "ThumbHeight": "640", "VideoSecond": 16, "VideoSize": 2048]) == .video(cover: "https://a/c", url: "https://a/v", width: 360, height: 640, seconds: 16, bytes: 2048))
        #expect(element("TIMSoundElem", ["Url": "https://a/s", "Second": 6.6]) == .voice(url: "https://a/s", seconds: 7))
        #expect(element("TIMSoundElem", ["Url": "https://a/s", "Second": -3])?.summary == "[语音]")
        // 时长是别人写的：超大数、inf、nan 都不能崩
        #expect(element("TIMSoundElem", ["Url": "https://a/s", "Second": 1e30]) == .voice(url: "https://a/s", seconds: 86400))
        #expect(element("TIMSoundElem", ["Url": "https://a/s", "Second": "1e400"]) == .voice(url: "https://a/s", seconds: 0))
        for bad in ["inf", "-inf", "nan", "很长"] { #expect(element("TIMSoundElem", ["Url": "https://a/s", "Second": bad]) == .voice(url: "https://a/s", seconds: 0), "\(bad)") }
        #expect(element("TIMFileElem", ["FileName": " 示例.pdf ", "FileSize": 482_113, "Url": "https://a/f"]) == .file(name: "示例.pdf", size: 482_113, url: "https://a/f"))
        #expect(element("TIMFaceElem", ["Index": 1]) == .unknown("[表情]"))
    }
    @Test func 位置() {
        #expect(element("TIMLocationElem", ["Desc": "示例大厦", "Latitude": 31.23, "Longitude": 121.47]) == .location(title: "示例大厦", latitude: 31.23, longitude: 121.47))
        #expect(element("TIMLocationElem", ["Desc": "只有名字"]) == .location(title: "只有名字", latitude: nil, longitude: nil))
        #expect(element("TIMLocationElem", ["Desc": "示例大厦"])?.summary == "[位置] 示例大厦")
    }
    @Test func 认不出的类型有兜底不出错() {
        #expect(element("TIMSomethingNew", ["x": 1]) == .unknown("[其他消息]"))
        #expect(PieceParser.parse(.string("x")) == .unknown("[其他消息]"))
        #expect(PieceParser.parse(JSONValue(any: ["MsgType": ["a": 1], "MsgContent": "乱写的"])) == .unknown("[其他消息]"))
        #expect(element("TIMCustomElem", ["Data": ["不是字符串"]]) == .unknown("[自定义消息]"))
        #expect(card(["businessID": "something_new", "type": "x"], desc: " 一种新的消息 ") == .unknown("一种新的消息"))
        #expect(card(["businessID": "something_new"]) == .unknown("[自定义消息]"))
        #expect(card(["businessID": "x", "summary": ["zh": "[]"]]) == .unknown("[]"))
    }
}

@Suite struct 合并转发 {
    private func relay(_ list: [Any], _ more: [String: Any] = [:]) -> [String: Any] { ["MsgType": "TIMRelayElem", "MsgContent": ["Title": "示例记录", "MsgList": list].merging(more) { $1 }] }
    @Test func 里面的消息和发的人() {
        let p = PieceParser.parse(JSONValue(any: relay([["From_Account": "u1", "From_AccountNick": "甲", "MsgTimeStamp": 100, "MsgBody": [text("你好")]] as [String: Any], ["From_Account": "u2", "MsgBody": [text("在"), ["MsgType": "TIMFaceElem"]]] as [String: Any], ["MsgBody": "乱写的"], "不是对象"])))
        guard case let .relay(r) = p else { Issue.record("该是合并转发"); return }
        #expect(r.title == "示例记录" && r.count == 3 && !r.truncated)
        #expect(r.items.map(\.name) == ["甲", "u2", "—"] && r.items[0].time == 100 && r.items[0].sender == "u1")
        #expect(r.items[1].pieces == [.text("在"), .unknown("[表情]")] && r.items[2].pieces.isEmpty)
        #expect(r.preview(2) == ["甲：你好", "u2：在 [表情]"] && p?.summary == "[合并转发] 示例记录")
    }
    @Test func 只带摘要没带原文() {
        guard case let .relay(r) = PieceParser.parse(JSONValue(any: relay([], ["MsgNum": 5, "AbstractList": ["甲: 你好", "", "乙: 在"]]))) else { Issue.record("该是合并转发"); return }
        #expect(r.count == 5 && r.items.isEmpty && r.abstracts == ["甲: 你好", "乙: 在"] && r.preview() == ["甲: 你好", "乙: 在"])
    }
    @Test func 套得太深就不往里解() {
        var inner: [String: Any] = relay([["From_AccountNick": "底", "MsgBody": [text("最里面")]]])
        for _ in 0..<8 { inner = relay([["From_AccountNick": "中", "MsgBody": [inner]]]) }
        var depth = 0, cur = PieceParser.parse(JSONValue(any: inner)), cut = false
        while case let .relay(r) = cur { depth += 1; cut = r.truncated; cur = r.items.first?.pieces.first }
        #expect(depth == PieceParser.relayDepth + 1 && cut, "最多解 \(PieceParser.relayDepth) 层，再往里只留个壳")
    }
}

@Suite struct 系统提示 {
    private func tip(_ d: [String: Any], desc: String = "") -> String? { if case let .tip(s) = card(d, desc: desc) { return s }; return nil }
    @Test func 红包通知() {
        #expect(tip(["type": "red_packet_notice", "notice": "claimed_by", "actor": ["nickname": "甲"]]) == "甲 领取了红包")
        #expect(tip(["type": "red_packet_notice", "notice": "claimed_by_finished", "actor": [:] as [String: Any]]) == "有人 领取了红包，红包已被领完")
        #expect(tip(["type": "red_packet_notice", "notice": "finished"]) == "红包已被领完")
        #expect(tip(["type": "red_packet_notice", "notice": "refunded", "refund_amount": "0.5", "symbol": "BNB"]) == "红包已过期，退回 0.5 BNB")
        #expect(tip(["type": "red_packet_notice", "notice": "refunded"]) == "红包已过期，已退回")
        #expect(tip(["type": "red_packet_notice", "notice": "new_kind"], desc: "Your red packet…") == "Your red packet…")
        #expect(tip(["type": "red_packet_notice"]) == "[红包通知]")
    }
    @Test func 禁言和移出() {
        #expect(tip(["type": "group_governance_tip", "action": "mute", "nickname": "乙", "duration": "10m"]) == "乙 已被禁言 10 分钟")
        #expect(tip(["type": "group_governance_tip", "action": "mute", "nickname": "乙", "duration": "7D", "reason": "刷屏"]) == "乙 已被禁言 7 天，原因：刷屏")
        #expect(tip(["type": "group_governance_tip", "action": "mute", "nickname": "乙", "duration": "永久"]) == "乙 已被禁言，时长 永久")
        #expect(tip(["type": "group_governance_tip", "action": "mute"]) == "有人 被禁言了")
        #expect(tip(["type": "group_governance_tip", "action": "unmute", "nickname": "乙"]) == "乙 已被解除禁言")
        #expect(tip(["type": "group_governance_tip", "action": "remove", "nickname": ["zh": "乙"], "reason": ["en": "spam"]]) == "乙 已被移出群，原因：spam")
        #expect(tip(["type": "group_governance_tip", "action": "x"]) == "[群管理提示]")
    }
    @Test func 发言限制和建群() {
        #expect(tip(["type": "group_send_limit_tip", "action": "limit_on", "kind": "link"]) == "本群已限制群成员发送链接")
        #expect(tip(["type": "group_send_limit_tip", "action": "limit_off", "kind": "new_kind"]) == "本群已允许群成员发送new_kind")
        #expect(tip(["type": "group_send_limit_tip", "action": "schedule_on", "start": "23:00", "end": "07:00", "utc_offset_minutes": 480]) == "本群已设置定时全员禁言，每天 23:00 至 07:00（UTC+8）")
        #expect(tip(["type": "group_send_limit_tip", "action": "schedule_on", "start": "23:00", "end": "07:00", "utc_offset_minutes": -210]) == "本群已设置定时全员禁言，每天 23:00 至 07:00（UTC-3:30）")
        #expect(tip(["type": "group_send_limit_tip", "action": "schedule_off"]) == "本群已关闭定时全员禁言")
        #expect(tip(["type": "group_send_limit_tip", "action": "limit_on"], desc: "原话") == "原话")
        #expect(tip(["businessID": "group_create", "opUser": "丙"]) == "丙 创建了群" && tip(["businessID": "group_create"]) == "群已创建")
        #expect(card(["businessID": "user_typing_status", "typingStatus": 1]) == nil, "正在输入不画")
    }
}

@Suite struct 卡片 {
    @Test func 代币() {
        let p = card(["businessID": "ave_card_v2", "type": "token", "data": ["token": ["chain": "bsc", "token": "0x00000000000000000000000000000000000000d3", "symbol": "DEMO", "logo": "https://a/l.png"], "price": "0.00051234", "priceChange24h": "12.5", "marketCap": "512340", "riskLevel": "normal"]])
        guard case let .token(c) = p else { Issue.record("该是代币卡"); return }
        #expect(!c.stock && c.name == "DEMO" && c.chain == "BSC" && c.address == "0x00000000000000000000000000000000000000d3" && c.logo == "https://a/l.png")
        #expect(c.price == "$0.0005123" && c.change == 12.5 && c.changeText == "+12.50%" && c.marketCap == "51.2 万" && c.risk == "风险正常" && c.riskTone == .good)
        #expect(p?.summary == "[代币] DEMO")
    }
    @Test func 股票和风险等级() {
        guard case let .token(c) = card(["businessID": "ave_card_v2", "type": "stock", "data": ["stock": ["ticker": "DEMO.US", "market": "NASDAQ"], "price": 1234.456, "change24h": "-2.3%", "mcap": 1_350_000_000, "riskLevel": "HIGH"]]) else { Issue.record("该是股票卡"); return }
        #expect(c.stock && c.name == "DEMO.US" && c.chain == "NASDAQ" && c.price == "$1,234.46" && c.change == -2.3 && c.changeText == "-2.30%" && c.marketCap == "13.5 亿" && c.risk == "高风险" && c.riskTone == .crit)
        guard case let .token(odd) = card(["businessID": "ave_card_v2", "type": "token", "data": ["symbol": "X", "riskLevel": "weird", "priceChange24h": "-0.004"]]) else { Issue.record("该是代币卡"); return }
        #expect(odd.risk == "风险等级 weird" && odd.riskTone == .plain && odd.change == 0 && odd.changeText == "0.00%" && odd.price.isEmpty)
        guard case let .token(tagged) = card(["businessID": "ave_card_v2", "type": "token", "data": ["symbol": "X", "riskTag": ["zh": "貔貅"], "riskLevel": "high"]]) else { Issue.record("该是代币卡"); return }
        #expect(tagged.risk == "貔貅" && tagged.riskTone == .crit)
        #expect(card(["businessID": "ave_card_v2", "type": "token", "summary": ["zh": "[代币] 只有摘要"], "data": [:] as [String: Any]]) == .card(kind: "代币", title: "只有摘要", detail: ""), "名字和价格都没有就退回摘要")
    }
    @Test func 红包() {
        guard case let .redPacket(c) = card(["type": "red_packet", "greeting": "示例红包", "symbol": "BNB", "chain": "bsc", "kind": "lucky", "expires_at": 1_800_000_000]) else { Issue.record("该是红包"); return }
        #expect(c.greeting == "示例红包" && c.symbol == "BNB" && c.chain == "BSC" && c.kind == "拼手气红包" && c.expiresAt == 1_800_000_000)
        guard case let .redPacket(bare) = card(["type": "red_packet", "kind": "toString"]) else { Issue.record("该是红包"); return }
        #expect(bare.kind == "红包" && Piece.redPacket(bare).summary == "[红包]")
    }
    @Test func 直播和语聊房() {
        guard case let .live(c) = card(["businessID": "ave_card_v2", "type": "live", "data": ["title": ["zh": "示例直播"], "host": ["nickname": "主播", "avatar": "https://a/h.png"], "status": "scheduled", "startAt": 1_800_000_000_000, "hasPassword": "true", "holdToken": ["minAmount": 100, "symbol": "DEMO"]]]) else { Issue.record("该是直播卡"); return }
        #expect(c.title == "示例直播" && c.host == "主播" && c.hostAvatar == "https://a/h.png" && c.status == "scheduled" && c.startAt == 1_800_000_000_000 && c.hasPassword && c.hold == "≥ 100 DEMO" && !c.voice)
        guard case let .live(v) = card(["businessID": "ave_card_v2", "type": "live", "data": ["title": "聊聊", "roomNo": "voice_12", "hasPassword": "false"]]) else { Issue.record("该是直播卡"); return }
        #expect(v.voice && !v.hasPassword && v.hold.isEmpty && Piece.live(v).summary == "[语聊房] 聊聊")
    }
    @Test func 社群名片() {
        guard case let .group(c) = card(["businessID": "ave_card_v2", "type": "group", "data": ["groupName": "示例社群", "official": true, "intro": "简介", "memberCount": "1234", "joinType": "hold", "holdToken": ["minAmount": "10", "symbol": "DEMO"]]]) else { Issue.record("该是社群名片"); return }
        #expect(c.name == "示例社群" && c.official && c.intro == "简介" && c.members == 1234 && c.join == "持币入群 ≥ 10 DEMO")
        guard case let .group(f) = card(["businessID": "ave_card_v2", "type": "group", "data": ["name": "二群", "joinType": "hold", "members": ["x": 1]]]) else { Issue.record("该是社群名片"); return }
        #expect(f.join == "持币入群" && f.members == nil && !f.official)
        #expect(card(["businessID": "ave_card_v2", "type": "group", "data": ["intro": "没有名字"]], desc: "[社群名片]") == .card(kind: "社群名片", title: "", detail: ""), "没有名字画不出名片，退回摘要")
    }
    @Test func DApp只认网页地址() {
        guard case let .dapp(c) = card(["businessID": "ave_community_card_v2", "type": "dapp", "data": ["name": "Demo Swap", "domain": "swap.example.com", "url": "https://swap.example.com/x", "category": ["text": ["zh": "交易"]], "chains": ["bsc", "solana", "newchain"], "intro": "简介"]]) else { Issue.record("该是 DApp 卡"); return }
        #expect(c.name == "Demo Swap" && c.domain == "swap.example.com" && c.url == "https://swap.example.com/x" && c.category == "交易" && c.chains == ["BSC", "Solana", "newchain"] && c.intro == "简介")
        for bad in ["javascript:alert(1)", "ave://open", "data:text/html,x", "https:// a.com", "http://", "file:///etc/passwd"] {
            guard case let .dapp(d) = card(["businessID": "ave_card", "cardType": "dapp", "data": ["title": "旧格式", "link": bad]]) else { Issue.record("该是 DApp 卡"); return }
            #expect(d.url.isEmpty && d.name == "旧格式", "\(bad)")
        }
    }
    @Test func 模板卡片() {
        let d: [String: Any] = ["businessID": "ave_card_v2", "type": "template", "summary": ["zh": "[信号] DEMO"], "data": [
            "content": ["badge": ["text": ["zh": "买入信号"], "color": "green"], "title": ["zh": "放量突破"], "body": "第一行\n第二行", "list": ["rows": [["价格", "$1"], ["label": "成交", "value": ["zh": "51 万"]], ["", ""]]], "tags": [["text": "BSC"], "示例", ["zh": "中文"], ["text": ""]]],
            "banner": ["image": "https://a/b.png", "width": 600, "height": 300], "buttons": [["text": ["zh": "去交易"], "action": "ave://trade"], ["text": "看说明", "action": "https://example.com/x"], ["action": "https://example.com/y"]], "expiresAt": 1000]]
        guard case let .template(c) = card(d) else { Issue.record("该是模板卡"); return }
        #expect(c.title == "放量突破" && c.body == "第一行\n第二行" && c.summary == "[信号] DEMO" && Piece.template(c).summary == "[信号] DEMO")
        #expect(c.badges == [.init(text: "买入信号", tone: .good)] && c.tags == ["BSC", "示例", "中文"])
        #expect(c.rows == [.init(label: "价格", value: "$1"), .init(label: "成交", value: "51 万")])
        #expect(c.banner == "https://a/b.png" && c.bannerWidth == 600 && c.bannerHeight == 300 && c.expiresAt == 1000)
        #expect(c.buttons == [.init(text: "去交易", url: ""), .init(text: "看说明", url: "https://example.com/x")], "App 里的跳转不做成链接，没有字的按钮不要")
        #expect(card(["businessID": "ave_card_v2", "type": "template", "data": ["content": ["tags": ["x"]]]], desc: "[卡片]") == .card(kind: "卡片", title: "", detail: ""), "标题和正文都没有就退回摘要")
    }
    @Test func 表情包() {
        #expect(card(["businessID": "ave_sticker", "data": ["url": "https://a/s.png", "width": 240, "height": "240"]]) == .sticker(url: "https://a/s.png", width: 240, height: 240))
        #expect(card(["businessID": "ave_sticker", "url": "https://a/top.png"]) == .sticker(url: "https://a/top.png", width: 0, height: 0))
        #expect(card(["businessID": "ave_sticker"])?.summary == "[表情包]")
        // 用户自己添加的表情没有 businessID
        #expect(card(["version": 1, "type": "sticker", "sticker_id": "x", "url": "https://a/v1/x.webp", "width": 640, "height": 601, "is_gif": false]) == .sticker(url: "https://a/v1/x.webp", width: 640, height: 601))
    }
}

@Suite struct 数字写法 {
    @Test func 价格() {
        #expect(PieceFormat.price(0.00051234) == "$0.0005123" && PieceFormat.price(0.5) == "$0.5" && PieceFormat.price(1) == "$1" && PieceFormat.price(12.345678) == "$12.3457")
        #expect(PieceFormat.price(1234567.891) == "$1,234,567.89" && PieceFormat.price(0) == "$0" && PieceFormat.price(-2.5) == "$-2.5")
        #expect(PieceFormat.price(nil) == "" && PieceFormat.price(.infinity) == "" && PieceFormat.price(.nan) == "")
    }
    @Test func 大数进位到下一档就升一档() {
        #expect(PieceFormat.big(512_340) == "51.2 万" && PieceFormat.big(1_350_000_000) == "13.5 亿" && PieceFormat.big(9999) == "9999" && PieceFormat.big(12.345) == "12.3")
        #expect(PieceFormat.big(99_995_000) == "1 亿" && PieceFormat.big(10_000) == "1 万" && PieceFormat.big(0) == "0" && PieceFormat.big(nil) == "")
    }
    @Test func 涨跌大小时长() {
        #expect(PieceFormat.change("12.5") == 12.5 && PieceFormat.change("-3.456%") == -3.46 && PieceFormat.change("abc") == nil && PieceFormat.change("") == nil)
        #expect(PieceFormat.changeText(12.5) == "+12.50%" && PieceFormat.changeText(-3.46) == "-3.46%" && PieceFormat.changeText(0) == "0.00%")
        #expect(PieceFormat.size(900) == "900 B" && PieceFormat.size(482_113) == "471 KB" && PieceFormat.size(3_500_000) == "3.3 MB" && PieceFormat.size(52_428_800) == "50 MB")
        #expect(PieceFormat.clock(7) == "0:07" && PieceFormat.clock(125) == "2:05" && PieceFormat.clock(-1) == "0:00")
    }
}

@Suite struct 刷屏折叠 {
    var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Shanghai")!; return c }
    private let spam = "加我领取空投福利，名额有限先到先得", b = 1_797_000_000
    private func rows(_ ms: [ChatMessage], unread: (Int, Int)? = nil) -> [Row] { Timeline(calendar: cal, now: Date(timeIntervalSince1970: 1_797_000_900)).rows(ms, me: "me", unread: unread) }

    @Test func 三条以上只画第一条后面收成一行() {
        let r = rows([message(1, "a", "早", at: b), message(2, "b", spam, at: b + 1), message(3, "c", spam, at: b + 2), message(4, "d", " \(spam)\n", at: b + 3), message(5, "b", spam, at: b + 4), message(6, "a", "好", at: b + 5)])
        #expect(r.map(\.id) == ["d20261211", "m1", "m2", "f3", "m6"])
        guard case let .folded(seq, folded, _) = r[3] else { Issue.record("该是折叠行"); return }
        #expect(seq == 3 && folded.map(\.seq) == [3, 4, 5])
    }
    @Test func 两条不折太短的不折带引用的不折() {
        #expect(rows([message(1, "a", spam, at: b), message(2, "b", spam, at: b + 1)]).map(\.id) == ["d20261211", "m1", "m2"])
        #expect(rows((1...5).map { message($0, "a", "收到收到收到", at: b + $0) }).count == 6, "不到 \(Timeline.foldLength) 个字")
        #expect(rows([message(1, "a", spam, at: b), message(2, "b", spam, at: b + 1, quote: true), message(3, "c", spam, at: b + 2)]).map(\.id) == ["d20261211", "m1", "m2", "m3"])
        #expect(Timeline.foldKey(message(1, "a", spam, at: b)) == spam && Timeline.foldKey(message(1, "a", nil, at: b)) == nil)
    }
    @Test func 中间隔了别的就断开() {
        let other = rows([message(1, "a", spam, at: b), message(2, "b", spam, at: b + 1), message(3, "c", "别的话", at: b + 2), message(4, "d", spam, at: b + 3), message(5, "e", spam, at: b + 4)])
        #expect(other.map(\.id) == ["d20261211", "m1", "m2", "m3", "m4", "m5"])
        let recalled = rows([message(1, "a", spam, at: b), message(2, "b", spam, at: b + 1), message(3, "c", nil, at: b + 2), message(4, "d", spam, at: b + 3)])
        #expect(recalled.map(\.id) == ["d20261211", "m1", "m2", "t3", "m4"])
        // 换了一天、遇到「以下是新消息」都重新数
        let day = rows([message(1, "a", spam, at: b), message(2, "b", spam, at: b + 1), message(3, "c", spam, at: b + 86400), message(4, "d", spam, at: b + 86401)])
        #expect(day.map(\.id) == ["d20261211", "m1", "m2", "d20261212", "m3", "m4"])
        let line = rows((1...6).map { message($0, "u\($0)", spam, at: b + $0) }, unread: (3, 6))
        #expect(line.map(\.id) == ["d20261211", "m1", "f2", "unread", "m4", "f5"])
    }
    @Test func 折叠以后行编号不重复下一条另起一组() {
        let r = rows([message(1, "a", spam, at: b), message(2, "a", spam, at: b + 1), message(3, "a", spam, at: b + 2), message(4, "a", "接着说", at: b + 3)])
        #expect(Set(r.map(\.id)).count == r.count)
        guard case let .message(_, _, joined, _) = r[3] else { Issue.record("该是消息"); return }
        #expect(!joined, "中间隔着折叠行，不和上面连成一组")
    }
    @Test func 一组的最后一条才带尾巴() {
        let out = Outgoing(id: "x", text: "发出去的", quote: nil, state: .sending, at: Date(timeIntervalSince1970: TimeInterval(b + 200)), after: 6)
        let ms = [message(1, "a", "一", at: b), message(2, "a", "二", at: b + 10), message(3, "b", "三", at: b + 20), message(4, "b", nil, at: b + 30), message(5, "me", "四", at: b + 40), message(6, "me", "五", at: b + 50)]
        let r = Timeline(calendar: cal, now: Date(timeIntervalSince1970: 1_797_000_900)).rows(ms, outgoing: [out], me: "me")
        #expect(Timeline.groupEnds(r) == ["m2", "m3", "ox"], "m1、m5、m6 后面都还接着同一个人的")
        #expect(Timeline.groupEnds([]) == [] && Timeline.groupEnds(rows([message(1, "a", "一", at: b)])) == ["m1"])
    }
}
