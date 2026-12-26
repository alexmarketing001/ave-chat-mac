import Foundation

/// 取新消息的办法和网页版一样：从「最新一条往回 50 条」取起按序号合并，晚到的补得上、这一段里撤回的也会更新
public enum Sync {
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
    public static func settle(_ out: [Outgoing], with messages: [ChatMessage], me: String) -> [Outgoing] {
        var used = Set(out.compactMap(\.seq))
        return out.filter { it in
            if let s = it.seq { return !messages.contains { $0.seq == s } }
            guard it.state == .unknown || it.state == .sent else { return true }
            guard let hit = messages.first(where: { !used.contains($0.seq) && $0.senderID == me && !$0.recalled && $0.seq > it.after && $0.plainText == Emoji.replace(it.text) }) else { return true }
            used.insert(hit.seq); return false
        }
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
