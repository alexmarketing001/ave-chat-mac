import Foundation

/// 演示数据用的随机数：固定种子，每次生成的都一样（不用系统随机数，测试和截图才稳）
struct DemoRNG {
    var state: UInt64
    init(_ seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }
    init(_ text: String) { self.init(DemoRNG.hash(text)) }
    /// 字符串 → 固定的数（String.hashValue 每次启动都不一样，不能用）
    static func hash(_ s: String) -> UInt64 { s.utf8.reduce(UInt64(0xcbf2_9ce4_8422_2325)) { ($0 ^ UInt64($1)) &* 0x0000_0100_0000_01B3 } }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func int(_ r: ClosedRange<Int>) -> Int { r.lowerBound + Int(next() % UInt64(r.count)) }
    mutating func double(_ r: ClosedRange<Double>) -> Double { r.lowerBound + Double(next() >> 11) / Double(1 << 53) * (r.upperBound - r.lowerBound) }
    mutating func pick<T>(_ a: [T]) -> T { a[Int(next() % UInt64(a.count))] }
    /// 从里面不重复地挑 n 个
    mutating func sample<T>(_ a: [T], _ n: Int) -> [T] {
        var pool = a, out: [T] = []
        while out.count < n, !pool.isEmpty { out.append(pool.remove(at: Int(next() % UInt64(pool.count)))) }
        return out
    }
}

/// 演示数据里的人。全是编的。
/// 编号（who）：0 = 我，1…N = 下面这张表，-1 = 系统（红包通知、禁言提示是它发的），1000 以上 = 凑人数的群成员
enum DemoCast {
    struct Person { let id: String, nick: String, key: String, face: Bool }
    static let me = 0, system = -1, fillerBase = 1000
    private static func p(_ n: Int, _ nick: String, key: String? = nil, face: Bool = true) -> Person { Person(id: "demo-\(2000 + n)", nick: nick, key: key ?? nick, face: face) }
    static let people: [Person] = [
        p(1, "林小满"), p(2, "阿凯Kai", face: false), p(3, "Mia酱"), p(4, "老周"), p(5, "Leo.sol"), p(6, "陈一一"),
        p(7, "Dora\u{1F319}", key: "Dora"), p(8, "Luna月"), p(9, "小周不加班"), p(10, "Nova"), p(11, "老王说链"), p(12, "Zed"),
        p(13, "橘子汽水"), p(14, "W_w", face: false), p(15, "山竹"), p(16, "栗子不是板栗"), p(17, "0xMango"), p(18, "夜航船"),
        p(19, "Kiki"), p(20, "大熊"), p(21, "Sunny\u{2600}\u{FE0F}", key: "Sunny"), p(22, "阿布", face: false), p(23, "墨墨"), p(24, "Rin"),
        p(25, "·七七·", key: "七七"), p(26, "Old Tom", key: "Tom"), p(27, "饭团"), p(28, "Yuki_雪"), p(29, "柚子茶"), p(30, "Ben.K"),
        // 只在「新人问答」里刷广告、然后被移出群的那个
        p(31, "空投快讯8866", key: "广告号", face: false),
    ]
    static let byKey: [String: Int] = Dictionary(uniqueKeysWithValues: people.enumerated().map { ($1.key, $0 + 1) }).merging(["我": me, "系统": system]) { a, _ in a }
    static let byID: [String: Int] = Dictionary(uniqueKeysWithValues: people.enumerated().map { ($1.id, $0 + 1) }).merging([DemoBackend.me: me]) { a, _ in a }

    /// 账号 → 编号，凑人数的成员也认
    static func who(_ id: String) -> Int? { byID[id] ?? (id.hasPrefix("demo-3") ? Int(id.dropFirst(6)).map { fillerBase + $0 } : nil) }
    static func id(_ who: Int) -> String {
        switch who {
        case me: return DemoBackend.me
        case system: return "administrator"
        case 1...people.count: return people[who - 1].id
        default: return fillerID(who - fillerBase)
        }
    }
    static func nick(_ who: Int) -> String {
        switch who {
        case me: return DemoBackend.myName
        case system: return ""
        case 1...people.count: return people[who - 1].nick
        default: return fillerNick(who - fillerBase)
        }
    }
    /// 头像地址。名字的第一个字写在地址里（u + 十六进制码位），画头像的地方不用再查这张表
    static func avatar(_ who: Int) -> String {
        switch who {
        case me: return face(DemoBackend.me, DemoBackend.myName)
        case system: return ""
        case 1...people.count: let x = people[who - 1]; return x.face ? face(x.id, x.nick) : ""
        default: let n = who - fillerBase; return n % 5 < 3 ? face(fillerID(n), fillerNick(n)) : ""
        }
    }
    static func initial(_ name: String) -> String { String(format: "u%04x", (name.unicodeScalars.first { CharacterSet.alphanumerics.contains($0) } ?? "?").value) }
    static func face(_ id: String, _ name: String) -> String { "\(DemoMsg.media)/face-\(id)-\(initial(name))_\(pixels(id)).png" }
    /// 头像多大。一个人、一个群给大图：资料页往下拉展开头像，图要够大才行，都是小图就试不出来
    static func pixels(_ id: String) -> String { id == people[0].id || id.hasSuffix("H8") ? "640x640" : "96x96" }

    // ---- 凑人数的群成员：名字按序号现拼，几千人也不用存 ----
    private static let stems = ["晚风", "北岛", "南山", "木木", "可乐", "西瓜", "小鹿", "星河", "阿树", "团子", "十一", "初九", "半夏", "青柠", "海盐", "薄荷", "松果", "云朵", "板凳", "年糕",
                                "Momo", "Coco", "Vivi", "Nico", "Aki", "Milo", "Lulu", "Finn", "Ivy", "Otis", "luck", "moon", "pixel", "byte", "alpha", "delta", "hodl", "wave",
                                "一只鱼", "不吃香菜", "早睡早起", "今天也加油", "慢慢来", "数星星", "追风", "打工人", "小透明", "路过"]
    private static let tails = ["", "_", "啊", "7", "99", ".eth", "酱", "同学", "x", "呀", "_bsc", "丶"]
    static func fillerID(_ n: Int) -> String { String(format: "demo-3%04d", n) }
    static func fillerNick(_ n: Int) -> String {
        let round = n / stems.count
        return stems[n % stems.count] + tails[round % tails.count] + (round >= tails.count ? "\(round / tails.count)" : "")
    }
}

/// 各种消息体（腾讯 IM 的格式，字段照网页版那一套）
enum DemoMsg {
    typealias J = [String: Any]
    static let mediaHost = "demo.rich.my-imcloud.com"
    static let media = "https://\(mediaHost)/fake"

    static func text(_ s: String) -> J { ["MsgType": "TIMTextElem", "MsgContent": ["Text": s]] }
    /// 自定义消息：data 是已经写好的 JSON 字符串（卡片、红包、群提示）
    static func custom(_ data: String, _ desc: String = "") -> J { ["MsgType": "TIMCustomElem", "MsgContent": ["Ext": "", "Data": data, "Desc": desc, "Sound": ""]] }
    /// 图片：原图、中图（一半）、缩略图（四分之一）三个地址，宽高写在地址里，取的时候现画
    static func image(_ name: String, _ w: Int, _ h: Int) -> J {
        func one(_ t: Int, _ k: Int) -> J { let a = max(1, w / k), b = max(1, h / k); return ["URL": "\(media)/\(name)_\(a)x\(b).png", "Size": t == 1 ? a * b / 6 : 0, "Type": t, "Width": a, "Height": b] }
        return ["MsgType": "TIMImageElem", "MsgContent": ["UUID": "\(name).png", "ImageFormat": 3, "ImageInfoArray": [one(1, 1), one(2, 2), one(3, 4)]]]
    }
    /// 视频：封面是同名的图，视频地址里带着时长，第一次取的时候现做
    static func video(_ name: String, _ w: Int, _ h: Int, seconds: Int) -> J {
        ["MsgType": "TIMVideoFileElem", "MsgContent": ["ThumbUrl": "\(media)/\(name)_\(w)x\(h).png", "VideoUrl": "\(media)/\(name)_\(w)x\(h)_\(seconds)s.mp4", "ThumbSize": 48_000, "ThumbUUID": "\(name).png", "VideoSize": seconds * 150_000,
                                                      "VideoUUID": "\(name).mp4", "ThumbWidth": w, "ThumbFormat": "", "ThumbHeight": h, "VideoFormat": "mp4", "VideoSecond": seconds, "ThumbDownloadFlag": 2, "VideoDownloadFlag": 2]]
    }
    /// 语音：地址里带着时长，取的时候现生成一段这么长的声音
    static func sound(_ name: String, seconds: Int) -> J {
        ["MsgType": "TIMSoundElem", "MsgContent": ["Url": "\(media)/\(name)_\(seconds)s.wav", "UUID": "\(name).wav", "Size": 44 + seconds * DemoMedia.sampleRate * 2, "Second": seconds, "Download_Flag": 2]]
    }
    /// file：地址里的文件名（只用英文数字），name：显示出来的名字
    static func file(_ file: String, name: String, size: Int) -> J { ["MsgType": "TIMFileElem", "MsgContent": ["Url": "\(media)/files/\(file)", "UUID": file, "FileSize": size, "FileName": name, "Download_Flag": 2]] }
    static func location(_ desc: String, _ lat: Double, _ lon: Double) -> J { ["MsgType": "TIMLocationElem", "MsgContent": ["Desc": desc, "Latitude": lat, "Longitude": lon]] }
    static let face: J = ["MsgType": "TIMFaceElem", "MsgContent": ["Index": 12, "Data": "smile"]]
    static func relay(_ title: String, _ items: [J]) -> J {
        ["MsgType": "TIMRelayElem", "MsgContent": ["Title": title, "MsgNum": items.count, "MsgList": items, "Version": 0, "AbstractList": [String](), "CompatibleText": "Merged messages", "LayersOverLimit": 0]]
    }
    static func relayItem(_ who: Int, at: Int, _ body: [J]) -> J {
        ["MsgSeq": 100 + who, "TinyId": "1", "GroupId": "@TGS#2DEMOZ0", "MsgBody": body, "SenderId": DemoCast.id(who), "From_Account": DemoCast.id(who), "MsgTimeStamp": at, "From_AccountNick": DemoCast.nick(who), "From_AccountHeadurl": DemoCast.avatar(who)]
    }

    // ---- 自定义消息 ----
    private static func esc(_ s: String) -> String { String(data: (try? JSONSerialization.data(withJSONObject: s, options: .fragmentsAllowed)) ?? Data("\"\"".utf8), encoding: .utf8) ?? "\"\"" }
    static func redPacket(_ greeting: String, from who: Int, expires: Int, kind: String = "lucky") -> J {
        custom(#"{"type":"red_packet","version":1,"packet_id":"DEMOPACKET01","kind":"\#(kind)","greeting":\#(esc(greeting)),"symbol":"BNB","chain":"bsc","sender_im_user_id":"\#(DemoCast.id(who))","target_im_user_id":null,"expires_at":\#(expires)}"#, "[Red Packet] \(greeting)")
    }
    /// 红包提示：claimed_by / claimed_by_finished / finished / refunded
    static func packetNotice(_ notice: String, by who: Int) -> J {
        custom(#"{"type":"red_packet_notice","version":1,"notice":"\#(notice)","packet_id":"DEMOPACKET01","actor":{"im_user_id":"\#(DemoCast.id(who))","nickname":\#(esc(DemoCast.nick(who))),"avatar_url":"\#(DemoCast.avatar(who))"},"symbol":"BNB","refund_amount":null}"#,
               notice == "claimed_by" ? "" : "Your red packet has been fully claimed")
    }
    /// 群管理提示：mute（可带时长 10m / 1h / 1d、原因）/ unmute / remove
    static func governance(_ action: String, _ who: Int, duration: String = "", reason: String = "") -> J {
        custom(#"{"type":"group_governance_tip","user_id":"\#(DemoCast.id(who))","nickname":\#(esc(DemoCast.nick(who))),"action":"\#(action)""# + (duration.isEmpty ? "" : #","duration":"\#(duration)""#) + (reason.isEmpty ? "" : #","reason":\#(esc(reason))"#) + "}")
    }
    /// 发言限制提示：limit_on / limit_off + image / sticker / link / token / dapp / live / group_card
    static func sendLimit(_ action: String, kind: String) -> J { custom(#"{"type":"group_send_limit_tip","action":"\#(action)","kind":"\#(kind)"}"#) }
    static func token(_ symbol: String, price: String, change: String, cap: String, address: String, risk: String = "normal") -> J {
        custom(#"{"businessID":"ave_card_v2","type":"token","ver":1,"summary":{"zh":"[代币] \#(symbol)","en":"[Token] \#(symbol)"},"data":{"token":{"chain":"bsc","token":"\#(address)","symbol":"\#(symbol)","logo":"\#(media)/token-\#(symbol)-\#(DemoCast.initial(symbol))_64x64.png"},"price":"\#(price)","priceChange24h":"\#(change)","marketCap":"\#(cap)","riskLevel":"\#(risk)"}}"#, "[代币] \(symbol)")
    }
    static func stock(_ symbol: String, name: String, market: String, price: String, change: String) -> J {
        custom(#"{"businessID":"ave_card_v2","type":"stock","ver":1,"summary":{"zh":"[股票] \#(symbol)","en":"[Stock] \#(symbol)"},"data":{"stock":{"symbol":"\#(symbol)","name":\#(esc(name)),"market":"\#(market)"},"price":"\#(price)","priceChange24h":"\#(change)"}}"#, "[股票] \(symbol)")
    }
    /// 直播卡片。status：live / scheduled（startAt 是毫秒）
    static func live(_ title: String, host who: Int, status: String, startAt: Int = 0, voice: Bool = false, password: Bool = false) -> J {
        custom(#"{"businessID":"ave_card_v2","type":"live","ver":1,"summary":{"zh":\#(esc("[直播] \(title)")),"en":\#(esc("[Live] \(title)"))},"data":{"liveId":"\#(voice ? "voice_" : "")90001","roomNo":"\#(voice ? "voice_" : "")90001","kind":"\#(voice ? "voice" : "video")","title":\#(esc(title)),"host":{"userId":"\#(DemoCast.id(who))","nickname":\#(esc(DemoCast.nick(who))),"avatar":"\#(DemoCast.avatar(who))"},"status":"\#(status)""#
               + (startAt > 0 ? #","startAt":\#(startAt)"# : "") + #","hasPassword":\#(password)}}"#, "[直播] \(title)")
    }
    static func groupCard(_ name: String, intro: String, members: Int, joinType: String = "free", official: Bool = false) -> J {
        custom(#"{"businessID":"ave_card_v2","type":"group","ver":1,"summary":{"zh":\#(esc("[社群] \(name)")),"en":\#(esc("[Community] \(name)"))},"data":{"groupId":"@TGS#2DEMOZ9","name":\#(esc(name)),"avatar":"\#(media)/avatar-Z9-\#(DemoCast.initial(name))_96x96.png","intro":\#(esc(intro)),"official":\#(official),"joinType":"\#(joinType)","memberCount":\#(members)}}"#, "[社群] \(name)")
    }
    static func dapp(_ name: String, domain: String, intro: String) -> J {
        custom(#"{"businessID":"ave_card_v2","type":"dapp","ver":1,"summary":{"zh":"[DApp] \#(name)","en":"[DApp] \#(name)"},"data":{"url":"https://\#(domain)/","domain":"\#(domain)","risk":"none","dappId":"demo-1","name":\#(esc(name)),"logo":"\#(media)/token-\#(name)-\#(DemoCast.initial(name))_64x64.png","chains":["bsc","eth","solana"],"category":{"code":"tool","text":{"zh":"工具","en":"Tools"}},"intro":{"zh":\#(esc(intro)),"en":"Demo tool"}}}"#, "[DApp] \(name)")
    }
    /// 模板卡片（交易信号这类）：徽标、标题、正文、标签
    static func signal(_ title: String, body: String, badge: String, tags: [String]) -> J {
        let t = tags.map { #"{"text":{"zh":\#(esc($0)),"en":\#(esc($0))}}"# }.joined(separator: ",")
        return custom(#"{"businessID":"ave_card_v2","type":"template","ver":1,"summary":{"zh":\#(esc("[信号] \(title)")),"en":\#(esc("[Signal] \(title)"))},"data":{"content":{"badge":[{"text":{"zh":\#(esc(badge)),"en":\#(esc(badge))},"color":"green"}],"title":{"zh":\#(esc(title)),"en":\#(esc(title))},"body":{"zh":\#(esc(body)),"en":\#(esc(body))},"tags":[\#(t)]},"allowForward":true}}"#, "[信号] \(title)")
    }
    /// 用户自己添加的表情：和下面那种不同，顶层直接放内容、没有 businessID
    static func ownSticker(_ name: String, size: Int = 240) -> J {
        custom(#"{"version":1,"type":"sticker","sticker_id":"demo-\#(name)","url":"\#(media)/sticker-\#(name)_\#(size)x\#(size).png","width":\#(size),"height":\#(size),"is_gif":false}"#, "[表情包]")
    }
    static func sticker(_ name: String, size: Int = 240) -> J {
        custom(#"{"summary":"[表情包]","ver":1,"data":{"url":"\#(media)/sticker-\#(name)_\#(size)x\#(size).png","width":\#(size),"stickerId":"demo_\#(name)","height":\#(size),"isGif":false},"businessID":"ave_sticker"}"#, "[表情包]")
    }

    // ---- 一行摘要（群列表的「最新一条」、引用里的原文）----
    static func summary(_ e: J) -> String {
        let c = e["MsgContent"] as? J ?? [:]
        switch e["MsgType"] as? String ?? "" {
        case "TIMTextElem": return c["Text"] as? String ?? ""
        case "TIMImageElem": return "[图片]"
        case "TIMVideoFileElem": return "[视频]"
        case "TIMSoundElem": return "[语音] \(c["Second"] as? Int ?? 0) 秒"
        case "TIMFileElem": return "[文件] \(c["FileName"] as? String ?? "")"
        case "TIMFaceElem": return "[表情]"
        case "TIMLocationElem": return "[位置] \(c["Desc"] as? String ?? "")"
        case "TIMRelayElem": return "[合并转发] \(c["Title"] as? String ?? "")"
        case "TIMCustomElem": return customSummary(c)
        default: return "[其他消息]"
        }
    }
    private static func customSummary(_ c: J) -> String {
        let desc = c["Desc"] as? String ?? ""
        guard let d = (try? JSONSerialization.jsonObject(with: Data((c["Data"] as? String ?? "").utf8))) as? J else { return desc.isEmpty ? "[自定义消息]" : desc }
        let nick = { (k: String) -> String in let s = (k == "actor" ? (d["actor"] as? J)?["nickname"] : d["nickname"]) as? String ?? ""; return s.isEmpty ? "有人" : s }
        switch (d["type"] as? String ?? "", (d["notice"] ?? d["action"]) as? String ?? "") {
        case ("red_packet", _): return "[红包] \(d["greeting"] as? String ?? "")"
        case ("red_packet_notice", "claimed_by"): return "\(nick("actor")) 领取了红包"
        case ("red_packet_notice", "claimed_by_finished"): return "\(nick("actor")) 领取了红包，红包已被领完"
        case ("red_packet_notice", _): return "红包已被领完"
        case ("group_governance_tip", "mute"): return "\(nick("nickname")) 被禁言了"
        case ("group_governance_tip", "unmute"): return "\(nick("nickname")) 已被解除禁言"
        case ("group_governance_tip", "remove"): return "\(nick("nickname")) 已被移出群"
        case ("group_send_limit_tip", let a):
            let kind = ["image": "图片", "sticker": "表情包", "link": "链接", "token": "代币", "dapp": "DApp", "live": "直播", "group_card": "社群名片"][d["kind"] as? String ?? ""] ?? ""
            return a == "limit_on" ? "本群已限制群成员发送\(kind)" : a == "limit_off" ? "本群已允许群成员发送\(kind)" : "[发言限制提示]"
        default: break
        }
        if d["businessID"] as? String == "ave_sticker" { return "[表情包]" }
        if let s = (d["summary"] as? J)?["zh"] as? String, !s.isEmpty { return s }
        return desc.isEmpty ? "[自定义消息]" : desc
    }
}
