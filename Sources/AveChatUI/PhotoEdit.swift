import AppKit
import ImageIO
import SwiftUI

/// 发图前改图：转、裁、画。都是纯函数，在后台算；改完存成新的一张图，原来那张留着，随时能换回来
enum PhotoEdit {
    /// 改的时候长边最多多少像素：再大发之前也要压小，白占内存
    static let side = 4096
    /// 一笔。点按「占图宽、高的几分之几」记（左上角为原点），粗细按占长边的几分之几记：在小图上画，存的时候照原图大小重画
    struct Stroke: Equatable, Sendable { var color: UInt32, width: CGFloat, points: [CGPoint] }

    /// 动图改了就只剩一张不动的，不让改
    static func moving(_ d: Data) -> Bool { CGImageSourceCreateWithData(d as CFData, nil).map { CGImageSourceGetCount($0) > 1 } ?? false }
    /// 打开并按拍摄方向摆正，长边不超过 side
    static func open(_ d: Data, side: Int = side) -> CGImage? {
        guard let s = CGImageSourceCreateWithData(d as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary)
    }
    private static func canvas(_ w: Int, _ h: Int, clear: Bool) -> CGContext? {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: (clear ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue)
    }
    static func clear(_ i: CGImage) -> Bool { switch i.alphaInfo { case .none, .noneSkipFirst, .noneSkipLast: return false; default: return true } }

    /// 往左转几个 90 度
    static func turned(_ i: CGImage, _ n: Int) -> CGImage? {
        let q = ((n % 4) + 4) % 4
        guard q > 0 else { return i }
        let w = q % 2 == 1 ? i.height : i.width, h = q % 2 == 1 ? i.width : i.height
        guard let c = canvas(w, h, clear: clear(i)) else { return nil }
        c.translateBy(x: CGFloat(w) / 2, y: CGFloat(h) / 2); c.rotate(by: CGFloat(q) * .pi / 2)
        c.draw(i, in: CGRect(x: -CGFloat(i.width) / 2, y: -CGFloat(i.height) / 2, width: CGFloat(i.width), height: CGFloat(i.height)))
        return c.makeImage()
    }
    /// 裁。r 是「几分之几」
    static func cropped(_ i: CGImage, _ r: CGRect) -> CGImage? {
        let w = CGFloat(i.width), h = CGFloat(i.height)
        let px = CGRect(x: (r.minX * w).rounded(), y: (r.minY * h).rounded(), width: max(1, (r.width * w).rounded()), height: max(1, (r.height * h).rounded())).intersection(CGRect(x: 0, y: 0, width: w, height: h))
        return px.isEmpty ? nil : i.cropping(to: px)
    }
    /// 几个点连成一条顺的线：每两点的中点相连，点自己当拐弯的把手。只有一个点画成一个圆点
    static func path(_ pts: [CGPoint], in size: CGSize) -> CGPath {
        let p = CGMutablePath(), l = pts.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
        guard let first = l.first else { return p }
        p.move(to: first)
        if l.count == 1 { p.addLine(to: CGPoint(x: first.x + 0.01, y: first.y)); return p }
        for (a, b) in zip(l.dropFirst(), l.dropFirst(2)) { p.addQuadCurve(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), control: a) }
        p.addLine(to: l[l.count - 1]); return p
    }
    static func color(_ v: UInt32) -> CGColor { CGColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1) }
    static func painted(_ i: CGImage, _ strokes: [Stroke]) -> CGImage? {
        guard !strokes.isEmpty else { return i }
        guard let c = canvas(i.width, i.height, clear: clear(i)) else { return nil }
        let size = CGSize(width: i.width, height: i.height), long = max(size.width, size.height)
        c.draw(i, in: CGRect(origin: .zero, size: size))
        c.translateBy(x: 0, y: size.height); c.scaleBy(x: 1, y: -1); c.setLineCap(.round); c.setLineJoin(.round)
        for s in strokes { c.setStrokeColor(color(s.color)); c.setLineWidth(max(1, s.width * long)); c.addPath(path(s.points, in: size)); c.strokePath() }
        return c.makeImage()
    }
    /// 有透明的存 PNG（截图多半是，字不糊），没有的存 JPEG。拍摄地点这些不会带进来
    static func save(_ i: CGImage) -> Data? {
        guard clear(i) else { return ImageSqueeze.jpeg(i, 0.95) }
        return NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])
    }
    /// 改完的样子。什么都没改回 nil
    static func apply(_ d: Data, turns: Int = 0, crop: CGRect? = nil, strokes: [Stroke] = []) -> Data? {
        let whole = crop.map { $0.width > 0.999 && $0.height > 0.999 } ?? true
        guard turns % 4 != 0 || !whole || !strokes.isEmpty, let i = open(d), let t = turned(i, turns), let c = whole ? t : cropped(t, crop!), let p = painted(c, strokes) else { return nil }
        return save(p)
    }
}

extension PendingImage {
    /// 换成改过的内容。最初那张一直带着，「还原」就是换回它
    func edited(_ d: Data) -> PendingImage? { guard var n = PendingImage.make(d, name: name) else { return nil }; n.first = first.isEmpty ? [self] : first; return n }
    var restored: PendingImage? { first.first }
}

/// 裁剪框：图上的一块，按几分之几记
struct CropBox: Equatable {
    /// 抓着哪里：四个角、四条边，都不是就是整个挪
    struct Grip: Equatable { var left = false, right = false, top = false, bottom = false; var move: Bool { !left && !right && !top && !bottom } }
    static let whole = CGRect(x: 0, y: 0, width: 1, height: 1)
    /// 最小留多大
    static let least: CGFloat = 0.08

    /// 鼠标按下的地方抓着哪里。p、box 都是画面上的点。离边 reach 以内算抓着边；都不沾回 nil
    static func grip(_ p: CGPoint, _ box: CGRect, reach: CGFloat = 12) -> Grip? {
        guard box.insetBy(dx: -reach, dy: -reach).contains(p) else { return nil }
        var g = Grip()
        // 框很小时两边都够得着：认近的那条
        if abs(p.x - box.minX) <= reach || abs(p.x - box.maxX) <= reach { if abs(p.x - box.minX) < abs(p.x - box.maxX) { g.left = true } else { g.right = true } }
        if abs(p.y - box.minY) <= reach || abs(p.y - box.maxY) <= reach { if abs(p.y - box.minY) < abs(p.y - box.maxY) { g.top = true } else { g.bottom = true } }
        return g
    }
    /// 抓着 g 拖了 d 以后的框。ratio：宽占的份数 ÷ 高占的份数，nil = 随便
    static func drag(_ r: CGRect, _ g: Grip, _ d: CGSize, ratio: CGFloat? = nil) -> CGRect {
        if g.move { return CGRect(x: min(max(0, r.minX + d.width), 1 - r.width), y: min(max(0, r.minY + d.height), 1 - r.height), width: r.width, height: r.height) }
        var l = r.minX, t = r.minY, e = r.maxX, b = r.maxY
        if g.left { l = min(max(0, l + d.width), e - least) } else if g.right { e = max(min(1, e + d.width), l + least) }
        if g.top { t = min(max(0, t + d.height), b - least) } else if g.bottom { b = max(min(1, b + d.height), t + least) }
        guard let ratio, ratio > 0 else { return CGRect(x: l, y: t, width: e - l, height: b - t) }
        // 定了比例：对面的角（或对面那条边的中点）不动
        var w = e - l, h = b - t
        if g.left || g.right { h = w / ratio } else { w = h * ratio }
        let ax = g.left ? e : g.right ? l : (l + e) / 2, ay = g.top ? b : g.bottom ? t : (t + b) / 2
        let roomW = g.left ? ax : g.right ? 1 - ax : 2 * min(ax, 1 - ax), roomH = g.top ? ay : g.bottom ? 1 - ay : 2 * min(ay, 1 - ay)
        let k = min(1, roomW / w, roomH / h); w *= k; h *= k
        return CGRect(x: g.left ? ax - w : g.right ? ax : ax - w / 2, y: g.top ? ay - h : g.bottom ? ay : ay - h / 2, width: w, height: h)
    }
    /// 按这个比例，图里放得下的最大一块，居中
    static func fit(_ ratio: CGFloat) -> CGRect { let w = min(1, ratio), h = min(1, 1 / ratio); return CGRect(x: (1 - w) / 2, y: (1 - h) / 2, width: w, height: h) }
    /// 图往左转 90 度，框跟着转
    static func turned(_ r: CGRect) -> CGRect { CGRect(x: r.minY, y: 1 - r.maxX, width: r.height, height: r.width) }
}

/// 几张图拼成一块：一行最多三张，每行铺满
enum PhotoMosaic {
    static let gap: CGFloat = 4
    static func rows(_ n: Int) -> [Int] {
        switch n {
        case ...0: return []
        case 1, 2: return [n]
        case 3: return [1, 2]
        default: let r = n % 3; return (r == 1 ? [2, 2] : r == 2 ? [2] : []) + Array(repeating: 3, count: (n - (r == 1 ? 4 : r)) / 3)
        }
    }
    /// aspects：每张的宽 ÷ 高。回每张摆在哪、一共多高
    static func layout(_ aspects: [CGFloat], width: CGFloat) -> (frames: [CGRect], height: CGFloat) {
        let a = aspects.map { min(max($0.isFinite && $0 > 0 ? $0 : 1, 0.5), 2.2) }
        if a.count == 1 { let h = min(max(width / a[0], 130), 320).rounded(); return ([CGRect(x: 0, y: 0, width: width, height: h)], h) }
        var out: [CGRect] = [], y: CGFloat = 0, i = 0
        for n in rows(a.count) {
            let l = Array(a[i..<(i + n)]), room = width - gap * CGFloat(n - 1), sum = l.reduce(0, +)
            // 每张都放得下悬停出来的那条工具：一行三张时平分，两张时窄的那张也有四成宽
            let parts = n == 3 ? [1.0 / 3, 1.0 / 3, 1.0 / 3] : n == 2 ? { let k = min(max(l[0] / sum, 0.4), 0.6); return [k, 1 - k] }() : [1]
            let h = (n == 1 ? min(max(room / l[0], 110), 180) : min(max(room / sum, 92), 170)).rounded()
            var x: CGFloat = 0
            for p in parts { let w = room * p; out.append(CGRect(x: x, y: y, width: w, height: h)); x += w + gap }
            y += h + gap; i += n
        }
        return (out, max(0, y - gap))
    }
}
