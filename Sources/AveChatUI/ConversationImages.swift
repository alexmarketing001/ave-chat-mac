import SwiftUI
import AppKit
import ImageIO
import UniformTypeIdentifiers

/// 选好、还没发的一张图：原图内容留着，发的时候再压
struct PendingImage: Identifiable, Equatable {
    let id = UUID()
    let data: Data
    let name: String
    let thumb: NSImage
    /// 改过的图带着最初那一张（最多一个），见 PhotoEdit
    var first: [PendingImage] = []
    static func == (a: PendingImage, b: PendingImage) -> Bool { a.id == b.id }

    static let maxCount = 9
    /// 原图太大的不收（读进内存再压，太大了会卡）
    static let maxBytes = 40 << 20

    /// 打不开的（不是图片）回 nil
    static func make(_ data: Data, name: String) -> PendingImage? {
        guard data.count <= maxBytes, let src = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(src) > 0,
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 240] as CFDictionary) else { return nil }
        return PendingImage(data: data, name: name, thumb: NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height)))
    }
    static func make(file url: URL) -> PendingImage? {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= maxBytes, let d = try? Data(contentsOf: url) else { return nil }
        return make(d, name: url.lastPathComponent)
    }

    /// 往已有的后面加，最多 9 张。回：加完的、有几张因为超了没加
    static func merge(_ old: [PendingImage], _ new: [PendingImage]) -> (list: [PendingImage], dropped: Int) {
        let room = max(0, maxCount - old.count)
        return (old + new.prefix(room), max(0, new.count - room))
    }
}

/// 发图前把图片压到接口收的大小以内
enum ImageSqueeze {
    /// 长边一档一档往下降
    static let sides = [2560, 2048, 1600, 1280, 1024, 800, 640, 480, 320, 200, 120]
    static let qualities: [CGFloat] = [0.86, 0.72, 0.56, 0.4]
    private static let gif = "com.compuserve.gif", png = "public.png"

    /// 回 nil：不是图片，或者怎么压都超。
    /// GIF、PNG 不超限就原样发（动图要保住每一帧，PNG 多半是截图，转成 JPEG 字会糊）；
    /// 其他一律重新存成 JPEG：一来能压小，二来照片里带的拍摄地点等信息不会跟着发出去
    static func fit(_ data: Data, limit: Int) -> Data? {
        guard limit > 0, let src = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(src) > 0 else { return nil }
        let type = (CGImageSourceGetType(src) as String?) ?? ""
        if data.count <= limit, type == gif || type == png { return data }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let longest = max(props?[kCGImagePropertyPixelWidth] as? Int ?? 0, props?[kCGImagePropertyPixelHeight] as? Int ?? 0)
        guard longest > 0 else { return nil }
        let first = min(longest, sides[0])
        for side in [first] + sides.filter({ $0 < first }) {
            guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary),
                  let flat = opaque(cg) else { continue }
            for q in qualities { if let d = jpeg(flat, q), d.count <= limit { return d } }
        }
        return nil
    }

    /// JPEG 没有透明：透明的地方垫成白的（不垫会变成黑的）
    static func opaque(_ img: CGImage) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let r = CGRect(x: 0, y: 0, width: img.width, height: img.height)
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); ctx.fill(r); ctx.draw(img, in: r)
        return ctx.makeImage()
    }
    static func jpeg(_ img: CGImage, _ quality: CGFloat) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, img, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }
}

/// 从剪贴板、拖进来的东西里找图片
@MainActor enum ImagePasteboard {
    static let rawTypes: [NSPasteboard.PasteboardType] = [.png, .init(UTType.jpeg.identifier), .init(UTType.gif.identifier), .init(UTType.webP.identifier), .tiff]
    static let dragTypes: [NSPasteboard.PasteboardType] = [.fileURL] + rawTypes

    private static func imageFiles(_ pb: NSPasteboard) -> [URL] {
        (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: [UTType.image.identifier]]) as? [URL]) ?? []
    }
    /// 不读内容，只看有没有（菜单里「粘贴」亮不亮、拖进来接不接用）
    static func hasImage(_ pb: NSPasteboard) -> Bool { !imageFiles(pb).isEmpty || pb.availableType(from: rawTypes) != nil }
    /// 复制的是图片文件：读文件；复制的是图片本身（截图、网页里的图）：读图片内容
    static func images(_ pb: NSPasteboard) -> [PendingImage] {
        let files = imageFiles(pb)
        if !files.isEmpty { return files.prefix(PendingImage.maxCount).compactMap(PendingImage.make(file:)) }
        for t in rawTypes { if let d = pb.data(forType: t), let p = PendingImage.make(d, name: "粘贴的图片") { return [p] } }
        return []
    }
}
