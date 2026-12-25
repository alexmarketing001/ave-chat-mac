import Foundation

/// 没看过的 @：每个会话里 @ 了我（或 @ 所有人）、还没在屏幕上出现过的消息。只放内存，和「已读」是两回事：
/// 打开会话的那一刻整个会话就记成已读了，但一屏放不下的 @ 其实还没看到，要单独记着。
/// 只认手里取到的消息；未读比取到的一页还多时，更早的那些等往上翻到了再补（见 older）
public struct UnseenMentions: Equatable {
    /// 会话 → 没看过的 @ 的序号，从早到晚
    public private(set) var left: [String: [Int]] = [:]
    /// 正看着的会话刚到的：先不往外说。等界面把它摆好、说了看没看见再定，不然停在底部时提示会闪一下
    private(set) var fresh: [String: [Int]] = [:]
    /// 查到哪了。high：查过的最新一条；more：往上还有几条别人发的未读没取到；floor：上一次就查过的，不再往上越过它
    struct Span: Equatable { var high: Int, more = 0, floor = 0 }
    private(set) var spans: [String: Span] = [:]
    public init() {}

    static func calls(_ m: ChatMessage, _ me: String) -> Bool { !m.recalled && (m.atAll || m.atIDs.contains(me)) }
    private mutating func add(_ id: String, _ seqs: [Int], hold: Bool) {
        guard !seqs.isEmpty else { return }
        if hold { fresh[id] = Set(fresh[id] ?? []).union(seqs).sorted() } else { left[id] = Set(left[id] ?? []).union(seqs).sorted() }
    }

    /// 打开了一个有未读的会话。count：几条别人发的没读；upTo：打开时群列表里最新一条（比它还新的都是刚来的，不占 count）。
    /// 从最新的往回数，数法和未读分界线一样。以前查过的那段不再查：看过的不能又冒出来
    mutating func opened(_ id: String, _ ms: [ChatMessage], count: Int, upTo: Int, me: String, hold: Bool = false) {
        let old = spans[id]
        var need = count, met = false, found: [Int] = []
        for m in ms.reversed() {
            if let old, m.seq <= old.high { met = true; break }
            let late = upTo > 0 && m.seq > upTo
            if !late, need == 0 { break }
            guard m.senderID != me, !m.hidden else { continue }
            if !late { need -= 1 }
            if Self.calls(m, me) { found.append(m.seq) }
        }
        add(id, found, hold: hold)
        let high = max(old?.high ?? 0, ms.last?.seq ?? 0)
        spans[id] = met ? Span(high: high, more: old!.more, floor: old!.floor) : Span(high: high, more: max(0, need), floor: old?.high ?? 0)
    }
    /// 打开的会话没有未读：从这一条往后才算新的
    mutating func upToDate(_ id: String, _ seq: Int) { var s = spans[id] ?? Span(high: 0); s.high = max(s.high, seq); spans[id] = s }
    /// 重启后把上次没看过的 @ 放回来；查到 seq 为止的都查过了，看过的不会再冒出来
    mutating func recall(_ id: String, _ seqs: [Int], _ seq: Int) { upToDate(id, seq); add(id, seqs, hold: false) }
    /// 开着的会话又取到了更新的消息
    mutating func grew(_ id: String, _ ms: [ChatMessage], me: String, hold: Bool = false) {
        guard var s = spans[id], let last = ms.last?.seq, last > s.high else { return }
        add(id, ms.reversed().prefix { $0.seq > s.high }.filter { $0.senderID != me && !$0.hidden && Self.calls($0, me) }.map(\.seq), hold: hold)
        // 中间断了一截（离开太久，换成了最新一页）：那一截也是没看过的，往上翻到时一路补到上次查过的地方
        if let first = ms.first?.seq, first > s.high + 1 { s.floor = s.high; s.more = .max }
        s.high = last; spans[id] = s
    }
    /// 往上翻，又取到更早的一页：还在未读范围里的才算
    mutating func older(_ id: String, _ page: [ChatMessage], me: String) {
        guard var s = spans[id], s.more > 0 else { return }
        var found: [Int] = []
        for m in page.reversed() {
            if m.seq <= s.floor { s.more = 0; break }
            if s.more == 0 { break }
            guard m.senderID != me, !m.hidden else { continue }
            s.more -= 1
            if Self.calls(m, me) { found.append(m.seq) }
        }
        spans[id] = s; add(id, found, hold: false)
    }
    /// 看见了这一段。界面已经摆好了，刚到的里面没看见的这时才算数
    mutating func saw(_ id: String, _ r: ClosedRange<Int>) {
        left[id]?.removeAll(where: r.contains); fresh[id]?.removeAll(where: r.contains)
        settle(id)
        if left[id]?.isEmpty == true { left[id] = nil }
    }
    /// 刚到的那些：没人看着，直接算数
    mutating func settle(_ id: String) { if let f = fresh.removeValue(forKey: id) { add(id, f, hold: false) } }
    /// 后来撤回了的不算
    mutating func drop(recalledIn ms: [ChatMessage], _ id: String) {
        let mine = Set((left[id] ?? []) + (fresh[id] ?? []))
        guard let from = mine.min() else { return }
        for m in ms.reversed() { if m.seq < from { break }; if m.recalled, mine.contains(m.seq) { left[id]?.removeAll { $0 == m.seq }; fresh[id]?.removeAll { $0 == m.seq } } }
        if left[id]?.isEmpty == true { left[id] = nil }
    }
    /// 标为已读：都不要了，没翻到的那些也不再补
    mutating func clear(_ id: String) { left[id] = nil; fresh[id] = nil; spans[id]?.more = 0 }
    mutating func clearAll() { for id in Set(left.keys).union(fresh.keys).union(spans.keys) { clear(id) } }
    func waits(_ id: String) -> Bool { left[id] != nil || fresh[id] != nil }
}

extension ChatStore {
    /// 界面报告：这一段（序号）刚在屏幕上看见了
    public func sawMentions(_ id: String, in r: ClosedRange<Int>) { guard book.waits(id) else { return }; book.saw(id, r); shareMentions() }
    /// 界面摆好了但没人在看（应用在后台、上面盖着别的页）：刚到的照实算成没看过
    public func settleMentions(_ id: String) { book.settle(id); shareMentions() }
    /// 不碰已读，只把没看过的 @、没看到的新消息从哪条开始清掉
    public func clearMentions(_ id: String) { book.clear(id); shareMentions(); forget(id) }
    /// 有没有没看过的 @（刚到、还没定的也算）。不会让读它的界面跟着重算
    public func hasMentions(_ id: String) -> Bool { book.waits(id) }
    /// 真的变了才换：读它的有整个会话列表
    func shareMentions() { if mentions != book.left { mentions = book.left } }
    /// 这个会话的消息列表正摆在屏幕上、有人在看：新来的 @ 先等它报告看没看见
    func held(_ id: String) -> Bool { listShown == id && id == selected && viewing && !covered && window == .active }
}
