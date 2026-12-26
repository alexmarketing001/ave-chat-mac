import Foundation
import ImageIO

/// 正式的预览来源：代币问 Ave Data API，推文问 fxtwitter（取不到退回 X 官方的嵌入接口），别的直接取网页。
/// 取回来的字全是别人写的，进界面之前统一去掉控制字符、方向控制符，再截短
public final class LivePreviews: PreviewSource, @unchecked Sendable {
    private let key: @Sendable () -> String?
    private let net: SafeFetch
    /// Ave Data API 每秒最多 20 次、按次计费，一个代币要问 3 次：同时最多查 3 个。网页、图片也别一窝蜂
    private let tokenGate = Gate(3), pageGate = Gate(6), imageGate = Gate(6)
    private let previews = Flights<PreviewTarget, PreviewResult>(), images = Flights<String, Data?>()

    /// key：Ave Data API 的 key，每次要用时现问（设置里可能刚改过）；回 nil 或空串就不查代币。protocols：测试用的假网络
    public convenience init(key: @escaping @Sendable () -> String?, protocols: [AnyClass] = []) { self.init(key: key, net: SafeFetch(protocols: protocols)) }
    init(key: @escaping @Sendable () -> String?, net: SafeFetch) { self.key = key; self.net = net }

    public func preview(_ t: PreviewTarget) async -> PreviewResult {
        // EVM 地址大小写写法不同也是同一个
        var one = t
        if case let .token(a, c) = t { one = .token(address: PreviewTarget.isEVM(a) ? a.lowercased() : a, chain: c?.lowercased()) }
        return await previews.run(one) { [self, one] in
            switch one {
            case let .token(a, c): return await tokenGate.run { await self.token(a, c) }
            case let .post(id, url): return await pageGate.run { await self.post(id, url) }
            case let .profile(handle, url): return await pageGate.run { await self.profile(handle, url) }
            case let .page(url): return await pageGate.run { await self.page(url) }
            }
        }
    }
    public func image(_ url: String) async -> Data? {
        await images.run(url) { [self] in
            await imageGate.run {
                guard let u = URL(string: url) else { return nil }
                if let d = await self.picture(u) { return d }
                // YouTube 不是每个视频都有大封面，小封面一定有（而且没有黑边）
                guard u.host == "i.ytimg.com", u.lastPathComponent == "maxresdefault.jpg" else { return nil }
                return await self.picture(u.deletingLastPathComponent().appendingPathComponent("mqdefault.jpg"))
            }
        }
    }

    // ---- 图片 ----
    static let imageMax = 5 << 20
    private static let pageAgent = "Mozilla/5.0 (compatible; AveChatBot/1.0; link preview)", appAgent = "AveChatMac/1.0"
    /// svg 不收：它其实是一段能带脚本、能引外部内容的文档
    private static func isPicture(_ mime: String) -> Bool { mime.hasPrefix("image/") && !mime.contains("svg") }
    /// 有的图床（代币图标那家就是）不写类型，只说「一段数据」：放它进来，但得从文件头认出是常见的图才算
    private static func unnamed(_ mime: String) -> Bool { mime == "application/octet-stream" || mime == "binary/octet-stream" || mime.isEmpty }
    static func looksLikePicture(_ d: Data) -> Bool {
        let b = [UInt8](d.prefix(12))
        return b.starts(with: [0xff, 0xd8, 0xff]) || b.starts(with: [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]) || b.starts(with: Array("GIF8".utf8)) || (b.count == 12 && b.starts(with: Array("RIFF".utf8)) && Array(b[8...]) == Array("WEBP".utf8))
    }
    private func picture(_ u: URL) async -> Data? {
        guard let r = try? await net.get(u, agent: Self.pageAgent, accept: "image/*", limit: .fail(Self.imageMax), wants: { Self.isPicture($0) || Self.unnamed($0) }), r.status == 200, Self.isPicture(r.mime) || (Self.unnamed(r.mime) && Self.looksLikePicture(r.data)), let s = Self.size(r.data) else { return nil }
        // 文件很小、解开却有几亿像素的图能把内存撑爆：看尺寸就能认出来，不用解。2500 万像素解开是 100 MB，网页配图、推文图、视频封面都远小于这个
        return s.width * s.height <= 25_000_000 ? r.data : nil
    }
    /// 系统能解的格式有几十种（TIFF、PSD、相机原片……），网页上用得着的就这几种，别的不碰
    private static let kinds: Set<String> = ["public.jpeg", "public.png", "com.compuserve.gif", "org.webmproject.webp", "public.avif", "public.heic"]
    /// 只读文件头里的尺寸，不解码；认不出是图片、不是上面那几种的回 nil（看的是内容，不是它自己说的类型）
    private static func size(_ d: Data) -> (width: Double, height: Double)? {
        guard let s = CGImageSourceCreateWithData(d as CFData, [kCGImageSourceShouldCache: false] as CFDictionary), let kind = CGImageSourceGetType(s), kinds.contains(kind as String), let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
              let w = (p[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue, let h = (p[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue, w > 0, h > 0 else { return nil }
        return (w, h)
    }

    // ---- 取 JSON ----
    /// 只认 200 和 JSON 对象；不跟跳转（这几个接口都不跳，跳了就不是我们要的东西了）
    private func json(_ s: String, headers: [String: String] = [:], max: Int = 2 << 20) async -> (status: Int, json: JSONValue)? {
        guard let u = URL(string: s), let r = try? await net.get(u, agent: Self.appAgent, accept: "application/json", headers: headers, follow: false, limit: .fail(max)) else { return nil }
        return (r.status, r.status == 200 ? (try? JSONValue(data: r.data)) ?? .null : .null)
    }

    // ---- 代币 ----
    private static let aveBase = "https://prod.ave-api.com/v2"
    /// key 只放在这一个请求头里，只发给上面这个主机（json 不跟跳转）；出错也只回「没取到」，不带任何内容
    private func ave(_ path: String, _ key: String) async -> JSONValue? {
        guard let r = await json(Self.aveBase + path, headers: ["X-API-KEY": key], max: 4 << 20), r.status == 200, r.json["status"].int == 1 else { return nil }
        return r.json["data"]
    }
    private func token(_ address: String, _ chain: String?) async -> PreviewResult {
        guard PreviewTarget.isEVM(address) || PreviewTarget.isBase58(address) else { return .nothing }
        guard let key = key()?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty, key.allSatisfy({ $0.isASCII && !$0.isWhitespace }) else { return .failed }
        guard let found = await ave("/tokens?keyword=\(address)&limit=20", key) else { return .failed }
        guard let hit = Self.pick(found.list, address: address, chain: chain) else { return .nothing }
        let at = "\(ChatAPI.encode(hit["token"].text))-\(ChatAPI.encode(hit["chain"].text))"
        // 这两个缺了只是少几行字，不影响出卡片；缺了哪个记在卡片里
        async let detail = ave("/tokens/\(at)", key)
        async let contract = ave("/contracts/\(at)", key)
        return .found(.token(Self.tokenInfo(hit, detail: await detail, contract: await contract)))
    }
    /// 搜索会带回名字像的别的币：只要地址一模一样的。同一个 EVM 地址在几条链上都有时，选 24 小时成交额最大的——
    /// 别的链上多半是照抄地址的空壳，成交额接近 0
    static func pick(_ list: [JSONValue], address: String, chain: String?) -> JSONValue? {
        let evm = PreviewTarget.isEVM(address)
        let same = list.filter { let t = $0["token"].text; return !$0["chain"].text.isEmpty && (evm ? t.lowercased() == address.lowercased() : t == address) && (chain == nil || $0["chain"].text.lowercased() == chain!.lowercased()) }
        func rank(_ j: JSONValue) -> (Double, Double) { (amount(j["tx_volume_u_24h"]) ?? -1, positive(j["market_cap"]) ?? -1) }
        return same.max { rank($0) < rank($1) }
    }
    /// detail、contract：nil 或者不是一个对象 = 这一路没取到
    static func tokenInfo(_ hit: JSONValue, detail: JSONValue?, contract: JSONValue?) -> TokenInfo {
        let detail = detail ?? .null, contract = contract ?? .null, t = detail["token"]
        /// 先看详情（更全、更新），没有再看搜索结果
        func text(_ k: String) -> String { let a = t[k].text; return a.isEmpty ? hit[k].text : a }
        func either<T>(_ k: String, _ f: (JSONValue) -> T?) -> T? { f(t[k]) ?? f(hit[k]) }
        var i = TokenInfo()
        i.address = hit["token"].text; i.chain = hit["chain"].text
        i.detailMissing = !detail.isObject; i.contractMissing = !contract.isObject
        i.name = tidy(text("name"), 60); i.symbol = tidy(text("symbol"), 24); i.logo = web(text("logo_url"))
        i.intro = tidy(text("description"), 200); if i.intro.isEmpty { i.intro = tidy(text("headline_cn"), 200) }
        i.price = either("current_price_usd", positive)
        i.change24h = either("price_change_24h") { $0.number.flatMap { $0.isFinite && $0 >= -100 && $0 < 1e7 ? $0 : nil } }
        i.marketCap = either("market_cap", positive)
        if i.marketCap == nil { i.marketCap = either("fdv", positive); i.capIsFDV = i.marketCap != nil }
        i.volume24h = amount(t["token_tx_volume_usd_24h"]) ?? amount(hit["tx_volume_u_24h"])
        i.holders = either("holders", positive).map { Int($0) }
        i.buys24h = amount(t["token_buy_tx_count_24h"]).map { Int($0) }; i.sells24h = amount(t["token_sell_tx_count_24h"]).map { Int($0) }
        i.buyVolume24h = amount(t["token_buy_tx_volume_usd_24h"]); i.sellVolume24h = amount(t["token_sell_tx_volume_usd_24h"])
        // 老币的 created_at 有时是后来重新收录的日子（遇到过 2021 年的币写着 2025 年），交易对却早就有了：取最早的那个
        let pairs = detail["pairs"].list
        i.createdAt = ([t["created_at"], hit["created_at"], t["launch_at"], hit["launch_at"]] + pairs.map { $0["created_at"] }).compactMap { positive($0).map { Int($0 > 1e11 ? $0 / 1000 : $0) } }.filter { $0 > 1_400_000_000 }.min()
        // 主交易对不在列表里（或者详情没取到）：只能用接口给的数
        let main = text("main_pair"), said = either("main_pair_tvl", pool)
        if !main.isEmpty, let p = pairs.first(where: { $0["pair"].text.lowercased() == main.lowercased() }) { i.amm = tidy(p["amm"].text, 30); i.liquidity = liquidity(p, said: pool(p["tvl"]) ?? said) } else { i.liquidity = said }
        let honey = contract["is_honeypot"].number
        i.honeypot = honey == 1; i.riskKnown = honey == 0 || honey == 1      // -1 是它也没查清楚
        let sim = contract["holder_analysis"]
        if let ok = amount(sim["sell_successful"]), let bad = amount(sim["sell_failure"]), ok + bad > 0 { i.sellTest = .init(ok: Int(ok), bad: Int(bad)) }
        // 模拟卖出卖得掉、实际也没扣税：这时写的 0 才是真的 0
        let sure = honey == 0 || i.sellTest?.fine == true && (amount(sim["average_tax"]) ?? 1) < 0.1
        i.buyTax = tax(contract["buy_tax"], sure: sure); i.sellTax = tax(contract["sell_tax"], sure: sure)
        // 有的项目链接只写在 appendix 那段 JSON 字符串里
        let more = (try? JSONValue(data: Data(hit["appendix"].text.utf8))) ?? .null
        func link(_ k: String) -> String { let a = web(text(k)); return a.isEmpty ? web(more[k].text) : a }
        i.website = link("website"); i.twitter = link("twitter"); i.telegram = link("telegram")
        return i
    }
    /// 池子两边各值多少美元，加起来。接口给的 tvl 不能直接用：遇到过一个几百万的池子写着 3 后面 19 个 0
    /// 但还没毕业的内盘币（pump 这类），「池子」里有一边是还没卖出去的币，加起来会多算几十倍，接口给的倒是对的。
    /// 两种错都是往大了错，所以两个数都有时取小的；自己算不出来、算出来离谱，就用接口的。said 要先用 pool 挑过
    static func liquidity(_ p: JSONValue, said: Double? = nil) -> Double? {
        /// 储备量是币的个数，不是美元：有的币发行几百万亿个，不能拿 amount 的上限去卡，离不离谱看乘完价格的数
        func count(_ v: JSONValue) -> Double? { v.number.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } }
        guard let a = count(p["reserve0"]), let b = count(p["reserve1"]), let x = positive(p["token0_price_usd"]), let y = positive(p["token1_price_usd"]) else { return said }
        let v = a * x + b * y
        return v < 1e12 ? min(v, said ?? v) : said
    }
    /// 接口给的池子大小：一万亿美元以上的一定是错的
    private static func pool(_ v: JSONValue) -> Double? { positive(v).flatMap { $0 < 1e12 ? $0 : nil } }
    /// 接口给的就是百分数（拿税率公开的几个币对过：0.3 是 0.3%，10 是 10%）。
    /// 它没查清楚（是不是貔貅写着「不知道」）时会把税写成 0，其实有税：这种 0 不算数
    static func tax(_ v: JSONValue, sure: Bool) -> Double? { v.number.flatMap { (0...100).contains($0) && ($0 > 0 || sure) ? $0 : nil } }
    /// 0 也算有意义的数（成交额、笔数）
    private static func amount(_ v: JSONValue) -> Double? { v.number.flatMap { $0.isFinite && $0 >= 0 && $0 < 1e14 ? $0 : nil } }
    /// 大于 1e14（一百万亿）的一定是算错了：市值、价格、人数都不会有这么大
    private static func positive(_ v: JSONValue) -> Double? { amount(v).flatMap { $0 > 0 ? $0 : nil } }

    // ---- 推文 ----
    private func post(_ id: String, _ url: URL) async -> PreviewResult {
        if let r = await json("https://api.fxtwitter.com/status/\(id)"), r.json["code"].int == 200, let p = Self.postInfo(r.json["tweet"], id: id) { return .found(.post(p)) }
        guard let r = await json("https://publish.x.com/oembed?url=\(ChatAPI.encode(url.absoluteString))&omit_script=1") else { return .failed }
        if let p = Self.embedded(r.json, url: url) { return .found(.post(p)) }
        // 官方也说没有（删了、设了不公开、号没了）
        return r.status == 404 || r.status == 403 || r.status == 410 ? .nothing : .failed
    }
    static func postInfo(_ t: JSONValue, id: String) -> PostInfo? {
        let who = t["author"], handle = who["screen_name"].text
        guard PreviewTarget.isHandle(handle), let url = URL(string: "https://x.com/\(handle)/status/\(id)") else { return nil }
        var p = PostInfo(url: url)
        p.name = tidy(who["name"].text, 60); p.handle = handle; p.avatar = avatar(who["avatar_url"].text); p.text = lines(t["text"].text)
        p.verified = who["verification"]["verified"].bool; p.at = max(0, t["created_timestamp"].int)
        func count(_ k: String) -> Int? { Self.amount(t[k]).map { Int($0) } }
        p.replies = count("replies"); p.reposts = count("retweets"); p.likes = count("likes"); p.views = count("views")
        for m in t["media"]["all"].list {
            let moving = m["type"].text != "photo", pic = small(web(m[moving ? "thumbnail_url" : "url"].text))
            if moving, p.video == nil { p.video = Self.amount(m["duration"]).map { Int($0.rounded()) } ?? 0 }
            if !pic.isEmpty, p.images.count < 4 { p.images.append(PreviewImage(url: pic, width: Self.amount(m["width"]) ?? 0, height: Self.amount(m["height"]) ?? 0)) }
        }
        let q = t["quote"]
        if q.isObject, !q["author"]["screen_name"].text.isEmpty { p.quoted = .init(name: tidy(q["author"]["name"].text, 60), handle: tidy(q["author"]["screen_name"].text, 15), text: lines(q["text"].text)) }
        return p.name.isEmpty && p.text.isEmpty && p.images.isEmpty ? nil : p
    }
    /// 官方嵌入接口：只有名字和文字，没有头像、图、数字
    static func embedded(_ j: JSONValue, url: URL) -> PostInfo? {
        let html = j["html"].text, name = tidy(j["author_name"].text, 60)
        guard !name.isEmpty, let a = html.range(of: "<p"), let open = html[a.upperBound...].firstIndex(of: ">") else { return nil }
        let from = html.index(after: open), to = html.range(of: "</p>", range: from..<html.endIndex)?.lowerBound ?? html.endIndex
        // 地址以它回的为准：/i/status/ 这种链接里没有写是谁
        var p = PostInfo(url: URL(string: j["url"].text).flatMap { u in if case let .post(_, x)? = PreviewTarget.of(url: u) { return x }; return nil } ?? url)
        p.name = name; p.text = lines(PageParser.plain(html[from..<to]))
        let handle = URL(string: j["author_url"].text)?.lastPathComponent ?? ""
        if PreviewTarget.isHandle(handle) { p.handle = handle }
        return p
    }
    /// 推文配图默认给的是原图，几 MB 一张：换成小图
    static func small(_ s: String) -> String {
        guard var c = URLComponents(string: s), c.host == "pbs.twimg.com" else { return s }
        c.queryItems = (c.queryItems ?? []).filter { $0.name != "name" } + [URLQueryItem(name: "name", value: "small")]
        return c.string ?? s
    }
    /// 头像默认是 48 像素的，高分屏上糊
    static func avatar(_ s: String) -> String { web(s).replacingOccurrences(of: "_normal.", with: "_200x200.") }

    private func profile(_ handle: String, _ url: URL) async -> PreviewResult {
        guard let r = await json("https://api.fxtwitter.com/\(handle)") else { return .failed }
        // 它忙的时候会对真有其人的帐号回 404（实测过），所以 404 不能当成「没有这个人」，算没取到，过一阵再试
        let u = r.json["user"], name = u["screen_name"].text
        guard r.json["code"].int == 200, PreviewTarget.isHandle(name) else { return .failed }
        var p = PageInfo(url: URL(string: "https://x.com/\(name)") ?? url)
        p.site = "X"; p.title = "\(Self.tidy(u["name"].text, 60)) (@\(name))"
        p.detail = [Self.tidy(u["description"].text, 160), Self.amount(u["followers"]).map { "\(Self.grouped(Int($0))) 位关注者" } ?? ""].filter { !$0.isEmpty }.joined(separator: "\n")
        let face = Self.avatar(u["avatar_url"].text)
        if !face.isEmpty { p.image = PreviewImage(url: face, width: 200, height: 200) }
        return .found(.page(p))
    }
    static func grouped(_ n: Int) -> String { var s = String(n), i = s.count - 3; while i > 0 { s.insert(",", at: s.index(s.startIndex, offsetBy: i)); i -= 3 }; return s }

    // ---- 普通网页 ----
    private func page(_ url: URL) async -> PreviewResult {
        if let id = Self.youtube(url) { return await video(url, id) }
        let r: SafeFetch.Reply
        do {
            r = try await net.get(url, agent: Self.pageAgent, accept: "text/html,application/xhtml+xml,image/*;q=0.8,*/*;q=0.1", limit: .page(512 << 10)) { $0.isEmpty || $0 == "text/html" || $0 == "application/xhtml+xml" || Self.isPicture($0) }
        } catch SafeFetch.Failure.offline { return .failed
        } catch SafeFetch.Failure.blocked, SafeFetch.Failure.tooManyRedirects { return .nothing
        } catch {
            // 原本是 http 的换成 https 去取，取不到多半是它没有 https，再试也一样
            return url.scheme?.lowercased() == "http" ? .nothing : .failed
        }
        if r.status == 429 || r.status >= 500 { return .failed }
        guard (200..<300).contains(r.status), !r.data.isEmpty else { return .nothing }
        if Self.isPicture(r.mime) { return Self.picturePage(url, r).map { .found(.page($0)) } ?? .nothing }
        guard r.mime.isEmpty || r.mime.contains("html") else { return .nothing }
        return Self.pageInfo(url, PageParser(html: PageParser.decode(r.data, header: r.charset)), at: r.url).map { .found(.page($0)) } ?? .nothing
    }
    /// at：跳转以后最后到的地址，相对的图片地址从它算起
    static func pageInfo(_ url: URL, _ h: PageParser, at: URL) -> PageInfo? {
        let title = tidy(h.first("og:title", "twitter:title").isEmpty ? h.title : h.first("og:title", "twitter:title"), 200), host = site(at)
        guard !title.isEmpty, !PageParser.isWall(title), !PageParser.isWall(h.title) else { return nil }
        // X 自己的页面不登录就只有一个「X」
        if PreviewTarget.xHosts.contains(at.host ?? ""), title == "X" { return nil }
        var p = PageInfo(url: url)
        p.title = title; p.detail = tidy(h.first("og:description", "twitter:description", "description"), 300)
        p.site = tidy(h.first("og:site_name", "application-name"), 40); if p.site.isEmpty { p.site = host }
        if p.detail == p.title { p.detail = "" }
        let base = h.base.isEmpty ? at : URL(string: h.base, relativeTo: at)?.absoluteURL ?? at
        let raw = h.first("og:image:secure_url", "og:image", "og:image:url", "twitter:image", "twitter:image:src")
        if !raw.isEmpty, let u = (URL(string: raw, relativeTo: base) ?? URL(string: raw.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "", relativeTo: base))?.absoluteURL, let safe = SafeFetch.upgraded(u), SafeFetch.allowed(safe) {
            func side(_ k: String) -> Double { positive(.string(h.first(k))) ?? 0 }
            p.image = PreviewImage(url: safe.absoluteString, width: side("og:image:width"), height: side("og:image:height"))
            p.large = h.first("twitter:card").lowercased() == "summary_large_image" || p.image!.width >= 400
        }
        p.video = h.first("og:type").lowercased().hasPrefix("video") || !h.first("og:video", "og:video:url", "og:video:secure_url").isEmpty
        return p
    }
    /// 链接本身就是一张图：拿它做大图
    private static func picturePage(_ url: URL, _ r: SafeFetch.Reply) -> PageInfo? {
        guard let safe = SafeFetch.upgraded(url) else { return nil }
        var p = PageInfo(url: url); let s = size(r.data), name = tidy(r.url.lastPathComponent, 80)
        p.site = site(r.url); p.title = name.isEmpty || name == "/" ? p.site : name; p.large = true
        p.image = PreviewImage(url: safe.absoluteString, width: s?.width ?? 0, height: s?.height ?? 0)
        return p
    }
    private static func site(_ u: URL) -> String { let h = SafeFetch.host(u) ?? ""; return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h }

    /// YouTube 的标题和封面写在网页八百多 KB 以后，前 512KB 里没有：问它官方的嵌入接口，又小又准
    static func youtube(_ u: URL) -> String? {
        let p = u.path.split(separator: "/").map(String.init); var id: String?
        switch SafeFetch.host(u) ?? "" {
        case "youtu.be": id = p.first
        case "youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com":
            if p.first == "watch" { id = URLComponents(url: u, resolvingAgainstBaseURL: true)?.queryItems?.first { $0.name == "v" }?.value } else if p.count >= 2, ["shorts", "live", "embed"].contains(p[0]) { id = p[1] }
        default: break
        }
        return id.flatMap { $0.count == 11 && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") } ? $0 : nil }
    }
    private func video(_ url: URL, _ id: String) async -> PreviewResult {
        guard let r = await json("https://www.youtube.com/oembed?format=json&url=\(ChatAPI.encode("https://www.youtube.com/watch?v=\(id)"))"), r.status != 429, r.status < 500 else { return .failed }
        let title = Self.tidy(r.json["title"].text, 200)
        guard !title.isEmpty else { return .nothing }
        var p = PageInfo(url: url)
        p.site = "YouTube"; p.title = title; p.detail = Self.tidy(r.json["author_name"].text, 80); p.video = true; p.large = true
        p.image = PreviewImage(url: "https://i.ytimg.com/vi/\(id)/maxresdefault.jpg", width: 1280, height: 720)
        return .found(.page(p))
    }

    // ---- 整理文字 ----
    /// 控制字符、从右往左写的控制符：能让「moc.live」看起来像别的，还能把整行字倒过来
    private static func bad(_ c: Unicode.Scalar) -> Bool { (c.value < 32 && c != "\n" && c != "\t" && c != "\r") || (127...159).contains(c.value) || (0x202A...0x202E).contains(c.value) || (0x2066...0x2069).contains(c.value) || [0x200B, 0x200E, 0x200F, 0x061C, 0xFEFF, 0xFFFD].contains(c.value) }
    private static func clean(_ s: String) -> String { var o = ""; o.unicodeScalars.append(contentsOf: s.unicodeScalars.lazy.filter { !bad($0) }); return o }
    /// 一行字：换行和连着的空白变成一个空格，超过 max 个字截掉
    static func tidy(_ s: String, _ max: Int) -> String { cut(clean(s).split(whereSeparator: \.isWhitespace).joined(separator: " "), max) }
    /// 保留换行（推文）：最多连着空一行
    static func lines(_ s: String) -> String {
        var out = clean(s).replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        while out.contains("\n\n\n") { out = out.replacingOccurrences(of: "\n\n\n", with: "\n\n") }
        return cut(out, 2000)
    }
    private static func cut(_ s: String, _ max: Int) -> String {
        // 一个「字」上能叠几万个附加符号，按字数截不住它，所以先按码位截一刀
        let t = s.unicodeScalars.count > max * 8 ? String(String.UnicodeScalarView(s.unicodeScalars.prefix(max * 8))) : s
        return t.count > max ? t.prefix(max - 1).trimmingCharacters(in: .whitespaces) + "…" : t
    }
    /// 只收 http/https 的链接，别的（javascript: 之类）当没有
    static func web(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.utf8.count <= 2048, let u = URL(string: t), ["http", "https"].contains(u.scheme?.lowercased() ?? ""), u.host?.isEmpty == false else { return "" }
        return t
    }
}

/// 同一件事同时只做一次，后来的人等着拿同一份结果。不是缓存：做完就忘
private actor Flights<Key: Hashable & Sendable, Value: Sendable> {
    private var going: [Key: Task<Value, Never>] = [:]
    /// 单独开一个任务去做：第一个来问的人不等了（气泡滚出屏幕），别的人还能拿到
    func run(_ k: Key, _ work: @escaping @Sendable () async -> Value) async -> Value {
        if let t = going[k] { return await t.value }
        let t = Task { await work() }; going[k] = t
        let v = await t.value; going[k] = nil
        return v
    }
}
/// 同时最多放几个进去，其余按先后排队
private actor Gate {
    private var free: Int, line: [CheckedContinuation<Void, Never>] = []
    init(_ n: Int) { free = n }
    private func enter() async { if free > 0 { free -= 1 } else { await withCheckedContinuation { line.append($0) } } }
    private func leave() { if line.isEmpty { free += 1 } else { line.removeFirst().resume() } }
    nonisolated func run<T: Sendable>(_ work: @Sendable () async -> T) async -> T { await enter(); let r = await work(); await leave(); return r }
}
