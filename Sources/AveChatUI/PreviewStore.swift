import SwiftUI
import AppKit
import ChatCore

/// 一条消息下面可以预览什么：几个候选，前面的确定没有才轮到后面的（见 PreviewStore.current）。每条最多出一张卡片。
/// 顺序：写明了是代币的链接（ave.ai、pump.fun、gmgn）→ 单写着的地址 → 第一个普通链接
@MainActor enum PreviewPick {
    static let most = 3
    /// 一段字里找到的
    struct Parts { var coins: [PreviewTarget] = [], bare: [PreviewTarget] = [], page: PreviewTarget? }
    private final class Box { let v: Parts; init(_ v: Parts) { self.v = v } }
    /// 按正文记住算过的结果：滚动时同一条消息不重新切
    private static let memo: NSCache<NSString, Box> = { let c = NSCache<NSString, Box>(); c.countLimit = 6000; return c }()

    static func targets(_ m: ChatMessage) -> [PreviewTarget] {
        // 绝大多数消息在这里就排除了：就是一段没有网址、没有地址的字
        guard m.pieces.contains(where: { if case let .text(s) = $0 { return !RichText.isPlain(s) }; return false }) else { return [] }
        // 自带代币卡片、DApp 卡片、红包这些的，本来就有卡片，下面不再接一张
        guard m.pieces.allSatisfy({ switch $0 { case .text, .image, .video, .sticker, .voice, .file: return true; default: return false } }) else { return [] }
        return order(m.pieces.compactMap { if case let .text(s) = $0 { return parts(s) }; return nil })
    }
    /// 我发出去、还没回来的那条也用这个算：和回来以后的那条算出同一个，行高才不跳
    static func targets(text s: String) -> [PreviewTarget] { order([parts(s)].compactMap { $0 }) }
    /// 排在最前面的那个
    static func target(_ m: ChatMessage) -> PreviewTarget? { targets(m).first }
    static func target(text s: String) -> PreviewTarget? { targets(text: s).first }

    private static func parts(_ s: String) -> Parts? {
        guard !RichText.isPlain(s) else { return nil }
        if let hit = memo.object(forKey: s as NSString) { return hit.v }
        let p = pick(RichText.tokens(s))
        memo.setObject(Box(p), forKey: s as NSString); return p
    }
    static func pick(_ tokens: [RichText.Token]) -> Parts {
        // EVM 地址大小写都有人发，是同一个：统一成小写，免得同一个币取两次。Solana 的地址分大小写，不能动
        func same(_ a: String) -> String { a.hasPrefix("0x") ? a.lowercased() : a }
        var p = Parts()
        for t in tokens {
            switch t {
            // 0x + 64 位是交易哈希，不是合约
            case let .address(a): if !a.hasPrefix("0x") || a.count == 42 { p.bare.append(.token(address: same(a), chain: nil)) }
            case let .link(_, url):
                guard let t = PreviewTarget.of(url: url) else { continue }
                if case let .token(a, chain) = t { p.coins.append(.token(address: same(a), chain: chain)) } else if p.page == nil { p.page = t }
            default: break
            }
        }
        return p
    }
    static func order(_ all: [Parts]) -> [PreviewTarget] {
        var out: [PreviewTarget] = []
        for t in all.flatMap(\.coins) where !out.contains(t) { out.append(t) }
        // 链接里已经写明了链的那个地址，不用再不带链地问一遍（几条链上都有同一个地址时还可能选到别的链）
        let known = Set(out.compactMap { if case let .token(a, _) = $0 { return a }; return nil })
        for t in all.flatMap(\.bare) where !out.contains(t) { if case let .token(a, _) = t, known.contains(a) { continue }; out.append(t) }
        if let page = all.lazy.compactMap(\.page).first { out.append(page) }
        return Array(out.prefix(most))
    }
}

/// 预览的结果放在这里：目标 → 取到了什么。看得见的行来要（want），取到以后攒一小会儿一起公布。
/// 分两个计数：contents 变了只重画带预览的那几行；layouts 变了消息列表才重新量行高（只是价格变了不会动它）
@MainActor @Observable final class PreviewStore {
    /// 最多留这么多个目标；代币的数过这么久算旧；没取到（或者只取到一部分）的隔这么久再试；同时最多取几个
    static let keep = 300, stale: TimeInterval = 120, retryAfter: TimeInterval = 60, parallel = 6
    /// 查不到的代币隔多久再问：新币刚开盘常常还没收录。一共最多问 5 次（多半是钱包地址，接口按次计费）
    static let again: [TimeInterval] = [60, 300, 1800, 1800]
    /// 价格过了这么久还没刷新成功，就标成旧价
    static let oldAfter: TimeInterval = 300
    /// 有没有查代币的 key 隔多久看一次
    static let keyEvery: TimeInterval = 30
    static let tokenFlag = "previewTokens", linkFlag = "previewLinks"

    private struct Item {
        var found: LinkPreview?
        /// 确定没有；连着说了几次没有
        var nothing = false, nones = 0
        /// 手里的数是什么时候取到的
        var at: Date
        /// 什么时候可以再问；nil = 不再问
        var next: Date?
        var used: Int, layout = 0
    }
    private var contents = 0
    private var layouts = 0
    /// 某个候选「确定没有」了（或者又有了）：有后备候选的行才看它，别的行不用跟着动
    private var settled = 0
    /// 应用回到前台、窗口重新看得见时加一：屏幕上的行马上补要一次
    private(set) var wake = 0
    /// 有没有查代币的 key。没有就当没有代币这个候选，直接看后面的链接。不在画的时候现查：查出来不一样时行高也得一起重新量
    private var keyed = true
    @ObservationIgnored private var items: [PreviewTarget: Item] = [:]
    @ObservationIgnored private var running: Set<PreviewTarget> = []
    /// 排队的：后来的先取（刚滚到的那几行才是现在要看的）
    @ObservationIgnored private var queue: [PreviewTarget] = []
    @ObservationIgnored private var arrived: [(PreviewTarget, PreviewResult)] = []
    @ObservationIgnored private var flushing = false
    @ObservationIgnored private var uses = 0
    /// 换数据源、退出登录加一：上一套还在路上的结果回来了也不要
    @ObservationIgnored private var round = 0
    @ObservationIgnored private var source: PreviewSource
    @ObservationIgnored private(set) var images: PreviewImages
    @ObservationIgnored private let settings: AppSettings
    /// 攒多久一起公布（毫秒）
    @ObservationIgnored var hold = 120
    /// 现在几点。测试里换成假的
    @ObservationIgnored var now: () -> Date = { Date() }
    @ObservationIgnored private var hasKey: () -> Bool
    @ObservationIgnored private var keyAt: Date?
    /// 窗口被挡住或收起来了 / 看得见但应用不在前台 / 就在前台
    enum Sight: Int { case hidden, behind, front }
    @ObservationIgnored var sight: () -> Sight = { .front }
    @ObservationIgnored private var lastSight = Sight.hidden
    /// 屏幕上的行隔多久来要一次（旧没旧、该不该重试由 want 判断）
    @ObservationIgnored var every: Duration = .seconds(45)

    init(source: PreviewSource, settings: AppSettings, hasKey: @escaping () -> Bool = { true }) { self.source = source; self.settings = settings; self.hasKey = hasKey; images = PreviewImages(source); checkKey(force: true) }

    /// 从头来：换数据源、退出登录后调
    func reset(_ s: PreviewSource, hasKey: (() -> Bool)? = nil) {
        round += 1; source = s; images = PreviewImages(s)
        items = [:]; running = []; queue = []; arrived = []; flushing = false
        if let hasKey { self.hasKey = hasKey }
        checkKey(force: true)
        contents += 1; layouts += 1
    }
    /// 再看一眼有没有 key（要读文件，所以隔一阵才看一次）。刚放好、刚拿走时卡片会出来或收起，行高跟着重新量
    func checkKey(force: Bool = false) {
        if !force, let k = keyAt, abs(now().timeIntervalSince(k)) < Self.keyEvery { return }
        keyAt = now()
        let has = hasKey()
        if has != keyed { keyed = has; contents += 1; layouts += 1 }
    }
    /// 本机没有查代币的 key（设置页写一句说明）
    var keyMissing: Bool { !keyed }

    /// 盯着应用在不在前台、窗口看不看得见。正式打开时调；截图检查和测试里窗口常被别的挡着，不盯
    func watch() {
        sight = { Self.appSight() }
        for n in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification, NSWindow.didChangeOcclusionStateNotification] {
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.sightChanged() } }
        }
    }
    func sightChanged() { let s = sight(); defer { lastSight = s }; if s.rawValue > lastSight.rawValue { wake += 1 } }
    static func appSight() -> Sight {
        guard NSApp.windows.contains(where: { $0.canBecomeMain && $0.occlusionState.contains(.visible) }) else { return .hidden }
        return NSApp.isActive ? .front : .behind
    }

    /// 设置里这一类开着没有
    func on(_ t: PreviewTarget) -> Bool { if case .token = t { return settings.flag(Self.tokenFlag, true) }; return settings.flag(Self.linkFlag, true) }

    /// 这个目标现在用得上：开着，代币还得有 key
    private func usable(_ t: PreviewTarget) -> Bool { guard on(t) else { return false }; if case .token = t { return keyed }; return true }
    /// 几个候选里现在轮到哪个：前一个确定没有才看下一个（没取到的不算，过一阵会再试）。
    /// 画卡片、量行高、去要预览都从这里走，三处才不会对不上
    func current(_ c: [PreviewTarget]) -> PreviewTarget? { if c.count > 1 { _ = settled }; return c.first { usable($0) && items[$0]?.nothing != true } }
    /// 现在该画的卡片，和里面的数是什么时候取的（只有代币的数会变，别的回 nil）
    func card(_ c: [PreviewTarget]) -> (preview: LinkPreview, at: Date?)? {
        guard !c.isEmpty, let t = current(c), let p = found(t) else { return nil }
        if case .token = p { return (p, items[t]?.at) }
        return (p, nil)
    }
    func layout(_ c: [PreviewTarget]) -> Int { c.isEmpty ? 0 : layout(current(c)) }

    /// 现在能画的预览；没取到、关掉了回 nil
    func found(_ t: PreviewTarget) -> LinkPreview? { _ = contents; guard on(t) else { return nil }; return items[t]?.found }
    /// 有没有任何一张预览。没有的话消息列表不用逐行去问
    var any: Bool { _ = layouts; return items.values.contains { $0.layout != 0 } }
    /// 这个目标现在的版面指纹：0 = 没有卡片。卡片里会影响高低的东西变了它才变，价格、涨跌的数变了不变
    func layout(_ t: PreviewTarget?) -> Int { _ = layouts; guard let t, on(t) else { return 0 }; return items[t]?.layout ?? 0 }

    /// 屏幕上的行来要（刚出现时一次，之后隔一阵一次）。窗口看不见时不取；应用不在前台时只取没取过的，不刷新：接口按次计费
    func look(_ c: [PreviewTarget]) {
        checkKey()
        let s = sight()
        guard s != .hidden else { return }
        for t in c where usable(t) { want(t, refresh: s == .front); if items[t]?.nothing != true { return } }
    }
    /// 已经有的、正在取的、确定没有的都不再取；代币的数旧了悄悄刷新，查不到的过一阵再问
    func want(_ t: PreviewTarget) { want(t, refresh: true) }
    private func want(_ t: PreviewTarget, refresh: Bool) {
        guard usable(t) else { return }
        if var it = items[t] {
            uses += 1; it.used = uses; items[t] = it
            guard refresh, let next = it.next, now() >= next else { return }
        }
        guard !running.contains(t), !arrived.contains(where: { $0.0 == t }) else { return }
        queue.removeAll { $0 == t }; queue.append(t)
        // 一路猛滚过去的：最早排上、一直没轮到的早就不在屏幕上了，不取；再滚到时会重新来要
        if queue.count > 40 { queue.removeFirst(queue.count - 40) }
        pump()
    }
    private func pump() {
        while running.count < Self.parallel, let t = queue.popLast() {
            // 排着队的时候开关被关掉了：不再去取
            guard usable(t) else { continue }
            running.insert(t)
            let source = source, round = round
            Task { let r = await source.preview(t); self.arrive(t, r, round) }
        }
    }
    private func arrive(_ t: PreviewTarget, _ r: PreviewResult, _ from: Int) {
        guard from == round else { return }
        running.remove(t); arrived.append((t, r)); pump()
        guard !flushing else { return }
        flushing = true
        Task { try? await Task.sleep(for: .milliseconds(hold)); if from == self.round { self.flush() } }
    }
    private func flush() {
        flushing = false
        let batch = arrived; arrived = []
        var drawn = false, moved = false, turned = false
        for (t, r) in batch {
            uses += 1
            var it = items[t] ?? Item(at: now(), used: uses)
            it.used = uses
            switch r {
            case var .found(p):
                // 刷新时有一路没取到：沿用上一次的，尤其是貔貅提醒不能因为这次没查到就没了
                if case let .token(new) = p, case let .token(old)? = it.found { p = .token(new.keeping(old)) }
                let shape = Self.shape(p)
                drawn = drawn || it.found != p; moved = moved || it.layout != shape; turned = turned || it.nothing
                it.found = p; it.layout = shape; it.at = now(); it.nothing = false; it.nones = 0; it.next = nil
                // 数没变，「几点的价格」也变了：要重画
                if case let .token(i) = p { drawn = true; it.next = now() + (i.detailMissing || i.contractMissing ? Self.retryAfter : Self.stale) }
            // 刷新时没取到：手里旧的照样显示，过一阵再试
            case .failed: it.next = now() + Self.retryAfter
            case .nothing:
                var coin = false; if case .token = t { coin = true }
                if it.found != nil { it.next = now() + Self.stale }
                else { it.next = coin && it.nones < Self.again.count ? now() + Self.again[it.nones] : nil; it.nones += 1; turned = turned || !it.nothing; it.nothing = true }
            }
            items[t] = it
        }
        if items.count > Self.keep {
            for (t, it) in items.sorted(by: { $0.value.used < $1.value.used }).prefix(items.count - Self.keep) { items[t] = nil; if it.layout != 0 { drawn = true; moved = true }; turned = turned || it.nothing }
        }
        if turned { settled += 1 }
        if drawn { contents += 1 }
        if moved { layouts += 1 }
    }
    /// 手里有几个目标的结果（测试用）
    var count: Int { items.count }
    /// 没有正在取的、也没有等着公布的（测试用）
    var idle: Bool { running.isEmpty && arrived.isEmpty }

    /// 截图检查、测试用：直接摆上一张，不会再去刷新它。at：里面的数算是什么时候取的
    func stage(_ t: PreviewTarget, _ p: LinkPreview, at: Date? = nil) {
        uses += 1; items[t] = Item(found: p, at: at ?? now(), used: uses, layout: Self.shape(p)); contents += 1; layouts += 1; settled += 1
    }
    /// 截图检查用：换一个能画出图的来源，手里已有的结果不动
    func serve(_ s: PreviewSource) { source = s; images = PreviewImages(s) }
    var sampled: Bool { source is PreviewSamples }

    /// 只收会影响高低的东西：会折行的字、哪几行有哪几行没有、图的宽高。一行放不下就缩小或截断的（名字、价格）不收
    static func shape(_ p: LinkPreview) -> Int {
        var h = Hasher()
        switch p {
        case let .token(i):
            h.combine(1); h.combine(i.intro)
            h.combine(i.price != nil || i.change24h != nil); h.combine(TokenPreview.cells(i).isEmpty); h.combine(TokenPreview.hasTrades(i))
            h.combine(TokenPreview.warning(i)?.text); h.combine(TokenPreview.unchecked(i)); h.combine(i.webURL != nil)
        case let .post(i):
            h.combine(2); h.combine(i.text); h.combine(i.quoted?.text); h.combine(i.quoted != nil)
            for g in i.images.prefix(4) { h.combine(g.width); h.combine(g.height) }
            h.combine(min(4, i.images.count)); h.combine(PostPreview.hasFoot(i))
        case let .page(i):
            h.combine(3); h.combine(i.site.isEmpty); h.combine(i.title); h.combine(i.detail); h.combine(i.large)
            h.combine(i.image != nil); h.combine(i.image?.width); h.combine(i.image?.height)
        }
        let v = h.finalize()
        return v == 0 ? 1 : v
    }
}

/// 预览里的图。不走 ImageLoader：那条带着登录信息，只给本站用。
/// 在后台解码、缩到要画的大小的两倍（屏幕是两倍像素），最多占 60MB；取不到的歇一分钟再取
@MainActor final class PreviewImages {
    private let source: PreviewSource
    private let cache = NSCache<NSString, NSImage>()
    private var running: [String: Task<NSImage?, Never>] = [:]
    private var failed: [String: Date] = [:]
    init(_ s: PreviewSource) { source = s; cache.totalCostLimit = 60 << 20 }
    private static func key(_ url: String, _ box: CGSize) -> String { "\(Int(box.width))x\(Int(box.height))|\(url)" }
    func cached(_ url: String, _ box: CGSize) -> NSImage? { cache.object(forKey: Self.key(url, box) as NSString) }
    func load(_ url: String, _ box: CGSize) async -> NSImage? {
        guard !url.isEmpty else { return nil }
        if let hit = cached(url, box) { return hit }
        let key = Self.key(url, box)
        if let at = failed[key] { if Date().timeIntervalSince(at) < PreviewStore.retryAfter { return nil }; failed[key] = nil }
        if let t = running[key] { return await t.value }
        let source = source
        let t = Task.detached(priority: .utility) { () -> NSImage? in
            guard let d = await source.image(url), let cg = await Self.decoding.run({ Self.shrink(d, box) }) else { return nil }
            return NSImage(cgImage: cg, size: NSSize(width: CGFloat(cg.width) / 2, height: CGFloat(cg.height) / 2))
        }
        running[key] = t
        let img = await t.value
        running[key] = nil
        if let img { cache.setObject(img, forKey: key as NSString, cost: Int(img.size.width * img.size.height * 16)) } else { if failed.count > 500 { failed = [:] }; failed[key] = Date() }
        return img
    }
    /// 同时最多解两张：解一张大图要先占几十 MB，一屏图一起解会顶上去一大截
    static let decoding = Turns(2)
    nonisolated static let mostPixels = 25_000_000.0
    /// 解码时就缩小：缩到刚好铺满这个框的两倍像素。边长、总像素离谱的不解（一张小文件能解出几个 G）
    nonisolated static func shrink(_ d: Data, _ box: CGSize) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(d as CFData, nil), let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Double, let h = p[kCGImagePropertyPixelHeight] as? Double, w > 0, h > 0, w * h <= mostPixels else { return nil }
        let k = min(1, max(box.width * 2 / w, box.height * 2 / h))
        let side = min(1600, max(1, (max(w, h) * k).rounded(.up)))
        return CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary)
    }
}

/// 同时最多放几个进去，其余按先后排队
actor Turns {
    private var free: Int, line: [CheckedContinuation<Void, Never>] = []
    init(_ n: Int) { free = n }
    private func enter() async { if free > 0 { free -= 1 } else { await withCheckedContinuation { line.append($0) } } }
    private func leave() { if line.isEmpty { free += 1 } else { line.removeFirst().resume() } }
    nonisolated func run<T: Sendable>(_ work: @Sendable () -> T) async -> T { await enter(); let r = work(); await leave(); return r }
}

/// 预览从哪来
enum PreviewSources {
    /// 演示数据用编好的，不联网；连正式站时直接去取。key 每次查代币时现读，放好文件不用重开应用；没有 key 就没有代币卡片，推文、网页照常
    static func make(demo: Bool, key: @escaping @Sendable () -> String? = { savedKey() }) -> PreviewSource { demo ? DemoPreviews() : LivePreviews(key: key) }
    /// 有没有查代币的 key。演示数据不用 key
    static func hasKey(demo: Bool) -> () -> Bool { demo ? { true } : { savedKey() != nil } }
    static var keyFile: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("AveChat/data-api.key") }
    /// 查代币用的 key 放在本机的一个文件里，不写进代码。文件不存在、是空的 = 没有 key
    static func savedKey(_ file: URL = keyFile) -> String? {
        guard let s = try? String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        return s
    }
}
