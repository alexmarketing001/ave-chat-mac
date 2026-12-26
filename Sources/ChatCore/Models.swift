import Foundation

public struct ChatGroup: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var avatarURL: String
    public var memberCount: Int
    public var lastMessageAt: Int
    public var unread: Int
    public var lastSeq: Int
    public var lastText: String
    /// 我在这个群里的角色：Owner / Admin / Member
    public var role: String
    /// 私聊（只有演示数据里有：真接口现在只有群）
    public var isDirect: Bool
    public var peerID: String

    init(_ j: JSONValue, me: String) {
        id = j["group_id"].text
        name = j["name"].text.isEmpty ? id : j["name"].text
        avatarURL = j["avatar_url"].text
        memberCount = j["member_count"].int
        lastMessageAt = j["last_message_at"].int
        unread = j["unread_count"].int
        let last = j["last_message"]
        lastSeq = last["msg_seq"].int
        role = j["role"].text; isDirect = j["type"].text == "direct"; peerID = j["peer_id"].text
        if last.isNull { lastText = "" } else {
            let what = last["recalled"].bool ? "（已撤回）" : Emoji.replace(last["summary"].text).replacingOccurrences(of: "\n", with: " ")
            let from = last["sender_user_id"].text
            // 系统账号发的（谁被禁言、红包领完）：只写那句话，不写账号
            let who = from == me ? "我" : from == "administrator" ? "" : last["sender_nickname"].text
            lastText = who.isEmpty ? what : "\(who)：\(what)"
        }
    }
}

public struct Quote: Equatable, Sendable {
    public var seq: Int, name: String, summary: String, recalled: Bool
    public init(seq: Int, name: String, summary: String, recalled: Bool = false) { self.seq = seq; self.name = name; self.summary = summary; self.recalled = recalled }
}

public struct ChatMessage: Identifiable, Equatable, Sendable {
    public var seq: Int
    public var senderID: String
    public var nickname: String
    public var role: String
    public var avatarURL: String
    public var sentAt: Int
    public var recalled: Bool
    public var pieces: [Piece]
    public var quote: Quote?
    public var atIDs: [String]
    public var atAll: Bool
    /// 只有「正在输入」的整条不画
    public var hidden: Bool
    public var id: Int { seq }
    public var name: String { nickname.isEmpty ? (senderID.isEmpty ? "—" : senderID) : nickname }
    public var isTip: Bool { !recalled && !pieces.isEmpty && pieces.allSatisfy(\.isTip) }
    public var summary: String { recalled ? "（已撤回）" : pieces.isEmpty ? "[空消息]" : pieces.map(\.summary).joined(separator: " ") }
    public var plainText: String { pieces.compactMap { if case let .text(s) = $0 { return s }; return nil }.joined(separator: "\n") }

    public init(_ j: JSONValue) {
        seq = j["msg_seq"].int
        senderID = j["sender_user_id"].text
        nickname = j["sender_nickname"].text
        role = j["sender_role"].text
        avatarURL = j["sender_avatar_url"].text
        sentAt = j["sent_at"].int
        let body = j["body"]
        recalled = j["recalled"].bool || body.isNull
        let all = recalled ? [] : body.list.map(PieceParser.parse)
        pieces = all.compactMap { $0 }
        hidden = !recalled && !all.isEmpty && pieces.isEmpty
        let r = j["reply"]
        quote = r.isNull ? nil : Quote(seq: r["msg_seq"].int, name: r["sender_nickname"].text.isEmpty ? r["sender_user_id"].text : r["sender_nickname"].text, summary: Emoji.replace(r["summary"].text), recalled: r["recalled"].bool)
        atIDs = j["at_user_ids"].list.map(\.text)
        atAll = j["at_all"].bool
    }
}

/// 我发出去、还没从群里镜像回来的一条
public struct Outgoing: Identifiable, Equatable, Sendable {
    public enum State: Equatable, Sendable { case sending, sent, failed(String), unknown }
    /// 请求编号：重发沿用同一个，腾讯 5 分钟内只收一次
    public var id: String
    public var text: String
    public var quote: Quote?
    public var state: State
    public var at: Date
    /// 发的时候手里最新一条的序号；没拿到序号（结果未知）时只和它之后的消息对
    public var after: Int
    public var seq: Int?
    /// 出现过一次「结果未知」就一直记着：之后重发明确失败了，上一次也可能已经进群
    public var maybeSent = false
    /// 点了发送、还没轮到（一次发好几张时）：state 也是 sending，但请求还没发出去，可以直接拿掉
    public var waiting = false
    /// 发的是图片时：已经压好的图片内容（text 为空）。还没轮到的是没压过的原图
    public var image: Data? = nil
    public var atIDs: [String] = []
    public var atAll = false
}

public struct Member: Identifiable, Equatable, Sendable {
    public var id: String, nickname: String, role: String, avatarURL: String
    /// 正被禁言（空 = 服务端没说）、到什么时候（秒；空 = 永久）。那一刻的样子：现在有没有以 ChatStore.silence(of:in:) 为准
    public var muted: Bool?, mutedUntil: Int?
    public var name: String { nickname.isEmpty ? id : nickname }
    public init(id: String, nickname: String, role: String = "Member", avatarURL: String = "") { self.id = id; self.nickname = nickname; self.role = role; self.avatarURL = avatarURL }
    init(_ j: JSONValue) { id = j["user_id"].text; nickname = j["nickname"].text; role = j["role"].text.isEmpty ? "Member" : j["role"].text; avatarURL = j["avatar_url"].text; muted = j["muted"].isNull ? nil : j["muted"].bool; mutedUntil = j["muted_until"].int > 0 ? j["muted_until"].int : nil }
}

public struct GroupPage: Sendable { public var connected: Bool, mapped: Bool, me: String, mediaHosts: [String], groups: [ChatGroup]; public var imageMax = 368_640; public var speech = false
    /// 撤回别人的消息、禁言、解除禁言开着没有
    public var govern = false }
public struct MessagePage: Sendable { public var messages: [ChatMessage], hasMore: Bool; public init(messages: [ChatMessage], hasMore: Bool) { self.messages = messages; self.hasMore = hasMore } }
