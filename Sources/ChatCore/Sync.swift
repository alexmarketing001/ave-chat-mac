import Foundation

/// 取新消息的办法和网页版一样：从「最新一条往回 50 条」取起按序号合并，晚到的补得上、这一段里撤回的也会更新
public enum Sync {
    static func photo(_ m: ChatMessage) -> Bool { !m.pieces.isEmpty && m.pieces.allSatisfy { if case .image = $0 { return true }; return false } }
    public static let overlap = 50
    public enum Result: Equatable { case unchanged, merged([ChatMessage], added: Int), gap }

    public static func query(have: [ChatMessage]) -> PageQuery {
        let from = (have.last?.seq ?? 0) - overlap
        return from >= 1 ? .after(from) : .latest(limit: 100)
    }

    /// gap：中间有断档，调用的人换成最新一页，不悄悄丢掉中间那段
    public static func merge(_ have: [ChatMessage], _ got: MessagePage, query: PageQuery) -> Result {
        let last = have.last?.seq ?? 0
        if got.hasMore {
            if case .after = query { return .gap }
            if (got.messages.first?.seq ?? 0) > last + 1 { return .gap }
        }
        var bySeq = Dictionary(have.map { ($0.seq, $0) }, uniquingKeysWith: { _, b in b })
        var added = 0, changed = false
        var gone = Set<Int>()
        for var m in got.messages {
            // 引用的那条已经撤回了：接口回的引用可能还带着原文
            if let q = m.quote, !q.recalled, bySeq[q.seq]?.recalled == true { m.quote!.recalled = true }
            if let old = bySeq[m.seq] {
                // 撤回了就不会变回来：刚撤回、接口还没跟上的那几秒不闪回原文
                if old.recalled && !m.recalled { continue }
                if m.recalled, !old.recalled { gone.insert(m.seq) }
                if old != m { changed = true }
            } else { changed = true; if !m.hidden { added += 1 } }
            bySeq[m.seq] = m
        }
        // 刚被撤回的：更早取来的、引用它的那几条一起改
        if !gone.isEmpty { for (k, m) in bySeq { if let q = m.quote, !q.recalled, gone.contains(q.seq) { bySeq[k]!.quote!.recalled = true } } }
        return changed ? .merged(bySeq.values.sorted { $0.seq < $1.seq }, added: added) : .unchanged
    }

    /// 发出去的和镜像回来的对上了就收起
    public static func settle(_ out: [Outgoing], with messages: [ChatMessage], me: String) -> [Outgoing] { var none = Set<Int>(); return settle(out, with: messages, me: me, claimed: &none) }
    /// claimed：这个会话里已经认过主的序号，收起来的也留着。不留的话，没发出去的那张会把别的图当成自己、悄悄收掉。
    /// 没拿到序号的只能猜，宁可多留一会儿让人自己看：图片只认纯图片消息；一样的还有在路上的先不猜；几张都说不准、群里的又不够数时，分不清是哪张，都留着
    public static func settle(_ out: [Outgoing], with messages: [ChatMessage], me: String, claimed: inout Set<Int>) -> [Outgoing] {
        claimed.formUnion(out.compactMap(\.seq))
        func loose(_ o: Outgoing) -> Bool { o.seq == nil && (o.state == .unknown || o.state == .sent) }
        func alike(_ a: Outgoing, _ b: Outgoing) -> Bool { a.image != nil || b.image != nil ? a.image != nil && b.image != nil : a.text == b.text }
        func own(_ m: ChatMessage, after: Int, _ taken: Set<Int>) -> Bool { m.seq > after && m.senderID == me && !m.recalled && !taken.contains(m.seq) }
        let pictures = out.filter { loose($0) && $0.image != nil }, from = pictures.map(\.after).min() ?? 0
        let enough = pictures.count < 2 || messages.count { own($0, after: from, claimed) && photo($0) } >= pictures.count
        var left: [Outgoing] = []
        for it in out {
            if let s = it.seq { if !messages.contains(where: { $0.seq == s }) { left.append(it) }; continue }
            guard loose(it), it.image == nil || enough, !out.contains(where: { $0.id != it.id && $0.state == .sending && !$0.waiting && $0.seq == nil && alike($0, it) }),
                  let hit = messages.first(where: { own($0, after: it.after, claimed) && (it.image != nil ? photo($0) : $0.plainText == Emoji.replace(it.text)) }) else { left.append(it); continue }
            claimed.insert(hit.seq)
        }
        return left
    }
}

/// 多久取一次。网页版：打开的群 3 秒、群列表 30 秒，标签页在后台不取消息、60 秒看一眼群列表
public struct PollPace: Equatable, Sendable {
    public var messages: TimeInterval?
    public var groups: TimeInterval
    public enum Window: Sendable { case active, visible, hidden }
    /// quiet：这个群多久没有新消息了
    public static func pace(_ w: Window, quiet: TimeInterval, failures: Int) -> PollPace {
        if failures > 0 { let wait = min(60, 3 * pow(2, Double(min(failures, 5)))); return PollPace(messages: w == .hidden ? nil : wait, groups: max(30, wait)) }
        switch w {
        case .active: return PollPace(messages: quiet < 120 ? 3 : 6, groups: 30)
        case .visible: return PollPace(messages: 10, groups: 30)
        case .hidden: return PollPace(messages: nil, groups: 60)
        }
    }
}
