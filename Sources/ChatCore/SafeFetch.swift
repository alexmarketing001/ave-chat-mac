import Foundation

/// 替群里发来的链接取内容。链接是陌生人发的，取的时候人还没点，所以这里要防两件事：
/// 一是拿它来探内网（路由器后台、本机服务、云主机的元数据地址），二是用没完没了的响应撑爆内存。
/// 规矩：只准 https、默认端口、没有用户名密码；主机不能是内网的；跳转自己一步步跟，每一步重新检查；
/// 不带也不存 Cookie、不带来源、不用任何凭据；边收边数，超了就停；从头到尾有总时限。
///
/// 解析检查和真正连接之间 DNS 可能被换掉（第一次答公网、第二次答内网）。这时会和内网那台机器的 443 端口打个招呼（TLS 握手的第一步），
/// 但它拿不出对方域名的证书，握手就断了，网址、请求头和正文都不会发过去；另外连上以后再核对一次真正连到的地址（Collector.metrics）。
/// 证书是对方给的，里面能写「签发我的证书去这个地址拿」，系统验证书时会照着去取，内网地址也去：所以证书自己验，验的时候不许上网（trusted）。
final class SafeFetch: @unchecked Sendable {
    enum Failure: Error, Equatable {
        /// 不该去的地方：内网、非 https、怪端口……
        case blocked
        case tooLarge, tooManyRedirects, timedOut
        /// 这台电脑没网
        case offline
        case network
    }
    struct Reply {
        var status: Int, mime: String, charset: String?, url: URL
        var data = Data()
    }
    enum Limit {
        /// 超了算失败（图片、JSON：半截没用）
        case fail(Int)
        /// 超了就停，拿到多少算多少；网页到 </head> 就可以停
        case page(Int)
        var bytes: Int { switch self { case let .fail(n), let .page(n): return n } }
    }
    /// 域名 → 解析出来的地址（文字写法）。解析不出来回空
    typealias Resolver = @Sendable (String) async -> [String]

    private let session: URLSession, resolve: Resolver, seconds: Double
    static let maxRedirects = 5

    init(protocols: [AnyClass] = [], seconds: Double = 12, resolve: @escaping Resolver = SafeFetch.systemResolve) {
        let c = URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies = false; c.httpCookieAcceptPolicy = .never; c.httpCookieStorage = nil
        c.urlCredentialStorage = nil; c.urlCache = nil; c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.timeoutIntervalForRequest = seconds; c.timeoutIntervalForResource = seconds
        c.waitsForConnectivity = false
        if !protocols.isEmpty { c.protocolClasses = protocols }
        session = URLSession(configuration: c); self.resolve = resolve; self.seconds = seconds
    }
    deinit { session.finishTasksAndInvalidate() }

    /// wants：看响应类型决定要不要收正文（不要的话 data 是空的，status、mime 照给）；非 2xx 的正文一律不收。
    /// follow = false：不跟跳转，3xx 原样回给调用的人。headers 只发给第一个地址，跳走以后不再带
    func get(_ first: URL, agent: String, accept: String, headers: [String: String] = [:], follow: Bool = true, limit: Limit, progress: @escaping @Sendable (Double) -> Void = { _ in }, wants: @escaping @Sendable (String) -> Bool = { _ in true }) async throws -> Reply {
        let until = Date().addingTimeInterval(seconds)
        guard var url = Self.upgraded(first) else { throw Failure.blocked }
        for hop in 0...Self.maxRedirects {
            guard Self.allowed(url), let host = Self.host(url) else { throw Failure.blocked }
            // 解析不出来的放过去：开着系统代理时域名由代理去解析，本机查不到很正常；真不存在的，下面自然连不上
            for ip in await resolve(host) where Self.isPrivate(ip, resolved: true) { throw Failure.blocked }
            let left = until.timeIntervalSinceNow
            guard left > 0 else { throw Failure.timedOut }
            var r = URLRequest(url: url, timeoutInterval: left)
            r.httpShouldHandleCookies = false
            r.setValue(agent, forHTTPHeaderField: "User-Agent"); r.setValue(accept, forHTTPHeaderField: "Accept")
            // 压缩过的正文系统会先整块解开才交给我们，几百字节能解出几百 MB，「边收边数」来不及拦：说好不要压缩，对方硬要压的不收（见 Collector）
            r.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            if hop == 0 { for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) } }
            let c = Collector(limit: limit, progress: progress, wants: wants)
            let (reply, location) = try await c.run(session, r, seconds: left)
            guard follow, (300..<400).contains(reply.status), let location else { return reply }
            guard let to = URL(string: location, relativeTo: url)?.absoluteURL, let next = Self.upgraded(to) else { throw Failure.blocked }
            url = next
        }
        throw Failure.tooManyRedirects
    }

    /// 证书可不可信：用系统给的这一份自带的规矩（含主机名对不对、过没过期），只多一条——验的时候不许上网。
    /// 少给了中间证书的网站会因此取不到，宁可少一个预览。要等系统服务回话，别在收数据的那条队列上调
    static func trusted(_ t: SecTrust) -> Bool { SecTrustSetNetworkFetchAllowed(t, false) == errSecSuccess && SecTrustEvaluateWithError(t, nil) }

    // ---- 地址能不能去 ----
    /// http 的换成 https（只走加密的，见上面的说明）；http、https 以外的回 nil
    static func upgraded(_ u: URL) -> URL? {
        guard let s = u.scheme?.lowercased(), s == "http" || s == "https" else { return nil }
        guard s == "http", var c = URLComponents(url: u, resolvingAgainstBaseURL: true) else { return u }
        c.scheme = "https"; if c.port == 80 { c.port = nil }
        return c.url
    }
    /// 小写、去掉末尾的点（localhost. 和 localhost 是一回事）
    static func host(_ u: URL) -> String? {
        guard var h = u.host?.lowercased() else { return nil }
        while h.hasSuffix(".") { h.removeLast() }
        return h.isEmpty ? nil : h
    }
    static func allowed(_ u: URL) -> Bool {
        guard u.scheme?.lowercased() == "https", u.user == nil, u.password == nil, u.port == nil || u.port == 443, u.absoluteString.utf8.count <= 4096, let h = host(u) else { return false }
        if h.contains(":") { return !isPrivate(h) }
        guard h.count <= 253, h.contains("."), !h.contains(".."), !h.hasPrefix("."), h.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_") }) else { return false }
        guard ![".local", ".localhost", ".internal", ".lan", ".home", ".corp", ".intranet", ".home.arpa"].contains(where: h.hasSuffix) else { return false }
        // 0x7f.1、0177.0.0.1、127.1 这些写法系统都当 IPv4 认（inet_aton），所以也用它来认，别自己拆
        return ipv4(h).map { !isPrivate4($0, resolved: false) } ?? true
    }

    private static func ipv4(_ s: String) -> UInt32? { var a = in_addr(); return inet_aton(s, &a) == 1 ? UInt32(bigEndian: a.s_addr) : nil }

    /// 是不是不该去的 IP（私有、回环、链路本地、保留、组播）；认不出来的也算。
    /// resolved：这是域名解析出来的，不是链接里直接写的。有两段只在这时放行，写在下面
    static func isPrivate(_ ip: String, resolved: Bool = false) -> Bool {
        if !ip.contains(":") { return ipv4(ip).map { isPrivate4($0, resolved: resolved) } ?? true }
        var a = in6_addr()
        guard !ip.contains("%"), inet_pton(AF_INET6, ip, &a) == 1 else { return true }
        let b = withUnsafeBytes(of: a) { [UInt8]($0) }
        func v4(_ i: Int) -> Bool { isPrivate4(b[i..<i + 4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }, resolved: resolved) }
        // 里面包着 IPv4 的，看包着的那个：::ffff:a.b.c.d、NAT64 的 64:ff9b::a.b.c.d、6to4 的 2002:a.b.c.d::
        if b[0..<10].allSatisfy({ $0 == 0 }), b[10] == 255, b[11] == 255 { return v4(12) }
        if b[0..<12].elementsEqual([0, 0x64, 0xff, 0x9b, 0, 0, 0, 0, 0, 0, 0, 0]) { return v4(12) }
        if b[0] == 0x20, b[1] == 0x02 { return v4(2) }
        // 公网只有 2000::/3。::1、fe80::、fc00::、ff00:: 都在外面
        guard b[0] & 0xe0 == 0x20 else { return true }
        if b[0] == 0x20, b[1] == 0x01 {
            if b[2] == 0x0d, b[3] == 0xb8 { return true }       // 文档示例
            // 2001::/32（Teredo）：macOS 不会往这里连。域名被污染时常冒出这一段的假地址，开着系统代理的人本来就不用本机的解析结果，因为它拦下来等于全都不能预览
            if b[2] == 0, b[3] == 0 { return !resolved }
            if b[2] < 0x02 { return true }                      // 2001::/23 其余是协议专用的
        }
        return b[0] == 0x3f && b[1] == 0xff && b[2] < 0x10      // 3fff::/20 文档示例
    }
    private static let blocks: [(UInt32, UInt32)] = [(0, 8), (0x0A00_0000, 8), (0x6440_0000, 10), (0x7F00_0000, 8), (0xA9FE_0000, 16), (0xAC10_0000, 12), (0xC000_0000, 24), (0xC000_0200, 24), (0xC058_6300, 24), (0xC0A8_0000, 16),
                                                     (0xC633_6400, 24), (0xCB00_7100, 24), (0xE000_0000, 4), (0xF000_0000, 4)]
    private static func isPrivate4(_ a: UInt32, resolved: Bool) -> Bool {
        // 198.18.0.0/15 本来是测速专用的保留段。Clash、Surge 这类代理的「假地址」模式会把所有域名都解析成这一段，再在本机换回真的去连，
        // 国内用户很多人开着：解析结果里的必须放行，不然他们一个预览都没有。链接里直接写这一段的仍然不去
        if a >> 17 == 0xC612_0000 >> 17 { return !resolved }
        return blocks.contains { a >> (32 - $0.1) == $0.0 >> (32 - $0.1) }
    }

    /// getaddrinfo 会一直等，而且取消不了：放到后台去查，5 秒没回来就当查不出来
    static let systemResolve: Resolver = { host in
        await withCheckedContinuation { (k: CheckedContinuation<[String], Never>) in
            let once = Once(k)
            DispatchQueue.global(qos: .utility).async { once.finish(lookup(host)) }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 5) { once.finish([]) }
        }
    }
    private final class Once: @unchecked Sendable {
        private let lock = NSLock(); private var k: CheckedContinuation<[String], Never>?
        init(_ k: CheckedContinuation<[String], Never>) { self.k = k }
        func finish(_ r: [String]) { lock.withLock { let x = k; k = nil; return x }?.resume(returning: r) }
    }
    private static func lookup(_ host: String) -> [String] {
        var hints = addrinfo(), list: UnsafeMutablePointer<addrinfo>?
        hints.ai_socktype = SOCK_STREAM
        guard getaddrinfo(host, nil, &hints, &list) == 0 else { return [] }
        defer { freeaddrinfo(list) }
        var out: [String] = []
        for p in sequence(first: list, next: { $0?.pointee.ai_next }).prefix(while: { $0 != nil }) {
            guard let p, let sa = p.pointee.ai_addr else { continue }
            var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(sa, p.pointee.ai_addrlen, &buf, socklen_t(buf.count), nil, 0, NI_NUMERICHOST) == 0 { out.append(String(cString: buf)) }
        }
        return out
    }

    /// 收一个请求。跳转不跟（交给上面检查过再去），服务器证书自己验，别的认证一律不理
    private final class Collector: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private let limit: Limit, progress: @Sendable (Double) -> Void, wants: @Sendable (String) -> Bool
        private var all: Int64 = -1, told = 0.0
        private let lock = NSLock()
        private var k: CheckedContinuation<(Reply, String?), Error>?
        private var reply: Reply?, location: String?, failure: Failure?, enough = false
        init(limit: Limit, progress: @escaping @Sendable (Double) -> Void, wants: @escaping @Sendable (String) -> Bool) { self.limit = limit; self.progress = progress; self.wants = wants }

        func run(_ s: URLSession, _ r: URLRequest, seconds: Double) async throws -> (Reply, String?) {
            let task = s.dataTask(with: r); task.delegate = self
            // timeoutInterval 只管「多久没动静」，一次滴一个字节的能拖很久，所以自己再掐一次表
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + seconds) { [weak self, weak task] in self?.fail(.timedOut); task?.cancel() }
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { k in lock.withLock { self.k = k }; task.resume() }
            } onCancel: { task.cancel() }
        }
        private func fail(_ f: Failure) { lock.withLock { if failure == nil { failure = f } } }

        func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
        func urlSession(_ s: URLSession, task: URLSessionTask, didReceive c: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            let p = c.protectionSpace
            // 用户自己设的代理要登录，交给系统；对方网站要帐号的，不给
            if p.isProxy() { return completionHandler(.performDefaultHandling, nil) }
            guard p.authenticationMethod == NSURLAuthenticationMethodServerTrust else { return completionHandler(.rejectProtectionSpace, nil) }
            DispatchQueue.global(qos: .utility).async { [self] in
                // 验的工夫里可能已经超时、或者人不等了：那就不用验了。不管哪种情况都要回话，而且只回一次
                let over = lock.withLock { k == nil || failure != nil }
                if !over, let t = p.serverTrust, SafeFetch.trusted(t) { return completionHandler(.useCredential, URLCredential(trust: t)) }
                // 先记下原因再取消：不然最后看到的只是「取消了」，会当成是人不等了。已经结束的，记了也没人看
                fail(.network); completionHandler(.cancelAuthenticationChallenge, nil)
            }
        }
        func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive r: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            guard let h = r as? HTTPURLResponse, let u = h.url else { fail(.network); return completionHandler(.cancel) }
            let ok = (200..<300).contains(h.statusCode), mime = h.mimeType?.lowercased() ?? ""
            var go = ok && wants(mime)
            // 说了不要压缩还是压了：不收。正文本来就不收的（跳转、404）不用管
            let packed = h.value(forHTTPHeaderField: "Content-Encoding")?.trimmingCharacters(in: .whitespaces).lowercased() ?? ""
            if go, !packed.isEmpty, packed != "identity" { fail(.network); go = false }
            if go, case let .fail(n) = limit, h.expectedContentLength > Int64(n) { fail(.tooLarge); go = false }
            lock.withLock {
                reply = Reply(status: h.statusCode, mime: mime, charset: h.textEncodingName, url: u); location = h.value(forHTTPHeaderField: "Location"); all = go ? h.expectedContentLength : -1
                if !go { enough = true }
            }
            completionHandler(go ? .allow : .cancel)
        }
        func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive d: Data) {
            let stop: Bool = lock.withLock {
                guard !enough, failure == nil, reply != nil else { return true }
                let room = limit.bytes - reply!.data.count
                switch limit {
                case .fail:
                    if d.count > room { failure = .tooLarge; return true }
                    reply!.data.append(d); return false
                case .page:
                    let from = max(0, reply!.data.count - 8)
                    reply!.data.append(d.prefix(room))
                    let tail = reply!.data.startIndex + from..<reply!.data.endIndex
                    let end = reply!.data.range(of: Data("</head".utf8), in: tail) ?? reply!.data.range(of: Data("</HEAD".utf8), in: tail)
                    guard d.count >= room || end != nil else { return false }
                    enough = true; return true
                }
            }
            if stop { dataTask.cancel(); return }
            // 走了不到百分之二不报
            let p = lock.withLock { () -> Double? in guard let r = reply, let p = TransferWatch.share(Int64(r.data.count), all), p - told >= 0.02 || p >= 1 && told < 1 else { return nil }; told = p; return p }
            if let p { progress(p) }
        }
        /// 真正连到的地址（走代理的不看：那是代理的地址）
        func urlSession(_ s: URLSession, task: URLSessionTask, didFinishCollecting m: URLSessionTaskMetrics) {
            for t in m.transactionMetrics where !t.isProxyConnection { if let ip = t.remoteAddress, SafeFetch.isPrivate(String(ip.prefix { $0 != "%" }), resolved: true) { fail(.blocked) } }
        }
        func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError e: Error?) {
            lock.lock(); let k = self.k, f = failure, r = reply, loc = location, done = enough; self.k = nil; lock.unlock()
            if let f { k?.resume(throwing: f) }
            else if let r, e == nil || done { k?.resume(returning: (r, loc)) }
            else {
                let why: Failure
                switch (e as? URLError)?.code {
                case .cancelled: k?.resume(throwing: CancellationError()); return
                case .timedOut: why = .timedOut
                case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff: why = .offline
                default: why = .network
                }
                k?.resume(throwing: why)
            }
        }
    }
}
