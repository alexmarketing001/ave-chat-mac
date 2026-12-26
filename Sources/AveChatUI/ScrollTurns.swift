import AppKit

/// 触控板手势排队听事件。右滑返回、左滑回复在单栏的聊天页上会同时听着：各挂各的监听时，谁先收到谁就把开头几下扣住，
/// 看清不归自己再直接还给窗口，另一个从头到尾不知道有过这一次手势，于是总有一边没反应，是哪边还要看谁后挂上。
/// 这里整个应用只挂一个监听，挨个问：前一个还回来的，先从头喂给后一个，都不要才还给窗口。谁先谁后结果都一样
@MainActor protocol ScrollTaker: AnyObject {
    func hear(_ e: NSEvent) -> ScrollSay
    /// 事件自己不带窗口时，还给哪个窗口
    var home: NSWindow? { get }
}
enum ScrollSay {
    /// 归我，到此为止
    case mine
    /// 不归我
    case pass
    /// 不归我，前面扣着的这几下也还回去
    case back([NSEvent])
}

@MainActor final class ScrollTurns {
    static let shared = ScrollTurns()
    private struct Seat { weak var who: (any ScrollTaker)? }
    private var line: [Seat] = [], monitor: Any?
    /// 有人在听时才挂着
    var listening: Bool { monitor != nil }

    func join(_ t: any ScrollTaker) {
        line.removeAll { $0.who == nil || $0.who === t }; line.append(Seat(who: t))
        if monitor == nil { monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in MainActor.assumeIsolated { ScrollTurns.shared.take(e) } ? nil : e } }
    }
    func leave(_ t: any ScrollTaker) { line.removeAll { $0.who == nil || $0.who === t }; rest() }
    private func rest() { if line.isEmpty, let m = monitor { NSEvent.removeMonitor(m); monitor = nil } }
    private func take(_ e: NSEvent) -> Bool {
        let l = line.compactMap(\.who)
        if l.count < line.count { line.removeAll { $0.who == nil }; rest() }
        return Self.hand(e, to: l[...])
    }
    /// 回 true = 有人要了，别往下传。to：先问谁后问谁
    static func hand(_ e: NSEvent, to l: ArraySlice<any ScrollTaker>) -> Bool {
        guard let t = l.first else { return false }
        let others = l.dropFirst()
        switch t.hear(e) {
        case .mine: return true
        case .pass: break
        case let .back(held): for h in held where !hand(h, to: others) { (h.window ?? t.home)?.sendEvent(h) }
        }
        return hand(e, to: others)
    }
}
