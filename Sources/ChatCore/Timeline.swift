import Foundation

public enum Row: Identifiable, Equatable {
    case day(key: Int, label: String)
    case unread
    case tip(seq: Int, text: String, time: String)
    case message(ChatMessage, mine: Bool, joined: Bool, time: String)
    case outgoing(Outgoing, joined: Bool, time: String)
    /// 刷屏折叠：同一段话连着出现 3 条以上，第一条照常画，后面的（messages）收成这一行。seq = 收起来的第一条的序号
    case folded(seq: Int, messages: [ChatMessage], time: String)
    public var id: String {
        switch self {
        case let .day(k, _): return "d\(k)"
        case .unread: return "unread"
        case let .tip(s, _, _): return "t\(s)"
        case let .message(m, _, _, _): return "m\(m.seq)"
        case let .outgoing(o, _, _): return "o\(o.id)"
        case let .folded(s, _, _): return "f\(s)"
        }
    }
}

public struct Timeline {
    public var calendar: Calendar
    public var now: Date
    public init(calendar: Calendar = .current, now: Date = Date()) { self.calendar = calendar; self.now = now }

    private func parts(_ at: Int) -> DateComponents { calendar.dateComponents([.year, .month, .day, .hour, .minute, .weekday], from: Date(timeIntervalSince1970: TimeInterval(at))) }
    private func ago(_ at: Int) -> Int { calendar.dateComponents([.day], from: calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(at))), to: calendar.startOfDay(for: now)).day ?? 0 }
    public func clock(_ at: Int) -> String { let p = parts(at); return String(format: "%02d:%02d", p.hour ?? 0, p.minute ?? 0) }
    public func dayLabel(_ at: Int) -> String {
        switch ago(at) { case 0: return "今天"; case 1: return "昨天"; default: break }
        let p = parts(at)
        if p.year != calendar.component(.year, from: now) { return "\(p.year ?? 0)/\(p.month ?? 0)/\(p.day ?? 0)" }
        return "\(p.month ?? 0)/\(p.day ?? 0) " + ["周日", "周一", "周二", "周三", "周四", "周五", "周六"][((p.weekday ?? 1) - 1) % 7]
    }
    /// 群列表右上角：今天写时:分，昨天写「昨天」，再早写日期
    public func shortTime(_ at: Int) -> String {
        guard at > 0 else { return "" }
        switch ago(at) { case 0: return clock(at); case 1: return "昨天"; default: break }
        let p = parts(at)
        return (p.year == calendar.component(.year, from: now) ? "" : "\(p.year ?? 0)/") + "\(p.month ?? 0)/\(p.day ?? 0)"
    }

    /// 刷屏折叠的门槛：纯文字、去掉首尾空白后至少这么多个字，连着出现至少这么多条
    public static let foldLength = 16, foldRun = 3
    /// 能参加折叠的消息回它的那段话；带引用、带图、太短的不算
    public static func foldKey(_ m: ChatMessage) -> String? {
        // 绝大多数消息在第一步就排除了：每条消息都要过这里，不先做费事的
        guard !m.recalled, m.quote == nil, m.pieces.count == 1, case let .text(s) = m.pieces[0], s.utf8.count >= foldLength else { return nil }
        func blank(_ u: Unicode.Scalar?) -> Bool { u.map { $0.properties.isWhitespace } ?? false }
        let t = blank(s.unicodeScalars.first) || blank(s.unicodeScalars.last) ? s.trimmingCharacters(in: .whitespacesAndNewlines) : s
        return t.index(t.startIndex, offsetBy: foldLength, limitedBy: t.endIndex) != nil ? t : nil
    }

    /// unread：(读到哪, 进群那一刻最新一条)。分界线画在这一段里第一条别人发的上面。
    /// govern：开着群管理。那时别人的消息不一定是他自己撤的（接口不说是谁），写成「某某 的消息已撤回」
    public func rows(_ messages: [ChatMessage], outgoing: [Outgoing] = [], me: String, unread: (after: Int, upTo: Int)? = nil, govern: Bool = false) -> [Row] {
        var rows: [Row] = [], day = -1, days = Set<Int>(), prev: ChatMessage?, lineDrawn = unread == nil
        var undo: (first: ChatMessage, count: Int)?
        // 正连着出现的同一段话：说了几条；第二条以后的（folded）等这一串断了再收成一行
        var run: (text: String, count: Int, folded: [ChatMessage])?
        func endRun() {
            if let r = run, let first = r.folded.first, let last = r.folded.last { rows.append(.folded(seq: first.seq, messages: r.folded, time: clock(last.sentAt))) }
            run = nil
        }
        // 同一天里的消息不用每条都去问日历（一个群几千条时这是最费时间的地方）：记住这一天从哪到哪，时:分直接算
        var from = 0, to = 0, plain = false
        func time(_ at: Int) -> String {
            guard plain, at >= from, at < to else { return clock(at) }
            let s = at - from, h = s / 3600, m = s % 3600 / 60
            return (h < 10 ? "0" : "") + String(h) + (m < 10 ? ":0" : ":") + String(m)
        }
        func openDay(_ at: Int) {
            if at >= from, at < to { return }
            let start = calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(at))), next = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86400)
            from = Int(start.timeIntervalSince1970); to = Int(next.timeIntervalSince1970)
            // 换夏令时的那天不是整 24 小时，时:分老老实实问日历
            plain = to - from == 86400 && TimeInterval(from) == start.timeIntervalSince1970
            let p = parts(at); let k = (p.year ?? 0) * 10000 + (p.month ?? 0) * 100 + (p.day ?? 0)
            guard k != day else { return }
            endRun(); day = k; prev = nil; undo = nil
            // 序号和时间的先后对不上时同一天可能开两回，只画一次日期（行的 id 不能重复）
            if days.insert(k).inserted { rows.append(.day(key: k, label: dayLabel(at))) }
        }
        for m in messages where !m.hidden {
            openDay(m.sentAt)
            if !lineDrawn, let u = unread, m.seq > u.after, m.seq <= u.upTo, m.senderID != me { endRun(); rows.append(.unread); lineDrawn = true; prev = nil; undo = nil }
            if m.recalled {
                endRun()
                func said(_ n: Int) -> String {
                    // 开着群管理：接口不说是谁撤的，自己的也可能是管理员撤的，都不说成「谁撤回了」
                    if m.senderID == me { return govern ? "你的\(n > 1 ? " \(n) 条" : "")消息已撤回" : n > 1 ? "你撤回了 \(n) 条消息" : "你撤回了一条消息" }
                    return govern ? "\(m.name) 的\(n > 1 ? " \(n) 条" : "")消息已撤回" : "\(m.name) 撤回了\(n > 1 ? " \(n) " : "一")条消息"
                }
                if let u = undo, u.first.senderID == m.senderID { undo = (u.first, u.count + 1); rows[rows.count - 1] = .tip(seq: u.first.seq, text: said(u.count + 1), time: time(m.sentAt)) }
                else { undo = (m, 1); rows.append(.tip(seq: m.seq, text: said(1), time: time(m.sentAt))) }
                prev = nil; continue
            }
            undo = nil
            if m.isTip { endRun(); rows.append(.tip(seq: m.seq, text: m.summary, time: time(m.sentAt))); prev = nil; continue }
            let key = Self.foldKey(m)
            if let key, run?.text == key {
                run!.count += 1
                if run!.count >= Self.foldRun {
                    // 第三条来了：把已经画出来的第二条收回去；从这里起都不单独画
                    if run!.count == Self.foldRun, case let .message(second, _, _, _) = rows.last { rows.removeLast(); run!.folded = [second] }
                    run!.folded.append(m); prev = nil; continue
                }
            } else { endRun(); if let key { run = (key, 1, []) } }
            let joined = prev.map { $0.senderID == m.senderID && (0...180).contains(m.sentAt - $0.sentAt) } ?? false
            let mine = m.senderID == me
            rows.append(.message(m, mine: mine, joined: joined, time: time(m.sentAt)))
            prev = m
        }
        endRun()
        for o in outgoing {
            let at = Int(o.at.timeIntervalSince1970)
            openDay(at)
            var joined = false
            if let p = prev { joined = p.senderID == me && at - p.sentAt <= 180 } else if case .outgoing = rows.last { joined = true }
            rows.append(.outgoing(o, joined: joined, time: clock(at)))
            prev = nil
        }
        return rows
    }

    /// 每一组连发的最后一条（行的 id）：小尾巴和头像只画在这一条上。
    /// 「下一行是接着同一个人的」才不算最后一条，所以只看下一行的 joined
    public static func groupEnds(_ rows: [Row]) -> Set<String> {
        var out = Set<String>()
        for (i, r) in rows.enumerated() {
            switch r {
            case .message, .outgoing:
                var goesOn = false
                if i + 1 < rows.count {
                    switch rows[i + 1] {
                    case let .message(_, _, joined, _): goesOn = joined
                    case let .outgoing(_, joined, _): goesOn = joined
                    default: break
                    }
                }
                if !goesOn { out.insert(r.id) }
            default: break
            }
        }
        return out
    }
}
