import Foundation

/// 把「脚本」变成一个群的消息。脚本一行一条：
///     [+间隔] [^往回数第几条] 谁: 内容 [«表情回应»]
///   +30s / +5m / +2h / +1d：和上一条隔多久（不写就按说话的人随机隔几秒到一两分钟）
///   ^2：引用往回数第 2 条
///   谁：DemoCast 里的名字；「我」是自己，「系统」是红包通知、禁言这类提示
///   内容：文字（\n 换行，@昵称、@所有人 会自动记成 @）；[撤回]；{名字} 换成 rich 里的图片、卡片等
///   «👍3 ❤️1»：别人给这条点的表情和人数
/// 时间从最后一条往回推：最后一条 = 现在 − ago，所以不管什么时候打开，看起来都是「刚聊过」
struct DemoBuilder {
    typealias J = DemoMsg.J
    struct Draft { var gap = -1, who = 0; var text: String?; var elems: [J]?; var recalled = false, back = 0; var react: [String: Int] = [:] }
    var g: DemoGroup
    var drafts: [Draft] = []
    var rng: DemoRNG
    var problems: [String] = []
    private var lead = -9

    private static func whos(_ keys: String) -> [Int] { keys.split(separator: " ").compactMap { DemoCast.byKey[String($0)] } }
    init(_ id: String, _ name: String, members: Int, role: String = "Member", owner: String = "我", admins: String = "", people: String = "", avatar: Bool = true) {
        g = DemoGroup(id: id, name: name, avatar: avatar ? "\(DemoMsg.media)/avatar-\(id.suffix(2))-\(DemoCast.initial(name))_\(DemoCast.pixels(id)).png" : "", members: members, role: role,
                      owner: DemoCast.byKey[owner] ?? 0, admins: Self.whos(admins), people: Self.whos(people))
        rng = DemoRNG(id)
        for k in "\(owner) \(admins) \(people)".split(separator: " ") where DemoCast.byKey[String(k)] == nil { problems.append("\(name)：没有「\(k)」这个人") }
    }
    /// 私聊：真接口没有，只有演示数据里有
    init(direct key: String) {
        let who = DemoCast.byKey[key] ?? 1
        g = DemoGroup(id: "c2c_\(DemoCast.id(who))", name: DemoCast.nick(who), avatar: DemoCast.avatar(who), members: 2, people: [who], direct: true, peer: who)
        rng = DemoRNG(g.id)
        if DemoCast.byKey[key] == nil { problems.append("私聊：没有「\(key)」这个人") }
    }

    private mutating func add(_ d: Draft) {
        var d = d
        if d.gap < 0 { d.gap = drafts.last?.who == d.who ? rng.int(4...16) : rng.int(25...110) }
        if d.who > 0, !g.people.contains(d.who) { g.people.append(d.who) }
        drafts.append(d)
    }

    mutating func script(_ s: String, rich: [String: [J]] = [:]) {
        for raw in s.split(separator: "\n") {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("//") { continue }
            var d = Draft()
            while let sp = line.firstIndex(of: " ") {
                let tok = line[..<sp]
                if tok.hasPrefix("+"), let n = Int(tok.dropFirst().dropLast()), let unit = ["s": 1, "m": 60, "h": 3600, "d": 86400][String(tok.suffix(1))] { d.gap = n * unit }
                else if tok.hasPrefix("^"), let n = Int(tok.dropFirst()) { d.back = n }
                else { break }
                line = String(line[line.index(after: sp)...])
            }
            guard let cut = line.range(of: ": "), let who = DemoCast.byKey[String(line[..<cut.lowerBound])] else { problems.append("\(g.name)：看不懂这一行「\(line)」"); continue }
            d.who = who
            var text = String(line[cut.upperBound...])
            if text.hasSuffix("»"), let open = text.range(of: " «", options: .backwards) {
                for tok in text[open.upperBound...].dropLast().split(separator: " ") {
                    let digits = String(tok.unicodeScalars.reversed().prefix { ("0"..."9").contains($0) }.reversed().map(Character.init))
                    if let n = Int(digits), n > 0 { d.react[String(tok.dropLast(digits.count))] = n } else { problems.append("\(g.name)：表情回应写得不对「\(tok)」") }
                }
                text = String(text[..<open.lowerBound])
            }
            if text == "[撤回]" { d.recalled = true; d.text = "" }
            else if text.hasPrefix("{"), text.hasSuffix("}") {
                guard let e = rich[String(text.dropFirst().dropLast())] else { problems.append("\(g.name)：没有「\(text)」这个内容"); continue }
                d.elems = e
            } else { d.text = text.replacingOccurrences(of: "\\n", with: "\n") }
            add(d)
        }
    }

    /// 一小段对话「A: …｜B: …｜A: …」：A、B、C 每次换成群里不同的人，「我」就是我
    private mutating func thread(_ t: String, first gap: Int, between: ClosedRange<Int>) {
        var cast = rng.sample(g.people, 5)
        guard !cast.isEmpty else { return }
        // 同一个人不连着起两段话头，不然像一个人在自问自答
        if cast.count > 1, cast[0] == lead { cast.swapAt(0, cast.count - 1) }
        lead = cast[0]
        for (i, line) in t.components(separatedBy: "｜").enumerated() {
            guard let cut = line.range(of: ": ") else { problems.append("\(g.name)：看不懂这一段「\(line)」"); continue }
            let role = String(line[..<cut.lowerBound])
            let who = role == "我" ? DemoCast.me : cast[Int((role.unicodeScalars.first?.value ?? 65) &- 65) % cast.count]
            add(Draft(gap: i == 0 ? gap : rng.int(between), who: who, text: String(line[cut.upperBound...])))
        }
    }
    /// 脚本前面垫的旧聊天：从一组小对话里轮着取 n 段。every：平均多少秒一条
    mutating func history(_ pool: [String], threads n: Int, every: Int) {
        for i in 0..<n { thread(pool[i % pool.count], first: rng.int(every...every * 4), between: max(8, every / 6)...max(20, every / 2)) }
    }
    /// 凑够正好 n 条（压力测试用）
    mutating func fill(_ pool: [String], messages n: Int, every: Int) {
        var i = 0
        while drafts.count < n { thread(pool[i % pool.count], first: rng.int(every * 2 / 3...every * 4 / 3), between: every * 2 / 3...every * 4 / 3); i += 1 }
        drafts.removeLast(drafts.count - n)
    }

    static func mentions(_ text: String) -> ([String], Bool) {
        guard text.contains("@") else { return ([], false) }
        var ids = text.contains("@" + DemoBackend.myName) ? [DemoBackend.me] : []
        for p in DemoCast.people where text.contains("@" + p.nick) { ids.append(p.id) }
        return (ids, text.contains("@所有人") || text.contains("@everyone"))
    }

    /// end：最后一条的时间；unread：最后几条别人发的算没读
    mutating func finish(end: Int, unread: Int = 0, removed: String = "") -> (group: DemoGroup, reactions: [Int: [String: Int]]) {
        var at = [Int](repeating: end, count: drafts.count), reactions: [Int: [String: Int]] = [:]
        for i in stride(from: drafts.count - 2, through: 0, by: -1) { at[i] = at[i + 1] - max(1, drafts[i + 1].gap) }
        g.msgs.reserveCapacity(drafts.count)
        for (i, d) in drafts.enumerated() {
            let m = d.text.map(Self.mentions) ?? ([], false)
            let seq = g.push(d.who, text: d.elems == nil ? d.text : nil, elems: d.elems, at: at[i], reply: d.back > 0 ? i + 1 - d.back : 0, ats: m.0, atAll: m.1, recalled: d.recalled)
            if !d.react.isEmpty { reactions[seq] = d.react }
        }
        g.removed = Set(Self.whos(removed))
        g.leaveUnread(unread)
        return (g, reactions)
    }
}

/// 演示数据的内容。人、群、聊天全是编的；地址、合约一眼能看出是假的
enum DemoData {
    typealias J = DemoMsg.J
    // 合约地址样式的字符串：形状对（界面会按地址来画），内容明显是假的
    static let address1 = "0x" + String(repeating: "0", count: 33) + "fa4e001", address2 = "0x" + String(repeating: "0", count: 33) + "fa4e002", address3 = "0x" + String(repeating: "0", count: 33) + "fa4e003"
    static let solana = "DemoFake" + String(repeating: "1", count: 35)
    static let cardAddress = "0xfake0000000000000000000000000000000000001"
    private static func who(_ key: String) -> Int { DemoCast.byKey[key] ?? 1 }
    private static let minute = 60, hour = 3600, day = 86400

    static func build(into w: inout DemoWorld, now: Int) {
        func add(_ b: DemoBuilder, ago: Int, unread: Int = 0, removed: String = "", chatter: [String] = [], weight: Int = 1) {
            var b = b
            var r = b.finish(end: now - ago, unread: unread, removed: removed)
            r.group.chatter = chatter; r.group.weight = weight
            w.groups.append(r.group)
            if !r.reactions.isEmpty { w.reactions[r.group.id] = r.reactions }
            w.problems += b.problems
        }
        add(newcomers(now), ago: 35, removed: "广告号", chatter: qa, weight: 2)
        add(trading(now), ago: 2 * minute, unread: 128, chatter: trade, weight: 4)
        add(team(now), ago: 6 * minute, unread: 4)
        add(notices(now), ago: 25 * minute, unread: 3)
        add(directDora(), ago: 48 * minute, unread: 2)
        // 未读放得满两屏多，里面隔得很开的两条 @ 了我：看进群停在分界线、右下角两个按钮用
        add(futures(), ago: 95 * minute, unread: 32, chatter: perp, weight: 2)
        add(english(), ago: 3 * hour + 400, chatter: englishTalk)
        add(directZhou(), ago: 5 * hour + 900)
        add(ama(now), ago: 7 * hour, unread: 9)
        add(directXiaoman(), ago: 22 * hour)
        add(stocks(), ago: 26 * hour, unread: 56, chatter: stockTalk)
        add(onchain(), ago: day + 9 * hour, chatter: chain)
        add(feedback(), ago: 2 * day + 2 * hour)
        add(pantry(), ago: 3 * day + 5 * hour, unread: 1, chatter: casual)
        add(directBen(), ago: 4 * day + 3 * hour)
        add(meetup(), ago: 6 * day + hour)
        add(stress(), ago: 10 * day)
        add(DemoBuilder("@TGS#2DEMOG7", "空群（还没人说话）", members: 3, role: "Owner", people: "林小满 墨墨", avatar: false), ago: 0)
    }

    // ---- 各个群里垫的旧聊天、live 模式下接着聊的话：一段一段的小对话 ----
    static let qa = [
        "A: 请问提币一般多久到账｜B: 看链，一般几分钟，网络堵的时候会慢一点｜A: 好的，谢谢",
        "A: 新人报到，有没有入门教程可以看｜B: 置顶公告里有一份新手指引，先看那个｜C: 看完有不懂的再来问，群里人都挺热心｜A: 好嘞",
        "A: 滑点设多少比较合适啊｜B: 主流币 0.5% 就够了，小币种得调高一点｜A: 明白了",
        "A: 为什么我的订单一直显示处理中｜B: 多半是 gas 给低了，等一会或者加速一下｜A: 加速之后好了，感谢",
        "A: gm｜B: gm｜C: 早",
        "A: 自选列表能同步到电脑上吗｜B: 登录同一个账号就可以｜A: 试了下可以，太方便了",
        "A: 有人知道夜间模式在哪里开吗｜B: 设置 › 外观｜A: 找到了[TUIEmoji_Ok]",
        "A: 请教一下，K 线上那条紫色的线是什么｜B: 是均线，点一下指标可以换参数｜A: 原来如此",
        "A: 刚才是不是卡了一下｜B: 我这边正常｜C: 我也卡了几秒，现在好了",
        "A: 助记词可以截图保存吗｜B: 千万别，抄在纸上放好，截图很容易丢｜C: 对，也不要发给任何人，客服不会问你要｜A: 好的记住了",
        "A: 这个群可以发合约地址吗｜B: 可以，但是别发来路不明的链接｜A: 收到",
        "A: 价格提醒在哪里设｜B: K 线页右上角有个小铃铛｜A: 看到了，谢谢[TUIEmoji_Flower]",
    ]
    static let trade = [
        "A: 大饼这个位置你们怎么看｜B: 先看能不能站稳，站不稳就再等等｜C: 我已经减了一半仓位，拿着舒服点",
        "A: 刚才那根针吓我一跳｜B: 插针而已，很快就拉回来了｜A: 止损差点被扫",
        "A: 有人看昨晚的数据吗｜B: 看了，比预期好一点，所以才拉了一波｜A: 怪不得",
        "A: 这波可以｜B: 稳｜C: 吃到了一点，落袋为安",
        "A: 小币种今天好活跃｜B: 量上来了，不过追高要小心｜C: 我只拿了个底仓玩玩",
        "A: gas 现在多少｜B: 刚看了一眼，不高，可以操作｜A: 好",
        "A: 有没有人一起盯今晚的盘｜B: 我在｜C: +1，十点以后在",
        "A: 这个位置能加仓吗｜B: 我自己会等回踩，仅供参考｜A: 行，那我再等等",
        "A: 今天成交量明显放大了｜B: 周末一般会缩回去，看周一｜A: 嗯",
        "A: 又横盘了，好无聊｜B: 横盘才是常态，耐心点｜C: 横久必变，就是不知道往哪边变",
        "A: 请问限价单怎么挂｜B: 交易页把「市价」切成「限价」，填价格和数量就行｜A: 挂上了，谢谢",
        "A: 链接发一下｜B: https://example.com/demo/chart 这个｜A: 收到",
        "A: 涨了涨了｜B: 别急着追，等它回头｜C: 已经在车上的表示很安心",
        "A: 你们止盈一般分几批｜B: 我分三批，到一个位置出一点｜A: 学习了，我总是一把梭",
    ]
    static let perp = [
        "A: 资金费率又转正了｜B: 多头太挤了，小心回调｜A: 我先把杠杆降下来",
        "A: 你们一般开几倍｜B: 三倍以内，再高睡不着｜C: 我只开一倍，当现货拿",
        "A: 止损你们设在哪｜B: 前低下面一点｜A: 我也是这么想的",
        "A: 爆仓价离得有点近…｜B: 补点保证金吧，别硬扛｜A: 补了",
        "A: 今晚有数据，注意波动｜B: 几点｜A: 20:30",
        "A: 这单拿了三天终于止盈了｜B: 恭喜，耐心有回报｜C: 羡慕，我第一天就被洗下车了",
    ]
    static let chain = [
        "A: 刚才有一笔大额转账，看到了吗｜B: 看到了，是交易所之间调仓，不用太紧张｜A: 那就好",
        "A: 这个地址最近一直在买｜B: 标记一下，观察几天再说｜C: 已加监控",
        "A: 今天新增地址数涨了不少｜B: 活动带来的吧，看能留下多少",
        "A: 链上手续费收入创了本月新高｜B: 说明交易确实热起来了｜A: 嗯，周报里我会写一下",
    ]
    static let englishTalk = [
        "A: gm everyone｜B: gm｜C: morning!",
        "A: anyone watching the funding rate?｜B: yeah, flipped positive an hour ago｜A: thanks, closing half then",
        "A: is there a desktop version yet?｜B: there's a web version, works fine for me｜A: nice, will try",
        "A: how do I set a price alert?｜B: tap the bell on the chart page｜A: found it, ty",
        "A: lol that wick｜B: stopped me out by two dollars｜C: classic",
        "A: volume looks thin today｜B: it's the weekend, wait for Monday",
        "A: where can I read the fee schedule?｜B: https://example.com/demo/fees｜A: thanks a lot",
    ]
    static let stockTalk = [
        "A: 今晚有财报，记得看｜B: 几点出｜A: 收盘后，大概凌晨四点多",
        "A: 盘前涨了两个点｜B: 盘前不算数，等开盘｜C: 哈哈每次都这么说",
        "A: 科技股今天好强｜B: 指数又新高了｜C: 踏空的我只能看着",
        "A: 夜盘流动性太差了｜B: 挂限价单，别用市价｜A: 吃过亏了，记住了",
        "A: 美元指数又在跌｜B: 对成长股是好事｜A: 希望吧",
    ]
    static let casual = [
        "A: 中午吃什么｜B: 楼下新开了家面馆，去试试？｜A: 走",
        "A: 今天好困｜B: 咖啡续上｜C: 已经第三杯了",
        "A: 周末有人爬山吗｜B: 看天气，不下雨就去｜C: 带我一个",
        "A: 谁的快递放前台了｜B: 我的我的，马上去拿",
        "A: 空调是不是开太冷了｜B: 我去调高两度｜A: 感谢",
    ]
    private static let amaTalk = [
        "A: 今晚的 AMA 几点开始｜B: 20:00，直播间提前十分钟开｜A: 好的",
        "A: 可以提前提问吗｜B: 可以，直接发在群里，主持人会收集｜A: 已发",
        "A: 上期的回放在哪看｜B: 群公告里有链接｜A: 找到了",
    ]

    // ---- 新人问答：每一种消息都有一条样例 ----
    private static func newcomers(_ now: Int) -> DemoBuilder {
        var b = DemoBuilder("@TGS#2DEMOA1", "新人问答互助群", members: 386, role: "Admin", owner: "老周", admins: "Mia酱", people: "林小满 橘子汽水 大熊 山竹 饭团 阿布 Yuki_雪 陈一一 Kiki 墨墨")
        b.history(qa, threads: 14, every: 1500)
        let t = now - 3 * hour
        let nested = DemoMsg.relay("更早的聊天记录", [DemoMsg.relayItem(who("Zed"), at: t - 5400, [DemoMsg.text("先看 4 小时级别，再看 15 分钟找位置")]), DemoMsg.relayItem(who("Nova"), at: t - 5300, [DemoMsg.text("记下了")])])
        let rich: [String: [J]] = [
            "shot": [DemoMsg.image("shot-points", 1280, 800)], "poster": [DemoMsg.image("poster-ama", 720, 1280), DemoMsg.text("周五晚八点语音房，主题是新人怎么看 K 线，最后留二十分钟答疑")], "mini": [DemoMsg.image("photo-cup", 180, 120)],
            "video": [DemoMsg.video("clip-tour", 360, 640, seconds: 16)], "voice": [DemoMsg.sound("voice-kai", seconds: 7)], "file": [DemoMsg.file("demo-guide.pdf", name: "新手指引.pdf", size: 482_113)],
            "packet": [DemoMsg.redPacket("新朋友多多提问，恭喜发财", from: who("老周"), expires: now + day)],
            "claim1": [DemoMsg.packetNotice("claimed_by", by: who("Mia酱"))], "claim2": [DemoMsg.packetNotice("claimed_by_finished", by: who("林小满"))],
            "token": [DemoMsg.token("DEMO", price: "0.00051234", change: "12.5", cap: "512340", address: cardAddress)],
            "stock": [DemoMsg.stock("DMO", name: "Demo Motors", market: "NASDAQ", price: "128.40", change: "-1.8")],
            "live": [DemoMsg.live("新手怎么看 K 线", host: who("夜航船"), status: "scheduled", startAt: (now + 4 * hour) * 1000)],
            "group": [DemoMsg.groupCard("交易讨论大厅", intro: "行情、策略、复盘都可以聊，理性讨论不带节奏", members: 1862, official: true)],
            "dapp": [DemoMsg.dapp("DemoScan", domain: "scan.example.com", intro: "查地址持仓和交易记录的小工具")],
            "place": [DemoMsg.location("示例咖啡馆（滨江店）", 31.2304, 121.4737)], "face": [DemoMsg.face], "sticker": [DemoMsg.sticker("happy")],
            "relay": [DemoMsg.relay("交易讨论大厅的聊天记录", [
                DemoMsg.relayItem(who("老王说链"), at: t - 900, [DemoMsg.text("新手先别碰杠杆，把现货玩明白再说")]),
                DemoMsg.relayItem(who("Zed"), at: t - 840, [DemoMsg.text("同意。另外仓位别一次打满，留点子弹")]),
                DemoMsg.relayItem(who("0xMango"), at: t - 780, [DemoMsg.image("chart-relay", 960, 600)]),
                DemoMsg.relayItem(who("夜航船"), at: t - 700, [nested]),
                DemoMsg.relayItem(who("老王说链"), at: t - 640, [DemoMsg.text("图上这种位置就是典型的回踩确认")]),
            ])],
            "mute": [DemoMsg.governance("mute", who("广告号"), duration: "10m", reason: "发广告")], "limit": [DemoMsg.sendLimit("limit_on", kind: "link")],
            "kick": [DemoMsg.governance("remove", who("广告号"), reason: "发广告")], "unmute": [DemoMsg.governance("unmute", who("山竹"))],
        ]
        b.script(#"""
            +2d 老周: @所有人 新来的朋友先看群公告，常见问题都整理在里面了，找不到答案再在群里问
            橘子汽水: 收到
            大熊: 好的群主
            +3h 山竹: 请问提币一般多久到账呀
            ^1 Mia酱: 看链，一般几分钟，高峰期会慢一点
            山竹: 好的谢谢
            +1d 饭团: 请问有人知道怎么改昵称吗
            ^1 林小满: 「我的」页右上角的小齿轮 → 个人资料
            饭团: 找到了 谢谢[TUIEmoji_Like]
            饭团: {sticker}
            +4h Yuki_雪: 分享一下上次线下活动的地方，下次还在这
            Yuki_雪: {place}
            阿布: 这地方我去过，咖啡不错
            七七: {face}
            +9h 林小满: 新人想问下，积分在哪里看？
            我: 在「我的 - 活动中心」里，点进去就能看到
            Mia酱: 刚截了个图，你看是这个页面吗
            Mia酱: {shot}
            ^1 我: 对，就是这个页面 «👍2»
            Leo.sol: [撤回]
            Leo.sol: [撤回]
            +2m 老周: {packet}
            系统: {claim1}
            +5s 系统: {claim2}
            林小满: 谢谢群主的红包[TUIEmoji_Celebrate]
            +1m 阿凯Kai: {voice}
            阿凯Kai: {token}
            ^1 0xMango: 这个我也在看，池子还比较浅，注意滑点
            Dora: {video}
            Dora: 录了一段怎么加自选，新来的朋友可以看看 «👏4 ❤️2»
            Luna月: {file}
            陈一一: {poster}
            陈一一: 周五 AMA 的海报出来了，大家帮忙转一下 «🔥5»
            小周不加班: {mini}
            小周不加班: 手机里只剩这张小图了，凑合看
            +1m Nova: 顺便问下，美股那边现在也能看了吗
            Zed: {stock}
            Zed: 可以，行情页切到「美股」就有
            +1m 夜航船: {live}
            夜航船: 今晚开播，聊聊新手怎么看 K 线，有空来听
            老周: {group}
            老周: 想聊行情的可以去这个群，这边主要答疑
            Rin: {dapp}
            Rin: 这个小工具查持仓挺方便的
            +2m Kiki: {relay}
            Kiki: 把昨晚的讨论转过来了，新来的朋友可以翻一下
            +1m 广告号: 福利来了！点击链接领取空投，名额有限，先到先得 https://example.com/demo/airdrop
            +3s 广告号: 福利来了！点击链接领取空投，名额有限，先到先得 https://example.com/demo/airdrop
            +3s 广告号: 福利来了！点击链接领取空投，名额有限，先到先得 https://example.com/demo/airdrop
            +3s 广告号: 福利来了！点击链接领取空投，名额有限，先到先得 https://example.com/demo/airdrop
            +3s 广告号: 福利来了！点击链接领取空投，名额有限，先到先得 https://example.com/demo/airdrop
            +20s 系统: {mute}
            +5s 系统: {limit}
            Mia酱: 广告已经处理了，大家别点那个链接 «👍6»
            +40s 系统: {kick}
            +10s 系统: {unmute}
            山竹: 终于能说话了…昨天手滑连发了几条被禁言[TUIEmoji_Surprised]
            +1m 老周: @所有人 今晚直播间有新手专场，想问的问题提前发在群里，主播会挑着答
            大熊: 收到
            橘子汽水: 收到，已经定好闹钟了
            +2m 林小满: @示例运营 明白了，合约是 ADDRESS1 对吧
            我: 是的，以置顶公告里的为准 «😂4 👏2»
            墨墨: Solana 上的是这个吗 SOLANA
            ^1 我: 对，两条链都可以
            +1m 橘子汽水: 学到了，原来还能这么查 «🔥2»
            林小满: 好的，晚点我再试一次[TUIEmoji_Like] «👍3 ❤️1»
            """#.replacingOccurrences(of: "ADDRESS1", with: address1).replacingOccurrences(of: "SOLANA", with: solana), rich: rich)
        return b
    }

    private static func trading(_ now: Int) -> DemoBuilder {
        var b = DemoBuilder("@TGS#2DEMOC3", "交易讨论大厅", members: 1862, owner: "老王说链", admins: "Zed 夜航船", people: "0xMango Nova 大熊 Kiki W_w 橘子汽水 Leo.sol Sunny 阿布 柚子茶 Rin 饭团 山竹 七七")
        b.history(trade, threads: 62, every: 700)
        b.script(#"""
            +6m 老王说链: 早上那波拉升有人吃到吗
            Zed: 吃到一半，卖飞了
            夜航船: 卖飞总比套着强 «😂5»
            0xMango: {chart}
            0xMango: 4 小时级别还在通道里，没破位之前我都当震荡看 «👍7 🔥2»
            ^1 Nova: 通道上沿在哪
            0xMango: 大概图上那条虚线的位置
            大熊: 新人问一句，这种图去哪里看
            ^1 Kiki: 行情页点进任意一个币，右上角可以全屏
            大熊: 谢谢！
            +2m Kiki: 这条说得挺清楚的 https://x.com/demo_nova_fake/status/1000000000000000001
            Nova: 看完了，回踩确认那一段值得多看两遍 «👍3»
            +1m Rin: 想系统学的可以看这篇 https://example.com/demo/kline-basics
            七七: 收藏了
            山竹: 不爱看字的有视频版 https://video.example.com/watch?v=demo-kline
            饭团: 这个好，讲得慢 «❤️2»
            +4m 老王说链: 提醒一下，今晚 20:30 有数据公布，杠杆高的注意 «👍12»
            W_w: 收到
            Tom: noted, thx
            橘子汽水: 又到了刺激的时候
            +3m Leo.sol: {token}
            Leo.sol: 这个今天成交量翻了三倍，有人了解吗
            Zed: 看了下持仓集中度有点高，小心
            ^2 夜航船: 合约地址发一下
            Leo.sol: ADDRESS2
            夜航船: 收到，我自己再查查
            +2m Sunny: 我只想知道我的仓位什么时候回本[TUIEmoji_Surprised]
            阿布: 拿住，别看
            Sunny: 不看是不可能的 «😂3»
            老王说链: 哈哈哈
            +1m 柚子茶: 刚才那根针有人被扫了吗
            Rin: 我…
            柚子茶: 抱抱
            Zed: 所以说止损别设在太整数的位置 «👍4»
            Nova: 学到了
            """#.replacingOccurrences(of: "ADDRESS2", with: address2),
            rich: ["chart": [DemoMsg.image("chart-4h", 1200, 720)], "token": [DemoMsg.token("FAKE", price: "0.0312", change: "38.2", cap: "2840000", address: "0xfake0000000000000000000000000000000000002", risk: "medium")]])
        return b
    }

    private static func team(_ now: Int) -> DemoBuilder {
        var b = DemoBuilder("@TGS#2DEMOH8", "运营小组（内部）", members: 14, role: "Owner", admins: "林小满", people: "陈一一 Mia酱 墨墨 老周 Luna月 Kiki 山竹 饭团 柚子茶 Rin 夜航船 Dora")
        b.script(#"""
            +1d 林小满: 下周活动的物料我放共享盘了，大家有空看一下
            陈一一: 看了，海报第二版更好一点
            我: 同意用第二版。文案我今晚再顺一遍
            Mia酱: 奖励规则那页要不要加个例子，怕用户看不懂
            ^1 我: 加，我来写 «👍2»
            +14h 墨墨: 早，昨晚的数据我拉好了
            墨墨: {sheet}
            墨墨: 新增比上周高了一些，留存差不多
            林小满: 辛苦～
            我: 收到，我上午过一遍
            +2h 陈一一: {chart}
            陈一一: 这是按渠道拆的，第三个渠道明显掉了
            Mia酱: 是不是那边的链接换过？
            陈一一: 有可能，我去核对
            +3h 我: 下午三点过一下活动流程，大家有空吗
            林小满: 可以
            墨墨: 可以
            Mia酱: 我三点半才结束上一个会，晚到一会
            我: 没事，到了直接进 «👌1»
            +70m 林小满: @示例运营 活动页的文案我改好了，你有空帮忙过一眼
            陈一一: @示例运营 还有奖励发放的时间，需要你最后确认一下
            墨墨: 我这边数据看板也更新了 @示例运营
            林小满: 不急，今天下班前给我们就行[TUIEmoji_Coffee]
            """#, rich: ["sheet": [DemoMsg.file("weekly-data.xlsx", name: "活动数据_周报.xlsx", size: 86_420)], "chart": [DemoMsg.image("chart-channels", 1100, 640)]])
        return b
    }

    private static func notices(_ now: Int) -> DemoBuilder {
        var b = DemoBuilder("@TGS#2DEMOB2", "活动通知 · 官方公告", members: 3214, role: "Admin", owner: "老周", admins: "Mia酱", people: "陈一一")
        b.script(#"""
            +6d 老周: @所有人 本周维护通知：周三 02:00–03:00 部分行情数据会延迟，交易不受影响
            +1d Mia酱: 维护已完成。如果还有显示异常，退出重进一次
            +1d 我: 【活动预告】周五 20:00 新手专场直播，详情见海报 «👍21 🎉8»
            我: {poster}
            +1d 老周: 【活动】交易打卡周开始了：每天完成一笔交易即可签到，连续 7 天有额外奖励\n规则说明：https://example.com/demo/rules
            老周: 时间：14:00 开始，周日 23:59 结束 «👍34»
            +6h Mia酱: 提醒：官方不会私聊索要助记词和验证码，遇到直接举报 «👍18»
            +1d 我: 打卡周已经过半，参与人数比上期多了不少，继续加油
            +5h 老周: @所有人 今晚的直播推迟到 20:30，主播路上堵车了…
            Mia酱: 直播间链接：https://example.com/demo/live/2030
            老周: {live}
            """#, rich: ["poster": [DemoMsg.image("poster-ama", 720, 1280)], "live": [DemoMsg.live("新手专场：怎么看 K 线", host: who("夜航船"), status: "scheduled", startAt: (now + 2 * hour) * 1000, password: true)]])
        return b
    }

    private static func futures() -> DemoBuilder {
        var b = DemoBuilder("@TGS#2DEMOK1", "合约策略研究所", members: 968, owner: "夜航船", admins: "老王说链", people: "Ben.K 七七 Rin 小周不加班 饭团 Zed W_w Nova")
        b.history(perp, threads: 16, every: 900)
        b.script(#"""
            +1d 夜航船: 今天的计划：只做回踩，不追
            Ben.K: same here, waiting for the retest
            七七: 回踩到哪算到位
            ^1 夜航船: 前高附近，破了就不看了
            +10h 老王说链: {signal}
            老王说链: 仅供参考，自己控制仓位 «👍9»
            Rin: 收到
            小周不加班: 跟一个小仓位试试
            +2h 七七: 止盈一半了
            夜航船: 漂亮
            小周不加班: 我也出了，剩下的设了保本
            +30m Ben.K: {voice}
            ^1 七七: 听了，意思是今晚数据出来前先别动对吧
            Ben.K: yes exactly
            饭团: 资金费率又上来了，多单注意
            Rin: 已经减仓
            +12m Zed: 我把这周的单子都记下来了，回头整理成表发群里
            W_w: 太需要了，我每次都是平完就忘
            Nova: 复盘比开单重要
            +8m 老王说链: @示例运营 周四的连麦时间定了吗？定了我好提前准备几张图 «👍2»
            夜航船: 上次讲仓位管理那期反响不错，可以接着讲
            七七: 想听怎么设移动止损
            Ben.K: +1, and maybe funding rate basics
            小周不加班: 我想听怎么控制自己不乱开单，哈哈
            饭团: 这个得靠自己，群友帮不了
            +6m Zed: 说个正经的，昨晚那根插针你们有被扫到吗
            Nova: 扫了一单，止损放得太近
            W_w: 我放在前低下面，刚好没碰到
            Rin: 学到了，下次也往下放一点
            +5m 七七: 今晚数据几点出来着
            夜航船: 20:30，出来前后五分钟别挂市价单
            七七: 好，记下了
            +9m Ben.K: spreads get ugly right at the print, be careful
            小周不加班: 看懂了，意思是那会儿点差很大
            饭团: 对，挂限价慢慢等
            +4m 夜航船: @示例运营 连麦的海报也麻烦一起出一下，我晚点发到别的群
            Rin: 期待
            Nova: 到时候我来占前排
            老王说链: 那就先这么定，数据出来再聊
            """#, rich: ["signal": [DemoMsg.signal("DEMO 永续 · 1H 突破做多", body: "入场  0.0510 – 0.0514\n止盈  0.0532 / 0.0550\n止损  0.0498", badge: "做多", tags: ["1H", "杠杆 ≤3x"])], "voice": [DemoMsg.sound("voice-ben", seconds: 12)]])
        return b
    }

    private static func english() -> DemoBuilder {
        var b = DemoBuilder("@TGS#2DEMOE5", "Moonlit Traders · English", members: 742, owner: "Tom", admins: "Ben.K", people: "Nova Leo.sol Rin Yuki_雪 Kiki Zed")
        b.history(englishTalk, threads: 9, every: 2400)
        b.script(#"""
            +1d Tom: gm all, coffee first then charts
            Ben.K: gm
            Nova: morning from the other side of the world, it's midnight here lol
            +3h Leo.sol: anyone tried the web version on a big screen?
            ^1 Ben.K: yep, running it right now. smooth so far
            Leo.sol: nice, does it sync the watchlist?
            Ben.K: it does
            +2h Rin: {photo}
            Rin: view from the office today, can't complain «😍3»
            Tom: jealous
            Nova: wow
            +5h Tom: reminder: AMA this Friday, drop your questions early
            Yuki_雪: will there be a recording?
            ^1 Tom: yes, the link goes up in the announcement channel afterwards
            Yuki_雪: perfect, thanks!
            +1h Kiki: quick q — where do I find the fee tiers?
            我: Settings › Fees, there's a table at the bottom
            Kiki: got it, thank you «👍1»
            Leo.sol: https://example.com/demo/fees this page also has it
            """#, rich: ["photo": [DemoMsg.image("photo-office", 1280, 800)]])
        return b
    }

    private static func ama(_ now: Int) -> DemoBuilder {
        var b = DemoBuilder("@TGS#2DEMOM3", "周五 AMA 直播间", members: 2105, role: "Admin", owner: "陈一一", admins: "夜航船", people: "山竹 栗子不是板栗 墨墨 Dora 大熊 橘子汽水 Luna月 阿布")
        b.history(amaTalk, threads: 6, every: 3000)
        b.script(#"""
            +2d 陈一一: {poster}
            陈一一: 本周五 20:00，主题「新手怎么看 K 线」，欢迎转发 «👍15 🔥6»
            山竹: 已转
            +1d 栗子不是板栗: 提个问题：止损和止盈一般怎么设比较合理
            墨墨: 问题 +1
            Dora: 想听主播讲讲仓位管理
            我: 都记下了，周五会挑着答
            +1d 陈一一: @所有人 直播还有一小时开始，先来占座
            大熊: 来了来了
            橘子汽水: 前排
            +1h 夜航船: {live}
            夜航船: 开播了，大家进来吧
            山竹: 声音有点小
            ^1 夜航船: 调了一下，现在呢
            山竹: 可以了
            +1h 栗子不是板栗: 讲得很清楚，谢谢主播 «❤️7»
            墨墨: 回放什么时候有
            陈一一: 明天中午前传上来
            Dora: {sticker}
            大熊: 下期讲什么
            陈一一: 下期想听什么可以直接在群里说
            橘子汽水: 想听怎么看链上数据
            山竹: +1
            墨墨: +1
            """#, rich: ["poster": [DemoMsg.image("poster-ama", 720, 1280)], "live": [DemoMsg.live("新手怎么看 K 线", host: who("夜航船"), status: "live")], "sticker": [DemoMsg.sticker("clap")]])
        return b
    }

    private static func stocks() -> DemoBuilder {
        var b = DemoBuilder("@TGS#2DEMON4", "美股夜聊", members: 431, owner: "Tom", admins: "老王说链", people: "小周不加班 W_w 柚子茶 Zed 饭团 Sunny Nova 大熊", avatar: false)
        b.history(stockTalk, threads: 24, every: 1100)
        b.script(#"""
            +5h Tom: futures are green this morning
            老王说链: 今晚有大公司财报，注意仓位
            小周不加班: {stock}
            小周不加班: 这只盘后已经涨了 4%
            W_w: 没上车…
            +2h 柚子茶: 开盘了
            Zed: 高开低走的节奏？
            柚子茶: 别乌鸦嘴 «😂2»
            +1h 饭团: {chart}
            饭团: 指数还在趋势线上面，问题不大
            Tom: agreed
            W_w: 今晚不睡了
            小周不加班: 我先睡了，明早看结果
            """#, rich: ["stock": [DemoMsg.stock("DMO", name: "Demo Motors", market: "NASDAQ", price: "133.52", change: "4.0")], "chart": [DemoMsg.image("chart-index", 1200, 720)]])
        return b
    }

    private static func onchain() -> DemoBuilder {
        var b = DemoBuilder("@TGS#2DEMOL2", "链上数据观察", members: 4127, owner: "0xMango", admins: "墨墨", people: "七七 Kiki Rin Zed 老王说链 Leo.sol")
        b.history(chain, threads: 10, every: 3600)
        b.script(#"""
            +2d 0xMango: 本周的链上活跃地址周报出来了
            0xMango: {report}
            0xMango: 结论：新增放缓，但老用户的交易频次在涨 «👍11»
            墨墨: 感谢整理
            +1d 七七: 这个地址今天连续转出了好几笔，有人认识吗 ADDRESS3
            ^1 0xMango: 看标签是做市商，日常调仓
            七七: ok
            +5h Kiki: {chart}
            Kiki: 手续费收入的日线，连涨五天了
            Rin: 热度回来了
            0xMango: 不过要看是不是活动带来的，活动结束后再观察一周
            Kiki: 嗯嗯
            """#.replacingOccurrences(of: "ADDRESS3", with: address3), rich: ["report": [DemoMsg.file("onchain-weekly.pdf", name: "链上活跃地址周报.pdf", size: 1_254_300)], "chart": [DemoMsg.image("chart-fees", 1200, 720)]])
        return b
    }

    /// 我是群主的小群。里面有一条我 8 天前发的（测「超过 7 天不能撤回」）和几条 7 天内的
    private static func feedback() -> DemoBuilder {
        var b = DemoBuilder("@TGS#2DEMOD4", "产品反馈收集", members: 23, role: "Owner", admins: "Mia酱", people: "阿布 山竹 栗子不是板栗 Luna月 Yuki_雪", avatar: false)
        b.script(#"""
            我: 大家用的时候遇到任何问题、有任何想法，直接发在这个群里，我每天都会看
            +1d 阿布: 建议行情页加一个按成交量排序
            ^1 我: 记下了，排进下个版本评估
            +2d 我: 上周收到的 6 条建议已经整理给产品了，进展我会在这里同步
            +2d 山竹: 深色模式下持仓页有几个灰色的字看不太清
            我: 能截个图吗，我转给设计
            山竹: {shot}
            ^1 我: 收到，确实对比度不够，已经提了
            +2d 栗子不是板栗: 希望推送可以按币种单独开关
            Luna月: 同求
            我: 这个已经在做了，预计下个版本
            +1d Yuki_雪: 电脑版什么时候有呀，手机上看盘太小了
            我: 在内测了，很快
            Yuki_雪: 期待！
            +1d 阿布: 成交量排序上线了，好评 «🎉3»
            我: [TUIEmoji_Like]
            """#, rich: ["shot": [DemoMsg.image("shot-dark", 360, 640)]])
        return b
    }

    private static func pantry() -> DemoBuilder {
        var b = DemoBuilder("@TGS#2DEMOT5", "摸鱼茶水间", members: 58, owner: "柚子茶", people: "饭团 阿凯Kai Sunny Luna月 大熊 橘子汽水")
        b.history(casual, threads: 5, every: 2600)
        b.script(#"""
            +1d 饭团: 中午吃什么
            柚子茶: 楼下新开了家面馆，去试试？
            饭团: 走
            +5h 阿凯Kai: {photo}
            阿凯Kai: 今天的晚霞 «❤️6»
            Sunny: 好看！
            Luna月: 手机拍的吗
            阿凯Kai: 对，没修
            +1d 柚子茶: 周末有人爬山吗
            大熊: 看天气，不下雨就去
            我: 带我一个
            柚子茶: 好，周六早上八点地铁口见
            +4h 大熊: {sticker}
            """#, rich: ["photo": [DemoMsg.image("photo-sunset", 1280, 800), DemoMsg.image("photo-sunset-tower", 720, 1080), DemoMsg.image("photo-sunset-lake", 1000, 1000), DemoMsg.image("photo-sunset-street", 1200, 800)], "sticker": [DemoMsg.ownSticker("ok")]])
        return b
    }

    private static func meetup() -> DemoBuilder {
        var b = DemoBuilder("@TGS#2DEMOF6", "周末线下见面会筹备群（名字特别长，用来看一行放不下的时候怎么省略显示）", members: 36, owner: "栗子不是板栗", people: "山竹 Yuki_雪 阿布 大熊", avatar: false)
        b.script(#"""
            栗子不是板栗: 见面会定在下周六下午，地点大家投个票
            山竹: 市区吧，方便
            Yuki_雪: {place}
            Yuki_雪: 这家怎么样，能坐二十个人
            栗子不是板栗: 可以，我去问问能不能包场
            +2d 栗子不是板栗: 订好了，周六 14:00，到了报我名字
            山竹: 收到
            我: 我带点周边过去
            Yuki_雪: [TUIEmoji_Celebrate]
            """#, rich: ["place": [DemoMsg.location("示例咖啡馆（滨江店）", 31.2304, 121.4737)]])
        return b
    }

    /// 5000 条：量大、内容简单，看消息列表撑不撑得住
    private static func stress() -> DemoBuilder {
        var b = DemoBuilder("@TGS#2PERF99", "压力测试 · 5000 条", members: 5000, owner: "老周", admins: "Zed", people: "林小满 阿凯Kai Mia酱 Leo.sol 陈一一 Nova 橘子汽水 山竹 Kiki 大熊 墨墨 饭团")
        b.fill(qa + trade + casual + ["A: 有没有人遇到页面打不开的情况，我这边刷新了几次才进去，不知道是不是网络的问题｜B: 我这边正常｜我: 稍等，我去问一下｜我: 问过了，刚才有个节点在重启，现在恢复了｜A: 好了，谢谢"], messages: 5000, every: 1200)
        return b
    }

    // ---- 私聊 ----
    private static func directDora() -> DemoBuilder {
        var b = DemoBuilder(direct: "Dora")
        b.script(#"""
            Dora: 在吗，想问下活动奖励什么时候发
            我: 在的，活动结束后 3 个工作日内
            Dora: 好的～那我等等
            +20h Dora: 奖励到了！谢谢
            我: 不客气[TUIEmoji_Flower]
            +2h Dora: 对了，周五的 AMA 我能提前把问题发你吗
            Dora: {voice}
            """#, rich: ["voice": [DemoMsg.sound("voice-dora", seconds: 4)]])
        return b
    }
    private static func directZhou() -> DemoBuilder {
        var b = DemoBuilder(direct: "老周")
        b.script(#"""
            老周: 周五直播的流程我发你了，帮忙看看
            老周: {doc}
            我: 好，我今晚看
            +1d 我: 流程没问题，第三部分建议留十分钟答疑
            ^1 老周: 可以，就这么改
            老周: 主播那边我去说
            +3h 我: 另外海报上的时间要改成 20:30 吗
            老周: 改，我让一一重新出一版
            我: 好的
            """#, rich: ["doc": [DemoMsg.file("live-rundown.docx", name: "周五直播流程.docx", size: 38_912)]])
        return b
    }
    private static func directXiaoman() -> DemoBuilder {
        var b = DemoBuilder(direct: "林小满")
        b.script(#"""
            林小满: 文案初稿好了，在共享盘
            我: 看到了，整体可以，标题再短一点
            林小满: 改成「打卡 7 天，奖励翻倍」？
            我: 可以，就这个
            +1d 林小满: {poster}
            林小满: 终版
            我: 没问题，发吧
            林小满: [TUIEmoji_Ok]
            """#, rich: ["poster": [DemoMsg.image("poster-checkin", 720, 1280)]])
        return b
    }
    private static func directBen() -> DemoBuilder {
        var b = DemoBuilder(direct: "Ben.K")
        b.script(#"""
            Ben.K: hey, is the fee table in the docs up to date?
            我: yes, updated last week
            Ben.K: great, thanks
            +1d Ben.K: one more thing — can I share the AMA link in the English group?
            我: sure, go ahead
            Ben.K: \#u{1F44D}
            """#)
        return b
    }
}
