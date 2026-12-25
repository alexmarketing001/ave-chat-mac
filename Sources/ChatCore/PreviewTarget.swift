import Foundation

/// 链接 → 要预览什么。只看地址长什么样，不发请求
extension PreviewTarget {
    /// 回 nil：不用预览（直接下载的文件、内网地址、带密码的链接……）
    public static func of(url: URL) -> PreviewTarget? {
        // 取不了的（内网、非默认端口、带用户名）早点说不要，界面不用白占一块地方等
        guard let safe = SafeFetch.upgraded(url), SafeFetch.allowed(safe), let host = SafeFetch.host(safe) else { return nil }
        let parts = safe.path.split(separator: "/").map(String.init)
        if let t = token(host, parts) { return t }
        if xHosts.contains(host) {
            if let t = post(parts) { return t }
            if parts.count == 1, isHandle(parts[0]), !reserved.contains(parts[0].lowercased()), let u = URL(string: "https://x.com/\(parts[0])") { return .profile(handle: parts[0], url: u) }
        }
        if let last = parts.last, let dot = last.lastIndex(of: "."), files.contains(last[last.index(after: dot)...].lowercased()) { return nil }
        return .page(url)
    }

    /// 0x + 40 位十六进制，或者 32–44 位 base58（没有 0 O I l）
    static func isEVM(_ s: String) -> Bool { s.count == 42 && s.hasPrefix("0x") && s.dropFirst(2).allSatisfy { $0.isASCII && $0.isHexDigit } }
    static func isBase58(_ s: String) -> Bool { (32...44).contains(s.count) && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) && !"0OIl".contains($0) } }

    private static func token(_ host: String, _ p: [String]) -> PreviewTarget? {
        func make(_ address: String, _ chain: String) -> PreviewTarget? {
            let c = chain.lowercased() == "sol" ? "solana" : chain.lowercased()
            guard !c.isEmpty, c.count <= 32, c.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) else { return nil }
            // 0x 的地址不会在 Solana 上，反过来也一样：对不上的当普通网页
            guard c == "solana" ? isBase58(address) : isEVM(address) || isBase58(address) else { return nil }
            return .token(address: address, chain: c)
        }
        switch host {
        case "ave.ai", "www.ave.ai", "pro.ave.ai":
            guard p.count >= 2, p[0] == "token", let cut = p[1].lastIndex(of: "-") else { return nil }
            return make(String(p[1][..<cut]), String(p[1][p[1].index(after: cut)...]))
        case "pump.fun", "www.pump.fun":
            return p.count >= 2 && p[0] == "coin" ? make(p[1], "solana") : nil
        case "gmgn.ai", "www.gmgn.ai":
            // 分享出来的链接常在地址前面带「推荐码_」
            guard p.count >= 3, p[1] == "token" else { return nil }
            return make(p[2].split(separator: "_").last.map(String.init) ?? "", p[0])
        default: return nil
        }
    }

    static let xHosts: Set<String> = Set(["x.com", "twitter.com"].flatMap { [$0, "www.\($0)", "mobile.\($0)"] } + ["fxtwitter.com", "vxtwitter.com", "fixupx.com"].flatMap { [$0, "www.\($0)"] })
    /// x.com/ 后面这些是 X 自己的页面，不是人
    private static let reserved: Set<String> = ["home", "explore", "search", "i", "settings", "intent", "share", "hashtag", "messages", "notifications", "login", "logout", "signup", "account", "compose", "tos", "privacy", "about", "jobs", "download", "communities", "lists", "bookmarks", "premium", "verified", "who_to_follow"]
    /// 直接就是文件，没有网页可看。图片不在里面：取回来就拿它当大图
    private static let files: Set<String> = ["zip", "rar", "7z", "gz", "tgz", "tar", "bz2", "xz", "dmg", "pkg", "iso", "exe", "msi", "apk", "ipa", "deb", "rpm", "jar", "bin", "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "csv", "epub",
                                             "mp4", "mov", "m4v", "webm", "avi", "mkv", "mp3", "wav", "m4a", "aac", "flac", "ogg", "torrent"]
    static func isHandle(_ s: String) -> Bool { (1...15).contains(s.count) && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") } }

    /// /{谁}/status/{数字}、/i/status/{数字}、/i/web/status/{数字}，后面多的（/photo/1）不管
    private static func post(_ p: [String]) -> PreviewTarget? {
        guard let at = p.firstIndex(where: { $0 == "status" || $0 == "statuses" }), at + 1 < p.count, at == 1 || (at == 2 && p[0] == "i" && p[1] == "web"), isHandle(p[0]) else { return nil }
        let id = p[at + 1]
        guard (1...20).contains(id.count), id.allSatisfy({ $0.isASCII && $0.isNumber }), let u = URL(string: "https://x.com/\(p[0])/status/\(id)") else { return nil }
        return .post(id: id, url: u)
    }
}
