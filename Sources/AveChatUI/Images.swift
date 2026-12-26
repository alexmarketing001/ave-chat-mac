import SwiftUI
import AppKit
import Accelerate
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
    /// 有进度环的图各自取到哪了
    private var states: [String: LoadState] = [:]
    /// 被人按停的：点「再取一次」之前都不取
    private var stopped: Set<String> = []
    /// 糊好的底图，一张几 KB
    private let softs = NSCache<NSString, NSImage>()
    init(api: ChatAPI) { self.api = api; softs.countLimit = 600; cache.totalCostLimit = 200 << 20; moving.totalCostLimit = 40 << 20 }
    /// 还有地方画着的图。看过几张大图以后，小图会被挤出缓存，可列表里明明还画着：从这里认回来，不重下一遍，也不会在清楚的图上冒出进度环
    private let alive = NSMapTable<NSString, NSImage>.strongToWeakObjects()
    func cached(_ path: String) -> NSImage? { cache.object(forKey: path as NSString) ?? alive.object(forKey: path as NSString) }
    private func keep(_ image: NSImage, _ path: String) {
        cache.setObject(image, forKey: path as NSString, cost: Int(image.size.width * image.size.height * 4)); alive.setObject(image, forKey: path as NSString)
        let s = state(path); s.phase = .idle; s.got += 1
    }
    /// 只给测试用：缓存满了被清掉的样子
    func evict() { cache.removeAllObjects() }
    /// 忘掉「这张刚才没取到」：用户点了「再试一次」，马上重取
    func forget(_ path: String) { failed[path] = nil; stopped.remove(path) }
    /// 网回来了：没取到的都可以马上再取，手里没图的 RemoteImage 看着 back.turn 自己重来。被人按停的不算
    let back = LoadState()
    func revive() { failed = [:]; back.turn += 1 }
    func state(_ path: String) -> LoadState {
        if let s = states[path] { return s }
        if states.count > 3000 { states = states.filter { $0.value.phase != .idle } }
        let s = LoadState(); states[path] = s; return s
    }
    /// 停下，不取了。等着它的地方都收到「没取到」
    func stop(_ path: String) {
        guard let t = running[path] else { let s = state(path); if s.phase == .loading { s.phase = cached(path) == nil ? .off : .idle }; return }
        stopped.insert(path); running[path] = nil; state(path).phase = .off; t.cancel()
    }
    func again(_ path: String) {
        forget(path); let s = state(path)
        // 别处已经取到了：直接换上
        if cached(path) != nil { s.phase = .idle; s.got += 1; return }
        s.share = 0; s.phase = .loading; s.turn += 1
        // 自己也取一次（同一张只会取一遍）：等着它的那一行要是已经不在了，环也有人收
        Task { _ = await load(path) }
    }
    /// 手里已经有这张图了（我自己刚发出去的）：直接当成取到了，不再下载一遍
    func adopt(_ path: String, _ image: NSImage) {
        guard cached(path) == nil else { return }
        forget(path); running[path]?.cancel(); running[path] = nil; keep(image, path)
    }
    func softened(_ path: String) -> NSImage? { softs.object(forKey: path as NSString) }
    /// 取最小那一档来糊成底图
    func soft(_ path: String) async -> NSImage? {
        if let s = softened(path) { return s }
        guard let img = await load(path), let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        if let s = softened(path) { return s }
        guard let out = await Task.detached(priority: .utility, operation: { SoftImage.make(cg) }).value else { return nil }
        let s = NSImage(cgImage: out, size: NSSize(width: out.width, height: out.height)); softs.setObject(s, forKey: path as NSString); return s
    }
    func load(_ path: String) async -> NSImage? {
        if let hit = cached(path) { return hit }
        if stopped.contains(path) { return nil }
        if let at = failed[path] { if now().timeIntervalSince(at) < Self.retryAfter { state(path).phase = .off; return nil }; failed[path] = nil }
        if let t = running[path] { let i = await t.value; return i ?? cached(path) }
        let api = api, state = state(path)
        state.share = 0; state.phase = .loading
        let t = Task { () -> NSImage? in
            guard let d = try? await api.media(path: path, progress: { p in Task { @MainActor in if state.phase == .loading, p > state.share { state.share = p } } }) else { return nil }
            if d.count < 8 << 20, let s = CGImageSourceCreateWithData(d as CFData, nil), CGImageSourceGetCount(s) > 1 { await MainActor.run { self.moving.setObject(d as NSData, forKey: path as NSString, cost: d.count) } }
            // 在后台解码，滚动时不卡主线程
            return await Task.detached(priority: .utility) { () -> NSImage? in
                guard let src = CGImageSourceCreateWithData(d as CFData, nil), let cg = CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { return nil }
                return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            }.value
        }
        running[path] = t
        let img = await t.value
        // 按停和取完撞在一起：图已经到手了就用。没到手的不记成失败，也不动后来重新取的那一次
        if running[path] != t, img == nil { return cached(path) }
        running[path] = nil; stopped.remove(path)
        if let img { keep(img, path) } else { state.phase = .off; if failed.count > 2000 { failed = [:] }; failed[path] = now() }
        return img
    }
}

private struct LoaderKey: EnvironmentKey { static let defaultValue: ImageLoader? = nil }
extension EnvironmentValues { var imageLoader: ImageLoader? { get { self[LoaderKey.self] } set { self[LoaderKey.self] = newValue } } }

/// 糊图：缩进 90 见方，抹两遍（核 15、核 7），再交给画的人放大。看得出大概的样子和颜色，看不出颗粒
enum SoftImage {
    static let most = 90
    static func make(_ cg: CGImage) -> CGImage? {
        let k = min(1, Double(most) / Double(max(cg.width, cg.height, 1))), w = max(1, Int((Double(cg.width) * k).rounded())), h = max(1, Int((Double(cg.height) * k).rounded()))
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.interpolationQuality = .high; c.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let raw = c.data else { return nil }
        let spare = UnsafeMutableRawPointer.allocate(byteCount: c.bytesPerRow * h, alignment: 16); defer { spare.deallocate() }
        for size in [15, 7] as [UInt32] {
            var from = vImage_Buffer(data: raw, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: c.bytesPerRow), to = vImage_Buffer(data: spare, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: c.bytesPerRow)
            guard vImageTentConvolve_ARGB8888(&from, &to, nil, 0, 0, size, size, nil, vImage_Flags(kvImageEdgeExtend)) == kvImageNoError else { return nil }
            raw.copyMemory(from: spare, byteCount: c.bytesPerRow * h)
        }
        return c.makeImage()
    }
}

/// 一张从中转取的图。手里已经有的直接画；要现取的，到了以后在占位上面淡进来，占位自己不动、等淡完才撤
struct RemoteImage<Fallback: View>: View {
    let path: String?
    var fill = true
    /// 会动的图就动起来（表情包用）
    var animated = false
    /// 这是谁的图。同一个主人换了地址（换了头像）时，旧的一直画到新的到；不给，或者主人也换了（列表里的行拿去画别人），旧的马上撤掉，不张冠李戴
    var owner: String? = nil
    /// 上面压着进度环：点了「再取一次」要跟着重来
    var ringed = false
    @ViewBuilder let fallback: () -> Fallback
    @Environment(\.imageLoader) private var loader
    /// 手里这张
    @State private var held: ImageHeld?
    /// 换下来的那张。只在淡入的那一下里垫在底下
    @State private var old: ImageHeld?
    /// 正在淡进来：底下垫的还不能撤
    @State private var fading = false
    /// 网回来以后重取过几次。已经有图的不加：task 一重来，正在淡入的会被掐断
    @State private var again = 0
    /// 正在等哪一张。只记着，不引起重画
    @State private var asking = Asking()
    private final class Asking { var path: String? }
    var body: some View {
        // 自己正等着的那张到了，由 load 接手淡进来，这里不抢先画
        let now = ImageHeld.pick(path, owner: owner, held: held, cached: path.flatMap { asking.path == $0 ? nil : loader?.cached($0) })
        ZStack {
            if now == nil || fading { Group { if fading, let old { picture(old) } else { fallback() } }.transition(.identity) }
            // 只有现取回来的才淡入。别处的动画里顺带换成手里有的图时不淡
            if let now {
                if fading { FadeInImage(image: now.image).aspectRatio(now.image.size, contentMode: fill ? .fill : .fit).id(now.path).transition(.identity) }
                else { picture(now).id(now.path).transition(.identity) }
            }
        }
        .task(id: Ask(path: path, turn: ringed ? path.flatMap { loader?.state($0).turn } ?? 0 : 0, again: again)) { await load() }
        .onChange(of: loader?.back.turn) { if path != nil, held?.path != path { again += 1 } }
        // 别处取到了同一张（大图里点了再试、群资料里先到）
        .onChange(of: path.flatMap { loader?.state($0).got }) { if let path, asking.path != path, held?.path != path, loader?.cached(path) != nil { again += 1 } }
    }
    private struct Ask: Equatable { var path: String?, turn: Int, again: Int }
    @ViewBuilder private func picture(_ h: ImageHeld) -> some View {
        Image(nsImage: h.image).resizable().aspectRatio(contentMode: fill ? .fill : .fit)
        if animated, let d = loader?.movingData(h.path) { MovingImage(data: d).id(h.path) }
    }
    private func load() async {
        fading = false; old = nil; asking.path = nil
        guard let path else { held = nil; return }
        // 滚出去又滚回来：还是这一张，什么都不用动
        if held?.path == path { return }
        if let hit = loader?.cached(path) { held = ImageHeld(path: path, owner: owner, image: hit); return }
        asking.path = path
        let img = await loader?.load(path)
        // 换了地址，上一张的任务被取消：它晚回来也不能把图换回去
        if Task.isCancelled { return }
        asking.path = nil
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
