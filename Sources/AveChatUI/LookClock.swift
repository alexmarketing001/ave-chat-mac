import SwiftUI
import AppKit

/// 定时深色：到点变深、到点变回来（默认晚上 10 点到早上 7 点），和系统设的是什么无关
enum NightHours {
    static let mode = "night", fromKey = "look.night.from", toKey = "look.night.to"
    static func hours(_ extra: [String: String]) -> (from: Int, to: Int) {
        func hour(_ k: String, _ d: Int) -> Int { extra[k].flatMap(Int.init).flatMap { (0...23).contains($0) ? $0 : nil } ?? d }
        return (hour(fromKey, 22), hour(toKey, 7))
    }
    /// 两头一样就当没有这一段
    static func isDark(_ hour: Int, _ h: (from: Int, to: Int)) -> Bool { h.from == h.to ? false : h.from < h.to ? hour >= h.from && hour < h.to : hour >= h.from || hour < h.to }
    /// 下一次该换的时刻。夏令时跳过、重复的那一小时交给系统的日历算
    static func next(after now: Date, _ h: (from: Int, to: Int), _ cal: Calendar = .current) -> Date? {
        [h.from, h.to].compactMap { cal.nextDate(after: now, matching: DateComponents(hour: $0, minute: 0, second: 0), matchingPolicy: .nextTime) }.min()
    }
    static func text(_ h: (from: Int, to: Int)) -> String { "\(clock(h.from))–\(h.to < h.from ? "次日 " : "")\(clock(h.to))" }
    static func clock(_ h: Int) -> String { String(format: "%02d:00", h) }
}

/// 现在该是深色还是浅色由它定，别处不直接改 NSApp.appearance。
/// 只有选了「定时深色」才有一个定时器（只响一次，响了再定下一个）和几个通知；选别的时候什么都不留
@MainActor final class LookClock {
    static let shared = LookClock()
    private(set) var timer: Timer?
    private var hooks: [(NotificationCenter, NSObjectProtocol)] = []
    private weak var set: AppSettings?
    /// 现在几点。测试里换成假的
    var now: () -> Date = { Date() }
    /// 真去换外观的那一下。测试里换成记一笔
    var apply: (String) -> Void = { RootView.look($0) }
    private var last: String?

    /// 设置里会影响深浅色的几项：变了就要重新看一眼
    static func key(_ s: AppSettings) -> String { "\(s.appearance)|\(s.extra[NightHours.fromKey] ?? "")|\(s.extra[NightHours.toKey] ?? "")" }

    func follow(_ s: AppSettings) {
        set = s
        if s.appearance == NightHours.mode { if hooks.isEmpty { listen() } } else { quiet() }
        look()
    }
    /// 现在该是哪一种：auto / light / dark
    static func wanted(_ s: AppSettings, at now: Date, _ cal: Calendar = .current) -> String {
        s.appearance != NightHours.mode ? s.appearance : NightHours.isDark(cal.component(.hour, from: now), NightHours.hours(s.extra)) ? "dark" : "light"
    }
    private func look() {
        guard let set else { return }
        let w = Self.wanted(set, at: now())
        if w != last, last != nil { LookFade.run() }
        last = w; apply(w)
        guard set.appearance == NightHours.mode else { return }
        timer?.invalidate(); timer = nil
        guard let next = NightHours.next(after: now(), NightHours.hours(set.extra)) else { return }
        // 过一秒再看：定时器早响几毫秒的话，会以为还没到点
        let t = Timer(timeInterval: max(1, next.timeIntervalSince(now()) + 1), repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
        t.tolerance = 5
        RunLoop.main.add(t, forMode: .common); timer = t
    }
    /// 合上盖子睡过了点、改了时间、换了时区：定时器不准了，重新看一眼
    private func listen() {
        func on(_ c: NotificationCenter, _ n: Notification.Name) { hooks.append((c, c.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.look() } })) }
        on(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification)
        on(.default, .NSSystemClockDidChange); on(.default, .NSSystemTimeZoneDidChange)
    }
    private func quiet() { timer?.invalidate(); timer = nil; for (c, o) in hooks { c.removeObserver(o) }; hooks = [] }
    var listening: Bool { !hooks.isEmpty }
}

/// 换深浅色、主色、背景、字体时整个窗口淡过去，不是一下子跳。由系统的图层过渡来做：不截图、不另盖一层
@MainActor enum LookFade {
    static let time = 0.25
    static func run(_ window: NSWindow? = nil) {
        guard let w = window ?? AppLifecycle.mainWindow, w.isVisible, let l = w.contentView?.layer else { return }
        let t = CATransition(); t.type = .fade; t.duration = Motion.reduced ? Motion.Time.fade : time; t.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        l.add(t, forKey: "look")
    }
    /// 设置里会让整个窗口换样子的几项（深浅色另由 LookClock 管）
    static func key(_ s: AppSettings) -> String { "\(s.accent)|\(s.wallpaper)|\(s.textSize)|\(TextFace.current(s))" }
}
