import Foundation

/// 从网页开头那一段里找标题、简介、配图（og: / twitter: / <title>）。
/// 不用正则：网页是陌生人写的，几十万字上正则容易卡住；这里从头到尾扫一遍，扫过的不回头
struct PageParser {
    private(set) var meta: [String: String] = [:]
    private(set) var title = "", base = ""

    init(html: String) {
        let s = Array(html.utf8)
        var i = 0
        func lower(_ c: UInt8) -> UInt8 { c >= 65 && c <= 90 ? c + 32 : c }
        func space(_ c: UInt8) -> Bool { c == 32 || (c >= 9 && c <= 13) }
        func starts(_ t: StaticString, at i: Int) -> Bool {
            let n = t.utf8CodeUnitCount
            guard i + n <= s.count else { return false }
            for k in 0..<n where lower(s[i + k]) != t.utf8Start[k] { return false }
            return true
        }
        func find(_ t: StaticString, from: Int) -> Int? { var i = from; while i < s.count { if starts(t, at: i) { return i }; i += 1 }; return nil }
        func text(_ r: Range<Int>) -> String { String(decoding: s[r], as: UTF8.self) }
        /// 读一个标签的属性，回标签后面的位置。单引号、双引号、不带引号都认
        func attributes(_ from: Int) -> ([String: String], Int) {
            var i = from, out: [String: String] = [:]
            while i < s.count, s[i] != 62 {
                if space(s[i]) || s[i] == 47 { i += 1; continue }
                let a = i
                while i < s.count, !space(s[i]), s[i] != 61, s[i] != 62, s[i] != 47 { i += 1 }
                let name = text(a..<i).lowercased()
                while i < s.count, space(s[i]) { i += 1 }
                guard i < s.count, s[i] == 61 else { if i == a { i += 1 }; continue }
                i += 1
                while i < s.count, space(s[i]) { i += 1 }
                guard i < s.count else { break }
                let b: Int, e: Int
                if s[i] == 34 || s[i] == 39 {
                    let q = s[i]; b = i + 1; i = b
                    while i < s.count, s[i] != q { i += 1 }
                    e = i; i = min(i + 1, s.count)
                } else {
                    b = i
                    while i < s.count, !space(s[i]), s[i] != 62 { i += 1 }
                    e = i
                }
                if !name.isEmpty, out[name] == nil { out[name] = Self.unescape(text(b..<e)) }
            }
            return (out, min(i + 1, s.count))
        }
        while i < s.count {
            guard s[i] == 60 else { i += 1; continue }
            if starts("<!--", at: i) { i = find("-->", from: i + 4).map { $0 + 3 } ?? s.count; continue }
            // 脚本、样式里会出现写着 <meta 的字符串，整段跳过
            if starts("<script", at: i) { i = find("</script", from: i + 7) ?? s.count; continue }
            if starts("<style", at: i) { i = find("</style", from: i + 6) ?? s.count; continue }
            if starts("<title", at: i), i + 6 < s.count, s[i + 6] == 62 || space(s[i + 6]) {
                let from = attributes(i + 6).1, to = find("</title", from: from) ?? min(s.count, from + 1000)
                if title.isEmpty { title = Self.unescape(text(from..<to)) }
                i = to; continue
            }
            if starts("<meta", at: i), i + 5 < s.count, space(s[i + 5]) || s[i + 5] == 47 {
                let (a, next) = attributes(i + 5); i = next
                let v = a["content"] ?? ""
                if !v.isEmpty { for k in [a["property"], a["name"], a["itemprop"]] { if let k = k?.lowercased(), !k.isEmpty, meta[k] == nil { meta[k] = v } } }
                continue
            }
            if starts("<base", at: i), i + 5 < s.count, space(s[i + 5]) { let (a, next) = attributes(i + 5); i = next; if base.isEmpty { base = a["href"] ?? "" }; continue }
            i += 1
        }
    }

    /// 按顺序找第一个不空的
    func first(_ keys: String...) -> String { for k in keys { if let v = meta[k]?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty { return v } }; return "" }

    // ---- 编码 ----
    /// 字节 → 文字。先看文件头，再看响应头，再看网页自己写的，都没有就当 UTF-8
    static func decode(_ d: Data, header: String?) -> String {
        if d.starts(with: [0xEF, 0xBB, 0xBF]) { return String(decoding: d.dropFirst(3), as: UTF8.self) }
        if d.starts(with: [0xFF, 0xFE]) || d.starts(with: [0xFE, 0xFF]) { return String(data: d.count % 2 == 0 ? d : d.dropLast(), encoding: .utf16) ?? "" }
        let name = (header ?? declared(d) ?? "utf-8").lowercased()
        if name.hasPrefix("utf") || name == "us-ascii" || name == "ascii" { return String(decoding: d, as: UTF8.self) }
        // gb2312、gbk 都按 gb18030 解：它是前两个的超集，很多写着 gb2312 的网页其实混了后来的字
        let cf = name.hasPrefix("gb") || name == "x-gbk" ? CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue) : CFStringConvertIANACharSetNameToEncoding(name as CFString)
        guard cf != kCFStringEncodingInvalidId else { return String(decoding: d, as: UTF8.self) }
        let enc = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
        // 收到一半停下的，最后一个字可能只有半个：去掉末尾一两个字节再试
        for n in 0...3 { if let s = String(data: d.dropLast(n), encoding: enc) { return s } }
        // 中间夹了坏字节：按「<」切开一段段解，坏的那段只留英文和标签（双字节编码的第二个字节不会是「<」）
        return d.split(separator: 60, omittingEmptySubsequences: false).map { String(data: $0, encoding: enc) ?? String(decoding: $0.filter { $0 < 128 }, as: UTF8.self) }.joined(separator: "<")
    }
    /// <meta charset=gbk> 或 <meta http-equiv=… content="text/html; charset=gbk">
    private static func declared(_ d: Data) -> String? {
        let head = String(decoding: d.prefix(4096), as: UTF8.self).lowercased()
        guard let r = head.range(of: "charset") else { return nil }
        let rest = head[r.upperBound...].drop { $0 == " " || $0 == "=" || $0 == "\"" || $0 == "'" }
        let name = rest.prefix { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
        return name.isEmpty || name.count > 24 ? nil : String(name)
    }

    // ---- 实体 ----
    private static let named: [String: String] = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "copy": "©", "reg": "®", "trade": "™", "hellip": "…", "mdash": "—", "ndash": "–", "middot": "·", "bull": "•", "laquo": "«", "raquo": "»",
                                                  "lsquo": "‘", "rsquo": "’", "sbquo": "‚", "ldquo": "“", "rdquo": "”", "times": "×", "deg": "°", "euro": "€", "pound": "£", "yen": "¥", "cent": "¢", "sect": "§", "rarr": "→", "larr": "←", "uarr": "↑", "darr": "↓", "ensp": " ", "emsp": " ", "thinsp": " ",
                                                  "zwnj": "", "zwj": "\u{200D}", "shy": "", "eacute": "é", "egrave": "è", "aacute": "á", "agrave": "à", "oacute": "ó", "iacute": "í", "uacute": "ú", "ntilde": "ñ", "ccedil": "ç", "auml": "ä", "ouml": "ö", "uuml": "ü", "szlig": "ß"]
    /// 只解一遍：&amp;lt; 就是 &lt; 这四个字
    static func unescape(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = "", rest = s[...]
        while let at = rest.firstIndex(of: "&") {
            out += rest[..<at]
            let body = rest[rest.index(after: at)...]
            if body.first == "#" {
                let hex = body.dropFirst().first.map { $0 == "x" || $0 == "X" } ?? false
                let digits = body.dropFirst(hex ? 2 : 1).prefix { $0.isASCII && (hex ? $0.isHexDigit : $0.isNumber) }
                if !digits.isEmpty, digits.count <= 8, let v = UInt32(digits, radix: hex ? 16 : 10) {
                    // 128–159 是老网页按 Windows-1252 写的引号、省略号
                    if (128...159).contains(v) { out += String(bytes: [UInt8(v)], encoding: .windowsCP1252) ?? "" } else if v != 0, let c = Unicode.Scalar(v) { out.unicodeScalars.append(c) }
                    rest = body[digits.endIndex...]; if rest.first == ";" { rest = rest.dropFirst() }
                    continue
                }
            } else {
                let name = body.prefix(12).prefix { $0.isASCII && $0.isLetter }
                if let v = named[String(name)] ?? named[name.lowercased()], body[name.endIndex...].first == ";" { out += v; rest = body[name.endIndex...].dropFirst(); continue }
            }
            out += "&"; rest = body
        }
        return out + rest
    }

    /// 一小段 HTML → 文字：<br> 换行，别的标签去掉
    static func plain(_ html: some StringProtocol) -> String {
        var out = "", rest = Substring(html)
        while let a = rest.firstIndex(of: "<") {
            out += rest[..<a]
            guard let b = rest[a...].firstIndex(of: ">") else { rest = ""; break }
            if rest[a..<b].lowercased().hasPrefix("<br") { out += "\n" }
            rest = rest[rest.index(after: b)...]
        }
        return unescape(out + rest)
    }

    /// 人机验证、拦截页的标题：那不是网页本来的内容
    static func isWall(_ title: String) -> Bool {
        let t = title.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        return ["just a moment", "attention required", "vercel security checkpoint", "security checkpoint", "access denied", "checking your browser", "please wait", "one moment, please", "ddos-guard", "are you a robot", "robot check", "human verification", "pardon our interruption", "请稍候", "安全验证", "百度安全验证", "人机验证"].contains { t.hasPrefix($0) }
    }
}
