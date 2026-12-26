import Foundation

/// 腾讯 IM 的消息元素 → Piece。字段照网页版来。
/// 消息是 App 和群成员写的，哪个字段都可能缺、可能类型不对：认不出的一律有兜底的字，不让整页取不出来。
enum PieceParser {
    /// 合并转发最多往里解几层
    static let relayDepth = 5

    /// 不画的（正在输入）回 nil
    static func parse(_ e: JSONValue) -> Piece? { piece(e, depth: 0) }

    static func piece(_ e: JSONValue, depth: Int) -> Piece? {
        let c = e["MsgContent"]
        switch e["MsgType"].text {
        case "TIMTextElem": return .text(Emoji.replace(c["Text"].text))
        case "TIMImageElem":
            let list = c["ImageInfoArray"].list.filter { !$0["URL"].text.isEmpty }
            func by(_ order: [Int]) -> JSONValue? { order.lazy.compactMap { t in list.first { $0["Type"].int == t } }.first }
            // 网页版列表里用缩略图（3 → 2 → 1）；Mac 是 2 倍屏，先取中图更清楚
            guard let thumb = by([2, 3, 1]), let full = by([1, 2, 3]) else { return .unknown("[图片]") }
            func side(_ k: String) -> Double { let a = full[k].number ?? 0; return a > 0 ? a : max(0, thumb[k].number ?? 0) }
            return .image(thumb: thumb["URL"].text, full: full["URL"].text, width: side("Width"), height: side("Height"), small: { let t = by([3])?["URL"].text ?? ""; return t == thumb["URL"].text ? "" : t }())
        case "TIMVideoFileElem": return .video(cover: c["ThumbUrl"].text, url: c["VideoUrl"].text, width: max(0, c["ThumbWidth"].number ?? 0), height: max(0, c["ThumbHeight"].number ?? 0), seconds: max(0, c["VideoSecond"].int), bytes: max(0, c["VideoSize"].int))
        case "TIMSoundElem": return .voice(url: c["Url"].text, seconds: { let s = c["Second"].number ?? 0; return s.isFinite ? Int(min(max(0, s), 86400).rounded()) : 0 }())
        case "TIMFileElem": return .file(name: c["FileName"].text.trimmed, size: max(0, c["FileSize"].int), url: c["Url"].text)
        case "TIMFaceElem": return .unknown("[表情]")
        case "TIMLocationElem":
            let la = c["Latitude"].number, lo = c["Longitude"].number, ok = la?.isFinite == true && lo?.isFinite == true
            return .location(title: c["Desc"].text.trimmed, latitude: ok ? la : nil, longitude: ok ? lo : nil)
        case "TIMRelayElem": return relay(c, depth)
        case "TIMCustomElem": return custom(c)
        default: return .unknown("[其他消息]")
        }
    }

    private static func relay(_ c: JSONValue, _ depth: Int) -> Piece {
        let list = c["MsgList"].list.filter(\.isObject)
        var r = RelayCard()
        r.title = c["Title"].text.trimmed
        r.count = list.isEmpty ? max(0, c["MsgNum"].int) : list.count
        r.abstracts = c["AbstractList"].list.map(\.text).filter { !$0.isEmpty }
        if depth >= relayDepth { r.truncated = !list.isEmpty; return .relay(r) }
        r.items = list.map { it in
            let name = ["From_AccountNick", "nickname", "sender_nickname", "From_Account"].lazy.map { it[$0].text.trimmed }.first { !$0.isEmpty } ?? "—"
            return RelayCard.Item(sender: it["From_Account"].text, name: name, time: max(0, it["MsgTimeStamp"].int), pieces: it["MsgBody"].list.compactMap { piece($0, depth: depth + 1) })
        }
        return .relay(r)
    }

    // ---- 自定义消息：MsgContent.Data 是一段 JSON ----
    private static func custom(_ c: JSONValue) -> Piece? {
        let desc = c["Desc"].text.trimmed
        guard let d = try? JSONValue(data: Data(c["Data"].text.utf8)), d.isObject else { return .unknown(desc.isEmpty ? "[自定义消息]" : desc) }
        let business = d["businessID"].text
        // ave_card 用 cardType；建群、正在输入、表情包只看 businessID
        let type = business == "ave_card" ? d["cardType"].text : d["type"].text
        if business == "user_typing_status" { return nil }
        if business == "group_create" { let who = d["opUser"].zh.trimmed; return .tip(who.isEmpty ? "群已创建" : "\(who) 创建了群") }
        // App 卡片的内容在 data 里（个别旧格式在 payload 或直接摊在顶层）
        let b = d["data"].isObject ? d["data"] : d["payload"].isObject ? d["payload"] : d
        // 用户自己添加的表情：顶层直接是 type / sticker_id / url / width / height，没有 businessID
        if business == "ave_sticker" || (business.isEmpty && type == "sticker" && !b["url"].text.isEmpty) { let u = b["url"].text.isEmpty ? d["url"].text : b["url"].text; return .sticker(url: u, width: max(0, b["width"].number ?? 0), height: max(0, b["height"].number ?? 0)) }
        if let t = tip(type, d, desc) { return .tip(t) }
        let made: Piece?
        switch type {
        case "red_packet": made = redPacket(d)
        case "token", "stock": made = token(b, stock: type == "stock")
        case "dapp": made = dapp(b)
        case "live": made = live(b)
        case "group": made = group(b)
        case "template": made = template(b, d)
        default: made = nil
        }
        if let made { return made }
        // 画不出来的、认不出来的：它自带的摘要 → Desc → [自定义消息]。「[直播] 标题」这种拆成种类和标题
        let s = d["summary"].zh.trimmed.isEmpty ? desc : d["summary"].zh.trimmed
        if s.hasPrefix("["), let end = s.firstIndex(of: "]"), s.index(after: s.startIndex) < end {
            return .card(kind: String(s[s.index(after: s.startIndex)..<end]), title: s[s.index(after: end)...].trimmed, detail: "")
        }
        return .unknown(s.isEmpty ? "[自定义消息]" : s)
    }

    private static let durationUnit = ["s": "秒", "m": "分钟", "h": "小时", "d": "天", "w": "周"]
    private static let sendKind = ["image": "图片", "sticker": "表情包", "link": "链接", "token": "代币", "dapp": "DApp", "live": "直播", "group_card": "社群名片"]

    /// 系统提示（列表中间一行小字）。不是系统提示回 nil
    private static func tip(_ type: String, _ d: JSONValue, _ desc: String) -> String? {
        func who(_ v: JSONValue) -> String { let s = v.zh.trimmed; return s.isEmpty ? "有人" : s }
        func reason(_ s: String) -> String { let r = d["reason"].zh.trimmed; return r.isEmpty ? s : "\(s)，原因：\(r)" }
        switch type {
        case "red_packet_notice":
            // Desc 是英文、以「你的红包」的口吻写给发红包的人，不直接用
            let actor = who(d["actor"]["nickname"])
            switch d["notice"].text {
            case "claimed_by": return "\(actor) 领取了红包"
            case "claimed_by_finished": return "\(actor) 领取了红包，红包已被领完"
            case "finished": return "红包已被领完"
            case "refunded":
                let amount = d["refund_amount"].text.trimmed, sym = d["symbol"].text.trimmed
                return amount.isEmpty ? "红包已过期，已退回" : "红包已过期，退回 \(amount)\(sym.isEmpty ? "" : " \(sym)")"
            default: return desc.isEmpty ? "[红包通知]" : desc
            }
        case "group_governance_tip":
            let nick = who(d["nickname"])
            switch d["action"].text {
            case "mute":
                // 10m / 1h / 7d → 10 分钟 / 1 小时 / 7 天；认不出的时长原样放在后面
                let dur = d["duration"].text.trimmed
                if let m = dur.wholeMatch(of: #/(\d+)\s*([smhdwSMHDW])/#), let n = Int(m.1), let unit = durationUnit[m.2.lowercased()] { return reason("\(nick) 已被禁言 \(n) \(unit)") }
                return reason(dur.isEmpty ? "\(nick) 被禁言了" : "\(nick) 已被禁言，时长 \(dur)")
            case "unmute": return "\(nick) 已被解除禁言"
            case "remove": return reason("\(nick) 已被移出群")
            default: return desc.isEmpty ? "[群管理提示]" : desc
            }
        case "group_send_limit_tip":
            let raw = d["kind"].text.trimmed, kind = sendKind[raw] ?? raw
            switch d["action"].text {
            case "limit_on" where !kind.isEmpty: return "本群已限制群成员发送\(kind)"
            case "limit_off" where !kind.isEmpty: return "本群已允许群成员发送\(kind)"
            case "schedule_on" where !d["start"].text.trimmed.isEmpty && !d["end"].text.trimmed.isEmpty:
                return "本群已设置定时全员禁言，每天 \(d["start"].text.trimmed) 至 \(d["end"].text.trimmed)\(utc(d["utc_offset_minutes"]).map { "（\($0)）" } ?? "")"
            case "schedule_off": return "本群已关闭定时全员禁言"
            default: return desc.isEmpty ? "[发言限制提示]" : desc
            }
        default: return nil
        }
    }
    /// 480 → UTC+8；330 → UTC+5:30
    private static func utc(_ v: JSONValue) -> String? {
        guard let n = v.number, n == n.rounded(), abs(n) < 1500, !v.text.isEmpty else { return nil }
        let a = Int(abs(n))
        return "UTC\(n < 0 ? "-" : "+")\(a / 60)" + (a % 60 == 0 ? "" : String(format: ":%02d", a % 60))
    }

    // ---- 卡片 ----
    private static let chains = ["bsc": "BSC", "eth": "Ethereum", "solana": "Solana", "base": "Base", "arbitrum": "Arbitrum", "anubis": "Anubis"]
    static func chainName(_ code: String) -> String { chains[code] ?? code }
    private static let riskLevel: [String: (String, Tone)] = ["low": ("低风险", .good), "normal": ("风险正常", .good), "medium": ("中风险", .warn), "middle": ("中风险", .warn), "high": ("高风险", .crit)]
    private static let packetKind = ["lucky": "拼手气红包", "normal": "普通红包", "exclusive": "专属红包"]
    private static let toneOf: [String: Tone] = ["green": .good, "red": .crit, "orange": .warn, "yellow": .warn, "blue": .accent]

    /// 几个候选里第一个有字的（{ zh, en } 先取中文）
    private static func first(_ xs: JSONValue...) -> String { xs.lazy.map { $0.zh.trimmed }.first { !$0.isEmpty } ?? "" }
    /// 只认字符串 / 数字的代码类字段（链、状态）：对象一律当没有
    private static func code(_ xs: JSONValue...) -> String { xs.lazy.map { $0.text.trimmed }.first { !$0.isEmpty } ?? "" }
    private static func or(_ xs: JSONValue...) -> JSONValue { xs.first { !$0.isNull } ?? .null }
    /// 持币门槛：「≥ 数量 币种」，缺哪样不写哪样
    private static func hold(_ v: JSONValue) -> String { let amt = v["minAmount"].text.trimmed; return [amt.isEmpty ? "" : "≥ \(amt)", v["symbol"].zh.trimmed].filter { !$0.isEmpty }.joined(separator: " ") }
    /// 只认 http / https（javascript:、data:、App 里的跳转一律不做成链接）
    static func href(_ v: JSONValue) -> String {
        let s = v.text.trimmed
        guard s.wholeMatch(of: #/(?i)https?://[^\s/?\#<>"][^\s<>"]*/#) != nil else { return "" }
        return s
    }

    /// 代币 / 股票：名字、链、价格、24 小时涨跌、市值、风险。名字和价格都没有就画不出来
    private static func token(_ b: JSONValue, stock: Bool) -> Piece? {
        let t = b["token"].isObject ? b["token"] : b["stock"].isObject ? b["stock"] : b
        var c = TokenCard()
        c.stock = stock
        c.name = first(t["symbol"], t["ticker"], t["name"], b["symbol"], b["ticker"], b["name"])
        c.price = PieceFormat.price(or(b["price"], t["price"]).number)
        guard !c.name.isEmpty || !c.price.isEmpty else { return nil }
        let chain = code(t["chain"], t["market"], b["chain"], b["market"])
        c.chain = stock ? chain : chainName(chain)
        // 合约：代币卡里 token.token 是地址（和 token 这个对象同名）
        c.address = code(t["token"], t["address"], t["contract"], b["address"])
        c.logo = code(t["logo"], b["logo"])
        c.change = PieceFormat.change(or(b["priceChange24h"], b["change24h"], b["priceChange"], t["priceChange24h"]).text)
        c.marketCap = PieceFormat.big(or(b["marketCap"], b["mcap"], t["marketCap"]).number)
        let level = b["riskLevel"].text.trimmed, known = riskLevel[level.lowercased()], tag = b["riskTag"].zh.trimmed
        // 认不出的风险等级原样写在「风险等级」后面
        if !tag.isEmpty { c.risk = tag; c.riskTone = known?.1 ?? .plain } else if let known { c.risk = known.0; c.riskTone = known.1 } else if !level.isEmpty { c.risk = "风险等级 \(level)" }
        return .token(c)
    }

    private static func redPacket(_ d: JSONValue) -> Piece {
        var c = RedPacketCard()
        c.greeting = first(d["greeting"]); c.symbol = first(d["symbol"]); c.chain = chainName(d["chain"].text.trimmed)
        c.kind = packetKind[d["kind"].text] ?? "红包"; c.expiresAt = max(0, d["expires_at"].int)
        return .redPacket(c)
    }

    private static func dapp(_ b: JSONValue) -> Piece? {
        var c = DappCard()
        c.name = first(b["name"], b["title"], b["domain"])
        guard !c.name.isEmpty else { return nil }
        c.domain = b["domain"].text.trimmed; c.url = href(or(b["url"], b["link"])); c.logo = code(b["logo"], b["icon"])
        c.intro = first(b["intro"], b["desc"], b["description"])
        c.category = (b["category"].isObject && !b["category"]["text"].isNull ? b["category"]["text"] : b["category"]).zh.trimmed
        c.chains = b["chains"].list.map { chainName($0.text.trimmed) }.filter { !$0.isEmpty }
        return .dapp(c)
    }

    /// 直播 / 语聊房。标题、主播、状态一样都没有的，退回它自带的摘要
    private static func live(_ b: JSONValue) -> Piece? {
        var c = LiveCard()
        c.title = first(b["title"]); c.host = first(b["host"]["nickname"]); c.hostAvatar = b["host"]["avatar"].text
        c.status = b["status"].text.trimmed
        guard !c.title.isEmpty || !c.host.isEmpty || !c.status.isEmpty else { return nil }
        let room = code(b["roomNo"], b["liveId"])
        c.voice = b["kind"].text == "voice" || room.hasPrefix("voice_")
        c.startAt = max(0, b["startAt"].number ?? 0); c.hasPassword = b["hasPassword"].bool; c.hold = hold(b["holdToken"])
        return .live(c)
    }

    private static func group(_ b: JSONValue) -> Piece? {
        var c = GroupCard()
        c.name = first(b["name"], b["groupName"])
        guard !c.name.isEmpty else { return nil }
        c.avatar = code(b["avatar"], b["logo"]); c.intro = b["intro"].zh.trimmed; c.official = b["official"].bool
        let count = or(b["memberCount"], b["members"])
        if let n = count.number, n.isFinite, n >= 0, !count.text.isEmpty { c.members = Int(min(n, 1e12)) }
        let h = hold(b["holdToken"])
        switch b["joinType"].text {
        case "hold": c.join = h.isEmpty ? "持币入群" : "持币入群 \(h)"
        case "free": c.join = "所有人可加入"
        case "approval": c.join = "入群要审批"
        default: break
        }
        return .group(c)
    }

    /// 模板卡片（交易信号等）：徽标、标题、正文、明细行、标签、横幅图、按钮
    private static func template(_ b: JSONValue, _ d: JSONValue) -> Piece? {
        let ct = b["content"].isObject ? b["content"] : b
        var c = TemplateCard()
        c.title = ct["title"].zh.trimmed; c.body = ct["body"].zh.trimmed
        guard !c.title.isEmpty || !c.body.isEmpty else { return nil }
        c.summary = d["summary"].zh.trimmed
        func arr(_ v: JSONValue) -> [JSONValue] { if case .array = v { return v.list }; return v.isNull ? [] : [v] }
        // 标签的几种写法：{ text: { zh, en } }、{ text: "BSC" }、{ zh, en }、"BSC"
        func label(_ v: JSONValue) -> String { (v.isObject && v["zh"].isNull && v["en"].isNull ? v["text"] : v).zh.trimmed }
        c.badges = arr(ct["badge"]).compactMap { let t = label($0); return t.isEmpty ? nil : .init(text: t, tone: toneOf[$0["color"].text] ?? .accent) }
        c.tags = arr(ct["tags"]).map(label).filter { !$0.isEmpty }
        c.rows = arr(ct["list"]["rows"]).map { r -> TemplateCard.Line in
            if case .array = r { return .init(label: r.list.first?.zh.trimmed ?? "", value: r.list.dropFirst().first?.zh.trimmed ?? "") }
            return .init(label: r["label"].zh.trimmed, value: r["value"].zh.trimmed)
        }.filter { !$0.label.isEmpty || !$0.value.isEmpty }
        let pics = [b["banner"]["image"], b["banner"]["url"], b["banner"], ct["banner"], ct["image"], b["image"], b["image"]["url"]]
        c.banner = pics.lazy.map { href($0) }.first { !$0.isEmpty } ?? ""
        c.bannerWidth = max(0, b["banner"]["width"].number ?? 0); c.bannerHeight = max(0, b["banner"]["height"].number ?? 0)
        c.buttons = arr(b["buttons"]).compactMap { let t = label($0); return t.isEmpty ? nil : .init(text: t, url: href($0["action"])) }
        c.expiresAt = max(0, b["expiresAt"].number ?? 0)
        return .template(c)
    }
}

private extension StringProtocol {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// App 的表情在消息里是 [TUIEmoji_Like] 这样的代码（腾讯 TUIKit 自带的那一套，62 个键名）。换成意思最接近的系统表情符号；
/// 不在表里的键名原样留着（不吞掉、不乱配）。和网页版 CHAT_EMOJI 同一张表
enum Emoji {
    static let table: [String: String] = [
        "Expect": "\u{1F97A}", "Blink": "\u{1F609}", "Guffaw": "\u{1F606}", "KindSmile": "\u{1F60A}", "Haha": "\u{1F604}", "Cheerful": "\u{1F603}", "Smile": "\u{1F642}", "Sorrow": "\u{1F614}",
        "Speechless": "\u{1F611}", "Amazed": "\u{1F632}", "Complacent": "\u{1F60F}", "Lustful": "\u{1F60D}", "Stareyes": "\u{1F929}", "Giggle": "\u{1F92D}", "Daemon": "\u{1F608}", "Rage": "\u{1F621}",
        "Yawn": "\u{1F971}", "TearsLaugh": "\u{1F602}", "Silly": "\u{1F92A}", "Wail": "\u{1F62D}", "Kiss": "\u{1F618}", "Trapped": "\u{1F634}", "Fear": "\u{1F631}", "BareTeeth": "\u{1F601}",
        "FlareUp": "\u{1F92C}", "Tact": "\u{1F60E}", "Shit": "\u{1F4A9}", "ShutUp": "\u{1F910}", "Sigh": "\u{1F61E}", "Hehe": "\u{1F643}", "Silent": "\u{1F92B}", "Skull": "\u{1F480}",
        "Mask": "\u{1F637}", "Beer": "\u{1F37A}", "Cake": "\u{1F382}", "RedPacket": "\u{1F9E7}", "Bombs": "\u{1F4A3}", "Ai": "\u{1F916}", "Celebrate": "\u{1F389}", "Bless": "\u{798F}",
        "Flower": "\u{1F339}", "Watermelon": "\u{1F349}", "Cow": "\u{1F42E}", "Fool": "\u{1F629}", "Surprised": "\u{1F62E}", "Askance": "\u{1F644}", "Monster": "\u{1F47E}", "Pig": "\u{1F437}",
        "Coffee": "\u{2615}", "Ok": "\u{1F44C}", "Heart": "\u{2764}\u{FE0F}", "Sun": "\u{2600}\u{FE0F}", "Moon": "\u{1F319}", "Star": "\u{2B50}", "Rich": "\u{1F911}", "Fortune": "\u{1F4B0}",
        "857": "\u{1F483}", "666": "\u{1F919}", "Prohibit": "\u{1F6AB}", "Convinced": "\u{1F647}", "Knife": "\u{1F52A}", "Like": "\u{1F44D}",
    ]
    static func replace(_ s: String) -> String {
        guard s.contains("[TUIEmoji_") else { return s }
        return s.replacing(#/\[TUIEmoji_([A-Za-z0-9]{1,24})\]/#) { m in table[String(m.1)] ?? String(m.0) }
    }
}
