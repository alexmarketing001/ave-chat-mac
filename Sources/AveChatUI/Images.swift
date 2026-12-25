import SwiftUI
import AppKit
import ChatCore

/// 图片只经本站中转取。同一张图同时只取一次；取不到的先歇一会儿（retryAfter 秒）再取，不是这次打开期间都不取：
/// 网络抖一下，图和头像过一阵重画时自己回来，不用重开应用
@MainActor final class ImageLoader {
    private let api: ChatAPI
    private let cache = NSCache<NSString, NSImage>()
    private var running: [String: Task<NSImage?, Never>] = [:]
    /// 地址 → 上次没取到是什么时候
    private var failed: [String: Date] = [:]
    static let retryAfter: TimeInterval = 60
    /// 现在几点。测试里换成假的
    var now: () -> Date = { Date() }
    init(api: ChatAPI) { self.api = api; cache.totalCostLimit = 200 << 20 }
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
    @ViewBuilder let fallback: () -> Fallback
    @Environment(\.imageLoader) private var loader
    @State private var image: NSImage?
    var body: some View {
        ZStack {
            if let img = image ?? path.flatMap({ loader?.cached($0) }) { Image(nsImage: img).resizable().aspectRatio(contentMode: fill ? .fill : .fit) } else { fallback() }
        }
        // 换了地址，上一张的任务被取消：它晚回来也不能把图换回去
        .task(id: path) { image = nil; if let path { let img = await loader?.load(path); if !Task.isCancelled { image = img } } }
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
