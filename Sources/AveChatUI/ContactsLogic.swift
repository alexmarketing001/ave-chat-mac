import Foundation
import ChatCore

/// 通讯录、资料页、群资料用到的纯逻辑：拼音、分组、过滤、排序、从消息里找图片 / 文件 / 链接。
/// 不碰界面，全部能单独测（Tests/AveChatUITests/ContactsTests.swift）
enum Contacts {
    /// 通讯录上面那几个固定项（ui.contact 的取值）
    static let fixed = ["groups", "starred", "saved", "new"]
    static let letters = (65...90).map { String(UnicodeScalar(UInt8($0))) } + ["#"]

    // ---- 拼音 ----
    /// 转拼音不便宜，同一个名字一次打开期间只转一回
    private final class Cache: @unchecked Sendable {
        private let lock = NSLock(); private var map: [String: String] = [:]
        func get(_ k: String) -> String? { lock.withLock { map[k] } }
        func set(_ k: String, _ v: String) { lock.withLock { if map.count > 20_000 { map.removeAll() }; map[k] = v } }
    }
    private static let cache = Cache()

    /// 不带声调的小写拼音，字和字之间有空格；本来就是字母的原样（转小写）。多音字按系统给的读法，不保证对
    static func pinyin(_ s: String) -> String {
        if let hit = cache.get(s) { return hit }
        let m = NSMutableString(string: s)
        CFStringTransform(m, nil, kCFStringTransformToLatin, false)
        CFStringTransform(m, nil, kCFStringTransformStripDiacritics, false)
        let out = (m as String).lowercased()
        cache.set(s, out); return out
    }
    /// 排在哪个字母下面：A–Z；数字、符号、转不出字母的都归「#」。名字前面的表情、空格、符号跳过
    static func initial(_ name: String) -> String {
        guard let first = name.first(where: { $0.isLetter || $0.isNumber }), let c = pinyin(String(first)).unicodeScalars.first, ("a"..."z").contains(c) else { return "#" }
        return String(c).uppercased()
    }
    /// 每个字拼音的第一个字母连起来：「示例群主」→ slqz。搜索时可以只打首字母
    static func initials(_ key: String) -> String { String(key.split(separator: " ").compactMap(\.first)) }

    // ---- 好友 ----
    /// 好友：接口还没有好友关系，先把有私聊的人当好友（私聊现在只有演示数据里有）
    static func friends(_ people: [String: Person], _ groups: [ChatGroup]) -> [String: Person] {
        var out: [String: Person] = [:]
        for g in groups where g.isDirect && !g.peerID.isEmpty { out[g.peerID] = people[g.peerID] ?? Person(id: g.peerID, name: g.name, avatarURL: g.avatarURL, roles: [:], lastSeenAt: 0) }
        return out
    }
    // ---- 列表 ----
    struct Entry: Identifiable, Equatable {
        /// 账号
        var id: String
        /// 显示名：备注 > 昵称 > 账号
        var name: String
        var nick: String, remark: String, avatarURL: String
        /// 共同的群：只算已经见到过 TA 的群
        var shared: Int
        /// 在这些群里最高的角色
        var role: String
        var lastSeenAt: Int
        /// 排序用的拼音
        var key: String
        var initial: String
    }
    struct Section: Identifiable, Equatable { var letter: String; var items: [Entry]; var id: String { letter } }

    static func rank(_ role: String) -> Int { role == "Owner" ? 0 : role == "Admin" ? 1 : 2 }
    static func topRole<S: Sequence>(_ roles: S) -> String where S.Element == String { roles.min { rank($0) < rank($1) } ?? "Member" }
    static func roleName(_ role: String) -> String { role == "Owner" ? "群主" : role == "Admin" ? "管理员" : "成员" }

    /// 见过的人 → 通讯录里的一行行，已经按拼音排好。不含自己；groups 是我现在在的群（退了的群不算共同的群）
    static func entries(people: [String: Person], remarks: [String: String], me: String, groups: Set<String>) -> [Entry] {
        people.values.filter { $0.id != me && !$0.id.isEmpty }.map { p in
            let remark = (remarks[p.id] ?? "").trimmingCharacters(in: .whitespaces)
            let name = !remark.isEmpty ? remark : p.name.isEmpty ? p.id : p.name
            let mine = p.roles.filter { groups.contains($0.key) }
            return Entry(id: p.id, name: name, nick: p.name, remark: remark, avatarURL: p.avatarURL, shared: mine.count, role: topRole(mine.values), lastSeenAt: p.lastSeenAt, key: sortKey(name), initial: initial(name))
        }.sorted(by: before)
    }
    /// 排序用的拼音：名字开头的表情、空格、符号不算（和 initial() 跳过的是同一段），「· 七七 ·」按 qi qi 排，不垫底
    static func sortKey(_ name: String) -> String { pinyin(String(name.drop(while: { !($0.isLetter || $0.isNumber) }))) }
    /// A–Z 在前、「#」在后；同一个字母里按拼音、再按名字、再按账号（顺序要稳定，列表才不会乱跳）
    static func before(_ a: Entry, _ b: Entry) -> Bool {
        let x = a.initial == "#", y = b.initial == "#"
        if x != y { return y }
        // 先比字母：不管拼音那串长什么样，同一个字母的人一定挨在一起，分组才不会出现两段
        if a.initial != b.initial { return a.initial < b.initial }
        // 数字按大小比：「成员 2」排在「成员 10」前面
        let c = a.key.compare(b.key, options: .numeric)
        return c != .orderedSame ? c == .orderedAscending : (a.name, a.id) < (b.name, b.id)
    }
    /// 按名字、备注、昵称、账号找；也认拼音全拼和首字母
    static func filter(_ list: [Entry], _ query: String) -> [Entry] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return list }
        let tight = q.replacingOccurrences(of: " ", with: "")
        return list.filter { e in
            if e.name.lowercased().contains(q) || e.nick.lowercased().contains(q) || e.remark.lowercased().contains(q) || e.id.lowercased().contains(q) { return true }
            // 拼音只在搜的是字母时才比，免得一个数字、符号把所有人都搜出来
            guard tight.unicodeScalars.allSatisfy({ ("a"..."z").contains($0) }) else { return false }
            return e.key.replacingOccurrences(of: " ", with: "").contains(tight) || initials(e.key).contains(tight)
        }
    }
    static func sections(_ list: [Entry]) -> [Section] {
        var out: [Section] = []
        for e in list { if out.last?.letter == e.initial { out[out.count - 1].items.append(e) } else { out.append(Section(letter: e.initial, items: [e])) } }
        return out
    }

    // ---- 一个人和我的群 ----
    /// 共同的群（不含私聊），顺序跟会话列表一样：最近有消息的在前
    static func shared(_ p: Person?, _ groups: [ChatGroup]) -> [(group: ChatGroup, role: String)] {
        guard let p else { return [] }
        return groups.compactMap { g in g.isDirect ? nil : p.roles[g.id].map { (g, $0) } }
    }
    /// 「@TA」去哪个群：正看着的群里有 TA 就用它，否则用最近有消息的共同的群
    static func mentionChat(_ p: Person?, _ groups: [ChatGroup], current: String?) -> String? {
        let l = shared(p, groups)
        return l.first { $0.group.id == current }?.group.id ?? l.first?.group.id
    }
    /// 往草稿后面接「@昵称 」：已经写了的字留着，不重复加
    static func mentionDraft(_ draft: String, nick: String) -> String {
        let at = "@\(nick) "
        if draft.isEmpty { return at }
        if draft.hasSuffix(at) { return draft }
        return draft + (draft.hasSuffix(" ") || draft.hasSuffix("\n") ? "" : " ") + at
    }
    /// 演示数据里和这个人的私聊（真接口现在没有私聊）
    static func direct(with uid: String, _ groups: [ChatGroup]) -> ChatGroup? { groups.first { $0.isDirect && $0.peerID == uid } }

    enum GroupKind: String, CaseIterable { case all, managed, joined
        var title: String { switch self { case .all: return "全部"; case .managed: return "我管理的"; case .joined: return "我加入的" } }
    }
    /// 我的群（不含私聊）。managed：我是群主或管理员的
    static func groups(_ all: [ChatGroup], _ kind: GroupKind) -> [ChatGroup] {
        all.filter { g in !g.isDirect && (kind == .all || (rank(g.role) < 2) == (kind == .managed)) }
    }

    /// 算「共同的群」时用的群：不含私聊（私聊在数据里也是一个会话，对方在里面也有「角色」）
    static func groupIDs(_ all: [ChatGroup]) -> Set<String> { Set(all.filter { !$0.isDirect }.map(\.id)) }

    // ---- 群成员 ----
    /// 群主、管理员排前面，其余保持接口给的顺序
    static func ordered(_ ms: [Member]) -> [Member] { ms.enumerated().sorted { (rank($0.element.role), $0.offset) < (rank($1.element.role), $1.offset) }.map(\.element) }

    // ---- 从手里的消息里找图片、文件、链接 ----
    struct Media: Identifiable, Equatable { var id: String; var seq: Int; var thumb: String, full: String; var video: Bool; var seconds: Int; var sender: String; var at: Int; var small = "" }
    struct FileItem: Identifiable, Equatable { var id: String; var seq: Int; var name: String; var size: Int; var url: String; var sender: String; var at: Int }
    struct Link: Identifiable, Equatable { var id: String; var seq: Int; var url: URL; var sender: String; var at: Int }

    /// 撤回的、「仅本机删除」的不算
    private static func usable(_ ms: [ChatMessage], _ hidden: Set<Int>) -> [ChatMessage] { ms.filter { !$0.recalled && !$0.hidden && !hidden.contains($0.seq) }.reversed() }
    /// 收藏的消息现在为什么回不去：在本机删除了、或者已被撤回（只看手里的消息，没取到的不知道）。还能回去就是 nil
    static func gone(_ seq: Int, in ms: [ChatMessage], hidden: Set<Int>) -> String? {
        if hidden.contains(seq) { return "这条消息已在本机删除，看不到了" }
        if ms.contains(where: { $0.seq == seq && $0.recalled }) { return "这条消息已被撤回" }
        return nil
    }
    /// 图片和视频，新的在前
    static func media(_ ms: [ChatMessage], hidden: Set<Int> = []) -> [Media] {
        usable(ms, hidden).flatMap { m in
            m.pieces.enumerated().compactMap { i, p -> Media? in
                switch p {
                case let .image(thumb, full, _, _, small): return Media(id: "\(m.seq)-\(i)", seq: m.seq, thumb: thumb, full: full, video: false, seconds: 0, sender: m.senderID, at: m.sentAt, small: small)
                case let .video(cover, url, _, _, sec, _): return Media(id: "\(m.seq)-\(i)", seq: m.seq, thumb: cover, full: url, video: true, seconds: sec, sender: m.senderID, at: m.sentAt)
                default: return nil
                }
            }
        }
    }
    static func files(_ ms: [ChatMessage], hidden: Set<Int> = []) -> [FileItem] {
        usable(ms, hidden).flatMap { m in
            m.pieces.enumerated().compactMap { i, p -> FileItem? in
                if case let .file(name, size, url) = p { return FileItem(id: "\(m.seq)-\(i)", seq: m.seq, name: name, size: size, url: url, sender: m.senderID, at: m.sentAt) }
                return nil
            }
        }
    }
    struct Voice: Identifiable, Equatable { var id: String; var seq: Int; var url: String; var seconds: Int; var sender: String; var at: Int }
    /// 语音，新的在前
    static func voices(_ ms: [ChatMessage], hidden: Set<Int> = []) -> [Voice] {
        usable(ms, hidden).flatMap { m in
            m.pieces.enumerated().compactMap { i, p -> Voice? in
                if case let .voice(url, seconds) = p { return Voice(id: "\(m.seq)-\(i)", seq: m.seq, url: url, seconds: seconds, sender: m.senderID, at: m.sentAt) }
                return nil
            }
        }
    }
    static func hasVoice(_ ms: [ChatMessage], hidden: Set<Int> = []) -> Bool {
        ms.contains { m in !m.recalled && !m.hidden && !hidden.contains(m.seq) && m.pieces.contains { if case .voice = $0 { true } else { false } } }
    }
    /// 图片按月分开，新的月份在前。title：「11月」，不是今年的带上年份；最新的一个月不写（一眼就知道是最近的）
    struct Month: Identifiable, Equatable { var id: Int; var title: String; var items: [Media] }
    static func months(_ l: [Media], _ t: Timeline = Timeline()) -> [Month] {
        var out: [Month] = []
        for m in l {
            let p = t.calendar.dateComponents([.year, .month], from: Date(timeIntervalSince1970: TimeInterval(m.at))), y = p.year ?? 0, n = p.month ?? 0, key = y * 100 + n
            if out.last?.id == key { out[out.count - 1].items.append(m); continue }
            out.append(Month(id: key, title: out.isEmpty ? "" : (y == t.calendar.component(.year, from: t.now) ? "" : "\(y)年") + "\(n)月", items: [m]))
        }
        return out
    }
    /// 「11月3日」，不是今年的带上年份
    static func day(_ at: Int, _ t: Timeline = Timeline()) -> String {
        let p = t.calendar.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: TimeInterval(at)))
        return (p.year == t.calendar.component(.year, from: t.now) ? "" : "\(p.year ?? 0)年") + "\(p.month ?? 0)月\(p.day ?? 0)日"
    }
    /// 文字里的网址，新的在前；同一个网址只留最新的那次
    static func links(_ ms: [ChatMessage], hidden: Set<Int> = []) -> [Link] {
        var seen = Set<String>(), out: [Link] = []
        for m in usable(ms, hidden) {
            for (i, u) in urls(in: m.plainText).enumerated() where seen.insert(u.absoluteString).inserted { out.append(Link(id: "\(m.seq)-\(i)", seq: m.seq, url: u, sender: m.senderID, at: m.sentAt)) }
        }
        return out
    }
    private static let urlPattern = try! NSRegularExpression(pattern: #"https?://[^\s<>"'`\u3000-\u303f\u4e00-\u9fff\uff00-\uffef]+"#, options: .caseInsensitive)
    /// 只认 http / https。主机那段带 @ 的不要（看着像 A 站、其实去 B 站）；句子末尾跟着的标点不算网址的一部分
    static func urls(in text: String) -> [URL] {
        urlPattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { m -> URL? in
            guard let r = Range(m.range, in: text) else { return nil }
            var raw = String(text[r])
            while let last = raw.last, ".,;:!?)]}>'\"".contains(last) { raw.removeLast() }
            let host = raw.split(separator: "/", omittingEmptySubsequences: true).dropFirst().first ?? ""
            guard !host.isEmpty, !host.contains("@"), !raw.contains("\\"), let u = URL(string: raw), u.host?.isEmpty == false else { return nil }
            return u
        }
    }

    // ---- 文字 ----
    /// 「今天 14:02」「昨天 09:30」「12/3 周三 10:00」；没有时间写「—」
    static func when(_ at: Int, _ t: Timeline = Timeline()) -> String { at > 0 ? "\(t.dayLabel(at)) \(t.clock(at))" : "—" }
    /// 取不到人数时不编数字
    static func memberCount(_ n: Int) -> String { n > 0 ? "\(n) 位成员" : "— 位成员" }
    static func size(_ bytes: Int) -> String { bytes > 0 ? ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) : "—" }
}
