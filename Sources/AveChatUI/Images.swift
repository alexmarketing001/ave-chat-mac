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

struct RemoteImage<Fallback: View>: View {
    let path: String?
    var fill = true
    /// 会动的图就动起来（表情包用）
    var animated = false
    @ViewBuilder let fallback: () -> Fallback
    @Environment(\.imageLoader) private var loader
    @State private var image: NSImage?
    var body: some View {
        ZStack {
            if let img = image ?? path.flatMap({ loader?.cached($0) }) { Image(nsImage: img).resizable().aspectRatio(contentMode: fill ? .fill : .fit); if animated, let path, let d = loader?.movingData(path) { MovingImage(data: d).id(path) } } else { fallback() }
        }
        // 换了地址，上一张的任务被取消：它晚回来也不能把图换回去
        .task(id: path) { image = nil; if let path { let img = await loader?.load(path); if !Task.isCancelled { image = img } } }
    }
}

/// 会动的表情（GIF、动态 WebP）盖在静态图上面播。窗口看不见、应用不在前台、滚出去时都停着，不白耗电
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
            for n in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification, NSWindow.didChangeOcclusionStateNotification] { NotificationCenter.default.addObserver(self, selector: #selector(check), name: n, object: nil) }
        }
        required init?(coder: NSCoder) { fatalError() }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); check() }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        var playing: Bool { ticket != nil }
        @objc private func check() {
            let on = window != nil && window!.occlusionState.contains(.visible) && NSApp.isActive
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
        RemoteImage(path: path) {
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
