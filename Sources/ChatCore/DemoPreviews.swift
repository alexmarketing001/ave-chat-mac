import Foundation

/// 演示数据用的预览：代币、帐号、网页全是编的，图现画，不联网
public struct DemoPreviews: PreviewSource {
    public init() {}
    private static let day = 86400
    private static func pic(_ name: String, _ w: Int, _ h: Int) -> PreviewImage { PreviewImage(url: "\(DemoMsg.media)/\(name)_\(w)x\(h).png", width: Double(w), height: Double(h)) }

    public func preview(_ t: PreviewTarget) async -> PreviewResult {
        switch t {
        case let .token(address, chain): return Self.token(address, chain).map { .found(.token($0)) } ?? .nothing
        case let .post(id, url): return .found(.post(Self.post(id, url)))
        case let .profile(handle, url): return .found(.page(Self.profile(handle, url)))
        case let .page(url): return Self.page(url).map { .found(.page($0)) } ?? .nothing
        }
    }
    public func image(_ url: String) async -> Data? {
        let r = DemoMedia.reply(url: url, kind: "", range: nil)
        return r.status == 200 && r.type.hasPrefix("image/") ? r.data : nil
    }

    // ---- 代币 ----
    private static func token(_ address: String, _ chain: String?) -> TokenInfo? {
        let evm = PreviewTarget.isEVM(address)
        guard evm || PreviewTarget.isBase58(address) else { return nil }
        let now = Int(Date().timeIntervalSince1970)
        var i = TokenInfo(); i.riskKnown = true; i.address = evm ? address.lowercased() : address; i.chain = chain ?? (evm ? "bsc" : "solana")
        func logo() { i.logo = "\(DemoMsg.media)/token-\(i.symbol)-\(DemoCast.initial(i.symbol))_128x128.png" }
        switch i.address {
        // 聊天里说这个是做市商的钱包：查不到代币，不出卡片
        case DemoData.address3: return nil
        // 和同一个群里那张代币卡片对得上：在涨、有简介、什么都全
        case DemoData.address1:
            i.name = "Demo Coin"; i.symbol = "DEMO"; i.intro = "演示用的代币，每一笔交易都是编的。社区每周五晚上开直播，讲讲这一周链上发生了什么。"
            i.price = 0.00051234; i.change24h = 12.5; i.marketCap = 512_340; i.volume24h = 143_260; i.liquidity = 88_430; i.amm = "pancakeswap"
            i.holders = 1842; i.buys24h = 620; i.sells24h = 410; i.buyVolume24h = 81_900; i.sellVolume24h = 61_360; i.buyTax = 0; i.sellTax = 0
            i.createdAt = now - 46 * day; i.website = "https://example.com/demo"; i.twitter = "https://x.com/demo_coin_fake"; i.telegram = "https://t.me/demo_coin_fake"
        // 群里说「持仓集中度有点高，小心」的那个：貔貅，卖的时候要扣很多
        case DemoData.address2:
            i.name = "Fake Rocket"; i.symbol = "FAKE"; i.intro = "To the moon, one way ticket."
            i.price = 0.0312; i.change24h = 38.2; i.marketCap = 2_840_000; i.volume24h = 967_000; i.liquidity = 21_700; i.amm = "pancakeswap"
            i.holders = 214; i.buys24h = 1893; i.sells24h = 6; i.buyVolume24h = 961_300; i.sellVolume24h = 5_700; i.honeypot = true; i.buyTax = 5; i.sellTax = 25
            i.createdAt = now - 9 * 3600
        // 在跌、没有简介、是不是貔貅也没查清楚：看看缺东西的时候排得好不好看
        case DemoData.solana:
            i.name = "Sleepy Noodle"; i.symbol = "NOODLE"; i.riskKnown = false
            i.price = 0.0000084271; i.change24h = -18.36; i.marketCap = 8_427; i.volume24h = 3_915; i.liquidity = 6_280; i.amm = "pump"
            i.holders = 97; i.buys24h = 31; i.sells24h = 58; i.buyVolume24h = 1_204; i.sellVolume24h = 2_711; i.createdAt = now - 3 * day; i.twitter = "https://x.com/sleepy_noodle_x"
        // 别的地址：按地址定一组普通的数，同一个地址每次都一样
        default:
            var r = DemoRNG("token:" + i.address)
            i.symbol = r.pick(["MANGO", "PIXEL", "TOFU", "KOALA", "DRIFT", "LEMON"]); i.name = "Demo \(i.symbol.capitalized)"; i.intro = "演示数据里随手编的一个代币。"
            i.price = r.double(0.001...0.9); i.change24h = r.double(-22...35); i.marketCap = r.double(180_000...6_400_000); i.liquidity = i.marketCap! * r.double(0.05...0.18); i.volume24h = i.marketCap! * r.double(0.04...0.4)
            i.amm = evm ? "uniswapv2" : "raydium"; i.holders = r.int(320...9800); i.buys24h = r.int(80...900); i.sells24h = r.int(80...900)
            let k = r.double(0.35...0.65); i.buyVolume24h = i.volume24h! * k; i.sellVolume24h = i.volume24h! * (1 - k); i.createdAt = now - r.int(5...400) * day
        }
        logo()
        return i
    }

    // ---- 推文、X 主页 ----
    private static func post(_ id: String, _ url: URL) -> PostInfo {
        let parts = url.path.split(separator: "/").map(String.init), handle = parts.first.flatMap { $0 != "i" && PreviewTarget.isHandle($0) ? $0 : nil } ?? "demo_reader"
        var p = PostInfo(url: url); p.handle = handle; p.at = Int(Date().timeIntervalSince1970) - 5 * 3600
        if handle == "demo_nova_fake" {
            p.name = "Nova 看盘笔记"; p.verified = true; p.avatar = "\(DemoMsg.media)/face-nova-post-u004e_200x200.png"
            p.text = "新手最容易追在最高点。我自己的习惯就三步：\n\n1. 先等它突破前高\n2. 等它回踩，看能不能站住\n3. 站住了再进，跌破就走\n\n图里中间那一段就是一次标准的回踩确认。"
            p.images = [pic("chart-post", 1200, 675)]; p.replies = 48; p.reposts = 126; p.likes = 893; p.views = 41_200
            p.quoted = .init(name: "链上小课堂", handle: "demo_class_fake", text: "今天的作业：找出三次「假突破」，说说它们有什么共同点。")
        } else {
            var r = DemoRNG("post:" + id)
            p.name = "演示帐号"; p.avatar = "\(DemoMsg.media)/face-\(handle)-\(DemoCast.initial(handle))_200x200.png"; p.text = "这是一条编出来的推文，用来看看链接预览长什么样。"
            p.replies = r.int(0...40); p.reposts = r.int(0...90); p.likes = r.int(5...600); p.views = r.int(900...30_000)
        }
        return p
    }
    private static func profile(_ handle: String, _ url: URL) -> PageInfo {
        var p = PageInfo(url: url), r = DemoRNG("profile:" + handle)
        p.site = "X"; p.title = "演示帐号 (@\(handle))"; p.detail = "编出来的帐号，不是真人。\n\(LivePreviews.grouped(r.int(120...86_000))) 位关注者"; p.image = pic("face-\(handle)-\(DemoCast.initial(handle))", 200, 200)
        return p
    }

    // ---- 网页 ----
    private static func page(_ url: URL) -> PageInfo? {
        var p = PageInfo(url: url); p.site = url.host ?? ""
        // 刷广告的那几条：对方网页什么都没给，不出卡片
        if url.path.hasSuffix("/airdrop") { return nil }
        if url.host == "video.example.com" {
            p.site = "示例视频"; p.title = "十分钟看懂 K 线：从一根蜡烛讲起"; p.detail = "开盘、收盘、最高、最低分别画在哪；什么是回踩，什么是假突破。适合第一次看盘的朋友。"
            p.image = pic("chart-kline", 1280, 720); p.large = true; p.video = true
            return p
        }
        switch url.lastPathComponent {
        case "kline-basics": p.site = "示例学院"; p.title = "K 线入门：先学会看懂一根蜡烛"; p.detail = "一根 K 线里有四个价格。把它们认清楚，再去看均线和成交量，顺序别反了。"; p.image = pic("chart-lesson", 480, 480)
        case "chart": p.title = "DEMO / USDT 行情"; p.detail = "4 小时级别，价格仍在上升通道内。"; p.image = pic("chart-page", 1200, 630); p.large = true
        case "fees": p.title = "手续费说明"; p.detail = "各档位的手续费一览，以及怎么升到下一档。"
        case "rules": p.title = "交易打卡周 · 活动规则"; p.detail = "连续 7 天每天完成一笔交易，签到成功后领取额外奖励。"; p.image = pic("poster-checkin", 720, 1280)
        case "2030": p.site = "示例直播"; p.title = "新手专场：怎么看 K 线"; p.detail = "今晚 20:30 开播"; p.image = pic("clip-live", 1280, 720); p.large = true; p.video = true
        default: p.title = "示例网页"; p.detail = "这个网页是编的，用来看看链接预览长什么样。"
        }
        return p
    }
}
