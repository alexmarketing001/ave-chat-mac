import SwiftUI
import AppKit
import LocalAuthentication
import ChatCore

/// 密码锁：默认不开。开了以后，⌃⌘L、离开太久、电脑锁屏都会把整个窗口锁上，重新打开应用也先锁着。
/// 锁着时主界面不是盖住，是整个拆掉：群名、消息、草稿都不在窗口里，提示条、切换器、右键菜单这些挂在主界面上的东西也跟着没了。
/// 密码怎么存见 PassSeal；设了没有只看钥匙串里有没有那一条，不另外记一个开关，免得改一下设置文件就绕过去

/// 触控 ID。测试和截图检查用假的，绝不弹系统的指纹窗口
struct FingerReader {
    var ready: () -> Bool
    var ask: () async -> Bool
    static let none = FingerReader(ready: { false }, ask: { false })
    static let system = FingerReader(
        ready: { LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) },
        ask: {
            // 只认指纹，不许退回到电脑的开机密码：知道开机密码的人不一定该看到这里
            let c = LAContext(); c.localizedFallbackTitle = ""; c.localizedCancelTitle = "用密码"
            return (try? await c.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: "解锁群聊")) ?? false
        })
}

@MainActor @Observable final class PassLock {
    /// 过多久自动锁（秒）；0 = 不自动
    static let spans: [(id: Int, name: String)] = [(60, "1 分钟"), (300, "5 分钟"), (3600, "1 小时"), (18000, "5 小时"), (0, "不自动")]
    static let afterKey = "lock.after", touchKey = "lock.touch", wrongKey = "lock.wrong", untilKey = "lock.until"
    /// 密码最短几位；连着错几次要等、等多久
    static let least = 4, most = 5, pause = 30.0

    @ObservationIgnored private let vault: PassVault
    @ObservationIgnored private let prefs: AppSettings
    @ObservationIgnored private let rounds: Int
    @ObservationIgnored let finger: FingerReader
    @ObservationIgnored var now: () -> Date = Date.init
    /// 多久没动键盘鼠标了（秒）
    @ObservationIgnored var idle: () -> Double = { CGEventType(rawValue: ~0).map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) } ?? 0 }
    /// 锁上那一刻、打开那一刻要做的（见 AppModel.curtain）
    @ObservationIgnored var onLock: () -> Void = {}
    @ObservationIgnored var onOpen: () -> Void = {}

    /// 设了密码
    private(set) var on: Bool
    /// 先写好再通知（和 ListFrame.box 一个道理）：先通知后写的话，界面有可能当场重算、读到「没锁」，之后再没人告诉它，锁了却没盖住
    private(set) var locked: Bool {
        get { access(keyPath: \.locked); return shut }
        set { shut = newValue; withMutation(keyPath: \.locked) {} }
    }
    @ObservationIgnored private var shut = false
    /// 正在算密码对不对
    private(set) var busy = false
    /// 忘了密码，正在退出登录
    var leaving = false
    /// 输错一次加一：输入框抖一下
    private(set) var shakes = 0
    /// 输入框下面那句话
    private(set) var note = ""
    /// 这台电脑现在能不能用指纹
    private(set) var hasFinger = false

    init(vault: PassVault, settings: AppSettings, finger: FingerReader = .none, rounds: Int = PassSeal.rounds) {
        self.vault = vault; prefs = settings; self.finger = finger; self.rounds = rounds
        let there = vault.exists
        on = there; shut = there
    }

    // ---- 设置项 ----
    var after: Int {
        get { let v = prefs.extra[Self.afterKey].flatMap(Int.init) ?? 300; return Self.spans.contains { $0.id == v } ? v : 300 }
        set { prefs.extra[Self.afterKey] = newValue == 300 ? nil : "\(newValue)"; plan() }
    }
    var touch: Bool { get { prefs.flag(Self.touchKey) } set { prefs.setFlag(Self.touchKey, newValue) } }
    /// 问一次系统有没有指纹。开了锁屏、开了设置页时才问
    func look() { let r = finger.ready(); if hasFinger != r { hasFinger = r } }

    /// 新密码行不行：不行回一句为什么
    static func flaw(_ word: String, again: String) -> String? {
        if word.count < least { return "密码至少 \(least) 位" }
        if word != again { return "两次输入的不一样" }
        return nil
    }

    // ---- 设、改、关 ----
    /// 设一个新密码（改密码也走这里，之前先用 check 验过旧的）。没存进钥匙串回 false，原来的样子不变
    func put(_ word: String) async -> Bool {
        guard !busy else { return false }
        busy = true; defer { busy = false }
        let vault = vault, rounds = rounds
        guard await Task.detached(operation: { PassSeal(word, rounds: rounds).map(vault.save) ?? false }).value else { return false }
        on = true; clean(); watch(); return true
    }
    /// 关掉密码锁
    @discardableResult func remove() -> Bool {
        guard vault.clear() else { return false }
        on = false; clean(); touch = false; unwatch()
        if locked { open() }
        return true
    }
    private func clean() { note = ""; if prefs.extra[Self.wrongKey] != nil { prefs.extra[Self.wrongKey] = nil }; if prefs.extra[Self.untilKey] != nil { prefs.extra[Self.untilKey] = nil } }

    // ---- 验 ----
    /// 还要等几秒才能再试。记在设置里：退出再打开也绕不过去；电脑的钟被拨过也不会等得比 30 秒更久
    func wait() -> Int {
        guard let t = prefs.extra[Self.untilKey].flatMap(Double.init) else { return 0 }
        return Int(min(Self.pause, max(0, t - now().timeIntervalSince1970)).rounded(.up))
    }
    /// 密码对不对。错了记一次，连着错 5 次要等 30 秒
    func check(_ word: String) async -> Bool {
        guard !busy, !word.isEmpty, wait() == 0 else { return false }
        busy = true; defer { busy = false }
        let vault = vault
        // 读钥匙串、算散列都要一点时间，不占主线程
        let r = await Task.detached(operation: { vault.load().map { $0.opens(word) } }).value
        guard let r else { note = "没能从钥匙串里读出密码，请再试一次"; shakes += 1; return false }
        if r { clean(); return true }
        let n = (prefs.extra[Self.wrongKey].flatMap(Int.init) ?? 0) + 1
        if n >= Self.most {
            prefs.extra[Self.wrongKey] = nil; prefs.extra[Self.untilKey] = "\(now().timeIntervalSince1970 + Self.pause)"; note = ""
        } else {
            prefs.extra[Self.wrongKey] = "\(n)"; note = n >= Self.most - 2 ? "密码不对，再错 \(Self.most - n) 次要等 30 秒" : "密码不对"
        }
        shakes += 1; return false
    }
    func hush() { if !note.isEmpty { note = "" } }

    // ---- 锁上、打开 ----
    func lock() {
        guard on, !locked else { return }
        locked = true; note = ""; timer?.invalidate(); timer = nil; asked = false
        onLock()
    }
    func unlock(_ word: String) async { if locked, await check(word) { open() } }
    /// 用指纹打开。auto：切回这个窗口时自己问的那一次，每次锁上只问一回，取消了就不再烦人
    func press(auto: Bool = false) async {
        guard locked, touch, hasFinger, !leaving, !(auto && asked), !pressing else { return }
        asked = true; pressing = true
        let r = await finger.ask()
        pressing = false
        if r, locked, !leaving { clean(); open() }
    }
    @ObservationIgnored private var asked = false
    @ObservationIgnored private var pressing = false
    private func open() {
        onOpen(); leaving = false; note = ""
        withAnimation(.easeOut(duration: Motion.reduced ? Motion.Time.fade : 0.22)) { locked = false }
        away = nil; nap = nil; plan()
    }

    // ---- 自动锁 ----
    // 只在设了密码时才听。定时器一次只排一个，排在最早可能要锁的那一刻：平时最多一个间隔醒一次
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var heard: [(NotificationCenter, NSObjectProtocol)] = []
    /// 从什么时候起不在最前面
    @ObservationIgnored private(set) var away: Date?
    /// 听不听系统的通知。截图检查、测试里不听
    @ObservationIgnored var listens = false
    var watching: Bool { !heard.isEmpty }
    var planned: Bool { timer != nil }

    /// 设了密码就开始听；没设就什么都不挂
    func watch() {
        guard on else { return }
        plan()
        guard listens, heard.isEmpty else { return }
        func hear(_ c: NotificationCenter, _ n: Notification.Name, _ run: @escaping @MainActor (PassLock) -> Void) {
            heard.append((c, c.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { if let self { run(self) } } }))
        }
        hear(DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsLocked")) { $0.lock() }
        hear(NSWorkspace.shared.notificationCenter, NSWorkspace.sessionDidResignActiveNotification) { $0.lock() }
        hear(NSWorkspace.shared.notificationCenter, NSWorkspace.willSleepNotification) { $0.slept() }
        hear(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification) { $0.woke() }
        hear(.default, NSApplication.didResignActiveNotification) { $0.left() }
        hear(.default, NSApplication.didBecomeActiveNotification) { $0.came() }
    }
    func unwatch() { timer?.invalidate(); timer = nil; heard.forEach { $0.removeObserver($1) }; heard = []; away = nil; nap = nil }
    func left() { away = now(); plan() }
    /// 回到最前面：先看离开得够不够久，够了就锁上，不让人先看到一眼
    func came() { tick(); away = nil; nap = nil; if !locked { plan() } }
    /// 到点了看一眼：该锁就锁，还差多久就再排多久
    func tick() {
        guard on, !locked, after > 0 else { return }
        if resting >= Double(after) { lock() } else { plan() }
    }
    /// 电脑睡过一觉：从什么时候起就没人动了，什么时候醒的（还没醒是 nil）。应用一直停在最前面时只能看「多久没动键盘鼠标」，
    /// 醒来时动的那一下会把它清零，看不出中间睡了几小时
    @ObservationIgnored private var nap: (from: Date, woke: Date?)?
    func slept() { nap = (now().addingTimeInterval(-resting), nil) }
    func woke() { nap?.woke = now(); tick() }
    private var resting: Double {
        if let away { return now().timeIntervalSince(away) }
        guard let nap else { return idle() }
        // 醒来以后又动过：睡的那一段不再算
        if let w = nap.woke, idle() < now().timeIntervalSince(w) { return idle() }
        return now().timeIntervalSince(nap.from)
    }
    private func plan() {
        timer?.invalidate(); timer = nil
        guard on, !locked, after > 0, listens else { return }
        let t = Timer(timeInterval: max(1, Double(after) - resting + 0.2), repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        t.tolerance = 1; RunLoop.main.add(t, forMode: .common); timer = t
    }
}

// ---- 锁上时整个应用要做的 ----
extension AppModel {
    /// 截图检查、测试：密码只放内存，指纹是假的，不听系统通知。只有打包好的应用才用钥匙串：
    /// 不然跑测试时会读到这台电脑上真的设过的那个密码，一上来就锁着
    static func makeLock(_ settings: AppSettings, probing: Bool) -> PassLock {
        guard !probing, Bundle.main.bundleURL.pathExtension == "app" else {
            // 截图检查里按钮要看得到样子；点了只当没认出来
            return PassLock(vault: MemoryPassVault(), settings: settings, finger: FingerReader(ready: { probing }, ask: { false }), rounds: 1000)
        }
        let l = PassLock(vault: KeychainPassVault(), settings: settings, finger: .system)
        l.listens = true
        return l
    }
    func hangLock() {
        lock.onLock = { [weak self] in self?.curtain() }
        lock.onOpen = { [weak self] in
            // 锁着时来的消息不补弹：重新从现在记起
            BannerCenter.shared.forget()
            if self?.probing != true { AppLifecycle.mainWindow?.miniwindowImage = nil }
        }
        lock.watch()
    }
    /// 锁上那一刻：正在放的停下，盖在窗口外面的、开着的小层全收掉。整页、列表停在哪、写了一半的字都留着，打开以后还是原样
    private func curtain() {
        store.viewing = false
        VoicePlayer.shared.stop(); FloatingVideo.shared.end()
        // 话筒也要关：锁着的时候不能还在听、还往看不见的输入框里写
        Dictation.shared.stop()
        ui.viewer = nil; ViewerStage.shared.drop()
        ui.menu = nil; ui.toast = nil; ui.toastAct = nil
        if case .passcode? = ui.sheet { ui.sheet = nil }
        ConfirmCenter.shared.cancel(); BannerCenter.shared.forget(); QuickSwitcher.shared.close(); ChatPeek.shared.close()
        RowReveal.shared.close(); ChatCarry.shared.cancel(); MenuCenter.shared.pinList = nil
        guard !probing, let w = AppLifecycle.mainWindow else { return }
        // 系统的选文件、存文件窗口还挂着：按取消收掉
        if let s = w.attachedSheet { w.endSheet(s, returnCode: .cancel) }
        // 收在程序坞里的窗口，缩略图是收起那一刻的样子：换成图标
        w.miniwindowImage = AppIcon.image(256)
        // 窗口被挡着时系统会晚点才重画：马上画一遍，电脑解锁时不会先闪一下原来的内容
        DispatchQueue.main.async { w.contentView?.layoutSubtreeIfNeeded(); w.displayIfNeeded() }
    }

    static let forgetNote = "密码找不回来。能做的只有：退出登录，并清掉这台电脑上的数据（置顶、分组、收藏、备注名、常用话术、草稿、搜索记录、看到哪了、自选的背景图），密码锁也一起关掉。\n群和消息都在服务器上，重新登录就能再看；清掉的这些不能恢复。"
    /// 忘了密码：问过以后退出登录、清掉本机的东西、去掉密码
    func forgetPass() {
        guard !realShots else { toast("出截图时不退出登录"); return }
        Confirm.ask("忘记密码？", Self.forgetNote, ok: "退出并清空", danger: true) { [weak self] in
            guard let self else { return }
            self.lock.leaving = true
            Task { await self.eraseAll(); self.lock.remove() }
        }
    }
    /// 清掉这台电脑上的数据并退出登录。演示数据和正式站各存各的，两边都清：只清一边的话，换过去又能看到了
    func eraseAll() async {
        store.readBook?.wipe(); store.draftBox?.wipe()
        local.data = LocalData()
        RecentChats.shared.wipe()
        WallpaperPhoto.shared.wipe(settings)
        for k in ["list.searches", "list.recent", "lastChat", ForwardTargets.recentKey].flatMap({ [$0, $0 + ".demo"] }) where settings.extra[k] != nil { settings.extra[k] = nil }
        settings.allowSend = false; settings.allowRead = false
        if lock.listens { Self.dropOther(demo: demo) }
        await store.signOut(); ui.reset()
    }
    /// 另一边（现在用演示数据时就是正式站）存在这台电脑上的
    private static func dropOther(demo: Bool) {
        let dir = SettingsActions.localFolder
        for f in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] where ["local-", "read-", "drafts-"].contains(where: f.lastPathComponent.hasPrefix) { try? FileManager.default.removeItem(at: f) }
        if demo { KeychainVault(account: ServerBase.production.url.host ?? "").clear() }
    }
}
