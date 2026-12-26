import Foundation
import Observation

/// 只存在这台电脑上的状态：接口里没有的功能（置顶、免打扰、表情回应、收藏、备注……）先放这里。
/// 界面上凡是用到这里的地方都要标「仅本机」：别人看不到，换一台电脑也没有。
public struct LocalData: Codable, Equatable, Sendable {
    public struct Folder: Codable, Equatable, Identifiable, Sendable {
        /// 里面有哪些会话是怎么定的：chats 手选；unread 按「有没有没看过的新消息」现算，不存名单
        public enum Kind: String, Codable, Sendable { case chats, unread }
        public var id: String, name: String, icon: String, chats: [String], kind: Kind
        public init(id: String = UUID().uuidString, name: String, icon: String = "folder", chats: [String] = [], kind: Kind = .chats) { self.id = id; self.name = name; self.icon = icon; self.chats = chats; self.kind = kind }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(String.self, forKey: .id); name = try c.decode(String.self, forKey: .name)
            icon = try c.decodeIfPresent(String.self, forKey: .icon) ?? "folder"; chats = try c.decodeIfPresent([String].self, forKey: .chats) ?? []
            // 旧文件没有这一项；以后的版本写了这里不认识的种类：都当成手选的，不能让整份数据读不出来
            kind = Kind(rawValue: try c.decodeIfPresent(String.self, forKey: .kind) ?? "") ?? .chats
        }
    }
    public struct Saved: Codable, Equatable, Identifiable, Sendable { public var id: String { "\(chat)#\(seq)" }; public var chat: String, seq: Int, name: String, text: String, at: Int; public init(chat: String, seq: Int, name: String, text: String, at: Int) { self.chat = chat; self.seq = seq; self.name = name; self.text = text; self.at = at } }
    /// 置顶的会话（有顺序）
    public var pinnedChats: [String] = []
    public var mutedChats: Set<String> = []
    /// 定时的免打扰到什么时候（Unix 秒）。是不是免打扰只看 mutedChats，这里只记哪几个到点要去掉；没写的就是一直免打扰
    public var muteUntil: [String: Int] = [:]
    public var archivedChats: Set<String> = []
    /// 手动标为未读
    public var unreadMarks: Set<String> = []
    public var folders: [Folder] = []
    /// 会话 → 消息序号 → 我点的表情
    public var reactions: [String: [String: [String]]] = [:]
    public var pinnedMessages: [String: [Int]] = [:]
    /// 「仅本机删除」的消息
    public var hiddenMessages: [String: Set<Int>] = [:]
    public var saved: [Saved] = []
    /// 账号 → 备注名
    public var remarks: [String: String] = [:]
    public var starredPeople: Set<String> = []
    public var blockedPeople: Set<String> = []
    public var quickReplies: [String] = []
    public var recentEmoji: [String] = []
    public init() {}
    /// 逐项读，文件里没有的用默认值：以后加一项，旧文件照样读得出来（自动生成的解码缺一个键就整份作废）。
    /// 加新的一项时这里也要加一行；Folder、Saved 以后加字段同样处理
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pinnedChats = try c.decodeIfPresent([String].self, forKey: .pinnedChats) ?? []
        mutedChats = try c.decodeIfPresent(Set<String>.self, forKey: .mutedChats) ?? []
        muteUntil = try c.decodeIfPresent([String: Int].self, forKey: .muteUntil) ?? [:]
        archivedChats = try c.decodeIfPresent(Set<String>.self, forKey: .archivedChats) ?? []
        unreadMarks = try c.decodeIfPresent(Set<String>.self, forKey: .unreadMarks) ?? []
        folders = try c.decodeIfPresent([Folder].self, forKey: .folders) ?? []
        reactions = try c.decodeIfPresent([String: [String: [String]]].self, forKey: .reactions) ?? [:]
        pinnedMessages = try c.decodeIfPresent([String: [Int]].self, forKey: .pinnedMessages) ?? [:]
        hiddenMessages = try c.decodeIfPresent([String: Set<Int>].self, forKey: .hiddenMessages) ?? [:]
        saved = try c.decodeIfPresent([Saved].self, forKey: .saved) ?? []
        remarks = try c.decodeIfPresent([String: String].self, forKey: .remarks) ?? [:]
        starredPeople = try c.decodeIfPresent(Set<String>.self, forKey: .starredPeople) ?? []
        blockedPeople = try c.decodeIfPresent(Set<String>.self, forKey: .blockedPeople) ?? []
        quickReplies = try c.decodeIfPresent([String].self, forKey: .quickReplies) ?? []
        recentEmoji = try c.decodeIfPresent([String].self, forKey: .recentEmoji) ?? []
    }
}

@MainActor @Observable public final class LocalState {
    public var data: LocalData {
        didSet {
            guard data != oldValue else { return }
            save()
            // 免打扰在别处关掉了（设置里清空、别的开关）：剩下的到点时间跟着去掉，免得以后又被它关一次
            if data.muteUntil != oldValue.muteUntil || data.mutedChats != oldValue.mutedChats {
                let live = data.muteUntil.filter { data.mutedChats.contains($0.key) }
                if live != data.muteUntil { data.muteUntil = live }
                waitForMute()
            }
        }
    }
    /// 别人点的表情（只有演示数据里有：真接口没有表情回应）。会话 → 序号 → 表情 → 人数
    public var othersReactions: [String: [Int: [String: Int]]] = [:]
    @ObservationIgnored private let file: URL?
    @ObservationIgnored private var pending: Task<Void, Never>?
    /// 等最近一个定时免打扰到点。没有定时的就没有它，不隔一会儿查一次
    @ObservationIgnored private var muteWait: Task<Void, Never>?

    /// file 为 nil：只放内存（截图检查时用，不碰用户自己的数据）
    public init(file: URL?) {
        self.file = file
        guard let file, let raw = try? Data(contentsOf: file) else { data = LocalData(); return }
        if let d = try? JSONDecoder().decode(LocalData.self, from: raw) { data = d; endMutes(); waitForMute(); return }
        // 文件在但读不出来（坏了，或者是更新的版本写的）：改名留底再用空数据，不让下一次存盘直接盖掉
        let bad = file.appendingPathExtension("bad")
        try? FileManager.default.removeItem(at: bad); try? FileManager.default.moveItem(at: file, to: bad)
        data = LocalData()
    }
    private func save() {
        guard let file else { return }
        pending?.cancel()
        pending = Task { [data] in
            try? await Task.sleep(for: .milliseconds(400)); if Task.isCancelled { return }
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? JSONEncoder().encode(data).write(to: file, options: .atomic)
        }
    }

    // ---- 会话 ----
    public func isPinned(_ chat: String) -> Bool { data.pinnedChats.contains(chat) }
    public func togglePin(_ chat: String) { if let i = data.pinnedChats.firstIndex(of: chat) { data.pinnedChats.remove(at: i) } else { data.pinnedChats.insert(chat, at: 0) } }
    public func isMuted(_ chat: String) -> Bool { data.mutedChats.contains(chat) }
    public func toggleMute(_ chat: String) { var d = data; d.mutedChats.formSymmetricDifference([chat]); d.muteUntil[chat] = nil; data = d }
    /// 免打扰到什么时候；nil = 一直
    public func mute(_ chat: String, until: Date?) { var d = data; d.mutedChats.insert(chat); d.muteUntil[chat] = until.map { Int($0.timeIntervalSince1970.rounded(.up)) }; data = d }
    /// 定时的免打扰什么时候结束；没免打扰、或者是一直免打扰的回 nil
    public func muteEnd(_ chat: String) -> Date? { isMuted(chat) ? data.muteUntil[chat].map { Date(timeIntervalSince1970: TimeInterval($0)) } : nil }
    /// 到点的去掉
    public func endMutes(now: Date = Date()) {
        let t = Int(now.timeIntervalSince1970), over = data.muteUntil.filter { $0.value <= t }.keys
        guard !over.isEmpty else { return }
        var d = data; for k in over { d.muteUntil[k] = nil; d.mutedChats.remove(k) }
        data = d
    }
    private func waitForMute() {
        muteWait?.cancel(); muteWait = nil
        guard let at = data.muteUntil.values.min() else { return }
        muteWait = Task { [weak self] in
            // 按挂钟算：电脑睡着的时间也算进去，醒来过了点就马上去掉
            try? await Task.sleep(for: .seconds(max(0, TimeInterval(at) - Date().timeIntervalSince1970) + 0.05), clock: .continuous)
            if !Task.isCancelled { self?.endMutes(); self?.waitForMute() }
        }
    }
    public func isArchived(_ chat: String) -> Bool { data.archivedChats.contains(chat) }
    public func toggleArchive(_ chat: String) { data.archivedChats.formSymmetricDifference([chat]) }

    // ---- 消息 ----
    public func myReactions(_ chat: String, _ seq: Int) -> [String] { data.reactions[chat]?[String(seq)] ?? [] }
    /// 「常用」表情最多记几个
    public static let recentEmojiMax = 35
    public func toggleReaction(_ chat: String, _ seq: Int, _ emoji: String) {
        var l = myReactions(chat, seq)
        if let i = l.firstIndex(of: emoji) { l.remove(at: i) } else { l.append(emoji) }
        data.reactions[chat, default: [:]][String(seq)] = l.isEmpty ? nil : l
        data.recentEmoji = ([emoji] + data.recentEmoji.filter { $0 != emoji }).prefix(Self.recentEmojiMax).map { $0 }
    }
    /// 一条消息下面要画的表情：表情、总人数、我点没点。按人数多到少
    public func reactions(_ chat: String, _ seq: Int) -> [(emoji: String, count: Int, mine: Bool)] {
        let mine = myReactions(chat, seq); var all = othersReactions[chat]?[seq] ?? [:]
        for e in mine { all[e, default: 0] += 1 }
        return all.map { ($0.key, $0.value, mine.contains($0.key)) }.sorted { ($0.count, $1.emoji) > ($1.count, $0.emoji) }
    }
    public func isPinned(_ chat: String, _ seq: Int) -> Bool { data.pinnedMessages[chat]?.contains(seq) ?? false }
    public func togglePin(_ chat: String, _ seq: Int) {
        var l = data.pinnedMessages[chat] ?? []
        if let i = l.firstIndex(of: seq) { l.remove(at: i) } else { l.append(seq) }
        data.pinnedMessages[chat] = l.isEmpty ? nil : l.sorted()
    }
    public func isHidden(_ chat: String, _ seq: Int) -> Bool { data.hiddenMessages[chat]?.contains(seq) ?? false }
    public func hide(_ chat: String, _ seqs: [Int]) { data.hiddenMessages[chat, default: []].formUnion(seqs) }
    public func isSaved(_ chat: String, _ seq: Int) -> Bool { data.saved.contains { $0.chat == chat && $0.seq == seq } }
    public func toggleSaved(_ item: LocalData.Saved) { if let i = data.saved.firstIndex(where: { $0.id == item.id }) { data.saved.remove(at: i) } else { data.saved.insert(item, at: 0) } }

    // ---- 人 ----
    /// 有备注用备注，没有用昵称
    public func name(_ uid: String, _ nickname: String) -> String { let r = data.remarks[uid] ?? ""; return r.isEmpty ? nickname : r }
}
