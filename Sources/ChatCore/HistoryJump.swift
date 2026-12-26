import Foundation

/// 跳到某一天：接口只能按序号取，不能按时间取。序号和时间是一个方向的，所以对着序号二分着问，
/// 每问一次能看到五十条的时间，几千条的群问六七次、几十万条的十几次就找到那天的头一条
public enum DayFind {
    /// 每次之间歇多久（秒）；最多问几次
    public static let rest = 0.2, most = 26
    public struct Hit: Equatable, Sendable {
        public var seq: Int, at: Int
        /// 是那一天的；那天没有消息时是之后最近的一条
        public var exact: Bool
        /// 一共问了几次
        public var asked: Int
    }
    /// day：那一天从几点到几点（秒）。newest：手里已经知道的、那天开始以后的一条（多半是手里最早的那条）。
    /// 回 nil：问完了也没有找到（超过次数）
    @MainActor public static func run(_ day: Range<Int>, newest: (seq: Int, at: Int), rest: Double = rest, asked: @MainActor (Int) -> Void = { _ in }, page: @MainActor (Int) async throws -> MessagePage) async throws -> Hit? {
        // 要找的是第一条不早于那天零点的：它在 lo 后面、不晚于 hi
        var lo = 0, hi = newest, n = 0
        func hit() -> Hit { Hit(seq: hi.seq, at: hi.at, exact: day.contains(hi.at), asked: n) }
        while hi.seq - lo > 1 {
            guard n < most else { return nil }
            try Task.checkCancellation()
            if n > 0, rest > 0 { try await Task.sleep(for: .seconds(rest)) }
            // 剩下的一页就能看全：从 hi 往前取；不然取中间那一页
            let from = hi.seq - lo <= 51 ? hi.seq : min(hi.seq, lo + (hi.seq - lo) / 2 + 25)
            n += 1; asked(n)
            let l = try await page(from).messages.filter { $0.seq < from && $0.sentAt > 0 }
            try Task.checkCancellation()
            // 这个序号往前什么都没有了，或者这一页都早于那天
            guard let a = l.first, let z = l.last, z.sentAt >= day.lowerBound else { lo = from - 1; continue }
            if a.sentAt < day.lowerBound { let m = l.first { $0.sentAt >= day.lowerBound }!; hi = (m.seq, m.sentAt); return hit() }
            hi = (a.seq, a.sentAt)
        }
        return hit()
    }
}

extension ChatStore {
    public enum DayResult: Equatable, Sendable { case hit(DayFind.Hit), later, failed(String), cancelled }
    /// 找那一天的头一条，并让它在手里：离得近的照常往上取；离得远的单独摆出那一段（见 Conversation.aside），不把中间几千条都取一遍
    public func find(day: Range<Int>, in id: String, asked: @MainActor (Int) -> Void = { _ in }) async -> DayResult {
        backToNewest(id)
        guard let have = conversations[id]?.messages.filter({ $0.sentAt > 0 }), let first = have.first, let last = have.last else { return .failed("这个会话还没有消息") }
        guard last.sentAt >= day.lowerBound else { return .later }
        // 就在手里
        if first.sentAt < day.lowerBound || conversations[id]?.hasOlder != true {
            let m = have.first { $0.sentAt >= day.lowerBound && $0.shows } ?? last
            return .hit(.init(seq: m.seq, at: m.sentAt, exact: day.contains(m.sentAt), asked: 0))
        }
        do {
            guard var hit = try await DayFind.run(day, newest: (first.seq, first.sentAt), asked: asked, page: { try await self.api.messages(id, .before($0)) }) else { return .failed("找了很多次还没找到那一天") }
            guard let c = conversations[id], !c.aside, let top = c.messages.first?.seq else { return .cancelled }
            if hit.seq < top {
                if top - hit.seq <= 150 { guard await ensureLoaded(seq: hit.seq, in: id) else { return .failed("没有取到那一天的消息") } }
                else {
                    try await Task.sleep(for: .seconds(DayFind.rest))
                    // 前面留十几条，往上看得到前一天的结尾
                    let p = try await api.messages(id, .before(hit.seq + 35))
                    try Task.checkCancellation()
                    guard p.messages.contains(where: { $0.seq == hit.seq }) else { return .failed("没有取到那一天的消息") }
                    setAside(id, p)
                }
            }
            // 头一条是撤回的、提示：列表里没有它那一行，跳到它后面第一条画得出来的
            if let m = conversations[id]?.messages.first(where: { $0.seq >= hit.seq && $0.shows }) { hit.seq = m.seq; hit.at = m.sentAt; hit.exact = day.contains(m.sentAt) }
            return .hit(hit)
        } catch is CancellationError { return .cancelled }
        catch let e as ChatError { return Task.isCancelled ? .cancelled : .failed(e.text) }
        catch { return Task.isCancelled ? .cancelled : .failed("没有取到，请重试") }
    }

    // ---- 单独摆出来的一段历史 ----
    /// 换成很早以前的一段。手里最新的那些先收着，回到最新时马上能放回来
    func setAside(_ id: String, _ p: MessagePage) {
        guard var c = conversations[id], !p.messages.isEmpty else { return }
        if !c.aside { c.kept = .init(messages: c.messages, hasOlder: c.hasOlder) }
        c.aside = true; c.messages = p.messages; c.hasOlder = p.hasMore
        conversations[id] = c
    }
    /// 放回最新的那些。没有在看历史时什么都不做
    public func backToNewest(_ id: String) {
        guard var c = conversations[id], c.aside else { return }
        let seen = Dictionary(c.messages.map { ($0.seq, $0) }, uniquingKeysWith: { _, b in b })
        // 看历史的时候撤回了的，放回来也还是撤回的
        c.messages = (c.kept?.messages ?? []).map { m in seen[m.seq].map { $0.recalled ? $0 : m } ?? m }
        c.hasOlder = c.kept?.hasOlder ?? true; c.aside = false; c.kept = nil
        conversations[id] = c
    }
    /// 看历史时滚到了底下：接着往后取。取到和最新的那些接上了，就又是平常的样子
    public func loadNewer(_ id: String) async {
        guard let c = conversations[id], c.aside, let last = c.messages.last?.seq, !fetchingNewer else { return }
        fetchingNewer = true; defer { fetchingNewer = false }
        do {
            let p = try await api.messages(id, .after(last))
            guard var now = conversations[id], now.aside, now.messages.last?.seq == last else { return }
            let more = p.messages.filter { $0.seq > last }
            now.messages += more
            if let kept = now.kept?.messages, !p.hasMore || (now.messages.last?.seq ?? 0) + 1 >= (kept.first?.seq ?? 0) {
                let end = now.messages.last?.seq ?? 0
                now.messages += kept.filter { $0.seq > end }; now.aside = false; now.kept = nil
            }
            conversations[id] = now
        } catch let e as ChatError { toast = e.text } catch {}
    }
}

extension ChatMessage {
    /// 列表里有自己的一行
    var shows: Bool { !recalled && !hidden && !isTip }
}
