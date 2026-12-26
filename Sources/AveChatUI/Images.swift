import SwiftUI
import AppKit
import ChatCore

/// 图片只经本站中转取。同一张图同时只取一次；取不到的先歇一会儿（retryAfter 秒）再取，不是这次打开期间都不取：
/// 网络抖一下，图和头像过一阵重画时自己回来，不用重开应用
@MainActor final class ImageLoader {
    private let api: ChatAPI
    private let cache = NSCache<NSString, NSImage>()
    private var running: [String: Task<NSImage?, Never>] = [:]
    /// 会动的图（表情包）的原始内容：解码后只剩一帧，播放要用原件
    private let moving = NSCache<NSString, NSData>()
    func movingData(_ path: String) -> Data? { moving.object(forKey: path as NSString) as Data? }
    /// 地址 → 上次没取到是什么时候
    private var failed: [String: Date] = [:]
    static let retryAfter: TimeInterval = 60
    /// 现在几点。测试里换成假的
    var now: () -> Date = { Date() }
    init(api: ChatAPI) { self.api = api; cache.totalCostLimit = 200 << 20; moving.totalCostLimit = 40 << 20 }
    func cached(_ path: String) -> NSImage? { cache.object(forKey: path as NSString) }
    /// 忘掉「这张刚才没取到」：用户点了「再试一次」，马上重取
    func forget(_ path: String) { failed[path] = nil }
    func load(_ path: String) async -> NSImage? {
        if let hit = cached(path) { return hit }
        if let at = failed[path] { if now().timeIntervalSince(at) < Self.retryAfter { return nil }; failed[path] = nil }
        if let t = running[path] { return await t.value }
        let api = api
        let t = Task { () -> NSImage? in
            guard let d = try? await api.media(path: path) else { return nil }
            if d.count < 8 << 20, let s = CGImageSourceCreateWithData(d as CFData, nil), CGImageSourceGetCount(s) > 1 { await MainActor.run { self.moving.setObject(d as NSData, forKey: path as NSString, cost: d.count) } }
            // 在后台解码，滚动时不卡主线程
            return await Task.detached(priority: .utility) { () -> NSImage? in
                guard let src = CGImageSourceCreateWithData(d as CFData, nil), let cg = CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { return nil }
                return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            }.value
        }
        running[path] = t
        let img = await t.value
        running[path] = nil
        if let img { cache.setObject(img, forKey: path as NSString, cost: Int(img.size.width * img.size.height * 4)) } else { if failed.count > 2000 { failed = [:] }; failed[path] = now() }
        return img
    }
}

private struct LoaderKey: EnvironmentKey { static let defaultValue: ImageLoader? = nil }
extension EnvironmentValues { var imageLoader: ImageLoader? { get { self[LoaderKey.self] } set { self[LoaderKey.self] = newValue } } }

/// 一张从中转取的图。手里已经有的直接画；要现取的，到了以后在占位上面淡进来，占位自己不动、等淡完才撤
struct RemoteImage<Fallback: View>: View {
    let path: String?
    var fill = true
    /// 会动的图就动起来（表情包用）
    var animated = false
    /// 这是谁的图。同一个主人换了地址（换了头像）时，旧的一直画到新的到；不给，或者主人也换了（列表里的行拿去画别人），旧的马上撤掉，不张冠李戴
    var owner: String? = nil
    @ViewBuilder let fallback: () -> Fallback
    @Environment(\.imageLoader) private var loader
    /// 手里这张
    @State private var held: ImageHeld?
    /// 换下来的那张。只在淡入的那一下里垫在底下
    @State private var old: ImageHeld?
    /// 正在淡进来：底下垫的还不能撤
    @State private var fading = false
    var body: some View {
        let now = ImageHeld.pick(path, owner: owner, held: held, cached: path.flatMap { loader?.cached($0) })
        ZStack {
            if now == nil || fading { Group { if fading, let old { picture(old) } else { fallback() } }.transition(.identity) }
            // 只有现取回来的才淡入。别处的动画里顺带换成手里有的图时不淡
            if let now {
                if fading { FadeInImage(image: now.image).aspectRatio(now.image.size, contentMode: fill ? .fill : .fit).id(now.path).transition(.identity) }
                else { picture(now).id(now.path).transition(.identity) }
            }
        }
        .task(id: path) { await load() }
    }
    @ViewBuilder private func picture(_ h: ImageHeld) -> some View {
        Image(nsImage: h.image).resizable().aspectRatio(contentMode: fill ? .fill : .fit)
        if animated, let d = loader?.movingData(h.path) { MovingImage(data: d).id(h.path) }
    }
    private func load() async {
        fading = false; old = nil
        guard let path else { held = nil; return }
        // 滚出去又滚回来：还是这一张，什么都不用动
        if held?.path == path { return }
        if let hit = loader?.cached(path) { held = ImageHeld(path: path, owner: owner, image: hit); return }
        let img = await loader?.load(path)
        // 换了地址，上一张的任务被取消：它晚回来也不能把图换回去
        if Task.isCancelled { return }
        let last = held.flatMap { $0.owner != nil && $0.owner == owner ? $0 : nil }
        guard let img else { held = last; return }
        old = last
        // 不用 withAnimation：那样淡入的每一帧整行都要重算，第一次往上翻、头像和图片陆续取回来时会掉帧
        fading = true; held = ImageHeld(path: path, owner: owner, image: img)
        // 按时间收尾，不等系统报动画结束：窗口被挡住时它不一定报，占位会一直垫着
        try? await Task.sleep(for: .seconds(Motion.Time.row + 0.05))
        if !Task.isCancelled { fading = false; old = nil }
    }
}
/// 淡进来的那 0.2 秒里画的图：透明度由图层自己走，走完就换回普通的图
struct FadeInImage: NSViewRepresentable {
    static let key = "ave.fade"
    final class V: NSView {
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        override var wantsUpdateLayer: Bool { true }
    }
    let image: NSImage
    func makeNSView(context: Context) -> V {
        let v = V(); v.wantsLayer = true; v.setAccessibilityElement(false)
        guard let l = v.layer else { return v }
        // 比例由外面定好了，这里铺满就行
        l.contents = image; l.contentsGravity = .resize; l.minificationFilter = .trilinear
        let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = 0; a.toValue = 1; a.duration = Motion.reduced ? Motion.Time.fade : Motion.Time.row; a.timingFunction = .init(name: .easeOut)
        l.add(a, forKey: Self.key)
        return v
    }
    func updateNSView(_ v: V, context: Context) {}
    func sizeThatFits(_ p: ProposedViewSize, nsView: V, context: Context) -> CGSize? { p.replacingUnspecifiedDimensions(by: image.size) }
}
/// 手里的一张图：哪个地址的、谁的
struct ImageHeld: Equatable {
    var path: String, owner: String?, image: NSImage
    /// 现在该画哪张。地址对得上的 > 缓存里有的 > 同一个主人的旧图；都没有就是 nil（画占位）
    static func pick(_ path: String?, owner: String?, held: ImageHeld?, cached: NSImage?) -> ImageHeld? {
        guard let path else { return nil }
        if let held, held.path == path { return held }
        if let cached { return ImageHeld(path: path, owner: owner, image: cached) }
        return held.flatMap { $0.owner != nil && $0.owner == owner ? $0 : nil }
    }
}

/// 会动的表情（GIF、动态 WebP）盖在静态图上面播。窗口看不见、应用不在前台、滚出去、开了「省电」时都停着，不白耗电
struct MovingImage: NSViewRepresentable {
    let data: Data
    func makeNSView(context: Context) -> Player { Player(data) }
    func updateNSView(_ v: Player, context: Context) {}
    @MainActor final class Player: NSView {
        private let data: Data
        /// 播放回调里拿这个判断还要不要继续：每次重新开始换一个
        private final class Ticket: @unchecked Sendable { var stop = false }
        private var ticket: Ticket?
        init(_ d: Data) {
            data = d; super.init(frame: .zero); wantsLayer = true; layer?.contentsGravity = .resizeAspect
            for n in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification, NSWindow.didChangeOcclusionStateNotification, PowerSave.changed] { NotificationCenter.default.addObserver(self, selector: #selector(check), name: n, object: nil) }
        }
        required init?(coder: NSCoder) { fatalError() }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); check() }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        var playing: Bool { ticket != nil }
        @objc private func check() {
            let on = window != nil && window!.occlusionState.contains(.visible) && NSApp.isActive && !PowerSave.on
            if !on { ticket?.stop = true; ticket = nil; return }
            guard ticket == nil else { return }
            let t = Ticket(); ticket = t
            CGAnimateImageDataWithBlock(data as CFData, nil) { [weak self] _, img, stop in
                if t.stop { stop.pointee = true; return }
                MainActor.assumeIsolated { if let self { self.layer?.contents = img } else { stop.pointee = true } }
            }
        }
    }
}

struct Avatar: View {
    let name: String, key: String, path: String?
    var size: CGFloat = 36, corner: CGFloat? = nil
    var body: some View {
        let c = Theme.avatar(key)
        RemoteImage(path: path, owner: key) {
            Text(name.first { $0.isLetter || $0.isNumber }.map { String($0).uppercased() } ?? "?")
                .font(.system(size: size * 0.38, weight: .semibold)).foregroundStyle(c.ink)
                .frame(width: size, height: size).background(c.bg)
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner ?? size / 2))
        .accessibilityHidden(true)
    }
}

/// Ave 标志：主站的矢量图，跟着文字颜色走
struct AveLogo: View {
    var size: CGFloat
    static let image: NSImage? = {
        let i = AppResources.bundle.url(forResource: "ave-logo", withExtension: "svg").flatMap { NSImage(contentsOf: $0) }
        i?.isTemplate = true; return i
    }()
    var body: some View { if let i = Self.image { Image(nsImage: i).resizable().aspectRatio(contentMode: .fit).frame(height: size) } }
}

enum AppResources {
    /// 打成 .app 后资源在 Contents/Resources 里；直接 swift run / 测试时在编译目录里
    static let bundle: Bundle = Bundle.main.url(forResource: "AveChatMac_AveChatUI", withExtension: "bundle").flatMap { Bundle(url: $0) } ?? .module
}
