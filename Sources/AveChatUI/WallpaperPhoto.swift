import SwiftUI
import AppKit
import ImageIO
import CoreImage
import UniformTypeIdentifiers

/// 自己选的聊天背景图。设置里存的样式是「photo:编号」，虚化过的后面多一个「:soft」：换一张图编号就变，别处只比样式这一个字符串就知道要不要重画。
/// 图存在「应用支持」文件夹里（仅本机），存之前缩到屏幕够用的大小；内存里只留现在用的这一张
@MainActor final class WallpaperPhoto {
    static let shared = WallpaperPhoto()
    /// 短边不到这么多像素的不收：铺满窗口会糊。most：存的时候长边最多这么大
    nonisolated static let least = 500, most = 2400, softSide = 360
    nonisolated static let idKey = "look.photo"
    enum Refusal: Error, Equatable { case notImage, tooSmall(Int, Int), unsaved
        var text: String {
            switch self {
            case .notImage: "这个文件打不开，换一张图片试试"
            case let .tooSmall(w, h): "图太小了（\(w) × \(h)），铺满会糊。短边至少要 \(WallpaperPhoto.least)"
            case .unsaved: "图没有存下来，可能是磁盘满了"
            }
        }
    }

    nonisolated static func style(_ id: String, soft: Bool) -> String { "photo:\(id)\(soft ? ":soft" : "")" }
    nonisolated static func parts(_ style: String) -> (id: String, soft: Bool)? {
        let p = style.split(separator: ":").map(String.init)
        return p.count >= 2 && p[0] == "photo" ? (p[1], p.count > 2 && p[2] == "soft") : nil
    }

    /// 存在哪个文件夹；nil = 只放内存。截图检查、测试时不碰用户自己的文件夹（每次现看：测试是跑起来以后才标上的）
    private let given: URL??
    var folder: URL? { given ?? (ProcessInfo.processInfo.environment["AVE_CHAT_DO"] == nil ? SettingsActions.localFolder : nil) }
    private var kept: (id: String, image: CGImage)?
    private var shown: (style: String, image: CGImage)?
    init(folder: URL?? = nil) { given = folder }

    /// 这个样式该画哪张图。编号对不上、文件被删了：回 nil，由外面退回图案
    func image(_ style: String) -> CGImage? {
        guard let p = Self.parts(style) else { return nil }
        if let s = shown, s.style == style { return s.image }
        guard let full = source(p.id), let made = p.soft ? Self.softened(full) : full else { return nil }
        shown = (style, made); return made
    }
    private func source(_ id: String) -> CGImage? {
        if let k = kept, k.id == id { return k.image }
        guard let f = file(id), let src = CGImageSourceCreateWithURL(f as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { return nil }
        kept = (id, cg); return cg
    }
    /// 编号只会是自己起的那种（字母数字）：设置里被改成别的写法时不拿它拼路径
    private func file(_ id: String) -> URL? { id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) } ? folder?.appendingPathComponent("wallpaper-\(id).jpg") : nil }
    func has(_ id: String) -> Bool { kept?.id == id || file(id).map { FileManager.default.fileExists(atPath: $0.path) } ?? false }

    /// 收下一张图，回它的编号。前一张的文件删掉：只留一张
    func take(_ data: Data) async throws -> String {
        let made = try await Task.detached(priority: .userInitiated) { try Self.prepare(data) }.value
        let id = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12)).lowercased()
        if let folder, let to = file(id) {
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try made.jpeg.write(to: to, options: .atomic)
            } catch { throw Refusal.unsaved }
            drop(in: folder, but: to.lastPathComponent)
        }
        kept = (id, made.image); shown = nil
        return id
    }
    /// 图、内存里那张、设置里的编号都不留；正用着它的退回图案
    func wipe(_ s: AppSettings) {
        kept = nil; shown = nil; if let folder { drop(in: folder) }
        if s.extra[Self.idKey] != nil { s.extra[Self.idKey] = nil }
        if Self.parts(s.wallpaper) != nil { s.wallpaper = "pattern" }
    }
    private func drop(in folder: URL, but keep: String? = nil) {
        for f in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where f.lastPathComponent.hasPrefix("wallpaper-") && f.pathExtension == "jpg" && f.lastPathComponent != keep { try? FileManager.default.removeItem(at: f) }
    }
    private struct Made: @unchecked Sendable { let image: CGImage, jpeg: Data }
    /// 量大小、转正、缩小、重新存成 JPEG（照片里的拍摄地点之类不留）
    nonisolated private static func prepare(_ data: Data) throws -> Made {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(src) > 0,
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any], let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int else { throw Refusal.notImage }
        guard min(w, h) >= least else { throw Refusal.tooSmall(w, h) }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: min(most, max(w, h))]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary), let flat = flattened(cg) else { throw Refusal.notImage }
        let out = NSMutableData()
        guard let to = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { throw Refusal.unsaved }
        CGImageDestinationAddImage(to, flat, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(to) else { throw Refusal.unsaved }
        return Made(image: flat, jpeg: out as Data)
    }
    /// 透明的地方垫成白的：存成 JPEG 以后会变黑，内存里和重开以后看到的就不一样了
    nonisolated private static func flattened(_ cg: CGImage) -> CGImage? {
        guard let c = CGContext(data: nil, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        let r = CGRect(x: 0, y: 0, width: cg.width, height: cg.height)
        c.setFillColor(.white); c.fill(r); c.draw(cg, in: r); return c.makeImage()
    }
    /// 虚化：先缩到很小再抹匀，放大以后就是一片柔和的颜色。只算一次
    nonisolated static func softened(_ cg: CGImage) -> CGImage? {
        let k = min(1, CGFloat(softSide) / CGFloat(max(cg.width, cg.height))), w = max(1, Int(CGFloat(cg.width) * k)), h = max(1, Int(CGFloat(cg.height) * k))
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        c.interpolationQuality = .high; c.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let small = c.makeImage() else { return nil }
        let i = CIImage(cgImage: small), out = i.clampedToExtent().applyingGaussianBlur(sigma: 7).cropped(to: i.extent)
        return CIContext(options: [.cacheIntermediates: false]).createCGImage(out, from: i.extent)
    }

    // ---- 界面上点的那几下 ----
    /// 开选图窗口，选好就换上
    static func choose(_ app: AppModel) {
        guard !app.probing else { app.toast("截图检查时不开选图窗口"); return }
        let p = NSOpenPanel(); p.allowedContentTypes = [.image]; p.allowsMultipleSelection = false; p.message = "选一张图当聊天背景（短边至少 \(least) 像素）"; p.prompt = "用这张"
        let done: (NSApplication.ModalResponse) -> Void = { r in guard r == .OK, let u = p.url else { return }; Task { await use((try? Data(contentsOf: u, options: .mappedIfSafe)) ?? Data(), app) } }
        if let w = AppLifecycle.mainWindow { p.beginSheetModal(for: w, completionHandler: done) } else { p.begin(completionHandler: done) }
    }
    static func use(_ data: Data, _ app: AppModel) async {
        do {
            let id = try await shared.take(data), soft = parts(app.settings.wallpaper)?.soft ?? false
            app.settings.extra[idKey] = id; app.settings.wallpaper = style(id, soft: soft)
        } catch { app.toast((error as? Refusal)?.text ?? "这张图用不了") }
    }
}
