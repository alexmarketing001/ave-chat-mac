import Foundation
import ChatCore

/// 会话列表的排序、过滤、搜索。全是纯函数：不碰界面、不碰网络，方便单独测
enum ChatListLogic {
    /// 固定的分组（自定义分组排在它们后面）
    struct Builtin: Identifiable, Equatable { var id, icon, name: String }
    static let builtins: [Builtin] = [
        .init(id: "all", icon: "bubble.left.and.bubble.right.fill", name: "全部"),
        .init(id: "mentions", icon: "at", name: "@我"),
        .init(id: "groups", icon: "person.2.fill", name: "群聊"),
        .init(id: "direct", icon: "person.fill", name: "私聊"),
        .init(id: "archived", icon: "archivebox.fill", name: "归档"),
    ]
    /// 自定义分组能选的图标
    static let folderIcons = ["folder", "envelope", "star", "heart", "flag", "bookmark", "bolt", "flame", "briefcase", "chart.line.uptrend.xyaxis", "megaphone", "gift", "gamecontroller", "graduationcap", "globe"]
    /// 图标念出来叫什么（读屏用）
    static func iconName(_ icon: String) -> String {
        ["folder": "文件夹", "envelope": "信封", "star": "星星", "heart": "爱心", "flag": "旗子", "bookmark": "书签", "bolt": "闪电", "flame": "火焰", "briefcase": "公文包", "chart.line.uptrend.xyaxis": "走势图",
         "megaphone": "喇叭", "gift": "礼物", "gamecontroller": "游戏手柄", "graduationcap": "学士帽", "globe": "地球"][icon] ?? icon
    }

    /// 列表要用到的、和「哪个会话」有关的状态。界面从 store / local 里取出来交给这里
    struct Input {
        var data = LocalData()
        /// 会话 → 未读数（已经扣掉正在看的、本机标过已读的）
        var unread: [String: Int] = [:]
        /// 有人 @我 且还没看到那条的会话
        var mentions: Set<String> = []
        func isUnread(_ id: String) -> Bool { (unread[id] ?? 0) > 0 || data.unreadMarks.contains(id) }
    }

    /// 界面停在的分组已经没有了（自定义分组被删、老版本的分组）：当成「全部」
    static func existing(_ folder: String, _ data: LocalData) -> String {
        builtins.contains { $0.id == folder } || data.folders.contains { $0.id == folder } ? folder : "all"
    }

    static func title(_ folder: String, _ data: LocalData) -> String {
        if folder == "all" { return "聊天" }
        return builtins.first { $0.id == folder }?.name ?? data.folders.first { $0.id == folder }?.name ?? "聊天"
    }

    /// 这个会话在不在这个分组里。归档了的只在「归档」里出现
    static func belongs(_ g: ChatGroup, to folder: String, _ x: Input) -> Bool {
        let archived = x.data.archivedChats.contains(g.id)
        if folder == "archived" { return archived }
        if archived { return false }
        switch folder {
        case "all": return true
        case "mentions": return x.mentions.contains(g.id)
        case "groups": return !g.isDirect
        case "direct": return g.isDirect
        default:
            // 分组被删了、但界面还停在它上面：当成「全部」，不给一个空列表
            guard let f = x.data.folders.first(where: { $0.id == folder }) else { return true }
            return f.kind == .unread ? x.isUnread(g.id) : f.chats.contains(g.id)
        }
    }

    /// 置顶的在前（按置顶的先后），其余按最新消息时间；时间一样的保持原来的先后
    static func sort(_ groups: [ChatGroup], pinned: [String]) -> [ChatGroup] {
        let order = Dictionary(pinned.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return groups.enumerated().sorted { a, b in
            switch (order[a.element.id], order[b.element.id]) {
            case let (x?, y?): return x < y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return (b.element.lastMessageAt, a.offset) < (a.element.lastMessageAt, b.offset)
            }
        }.map(\.element)
    }

    /// 一个分组里要显示的会话，已经排好
    static func arrange(_ groups: [ChatGroup], folder: String, _ x: Input) -> [ChatGroup] {
        sort(groups.filter { belongs($0, to: folder, x) }, pinned: x.data.pinnedChats)
    }

    /// 分组栏上的角标：这个分组里有未读的会话数；全是免打扰的群时画成灰色
    static func badge(_ groups: [ChatGroup], folder: String, _ x: Input) -> (count: Int, muted: Bool) {
        // 「@我」：未读清了、那条 @ 还没看到的也算
        let l = groups.filter { belongs($0, to: folder, x) && (folder == "mentions" || x.isUnread($0.id)) }
        return (l.count, !l.isEmpty && l.allSatisfy { x.data.mutedChats.contains($0.id) })
    }

    /// 标签栏「聊天」上的数：有没看过的新消息的会话有几个，归档的不算；全是免打扰的画成灰的。和分组栏「全部」的角标一个口径。
    /// 不走 badge：那个要先把每个会话的 @ 都算一遍，标签栏在别的页也画着，用不着
    static func tabBadge(_ groups: [ChatGroup], _ data: LocalData, unread: (ChatGroup) -> Int) -> (count: Int, muted: Bool) {
        let l = groups.filter { !data.archivedChats.contains($0.id) && (unread($0) > 0 || data.unreadMarks.contains($0.id)) }
        return (l.count, !l.isEmpty && l.allSatisfy { data.mutedChats.contains($0.id) })
    }

    /// 有未读的会话数：有未读数的，加上手动标了「未读」的（没有未读数、只有一个圆点的那种）
    static func unreadChats(_ groups: [ChatGroup], unread: (ChatGroup) -> Int, marks: Set<String>) -> Int {
        groups.filter { unread($0) > 0 || marks.contains($0.id) }.count
    }

    /// 有没有人 @我 且还没读。看手里已经取到的消息（每个会话的最近一页会在后台先取好）；还没取到的，看最新一条的摘要里有没有 @我的名字。
    /// 没打开过的群 readSeq 是 0，手里却有一整页、多半早就读过了：所以只看最新的 unread 条别人发的
    static func mentioned(_ g: ChatGroup, messages: [ChatMessage], me: String, myName: String, readSeq: Int, unread: Int) -> Bool {
        guard unread > 0, !me.isEmpty else { return false }
        // 消息按序号从小到大：从最新的往回看，看到读过的、或者数够了就停（大群手里可能有几千条）
        // 群列表里已经有、手里还没取到的那几条先扣掉；反过来手里比群列表还新的，照样看，但不算在 unread 里
        let last = messages.last?.seq ?? 0, limit = max(0, unread - max(0, g.lastSeq - last))
        var seen = 0
        for m in messages.reversed() {
            if m.seq <= readSeq || seen >= limit { break }
            guard m.senderID != me, !m.hidden else { continue }
            if m.seq <= g.lastSeq { seen += 1 }
            if !m.recalled, m.atAll || m.atIDs.contains(me) { return true }
        }
        // 最新一条已经在手里：上面看过了，不用再猜摘要
        if last >= g.lastSeq, last > 0 { return false }
        guard g.lastSeq > readSeq else { return false }
        let p = preview(g.lastText, direct: false)
        if p.who == "我" { return false }
        return mentions(p.text, name: myName) || mentions(p.text, name: "所有人")
    }
    /// 文字里有没有「@名字」。名字后面紧跟着字母、数字的不算（「@小明2」不是在 @「小明」）
    static func mentions(_ text: String, name: String) -> Bool {
        guard !name.isEmpty else { return false }
        var from = text.startIndex
        while let r = text.range(of: "@" + name, range: from..<text.endIndex) {
            if r.upperBound == text.endIndex || !(text[r.upperBound].isLetter || text[r.upperBound].isNumber) { return true }
            from = r.upperBound
        }
        return false
    }

    /// 把「发的人：内容」拆开。私聊不显示发的人
    static func preview(_ lastText: String, direct: Bool) -> (who: String, text: String) {
        guard let cut = lastText.range(of: "："), cut.lowerBound != lastText.startIndex, lastText.distance(from: lastText.startIndex, to: cut.lowerBound) <= 40 else { return ("", lastText) }
        return (direct ? "" : String(lastText[..<cut.lowerBound]), String(lastText[cut.upperBound...]))
    }

    /// 分组的先后，和分组栏从上到下一样：⌘1–9 按这个数
    static func folderOrder(_ data: LocalData) -> [String] { builtins.map(\.id) + data.folders.map(\.id) }
    /// 分组栏上写的名字（标题栏上「全部」写成「聊天」，见 title）
    static func folderName(_ id: String, _ data: LocalData) -> String { builtins.first { $0.id == id }?.name ?? tidyName(data.folders.first { $0.id == id }?.name ?? "") }

    /// 上下键换会话：没有选中的时候，往下进第一个、往上进最后一个；到头就停住。loops：到头接着从另一头来
    static func step(_ list: [String], from current: String?, by d: Int, loops: Bool = false) -> String? {
        guard !list.isEmpty, d != 0 else { return nil }
        guard let current, let i = list.firstIndex(of: current) else { return d > 0 ? list.first : list.last }
        if loops { let j = ((i + d) % list.count + list.count) % list.count; return j == i ? nil : list[j] }
        let j = min(max(i + d, 0), list.count - 1)
        return j == i ? nil : list[j]
    }

    // ---- 搜索 ----
    struct MessageHit: Identifiable, Equatable {
        var chat: String, chatName: String, seq: Int, sender: String, line: String, at: Int
        var id: String { "\(chat)#\(seq)" }
    }
    enum Item: Equatable, Identifiable {
        case chat(String), person(String), message(chat: String, seq: Int)
        var id: String {
            switch self {
            case let .chat(c): return "c:" + c
            case let .person(p): return "p:" + p
            case let .message(c, s): return "m:\(c)#\(s)"
            }
        }
    }
    struct Results: Equatable {
        var chats: [ChatGroup] = [], people: [Person] = [], messages: [MessageHit] = []
        var isEmpty: Bool { chats.isEmpty && people.isEmpty && messages.isEmpty }
        /// 上下键在结果里走的顺序：会话、群友、消息
        var items: [Item] { chats.map { .chat($0.id) } + people.map { .person($0.id) } + messages.map { .message(chat: $0.chat, seq: $0.seq) } }
        /// 会话、群友太多时先各显示前几个，免得把下面的消息挤出屏幕；expanded 里写了 "chats" / "people" 的那一段全显示
        /// 只多出一两个时不收：为了一两行再点一次「显示全部」不值得
        func capped(chats c: Int = 5, people p: Int = 3, slack: Int = 2, expanded: Set<String> = []) -> Results {
            var r = self
            if !expanded.contains("chats"), chats.count > c + slack { r.chats = Array(chats.prefix(c)) }
            if !expanded.contains("people"), people.count > p + slack { r.people = Array(people.prefix(p)) }
            return r
        }
    }

    static func normalized(_ q: String) -> String { q.trimmingCharacters(in: .whitespacesAndNewlines) }
    private static func has(_ s: String, _ q: String) -> Bool { s.range(of: q, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) != nil }

    /// groups：已经排好的全部会话（归档的也搜）。conversations：手里已经取到的消息，没取到的搜不到。
    /// name：账号 → 显示名（备注优先）。hidden：「仅本机删除」的消息不出现在结果里
    static func search(_ query: String, groups: [ChatGroup], people: [Person], conversations: [String: [ChatMessage]], me: String,
                       name: (String, String) -> String = { _, nick in nick }, hidden: [String: Set<Int>] = [:], peopleLimit: Int = 20, messageLimit: Int = 60) -> Results {
        let q = normalized(query)
        guard !q.isEmpty else { return Results() }
        var r = Results()
        r.chats = groups.filter { has($0.name, q) }
        r.people = Array(people.filter { $0.id != me && (has($0.name, q) || has(name($0.id, $0.name), q) || has($0.id, q)) }
            .sorted { ($0.lastSeenAt, $1.id) > ($1.lastSeenAt, $0.id) }.prefix(peopleLimit))
        var hits: [MessageHit] = []
        for g in groups {
            for m in conversations[g.id] ?? [] where !m.recalled && !m.hidden && !m.isTip && !(hidden[g.id]?.contains(m.seq) ?? false) {
                guard let line = m.plainText.split(whereSeparator: \.isNewline).map(String.init).first(where: { has($0, q) }) else { continue }
                hits.append(MessageHit(chat: g.id, chatName: g.name, seq: m.seq, sender: m.senderID == me ? "我" : name(m.senderID, m.name), line: snippet(line, q), at: m.sentAt))
            }
        }
        r.messages = Array(hits.sorted { ($0.at, $0.seq) > ($1.at, $1.seq) }.prefix(messageLimit))
        return r
    }

    /// 命中的那一行太长时，从关键词前面一点开始截，保证关键词看得见
    static func snippet(_ line: String, _ q: String, lead: Int = 12, max: Int = 90) -> String {
        let s = line.trimmingCharacters(in: .whitespaces)
        guard let r = s.range(of: q, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) else { return String(s.prefix(max)) }
        let before = s.distance(from: s.startIndex, to: r.lowerBound)
        let start = before > lead + 4 ? s.index(r.lowerBound, offsetBy: -lead) : s.startIndex
        let tail = s[start...]
        return (start == s.startIndex ? "" : "…") + String(tail.prefix(max)) + (tail.count > max ? "…" : "")
    }

    /// 把一行字按「是不是关键词」切成几段，界面上给命中的那几段上色
    static func highlight(_ line: String, _ query: String) -> [(text: String, hit: Bool)] {
        let q = normalized(query)
        guard !q.isEmpty else { return [(line, false)] }
        var out: [(String, Bool)] = [], from = line.startIndex
        while from < line.endIndex, let r = line.range(of: q, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], range: from..<line.endIndex), !r.isEmpty {
            if r.lowerBound > from { out.append((String(line[from..<r.lowerBound]), false)) }
            out.append((String(line[r]), true)); from = r.upperBound
        }
        if from < line.endIndex { out.append((String(line[from...]), false)) }
        return out
    }

    // ---- 分组的增删改 ----
    /// 每个会话在哪几个手选的分组里（按分组的先后）。「未读」这种按规则算的不算：列表里已经有未读数了
    static func tags(_ folders: [LocalData.Folder]) -> [String: [String]] {
        var out: [String: [String]] = [:]
        for f in folders where f.kind == .chats { for c in f.chats { out[c, default: []].append(tidyName(f.name)) } }
        return out
    }
    /// 分组页上那个数：手选的是选了几个（已经退掉的群不算），未读是现在有几个
    static func count(_ f: LocalData.Folder, _ groups: [ChatGroup], _ x: Input) -> Int {
        guard f.kind == .chats else { return groups.filter { belongs($0, to: f.id, x) }.count }
        let has = Set(f.chats); return groups.filter { has.contains($0.id) }.count
    }
    /// 「推荐」里的未读分组：没有才加。回：加进去的那个
    @discardableResult static func addUnread(_ folders: inout [LocalData.Folder]) -> LocalData.Folder? {
        guard !folders.contains(where: { $0.kind == .unread }) else { return nil }
        let f = LocalData.Folder(name: "未读", icon: "envelope", kind: .unread)
        folders.append(f); return f
    }
    /// 拖动排序：第 i 个往下挪了 dy，现在该排第几
    static func slot(_ i: Int, moved dy: CGFloat, row: CGFloat, count: Int) -> Int { min(max(i + Int((dy / row).rounded()), 0), max(0, count - 1)) }
    /// 拖着第 from 个停在第 to 个的位置上时，别的行该让开几行（-1 / 0 / 1）
    static func gap(_ i: Int, from: Int, to: Int) -> Int { from < to && i > from && i <= to ? -1 : from > to && i < from && i >= to ? 1 : 0 }
    static func place(_ folder: String, at to: Int, _ folders: inout [LocalData.Folder]) {
        guard let i = folders.firstIndex(where: { $0.id == folder }), folders.indices.contains(to), i != to else { return }
        folders.insert(folders.remove(at: i), at: to)
    }
    static func newFolderName(_ folders: [LocalData.Folder]) -> String {
        let used = Set(folders.map(\.name))
        if !used.contains("新分组") { return "新分组" }
        return (2...).lazy.map { "新分组 \($0)" }.first { !used.contains($0) } ?? "新分组"
    }
    /// 调分组的先后：d = -1 上移，1 下移
    static func move(_ folder: String, by d: Int, _ folders: inout [LocalData.Folder]) {
        guard let i = folders.firstIndex(where: { $0.id == folder }), folders.indices.contains(i + d) else { return }
        folders.swapAt(i, i + d)
    }
    /// 删掉一个分组（会话本身不动）。回：它后面（没有就前面）的那个分组
    @discardableResult static func remove(_ folder: String, _ folders: inout [LocalData.Folder]) -> String? {
        guard let i = folders.firstIndex(where: { $0.id == folder }) else { return folders.first?.id }
        folders.remove(at: i)
        return folders.indices.contains(i) ? folders[i].id : folders.last?.id
    }
    /// 名字两头的空白去掉；删空了给一个，免得分组栏上一片空白
    static func tidyName(_ name: String) -> String { let n = name.trimmingCharacters(in: .whitespacesAndNewlines); return n.isEmpty ? "未命名" : String(n.prefix(12)) }
    /// 名字框里最多留这么长：和存下来的一样，不会框里看着是全的、存下来少了几个字。前面的空格先留着，打字时不去动它
    static func clipName(_ name: String) -> String { String(name.prefix(name.prefix { $0.isWhitespace }.count + 12)) }
    /// 编辑页打开那一刻会话的顺序：已经在分组里的排在前面，好找
    static func editOrder(_ groups: [ChatGroup], pinned: [String], first: Set<String>) -> [String] {
        let l = sort(groups, pinned: pinned).map(\.id)
        return l.filter(first.contains) + l.filter { !first.contains($0) }
    }
    /// 照打开时的顺序摆。来了新消息、勾上去掉都不挪位置，不然手正要点的那一行会换成别的；后来才有的会话接在末尾
    static func keep(_ order: [String], _ groups: [ChatGroup]) -> [ChatGroup] {
        let by = Dictionary(groups.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), known = Set(order)
        return order.compactMap { by[$0] } + groups.filter { !known.contains($0.id) }.sorted { $0.id < $1.id }
    }
    /// 把一个会话加进分组 / 从分组里拿掉
    static func toggle(_ chat: String, in folder: String, _ folders: inout [LocalData.Folder]) {
        guard let i = folders.firstIndex(where: { $0.id == folder }), folders[i].kind == .chats else { return }
        if let j = folders[i].chats.firstIndex(of: chat) { folders[i].chats.remove(at: j) } else { folders[i].chats.append(chat) }
    }
}
