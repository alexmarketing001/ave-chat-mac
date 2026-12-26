import Foundation
import ImageIO
import Testing
@testable import ChatCore

/// 预览用的假网络。和「接口」那组的 Stub 分开：两组测试会同时跑，共用一份会互相串
private final class Web: URLProtocol, @unchecked Sendable {
    struct Page { var status = 200, type = "application/json", body = Data(), headers: [String: String] = [:], error: URLError?, chunk = 0, delay = 0.0 }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var handler: @Sendable (URL) -> Page = { _ in Page() }
    nonisolated(unsafe) private static var log: [URLRequest] = []
    nonisolated(unsafe) private static var handed = 0, busy = 0, top = 0
    static func reset(_ h: @escaping @Sendable (URL) -> Page) { lock.withLock { handler = h; log = []; handed = 0; busy = 0; top = 0 } }
    static var seen: [URLRequest] { lock.withLock { log } }
    static var urls: [String] { seen.map { $0.url!.absoluteString } }
    static var bytes: Int { lock.withLock { handed } }
    static var most: Int { lock.withLock { top } }
    private let stopLock = NSLock(); private var stopped = false
    override class func canInit(with r: URLRequest) -> Bool { true }
    override class func canonicalRequest(for r: URLRequest) -> URLRequest { r }
    override func stopLoading() { stopLock.withLock { stopped = true } }
    override func startLoading() {
        let p = Self.lock.withLock { () -> Page in Self.log.append(request); Self.busy += 1; Self.top = max(Self.top, Self.busy); return Self.handler(request.url!) }
        DispatchQueue.global().asyncAfter(deadline: .now() + p.delay) { [self] in
            defer { Self.lock.withLock { Self.busy -= 1 } }
            if let e = p.error { client?.urlProtocol(self, didFailWithError: e); return }
            var h = p.headers; if !p.type.isEmpty { h["Content-Type"] = p.type }
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: p.status, httpVersion: "HTTP/1.1", headerFields: h)!, cacheStoragePolicy: .notAllowed)
            // chunk > 0：没完没了地给，直到对方不要了（最多 40 MB，别真把测试撑爆）
            if p.chunk > 0 {
                while !stopLock.withLock({ stopped }), Self.bytes < 40 << 20 { client?.urlProtocol(self, didLoad: Data(count: p.chunk)); Self.lock.withLock { Self.handed += p.chunk }; usleep(300) }
            } else { client?.urlProtocol(self, didLoad: p.body) }
            client?.urlProtocolDidFinishLoading(self)
        }
    }
}
private func json(_ s: String, _ status: Int = 200) -> Web.Page { Web.Page(status: status, body: Data(s.utf8)) }
private func html(_ s: String, type: String = "text/html; charset=utf-8", status: Int = 200) -> Web.Page { Web.Page(status: status, type: type, body: Data(s.utf8)) }
private func jump(_ to: String) -> Web.Page { Web.Page(status: 302, type: "text/html", headers: ["Location": to]) }
private let SECRET = "test-key-not-real"
private func net(seconds: Double = 12, dns: @escaping SafeFetch.Resolver = { _ in ["93.184.216.34"] }) -> SafeFetch { SafeFetch(protocols: [Web.self], seconds: seconds, resolve: dns) }
private func live(key: String? = SECRET, dns: @escaping SafeFetch.Resolver = { _ in ["93.184.216.34"] }, _ h: @escaping @Sendable (URL) -> Web.Page) -> LivePreviews { Web.reset(h); return LivePreviews(key: { key }, net: net(dns: dns)) }
private func target(_ s: String) -> PreviewTarget? { URL(string: s).flatMap(PreviewTarget.of(url:)) }

private let EVM = "0x6982508145454Ce325dDbE47a25d4ec3d2311933", SOL = "So11111111111111111111111111111111111111112"
private let PNG = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!
/// 真画一张纯黑的（黑白图，几千像素见方也就几十 KB）
private func drawn(_ type: String, _ w: Int = 16, _ h: Int = 16) -> Data {
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!, out = NSMutableData()
    if let to = CGImageDestinationCreateWithData(out, type as CFString, 1, nil) { CGImageDestinationAddImage(to, c.makeImage()!, nil); CGImageDestinationFinalize(to) }
    return out as Data
}

@Suite struct 链接识别 {
    @Test func 代币链接() {
        for h in ["ave.ai", "www.ave.ai", "pro.ave.ai"] { #expect(target("https://\(h)/token/\(EVM)-bsc?from=Default") == .token(address: EVM, chain: "bsc")) }
        #expect(target("https://pump.fun/coin/\(SOL)") == .token(address: SOL, chain: "solana"))
        #expect(target("https://gmgn.ai/sol/token/\(SOL)") == .token(address: SOL, chain: "solana"))
        #expect(target("https://gmgn.ai/sol/token/AbC123_\(SOL)?x=1") == .token(address: SOL, chain: "solana"))
        #expect(target("https://gmgn.ai/base/token/\(EVM)") == .token(address: EVM, chain: "base"))
        // 地址不像真的、链对不上的，当普通网页
        for s in ["https://ave.ai/token/0x123-bsc", "https://ave.ai/token/\(EVM)", "https://ave.ai/token/\(EVM)-solana", "https://ave.ai/", "https://pump.fun/board", "https://pump.fun/coin/\(EVM)", "https://gmgn.ai/eth/token/hello", "https://evil-ave.ai/token/\(EVM)-bsc"] { #expect(target(s) == .page(URL(string: s)!), "\(s)") }
    }
    @Test func 推文() {
        let want = PreviewTarget.post(id: "20", url: URL(string: "https://x.com/jack/status/20")!)
        for h in ["x.com", "www.x.com", "mobile.x.com", "twitter.com", "www.twitter.com", "mobile.twitter.com", "fxtwitter.com", "vxtwitter.com", "fixupx.com"] { #expect(target("https://\(h)/jack/status/20/photo/1?s=20&t=abc#x") == want, "\(h)") }
        #expect(target("http://twitter.com/jack/status/20") == want)
        for s in ["https://x.com/i/status/20", "https://x.com/i/web/status/20"] { #expect(target(s) == .post(id: "20", url: URL(string: "https://x.com/i/status/20")!)) }
        for s in ["https://x.com/jack/status/abc", "https://x.com/jack/status", "https://notx.com/jack/status/20", "https://x.com/jack/status/２０"] { if case .post = target(s) { Issue.record("不该当推文：\(s)") } }
    }
    @Test func 主页() {
        #expect(target("https://twitter.com/jack?lang=zh") == .profile(handle: "jack", url: URL(string: "https://x.com/jack")!))
        for s in ["home", "explore", "search", "i", "settings", "intent", "share", "hashtag", "messages", "notifications", "login", "Home", "a-b", "abcdefghij123456", "jack/followers", ""] { if case .profile = target("https://x.com/\(s)") { Issue.record("不该当主页：\(s)") } }
    }
    @Test func 普通网页和不预览的() {
        for s in ["https://example.com/a?b=1", "http://example.com:80/", "https://example.com:443/x", "https://example.com/a.png", "https://example.com/v1.2", "https://example.zip/"] { #expect(target(s) == .page(URL(string: s)!), "\(s)") }
        for s in ["https://example.com/a.ZIP", "https://example.com/a.pdf?x=1", "https://example.com/a.dmg", "https://example.com/a.mp4", "ftp://example.com/", "mailto:a@example.com", "javascript:alert(1)", "https://u:p@example.com/", "https://example.com:8443/", "http://localhost/", "http://192.168.1.1/admin", "https://router/"] { #expect(target(s) == nil, "\(s)") }
    }
}

@Suite struct 哪些地址不能去 {
    @Test func 私有地址的各种写法() {
        for h in ["localhost", "LOCALHOST", "localhost.", "a.localhost", "printer.local", "x.internal", "nas.lan", "router", "127.0.0.1", "127.0.0.1.", "127.1", "0177.0.0.1", "0x7f.0.0.1", "0x7f000001", "0x7f.1", "2130706433", "0.0.0.0", "10.1.2.3", "10.1", "172.16.0.1", "172.31.255.255", "192.168.1.1", "169.254.169.254",
                  "100.64.0.1", "192.0.0.1", "192.0.2.1", "198.18.0.1", "198.19.255.255", "198.51.100.1", "203.0.113.9", "224.0.0.1", "240.0.0.1", "255.255.255.255", "127。0。0。1",
                  "[::1]", "[::]", "[::ffff:127.0.0.1]", "[::ffff:7f00:1]", "[::ffff:10.0.0.1]", "[::127.0.0.1]", "[fe80::1]", "[fc00::1]", "[fd12:3456::1]", "[fec0::1]", "[ff02::1]", "[2001:db8::1]", "[2001::1]", "[64:ff9b::7f00:1]", "[64:ff9b::10.0.0.1]", "[2002:7f00:1::]", "[2002:c0a8:101::1]"] {
            for s in ["http", "https"] { if let u = URL(string: "\(s)://\(h)/x"), let up = SafeFetch.upgraded(u) { #expect(!SafeFetch.allowed(up), "\(h)") } }
        }
        for s in ["http://example.com/", "https://u@example.com/", "https://u:p@example.com/", "https://example.com:8080/", "https://example.com:80/", "file:///etc/passwd", "ftp://example.com/", "https:///x"] { #expect(!SafeFetch.allowed(URL(string: s)!), "\(s)") }
        for s in ["https://example.com/", "https://example.com:443/", "https://8.8.8.8/", "https://172.32.0.1/", "https://100.128.0.1/", "https://[2606:4700::1111]/", "https://中文.com/", "https://local.example.com/", "https://a_b.example.com./"] { #expect(SafeFetch.allowed(URL(string: s)!), "\(s)") }
    }
    @Test func 解析结果() {
        for ip in ["127.0.0.1", "10.0.0.1", "192.168.0.1", "169.254.169.254", "::1", "fe80::1%en0", "fd00::1", "::ffff:192.168.0.1", "64:ff9b::a00:1", "乱写"] { #expect(SafeFetch.isPrivate(ip, resolved: true), "\(ip)") }
        // Clash 这类代理的假地址：解析出来的放行，直接写在链接里的不去
        for ip in ["198.18.0.7", "198.19.1.1", "::ffff:198.18.0.7"] { #expect(!SafeFetch.isPrivate(ip, resolved: true) && SafeFetch.isPrivate(ip), "\(ip)") }
        for ip in ["198.17.0.1", "198.20.0.1", "2606:4700::1111", "64:ff9b::808:808"] { #expect(!SafeFetch.isPrivate(ip), "\(ip)") }
    }
}

@Suite(.serialized) struct 链接预览 {
    // ---- 安全 ----
    private func get(_ s: String, headers: [String: String] = [:], follow: Bool = true, limit: SafeFetch.Limit = .fail(1 << 20), seconds: Double = 12, dns: @escaping SafeFetch.Resolver = { _ in ["93.184.216.34"] }) async -> Result<SafeFetch.Reply, SafeFetch.Failure> {
        do { return .success(try await net(seconds: seconds, dns: dns).get(URL(string: s)!, agent: "a", accept: "*/*", headers: headers, follow: follow, limit: limit)) } catch { return .failure(error as? SafeFetch.Failure ?? .network) }
    }
    private func why(_ r: Result<SafeFetch.Reply, SafeFetch.Failure>) -> SafeFetch.Failure? { if case let .failure(f) = r { return f }; return nil }

    @Test func 内网不去() async {
        Web.reset { _ in html("内网页面") }
        for s in ["http://127.0.0.1/", "https://localhost/", "https://[::1]/", "https://169.254.169.254/latest/meta-data"] { #expect(why(await get(s)) == .blocked, "\(s)") }
        // 名字看着正常，解析出来有一个是内网的
        #expect(why(await get("https://rebind.example.com/", dns: { _ in ["93.184.216.34", "192.168.1.1"] })) == .blocked)
        #expect(Web.seen.isEmpty, "一个请求都不该发")
        #expect(why(await get("https://fake-ip.example.com/", dns: { _ in ["198.18.3.4"] })) == nil, "Clash 的假地址要放行")
        #expect(why(await get("https://no-dns.example.com/", dns: { _ in [] })) == nil)
    }
    @Test func 跳到内网就停() async {
        for to in ["https://127.0.0.1/admin", "http://192.168.1.1/", "//localhost/x", "https://0x7f000001/", "file:///etc/passwd", "https://inner.example.com/", "https://a:b@example.com/", "https://example.com:22/"] {
            Web.reset { $0.host == "example.com" ? jump(to) : html("不该到这") }
            #expect(why(await get("https://example.com/", dns: { $0 == "inner.example.com" ? ["10.0.0.8"] : ["93.184.216.34"] })) == .blocked, "\(to)")
            #expect(Web.seen.count == 1, "\(to)")
        }
    }
    @Test func 跳转有次数上限也不带东西走() async throws {
        Web.reset { u in jump("/\(u.absoluteString.count)x") }
        #expect(why(await get("https://example.com/")) == .tooManyRedirects)
        #expect(Web.seen.count == 6)
        Web.reset { $0.host == "example.com" ? Web.Page(status: 302, type: "", headers: ["Location": "http://other.example.org/a", "Set-Cookie": "sid=1; Domain=example.com; Path=/"]) : html("到了") }
        let r = try await get("https://example.com/", headers: ["X-API-KEY": SECRET]).get()
        #expect(r.url.absoluteString == "https://other.example.org/a" && String(decoding: r.data, as: UTF8.self) == "到了", "http 的下一跳换成 https")
        let last = try #require(Web.seen.last)
        for h in ["X-API-KEY", "Cookie", "Referer", "Authorization"] { #expect(last.value(forHTTPHeaderField: h) == nil, "\(h)") }
        _ = await get("https://example.com/"); #expect(Web.seen.allSatisfy { $0.value(forHTTPHeaderField: "Cookie") == nil }, "不存 Cookie")
    }
    @Test func 太大就停() async throws {
        Web.reset { _ in Web.Page(type: "text/html", chunk: 64 << 10) }
        #expect(why(await get("https://example.com/", limit: .fail(1 << 20))) == .tooLarge)
        #expect(Web.bytes < 20 << 20, "收了 \(Web.bytes)")
        Web.reset { _ in Web.Page(type: "text/html", chunk: 64 << 10) }
        let cut = try await get("https://example.com/", limit: .page(512 << 10)).get(); #expect(cut.data.count == 512 << 10)
        Web.reset { _ in Web.Page(type: "image/png", body: Data(count: 10), headers: ["Content-Length": "99999999"]) }
        #expect(why(await get("https://example.com/")) == .tooLarge, "报的长度就超了，不用收")
        // 网页收到 </head> 就够了
        Web.reset { _ in html("<head><title>a</title></head>" + String(repeating: "x", count: 1000)) }
        let head = try await get("https://example.com/", limit: .page(1 << 20)).get(); #expect(String(decoding: head.data, as: UTF8.self).contains("</head>"))
    }
    /// 系统会先把压缩的正文整块解开才交给我们，几百字节能解出几百 MB，「边收边数」拦不住
    @Test func 压缩过的正文不收() async throws {
        for (how, limit) in [("gzip", SafeFetch.Limit.fail(1 << 20)), ("br", .page(512 << 10)), ("GZIP", .page(512 << 10)), ("deflate", .fail(1 << 20)), ("identity, gzip", .fail(1 << 20)), ("zstd", .fail(1 << 20))] {
            Web.reset { _ in Web.Page(type: "text/html", body: Data("<title>a</title>".utf8), headers: ["Content-Encoding": how]) }
            #expect(why(await get("https://example.com/", limit: limit)) == .network, "\(how)")
        }
        #expect(Web.seen.allSatisfy { $0.value(forHTTPHeaderField: "Accept-Encoding") == "identity" }, "先说好不要压缩")
        for how in ["identity", " Identity ", ""] {
            Web.reset { _ in Web.Page(type: "text/html", body: Data("好".utf8), headers: ["Content-Encoding": how]) }
            #expect(try await get("https://example.com/").get().data == Data("好".utf8), "「\(how)」就是没压缩")
        }
        // 正文本来就不收的（跳转、404）不受影响：跳转照跟，状态照给
        Web.reset { $0.host == "example.com" ? Web.Page(status: 302, type: "text/html", headers: ["Location": "https://b.example.org/", "Content-Encoding": "gzip"]) : Web.Page(status: 404, type: "text/html", headers: ["Content-Encoding": "br"]) }
        #expect(try await get("https://example.com/").get().status == 404)
        #expect(Web.seen.count == 2 && Web.seen.allSatisfy { $0.value(forHTTPHeaderField: "Accept-Encoding") == "identity" })
        #expect(await live { _ in Web.Page(type: "image/png", body: PNG, headers: ["Content-Encoding": "gzip"]) }.image("https://example.com/a.png") == nil)
    }
    /// 自签的 example.com 证书，里面写着「签发我的证书去 http://127.0.0.1:18099/ 拿」
    private static let cert = "MIIBxTCCAWqgAwIBAgIURcwVxGbTKXLSVzCCgxDkY6ME080wCgYIKoZIzj0EAwIwFjEUMBIGA1UEAwwLZXhhbXBsZS5jb20wHhcNMjYxMjI1MDkzMTEwWhcNMjcxMDIxMDkzMTEwWjAWMRQwEgYDVQQDDAtleGFtcGxlLmNvbTBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IABAyFlTv3GSZs9adVQ5J90VI0ciRp4vE+ZOq6H1fDa2KEMwM5Vz0LrXixz5S5o37Qx0EOyaQ8cc9webd+MrAU5eejgZUwgZIwFgYDVR0RBA8wDYILZXhhbXBsZS5jb20wEwYDVR0lBAwwCgYIKwYBBQUHAwEwCQYDVR0TBAIwADA5BggrBgEFBQcBAQQtMCswKQYIKwYBBQUHMAKGHWh0dHA6Ly8xMjcuMC4wLjE6MTgwOTkvY2EuY2VyMB0GA1UdDgQWBBTM2kEFEKYSclYh5GHJn1dONzAANjAKBggqhkjOPQQDAgNJADBGAiEA8s0RFBvFST3F0xIM1T0HI2e+xtv7sx40VHX44CTlvpMCIQCdSAFp48hspMtNMxVuSY5AHwzCIRir76ohG96JXUebZA=="
    @Test func 证书自己验而且不替它上网() throws {
        let c = try #require(SecCertificateCreateWithData(nil, Data(base64Encoded: Self.cert)! as CFData))
        func trust(_ host: String, anchored: Bool) throws -> SecTrust {
            var t: SecTrust?; SecTrustCreateWithCertificates(c, SecPolicyCreateSSL(true, host as CFString), &t)
            let x = try #require(t); SecTrustSetVerifyDate(x, Date(timeIntervalSince1970: 1_799_000_000) as CFDate)
            if anchored { SecTrustSetAnchorCertificates(x, [c] as CFArray) }
            return x
        }
        let good = try trust("example.com", anchored: true); #expect(SafeFetch.trusted(good))
        var may = DarwinBoolean(true); SecTrustGetNetworkFetchAllowed(good, &may); #expect(!may.boolValue, "证书里写的地址不许去")
        #expect(!SafeFetch.trusted(try trust("example.com", anchored: false)), "没人担保的")
        #expect(!SafeFetch.trusted(try trust("other.example.org", anchored: true)), "主机名对不上的")
        let late = try trust("example.com", anchored: true); SecTrustSetVerifyDate(late, Date(timeIntervalSince1970: 1_900_000_000) as CFDate); #expect(!SafeFetch.trusted(late), "过期的")
    }
    @Test func 有总时限() async {
        Web.reset { _ in Web.Page(type: "text/html", body: Data("慢".utf8), delay: 3) }
        let t = Date()
        #expect(why(await get("https://example.com/", seconds: 0.4)) == .timedOut)
        #expect(Date().timeIntervalSince(t) < 2.5)
    }

    // ---- 代币 ----
    private static let search = #"""
        {"status":1,"data":[
        {"token":"0x6982508145454ce325ddbe47a25d4ec3d2311933","chain":"pulsechain","name":"Pepe","symbol":"PEPE","tx_volume_u_24h":"20947.9","market_cap":"785931","main_pair":"0xb"},
        {"token":"0x6982508145454ce325ddbe47a25d4ec3d2311933","chain":"eth","name":" Pe\npe ","symbol":"PEPE","logo_url":"https://img.example.com/p.webp","current_price_usd":"0.0000039386","price_change_24h":"0.09","market_cap":"1629683714.2","fdv":"1","tvl":"30945471168112853000","main_pair":"0xA","tx_volume_u_24h":"688715.1","holders":591926,"created_at":1760422080,"launch_at":null,"description":"","website":"javascript:alert(1)","twitter":null,"appendix":"{\"twitter\":\"https://x.com/pepe\",\"website\":\"https://www.example.com/\"}"},
        {"token":"0x6982508145454ce325ddbe47a25d4ec3d2311933","chain":"unichain","name":"Pepe","symbol":"PEPE","tx_volume_u_24h":null},
        {"token":"0x1111111111111111111111111111111111111111","chain":"bsc","name":"Fake Pepe","symbol":"PEPE","tx_volume_u_24h":"99999999"}]}
        """#
    private static let detail = #"""
        {"status":1,"data":{"token":{"token":"0x6982508145454ce325ddbe47a25d4ec3d2311933","token_tx_volume_usd_24h":"629229.1","token_buy_tx_count_24h":316,"token_sell_tx_count_24h":"340","token_buy_tx_volume_usd_24h":"271494.5","token_sell_tx_volume_usd_24h":"357734.6","headline_cn":"第一只青蛙币"},
        "pairs":[{"pair":"0xc","amm":"other","reserve0":"1","reserve1":"1","token0_price_usd":"1","token1_price_usd":"1","created_at":1690000000},{"pair":"0xa","amm":"uniswapv2","reserve0":"3000000000000","reserve1":"7500","token0_price_usd":"0.000004","token1_price_usd":"1600","created_at":1681492871}]}}
        """#
    @Test func 代币选对链也拼得全() async throws {
        let s = live { u in u.path == "/v2/tokens" ? json(Self.search) : u.path.hasPrefix("/v2/tokens/") ? json(Self.detail) : json(#"{"status":1,"data":{"is_honeypot":0,"buy_tax":0,"sell_tax":"3.5"}}"#) }
        guard case let .found(.token(i)) = await s.preview(.token(address: EVM, chain: nil)) else { Issue.record("没有卡片"); return }
        #expect(i.chain == "eth" && i.address == EVM.lowercased() && i.name == "Pe pe" && i.symbol == "PEPE" && i.logo == "https://img.example.com/p.webp")
        #expect(i.price == 0.0000039386 && i.change24h == 0.09 && i.marketCap == 1629683714.2 && i.volume24h == 629229.1 && i.holders == 591926)
        #expect(i.liquidity == 3_000_000_000_000 * 0.000004 + 7500 * 1600 && i.amm == "uniswapv2", "用储备量算，不用 tvl")
        #expect(i.buys24h == 316 && i.sells24h == 340 && i.buyVolume24h == 271494.5 && i.sellVolume24h == 357734.6)
        #expect(i.intro == "第一只青蛙币" && i.website == "https://www.example.com/" && i.twitter == "https://x.com/pepe" && i.telegram.isEmpty)
        #expect(i.riskKnown && !i.capIsFDV && !i.detailMissing && !i.contractMissing, "都取到了，也查过没事")
        #expect(!i.honeypot && i.buyTax == 0 && i.sellTax == 3.5 && i.createdAt == 1681492871, "收录日期比交易对还晚，取早的")
        #expect(i.webURL?.absoluteString == "https://ave.ai/token/\(EVM.lowercased())-eth")
        #expect(Web.seen.count == 3 && Web.seen.allSatisfy { $0.url?.host == "prod.ave-api.com" && $0.value(forHTTPHeaderField: "X-API-KEY") == SECRET && !$0.url!.absoluteString.contains(SECRET) })
        guard case let .found(.token(b)) = await s.preview(.token(address: EVM, chain: "pulsechain")) else { Issue.record("没有卡片"); return }
        #expect(b.chain == "pulsechain", "链接里写了哪条链就用哪条")
        #expect(await s.preview(.token(address: EVM, chain: "base")) == .nothing)
    }
    @Test func 代币缺东少西和离谱的数() async throws {
        func info(_ hit: String, _ detail: String = "{}", _ contract: String = "{}") throws -> TokenInfo { LivePreviews.tokenInfo(try JSONValue(data: Data(hit.utf8)), detail: try JSONValue(data: Data(detail.utf8)), contract: try JSONValue(data: Data(contract.utf8))) }
        let e = try info(#"{"token":"a","chain":"bsc","current_price_usd":"0","price_change_24h":"","market_cap":"1e300","fdv":"-5","holders":null,"tx_volume_u_24h":"nan","created_at":"","main_pair":null}"#)
        #expect(e.price == nil && e.change24h == nil && e.marketCap == nil && e.holders == nil && e.volume24h == nil && e.createdAt == nil && e.liquidity == nil && e.buys24h == nil && e.buyTax == nil && !e.honeypot && e.name.isEmpty)
        let f = try info(#"{"token":"a","chain":"bsc","market_cap":"inf","fdv":"500"}"#); #expect(f.marketCap == 500 && f.capIsFDV, "拿完全稀释估值顶上的要说清楚")
        #expect(try !e.capIsFDV && !info(#"{"token":"a","chain":"bsc","market_cap":"400","fdv":"500"}"#).capIsFDV)
        #expect(try info(#"{"token":"a","chain":"bsc","tx_volume_u_24h":"0"}"#).volume24h == 0, "真的是 0 就写 0")
        let pair = #""main_pair":"P""#
        #expect(try info(#"{"token":"a","chain":"bsc",\#(pair)}"#, #"{"pairs":[{"pair":"p","amm":"v2","reserve0":"5","reserve1":null,"token0_price_usd":"1","token1_price_usd":"1"}]}"#).liquidity == nil)
        #expect(try info(#"{"token":"a","chain":"bsc",\#(pair)}"#, #"{"pairs":[{"pair":"p","amm":"v2","reserve0":"9e13","reserve1":"1","token0_price_usd":"1","token1_price_usd":"1"}]}"#).liquidity == nil)
        // 内盘币：储备里算上了还没卖出去的币，取接口给的小数；接口给的离谱时用算的
        func curve(_ tvl: String) throws -> Double? { try info(#"{"token":"a","chain":"solana","main_pair_tvl":\#(tvl),\#(pair)}"#, #"{"pairs":[{"pair":"p","amm":"pump","reserve0":"900000000","reserve1":"2","token0_price_usd":"0.0000004","token1_price_usd":"12"}]}"#).liquidity }
        #expect(try curve("\"8.5\"") == 8.5 && curve("30945471168112853000") == 384 && curve("0") == 384 && curve("null") == 384)
        // 储备量是币的个数，不是美元：发行量特别大的币（几百万亿个）也有流动性
        func pool(_ reserve: String, _ price: String, hit: String = #""x":0"#, pair name: String = "p", tvl: String = "null") throws -> Double? { try info(#"{"token":"a","chain":"bsc",\#(hit),\#(pair)}"#, #"{"pairs":[{"pair":"\#(name)","amm":"v2","tvl":\#(tvl),"reserve0":"\#(reserve)","reserve1":"10","token0_price_usd":"\#(price)","token1_price_usd":"600"}]}"#).liquidity }
        #expect(try pool("4e17", "0.00000000000002") == 14_000)
        for bad in ["nan", "inf", "-5", ""] { #expect(try pool(bad, "1") == nil, "\(bad)") }
        #expect(try pool("4e17", "1") == nil, "算出来离谱，接口也没给")
        // 算不出来、算出来离谱、主交易对不在列表里：接口给的数正常就用它
        let said = #""main_pair_tvl":"52000""#, wild = #""main_pair_tvl":30945471168112853000"#
        #expect(try pool("4e17", "1", hit: said) == 52_000 && pool("", "1", hit: said) == 52_000 && pool("5", "1", hit: said, pair: "z") == 52_000)
        #expect(try pool("", "1", tvl: "\"777\"") == 777 && pool("", "1", hit: said, tvl: "5e13") == 52_000, "先看交易对自己的，离谱就看下一个")
        #expect(try pool("4e17", "1", hit: wild) == nil && pool("", "1", hit: wild) == nil && pool("5", "1", hit: wild, pair: "z") == nil && pool("", "1", hit: #""main_pair_tvl":0"#) == nil && pool("", "1", hit: #""main_pair_tvl":1e12"#) == nil)
        let h = try info("{}", "{}", #"{"is_honeypot":1,"buy_tax":"5","sell_tax":100}"#); #expect(h.honeypot && h.riskKnown && h.buyTax == 5 && h.sellTax == 100)
        let u = try info("{}", "{}", #"{"is_honeypot":-1,"buy_tax":0,"sell_tax":0.3}"#); #expect(!u.honeypot && u.buyTax == nil && u.sellTax == 0.3, "没查清楚时的 0 不算数")
        #expect(!u.riskKnown && !u.contractMissing, "取到了，但它也说不准")
        // 它几乎总说不知道，但给了模拟卖出的结果
        let s = try info("{}", "{}", #"{"is_honeypot":-1,"buy_tax":0,"sell_tax":0,"holder_analysis":{"average_tax":0,"sell_failure":17,"sell_successful":3726,"simulate_holders":3743}}"#)
        #expect(s.sellTest == .init(ok: 3726, bad: 17) && !s.riskKnown && s.buyTax == 0 && s.sellTax == 0, "卖得掉、实际没扣税：0 是真的 0")
        let q = try info("{}", "{}", #"{"is_honeypot":-1,"buy_tax":0,"sell_tax":3,"holder_analysis":{"average_tax":2.99,"sell_failure":3,"sell_successful":11486}}"#); #expect(q.buyTax == nil && q.sellTax == 3)
        for c in [#"{"holder_analysis":null}"#, #"{"holder_analysis":{}}"#, #"{"holder_analysis":{"sell_successful":0,"sell_failure":0}}"#, #"{"holder_analysis":"x"}"#] { #expect(try info("{}", "{}", c).sellTest == nil, "\(c)") }
        for c in ["{}", #"{"is_honeypot":null}"#, #"{"is_honeypot":""}"#, #"{"is_honeypot":2}"#] { let n = try info("{}", "{}", c); #expect(!n.riskKnown && !n.contractMissing && !n.honeypot, "\(c)") }
        #expect(try info("{}", "{}", #"{"is_honeypot":0,"buy_tax":-1,"sell_tax":101}"#).buyTax == nil)
        #expect(try info(#"{"description":"a\n\n b\u202e \#(String(repeating: "字", count: 300))"}"#).intro.count == 200)
        #expect(try info(#"{"symbol":"A\#(String(repeating: "\\u0301", count: 5000))"}"#).symbol.unicodeScalars.count <= 200, "一个字上叠几千个符号")
    }
    /// 三路里有一路没取到，别的照常；没取到哪一路要说出来，刷新时才知道该沿用上一次的
    @Test func 详情和合约各自没取到() async throws {
        let safe = #"{"status":1,"data":{"is_honeypot":0,"buy_tax":0,"sell_tax":0}}"#
        func ask(detail: Web.Page, contract: Web.Page) async throws -> TokenInfo {
            let s = live { u in u.path == "/v2/tokens" ? json(Self.search) : u.path.hasPrefix("/v2/tokens/") ? detail : contract }
            guard case let .found(.token(i)) = await s.preview(.token(address: EVM, chain: nil)) else { throw URLError(.unknown) }
            return i
        }
        for (n, bad) in [Web.Page(error: URLError(.networkConnectionLost)), json("{}", 429), json("<html>", 502), json("不是 JSON"), json(#"{"status":0,"msg":"busy"}"#), json(#"{"status":1,"data":null}"#)].enumerated() {
            let c = try await ask(detail: json(Self.detail), contract: bad)
            #expect(c.contractMissing && !c.riskKnown && !c.honeypot && c.buyTax == nil && !c.detailMissing && c.buys24h == 316, "第 \(n) 种")
            let d = try await ask(detail: bad, contract: json(safe))
            #expect(d.detailMissing && d.buys24h == nil && !d.contractMissing && d.riskKnown && d.buyTax == 0, "第 \(n) 种")
        }
    }
    @Test func 刷新时沿用上一次的() {
        func info(_ set: (inout TokenInfo) -> Void) -> TokenInfo { var i = TokenInfo(); i.address = "a"; i.chain = "bsc"; set(&i); return i }
        let old = info { $0.price = 1; $0.honeypot = true; $0.riskKnown = true; $0.buyTax = 5; $0.sellTax = 99; $0.liquidity = 700; $0.amm = "v2"; $0.buys24h = 3; $0.sells24h = 4; $0.buyVolume24h = 30; $0.sellVolume24h = 40; $0.intro = "旧简介" }
        // 合约那一路失败一次，貔貅提醒不能跟着没了
        let a = info { $0.price = 2; $0.contractMissing = true; $0.liquidity = 800; $0.intro = "新简介" }.keeping(old)
        #expect(a.honeypot && a.riskKnown && a.buyTax == 5 && a.sellTax == 99 && !a.contractMissing && a.price == 2 && a.liquidity == 800 && a.intro == "新简介")
        #expect(info { $0.contractMissing = true }.keeping(a).honeypot, "连着失败也一直记得")
        let b = info { $0.price = 2; $0.detailMissing = true; $0.riskKnown = true }.keeping(old)
        #expect(!b.honeypot && b.riskKnown && b.sellTax == nil, "这次查到了就以这次为准")
        #expect(b.price == 2 && b.liquidity == 700 && b.amm == "v2" && b.buys24h == 3 && b.sells24h == 4 && b.buyVolume24h == 30 && b.sellVolume24h == 40 && b.intro == "旧简介" && !b.detailMissing)
        // 都取到了：旧的一个都不带过来
        let fresh = info { $0.price = 2 }; #expect(fresh.keeping(old) == fresh)
        // 上一次也没取到：没有可沿用的，仍然算没取到
        let none = info { $0.contractMissing = true; $0.detailMissing = true }; #expect(none.keeping(none) == none)
        // 同一个地址在别的链上是另一个币
        var other = none; other.chain = "eth"; #expect(other.keeping(old) == other)
        other = none; other.address = "b"; #expect(other.keeping(old) == other)
    }
    @Test func 代币取不到的几种() async {
        let ask = PreviewTarget.token(address: EVM, chain: nil)
        for k in [nil, "", "  ", "a\nb"] { #expect(await live(key: k) { _ in json("{}") }.preview(ask) == .failed); #expect(Web.seen.isEmpty, "没有 key 就不问") }
        #expect(await live { _ in json(#"{"status":1,"msg":"SUCCESS: token not found","data":[]}"#) }.preview(ask) == .nothing)
        #expect(await live { _ in json(#"{"status":0,"data":[]}"#) }.preview(ask) == .failed)
        #expect(await live { _ in json("{}", 429) }.preview(ask) == .failed)
        #expect(await live { _ in Web.Page(error: URLError(.notConnectedToInternet)) }.preview(ask) == .failed)
        // 详情和合约都坏了：搜索到的照样出卡片
        guard case let .found(.token(i)) = await live({ $0.path == "/v2/tokens" ? json(Self.search) : json("<html>", 500) }).preview(ask) else { Issue.record("没有卡片"); return }
        #expect(i.chain == "eth" && i.volume24h == 688715.1 && i.liquidity == nil && i.buyTax == nil && i.detailMissing && i.contractMissing && !i.riskKnown)
        // Solana 的地址分大小写
        let s = live { $0.path == "/v2/tokens" ? json(#"{"status":1,"data":[{"token":"\#(SOL.lowercased())","chain":"solana","name":"x"}]}"#) : json("{}") }
        #expect(await s.preview(.token(address: SOL, chain: nil)) == .nothing)
    }
    @Test func 带key的请求不跟跳转() async {
        let s = live { $0.host == "prod.ave-api.com" ? jump("https://evil.example.com/steal") : json(Self.search) }
        #expect(await s.preview(.token(address: EVM, chain: nil)) == .failed)
        #expect(Web.urls.allSatisfy { $0.hasPrefix("https://prod.ave-api.com/") } && Web.seen.count == 1)
        // 别的请求里从来没有 key
        let p = live { _ in html("<title>a</title>") }
        _ = await p.preview(.page(URL(string: "https://example.com/")!)); _ = await p.preview(.post(id: "20", url: URL(string: "https://x.com/jack/status/20")!)); _ = await p.image("https://example.com/a.png")
        #expect(Web.seen.count == 4 && Web.seen.allSatisfy { r in !(r.allHTTPHeaderFields ?? [:]).values.contains { $0.contains(SECRET) } })
    }
    @Test func 同一个只问一次同时最多三个() async {
        let s = live { u in var p = u.path == "/v2/tokens" ? json(#"{"status":1,"data":[]}"#) : json("{}"); p.delay = 0.15; return p }
        await withTaskGroup(of: Void.self) { g in for i in 0..<10 { g.addTask { _ = await s.preview(.token(address: i % 2 == 0 ? EVM : EVM.lowercased(), chain: nil)) } } }
        #expect(Web.seen.count == 1)
        Web.reset { _ in var p = json(#"{"status":1,"data":[]}"#); p.delay = 0.1; return p }
        await withTaskGroup(of: Void.self) { g in for i in 0..<9 { g.addTask { _ = await s.preview(.token(address: "0x" + String(repeating: "\(i)", count: 40), chain: nil)) } } }
        #expect(Web.seen.count == 9 && Web.most <= 3, "同时 \(Web.most) 个")
    }

    // ---- 推文 ----
    private static let tweet = #"""
        {"code":200,"tweet":{"url":"https://x.com/demo_a/status/77","text":"第一行\n第二行 &amp; 原样","author":{"name":"示例甲","screen_name":"demo_a","avatar_url":"https://pbs.twimg.com/profile_images/1/a_normal.jpg","verification":{"verified":true}},"replies":1,"retweets":2,"likes":3,"views":null,"created_timestamp":1700000000,
        "media":{"all":[{"type":"photo","url":"https://pbs.twimg.com/media/A.jpg?name=orig","width":1200,"height":800},{"type":"video","url":"https://video.twimg.com/v.mp4","thumbnail_url":"https://pbs.twimg.com/v/img/B.jpg","width":1280,"height":720,"duration":12.6},{"type":"photo","url":"https://pbs.twimg.com/media/C.jpg"},{"type":"photo","url":"https://pbs.twimg.com/media/D.jpg"},{"type":"photo","url":"https://pbs.twimg.com/media/E.jpg"}]},
        "quote":{"author":{"name":"示例乙","screen_name":"demo_b"},"text":"被引用的"}}}
        """#
    private let ask = PreviewTarget.post(id: "77", url: URL(string: "https://x.com/i/status/77")!)
    @Test func 推文第一条路() async throws {
        guard case let .found(.post(p)) = await live({ _ in json(Self.tweet) }).preview(ask) else { Issue.record("没有卡片"); return }
        #expect(Web.urls == ["https://api.fxtwitter.com/status/77"] && Web.seen[0].value(forHTTPHeaderField: "User-Agent") == "AveChatMac/1.0")
        #expect(p.url.absoluteString == "https://x.com/demo_a/status/77" && p.name == "示例甲" && p.handle == "demo_a" && p.verified && p.at == 1_700_000_000 && p.text == "第一行\n第二行 &amp; 原样")
        #expect(p.avatar == "https://pbs.twimg.com/profile_images/1/a_200x200.jpg" && p.images.count == 4 && p.video == 13)
        #expect(p.images[0] == PreviewImage(url: "https://pbs.twimg.com/media/A.jpg?name=small", width: 1200, height: 800) && p.images[1].url == "https://pbs.twimg.com/v/img/B.jpg?name=small", "视频放封面")
        #expect(p.replies == 1 && p.reposts == 2 && p.likes == 3 && p.views == nil && p.quoted == .init(name: "示例乙", handle: "demo_b", text: "被引用的"))
    }
    @Test func 推文第二条路() async throws {
        let embed = #"{"url":"https://x.com/demo_a/status/77","author_name":"示例甲","author_url":"https://x.com/demo_a","html":"<blockquote class=\"twitter-tweet\"><p lang=\"zh\" dir=\"ltr\">一 &amp; 二<br>三 <a href=\"https://t.co/x\">pic.x.com/x</a></p>&mdash; 示例甲 (@demo_a) <a href=\"/x\">日期</a></blockquote>"}"#
        for first in [html("<html>没有这条</html>"), json(#"{"code":404,"tweet":null}"#, 404), json("", 500), Web.Page(error: URLError(.timedOut))] {
            guard case let .found(.post(p)) = await live({ $0.host == "publish.x.com" ? json(embed) : first }).preview(ask) else { Issue.record("没有卡片"); continue }
            #expect(p.name == "示例甲" && p.handle == "demo_a" && p.text == "一 & 二\n三 pic.x.com/x" && p.url.absoluteString == "https://x.com/demo_a/status/77" && p.avatar.isEmpty && p.images.isEmpty)
        }
        #expect(Web.urls.last == "https://publish.x.com/oembed?url=https%3A%2F%2Fx.com%2Fi%2Fstatus%2F77&omit_script=1")
        #expect(await live { _ in html("<html>", status: 404) }.preview(ask) == .nothing)
        #expect(await live { _ in html("<html>", status: 503) }.preview(ask) == .failed)
        #expect(await live { _ in Web.Page(error: URLError(.notConnectedToInternet)) }.preview(ask) == .failed)
    }
    @Test func 主页() async throws {
        let t = PreviewTarget.profile(handle: "demo_a", url: URL(string: "https://x.com/demo_a")!)
        guard case let .found(.page(p)) = await live({ _ in json(#"{"code":200,"user":{"name":"示例甲","screen_name":"demo_a","description":"写代码\n也写字","avatar_url":"https://pbs.twimg.com/profile_images/1/a_normal.jpg","followers":1234567}}"#) }).preview(t) else { Issue.record("没有卡片"); return }
        #expect(p.site == "X" && p.title == "示例甲 (@demo_a)" && p.detail == "写代码 也写字\n1,234,567 位关注者" && !p.large && p.image?.url == "https://pbs.twimg.com/profile_images/1/a_200x200.jpg")
        #expect(await live { _ in json(#"{"code":404}"#, 404) }.preview(t) == .failed, "它忙的时候也回 404，不能当没有这个人")
        #expect([0, 12, 999, 1000, 1_234_567].map(LivePreviews.grouped) == ["0", "12", "999", "1,000", "1,234,567"])
    }

    // ---- 网页 ----
    private func page(_ s: String, _ p: Web.Page) async -> PageInfo? { if case let .found(.page(i)) = await live({ _ in p }).preview(.page(URL(string: s)!)) { return i }; return nil }
    @Test func 网页信息() async throws {
        let p = try #require(await page("https://www.example.com/a/b?c=1", html(#"""
            <!doctype html><HTML><head><!-- <meta property="og:title" content="注释里的"> --><script>var a='<meta property="og:title" content="脚本里的">'</script>
            <META content='它的 &quot;标题&quot; &#x4F60;&#22909; &amp;lt;' PROPERTY='og:title'><meta name=description content=简介><title>别用这个</title>
            <meta property="og:description" content="一段&nbsp;简介
              第二行"/><meta property=og:image content="/img/大 图.png"><meta property="og:image:width" content="1200"><meta property="og:image:height" content="630"><meta property="og:site_name" content="示例站"></head>
            """#)))
        #expect(p.title == "它的 \"标题\" 你好 &lt;" && p.detail == "一段 简介 第二行" && p.site == "示例站" && p.url.absoluteString == "https://www.example.com/a/b?c=1")
        #expect(p.image == PreviewImage(url: "https://www.example.com/img/%E5%A4%A7%20%E5%9B%BE.png", width: 1200, height: 630) && p.large && !p.video)
        let q = try #require(await page("https://www.example.com/a/b", html(#"<title>只有标题</title><meta name="twitter:card" content="summary"><meta name="twitter:image" content="c.png"><meta property="og:type" content="video.other">"#)))
        #expect(q.title == "只有标题" && q.site == "example.com" && q.detail.isEmpty && q.image?.url == "https://www.example.com/a/c.png" && !q.large && q.video)
        let r = try #require(await page("https://example.com/", html(#"<base href="https://cdn.example.org/x/"><title>a</title><meta name="twitter:card" content="summary_large_image"><meta property="og:image" content="i.png">"#)))
        #expect(r.image?.url == "https://cdn.example.org/x/i.png" && r.large)
        // 配图指到内网、指到 data: 的不要
        for bad in ["http://192.168.1.1/a.png", "data:image/png;base64,AAAA", "https://localhost/a.png"] { let p = try #require(await page("https://example.com/", html("<title>a</title><meta property=og:image content='\(bad)'>"))); #expect(p.image == nil, "\(bad)") }
    }
    @Test func 没东西可看的网页() async {
        func result(_ p: Web.Page, _ s: String = "https://example.com/") async -> PreviewResult { await live { _ in p }.preview(.page(URL(string: s)!)) }
        for t in ["Just a moment...", "Attention Required! | Cloudflare", "Vercel Security Checkpoint", ""] { #expect(await result(html("<title>\(t)</title>")) == .nothing, "\(t)") }
        for s in [400, 401, 403, 404, 410] { #expect(await result(html("<title>a</title>", status: s)) == .nothing) }
        for s in [429, 500, 503] { #expect(await result(html("<title>a</title>", status: s)) == .failed) }
        #expect(await result(json("{}")) == .nothing); #expect(await result(Web.Page(type: "application/zip", body: Data(count: 9))) == .nothing)
        #expect(await result(Web.Page(error: URLError(.networkConnectionLost))) == .failed)
        #expect(await result(Web.Page(error: URLError(.secureConnectionFailed)), "http://example.com/") == .nothing, "只有 http 的网站")
        #expect(Web.urls == ["https://example.com/"])
        #expect(await live { _ in jump("https://10.0.0.1/") }.preview(.page(URL(string: "https://example.com/")!)) == .nothing)
    }
    @Test func 网页编码() async throws {
        let text = "<title>中文标题：测试</title>"
        func enc(_ c: CFStringEncodings) -> Data { text.data(using: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(c.rawValue))))! }
        for (c, name) in [(CFStringEncodings.GB_18030_2000, "gbk"), (.GB_18030_2000, "GB2312"), (.GB_18030_2000, "gb18030")] {
            #expect(await page("https://example.com/", Web.Page(type: "text/html; charset=\(name)", body: enc(c)))?.title == "中文标题：测试", "响应头 \(name)")
            #expect(await page("https://example.com/", Web.Page(type: "text/html", body: Data("<meta charset=\"\(name)\">".utf8) + enc(c)))?.title == "中文标题：测试", "网页里 \(name)")
        }
        #expect(await page("https://example.com/", Web.Page(type: "text/html", body: Data("<meta http-equiv=Content-Type content='text/html; charset=gb2312'>".utf8) + enc(.GB_18030_2000) + Data([0xD6])))?.title == "中文标题：测试", "最后半个字")
        #expect(await page("https://example.com/", Web.Page(type: "text/html; charset=gbk", body: Data([0x3C, 0x70, 0x3E, 0xFF, 0xFF, 0x20]) + enc(.GB_18030_2000)))?.title == "中文标题：测试", "前面夹了坏字节")
        let big = "<title>繁體標題</title>".data(using: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.big5.rawValue))))!
        #expect(await page("https://example.com/", Web.Page(type: "text/html; charset=big5", body: big))?.title == "繁體標題")
        #expect(await page("https://example.com/", Web.Page(type: "text/html", body: Data(text.utf8)))?.title == "中文标题：测试", "什么都没写当 UTF-8")
        #expect(await page("https://example.com/", Web.Page(type: "text/html; charset=不认识", body: Data(text.utf8)))?.title == "中文标题：测试")
    }
    @Test func 乱写的网页不崩() {
        for s in ["<", "<meta", "<meta ", "<meta content", "<meta content=", "<meta content='", "<meta content=\"a", "<title", "<title>", "<title>a", "<!--", "<script", "<script>", "<style>", "&", "&#", "&#x", "&#xZ;", "&#0;", "&#xD800;", "&#99999999999;", "<meta =a content=b>", "<meta = >", "<meta property=og:title content=x/>"] { _ = PageParser(html: s); _ = PageParser.unescape(s); _ = PageParser.plain(s) }
        #expect(PageParser.unescape("a&#39;b&hellip;&#x1F600;&#151;&bogus;&amp;amp;&") == "a'b…😀—&bogus;&amp;&")
        let t = Date(); _ = PageParser(html: String(repeating: "<meta a='", count: 60_000)); _ = PageParser(html: String(repeating: "<title", count: 80_000)); _ = PageParser(html: String(repeating: "<!-", count: 170_000))
        #expect(Date().timeIntervalSince(t) < 6, "几十万字的坏网页也要很快扫完")
    }
    @Test func 视频网站走嵌入接口() async throws {
        let ok = json(#"{"title":"示例视频","author_name":"示例频道","thumbnail_url":"https://i.ytimg.com/vi/abcdefghijk/hqdefault.jpg"}"#)
        for u in ["https://www.youtube.com/watch?v=abcdefghijk&t=3s", "https://youtu.be/abcdefghijk?si=x", "https://m.youtube.com/shorts/abcdefghijk"] {
            let p = try #require(await page(u, ok), "\(u)")
            #expect(p.site == "YouTube" && p.title == "示例视频" && p.detail == "示例频道" && p.video && p.large && p.image?.url == "https://i.ytimg.com/vi/abcdefghijk/maxresdefault.jpg" && p.url.absoluteString == u)
        }
        #expect(Web.urls == ["https://www.youtube.com/oembed?format=json&url=https%3A%2F%2Fwww.youtube.com%2Fwatch%3Fv%3Dabcdefghijk"])
        let s = live { u in u.path.hasSuffix("maxresdefault.jpg") ? Web.Page(status: 404) : Web.Page(type: "image/jpeg", body: PNG) }
        #expect(await s.image("https://i.ytimg.com/vi/abcdefghijk/maxresdefault.jpg") == PNG, "没有大封面就用小的")
    }
    @Test func 图片() async throws {
        let s = live { _ in Web.Page(type: "image/png", body: PNG) }
        #expect(await s.image("https://example.com/a.png") == PNG)
        for bad in ["https://127.0.0.1/a.png", "", "不是地址"] { #expect(await s.image(bad) == nil, "\(bad)") }
        // 代币图标那家图床不写是图片：看文件头
        #expect(await live { _ in Web.Page(type: "binary/octet-stream", body: PNG) }.image("https://example.com/a.webp") == PNG)
        #expect(await live { _ in Web.Page(type: "application/octet-stream", body: Data("%PDF-1.4 <svg/>".utf8)) }.image("https://example.com/a.webp") == nil)
        #expect(await live { _ in Web.Page(type: "image/svg+xml", body: Data("<svg/>".utf8)) }.image("https://example.com/a.svg") == nil)
        #expect(await live { _ in Web.Page(type: "text/html", body: PNG) }.image("https://example.com/a.png") == nil)
        #expect(await live { _ in Web.Page(type: "image/png", body: Data("假图".utf8)) }.image("https://example.com/a.png") == nil)
        #expect(await live { _ in Web.Page(type: "image/png", chunk: 256 << 10) }.image("https://example.com/a.png") == nil, "超过 5 MB")
        // 文件头写着 60000×60000：几百字节，解开要十几 GB
        var bomb = PNG; bomb.replaceSubrange(16..<24, with: [0, 0, 0xEA, 0x60, 0, 0, 0xEA, 0x60])
        let page1 = Web.Page(type: "image/png", body: bomb), boom = await live({ _ in page1 }).image("https://example.com/a.png"); #expect(boom == nil)
        // 上面那张系统自己就认出是坏的；真有那么大、没坏的，靠我们自己的上限（2500 万像素）
        for (w, h, ok) in [(5000, 5001, false), (5000, 5000, true)] {
            let d = drawn("public.png", w, h); #expect(d.count < 1 << 20)
            #expect(await live { _ in Web.Page(type: "image/png", body: d) }.image("https://example.com/a.png") == (ok ? d : nil), "\(w)×\(h)")
        }
        // 只放行网页上常见的几种，按内容认，不管它说自己是什么：别的（TIFF、PSD、PDF……）解码器少有人测，还能塞很多页
        for (type, ok) in [("public.jpeg", true), ("public.png", true), ("com.compuserve.gif", true), ("public.heic", true), ("public.avif", true), ("public.tiff", false), ("com.microsoft.bmp", false), ("com.microsoft.ico", false), ("com.adobe.pdf", false), ("com.adobe.photoshop-image", false)] {
            let d = drawn(type); if d.isEmpty { continue }      // 这台电脑不会写这种格式
            #expect(await live { _ in Web.Page(type: "image/png", body: d) }.image("https://example.com/a.png") == (ok ? d : nil), "\(type)")
        }
        let webp = Data(base64Encoded: "UklGRiIAAABXRUJQVlA4IBYAAAAwAQCdASoBAAEADsD+JaQAA3AAAAAA")!
        #expect(await live { _ in Web.Page(type: "image/webp", body: webp) }.image("https://example.com/a.webp") == webp)
        // 链接本身就是图：用它做大图
        let p = try #require(await page("https://example.com/pic/cat.png", Web.Page(type: "image/png", body: PNG)))
        #expect(p.title == "cat.png" && p.site == "example.com" && p.large && p.image == PreviewImage(url: "https://example.com/pic/cat.png", width: 1, height: 1))
    }
}

@Suite struct 演示预览 {
    private let s = DemoPreviews()
    private func token(_ a: String) async -> TokenInfo? { if case let .found(.token(i)) = await s.preview(.token(address: a, chain: nil)) { return i }; return nil }
    @Test func 代币各有各的样子() async throws {
        let up = try #require(await token(DemoData.address1)), bad = try #require(await token(DemoData.address2)), down = try #require(await token(DemoData.solana))
        #expect(up.change24h! > 0 && !up.intro.isEmpty && !up.honeypot && bad.honeypot && bad.sellTax! > 10 && down.change24h! < 0 && down.chain == "solana")
        #expect(Set([up, bad, down].map(\.symbol)).count == 3 && [up, bad, down].allSatisfy { $0.webURL != nil })
        #expect(up.riskKnown && bad.riskKnown && !down.riskKnown && !down.honeypot, "留一枚没查清楚的，看界面怎么说")
        #expect(await token(EVM)?.riskKnown == true)
        #expect(await token(DemoData.address3) == nil, "聊天里说这是钱包")
        let one = await token(EVM), again = await token(EVM.lowercased()), none = await token("hello")
        #expect(one != nil && one?.price == again?.price && none == nil)
        for i in [up, bad, down] { #expect(await s.image(i.logo) != nil) }
    }
    @Test func 演示群里有推文网页视频() async throws {
        let b = DemoBackend.sandbox(now: 1_797_000_000, live: false), api = ChatAPI(base: b.base, protocols: [DemoBackend.self])
        let g = try #require(try await api.groups().groups.first { $0.name.contains("交易讨论") }), ms = try await api.messages(g.id, .latest(limit: 100)).messages
        let found = try NSRegularExpression(pattern: "https://[!-~]+")
        var posts = 0, pages = 0, videos = 0
        for m in ms { for r in found.matches(in: m.plainText, range: NSRange(m.plainText.startIndex..., in: m.plainText)) {
            guard let t = target(String(m.plainText[Range(r.range, in: m.plainText)!])), case let .found(p) = await s.preview(t) else { continue }
            switch p {
            case let .post(x): posts += 1; #expect(x.images.count == 1 && !x.text.isEmpty); #expect(await s.image(x.images[0].url) != nil); #expect(await s.image(x.avatar) != nil)
            case let .page(x): pages += 1; if x.video { videos += 1 }; #expect(!x.title.isEmpty); if let i = x.image { #expect(await s.image(i.url) != nil) }
            default: break
            }
        } }
        #expect(posts == 1 && pages >= 2 && videos == 1)
        #expect(await s.image("https://example.com/a.png") == nil, "不联网")
    }
}
