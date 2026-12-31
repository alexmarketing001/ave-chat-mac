import AppKit
import ChatCore

// 看大图里不带界面的部分：图摆多大、放大以后能拖到哪、什么时候翻页、哪个键做什么、菜单里有哪些项。
// 都是纯函数，测试在 Tests/AveChatUITests/ViewerTests.swift

enum ViewerMath {
    /// 最多放大到几倍、点一下加减多少倍、双击放大到几倍
    static let most: CGFloat = 8, step: CGFloat = 0.5, double: CGFloat = 2
    /// 拖过了边界以后手感变重：超出的部分只走这么多
    static let resist: CGFloat = 0.35
    /// 左右两边多宽算「翻页区」；底下那一排（来源、按钮）多高
    static let edge: CGFloat = 80, strip: CGFloat = 150
    /// 各处动画多长（秒）：飞进飞出、只淡入淡出、转 90 度、双击、按钮放大、松手弹回、翻页
    static let fly = 0.25, fade = 0.2, spin = 0.2, tap = 0.18, press = 0.15, settle = 0.2, page = 0.36

    /// 图片平时摆在哪一块里（左上角为原点）：两边让开翻页区，下面让开那一排按钮，上面留一点
    static func box(_ s: CGSize) -> CGRect {
        let top = min(86, s.height * 0.0876), side = min(edge, s.width * 0.1)
        return CGRect(x: side, y: top, width: max(80, s.width - side * 2), height: max(80, s.height - top - strip))
    }
    /// 转了奇数个 90 度：宽高对调
    static func turned(_ s: CGSize, _ turns: Int) -> CGSize { turns % 2 == 0 ? s : CGSize(width: s.height, height: s.width) }
    /// 没放大时画多大（没转之前的宽高）。大图缩到放得下，小图不硬拉大（会糊），最多画到原图那么大。
    /// floor：至少画这么大（头像点开不能比原来那颗还小）；stretch：可以拉大到撑满（视频）
    static func fit(_ natural: CGSize, turns: Int = 0, in box: CGSize, floor: CGFloat = 0, stretch: Bool = false) -> CGSize {
        guard natural.width > 0, natural.height > 0 else { return CGSize(width: min(320, box.width), height: min(240, box.height)) }
        let t = turned(natural, turns), full = min(box.width / t.width, box.height / t.height)
        let k = stretch ? full : min(full, max(1, floor / max(t.width, t.height)))
        return CGSize(width: natural.width * k, height: natural.height * k)
    }
    /// 图比那一块大的时候，中心最多能往两边偏多少：再偏，图的边就进到那一块里面了
    static func reach(_ shown: CGSize, in box: CGSize) -> CGSize { CGSize(width: max(0, (shown.width - box.width) / 2), height: max(0, (shown.height - box.height) / 2)) }
    static func clamp(_ o: CGSize, _ r: CGSize) -> CGSize { CGSize(width: min(r.width, max(-r.width, o.width)), height: min(r.height, max(-r.height, o.height))) }
    /// 拖过头的部分打折
    static func soft(_ v: CGFloat, _ most: CGFloat) -> CGFloat { abs(v) <= most ? v : (most + (abs(v) - most) * resist) * (v < 0 ? -1 : 1) }
    static func soft(_ o: CGSize, _ r: CGSize) -> CGSize { CGSize(width: soft(o.width, r.width), height: soft(o.height, r.height)) }
    /// 双指捏过头（小于 1 倍、大于 8 倍）时手感变重
    static func softZoom(_ z: CGFloat) -> CGFloat { max(0.4, z < 1 ? 1 - (1 - z) * resist : z > most ? most + (z - most) * resist : z) }
    static func clampZoom(_ z: CGFloat) -> CGFloat { min(most, max(1, z)) }
    /// 放大缩小时鼠标底下的那一点不动。mouse、offset 都从图片平时的中心算起
    static func zoom(_ offset: CGSize, at mouse: CGSize, from: CGFloat, to: CGFloat) -> CGSize {
        guard from > 0 else { return offset }
        let k = to / from
        return CGSize(width: mouse.width - (mouse.width - offset.width) * k, height: mouse.height - (mouse.height - offset.height) * k)
    }
    /// 双指左右滑完松手：翻到下一张（1）、上一张（-1）还是弹回来（0）。moved、speed 往左为负
    static func turnPage(moved: CGFloat, speed: CGFloat, width: CGFloat) -> Int {
        // 松手前往回甩：不翻
        if abs(speed) > 450 { return moved * speed > 0 ? (moved < 0 ? 1 : -1) : 0 }
        return abs(moved) > width * 0.35 ? (moved < 0 ? 1 : -1) : 0
    }
    /// 不回弹的弹簧走完整段：先快后慢，t 是 0…1
    static func glide(_ t: Double) -> Double {
        func s(_ t: Double) -> Double { let w = 8.5 * t; return 1 - (1 + w) * exp(-w) }
        return t <= 0 ? 0 : t >= 1 ? 1 : s(t) / s(1)
    }
    static func easeOut(_ t: Double) -> Double { t <= 0 ? 0 : t >= 1 ? 1 : 1 - pow(1 - t, 3) }
}

/// 大图窗口里按一个键做什么
enum ViewerKey: Equatable {
    case back, forward, close, playPause, zoomIn, zoomOut, actualSize, rotate, copy, saveAs, swallow
    /// 视频：退进几下（一下 15 秒）、快慢几档、停着时走几帧
    case skip(Int), faster(Int), frame(Int)
    /// nil = 不归我们，照常往下传（⌘W、⌘Q、⌘H 这些）
    static func of(code: UInt16, chars: String, flags: NSEvent.ModifierFlags, video: Bool, again: Bool = false) -> ViewerKey? {
        let f = flags.intersection([.command, .option, .control, .shift])
        if f == .command {
            switch chars.lowercased() { case "c": return .copy; case "s": return .saveAs; case "r": return .rotate; default: return nil }
        }
        if video {
            if f == .option, code == 123 || code == 124 { return .skip(code == 123 ? -1 : 1) }
            if f == [.command, .option], ["-", "=", "+"].contains(chars) { return .faster(chars == "-" ? -1 : 1) }
            if f.isEmpty, chars == "," || chars == "." { return .frame(chars == "," ? -1 : 1) }
        }
        guard f.isEmpty || f == .shift else { return nil }
        switch code {
        case 123: return .back
        case 124: return .forward
        // 按住不放的重复按键不算：关掉以后接着的那几下会落到后面的窗口里
        case 53: return again ? .swallow : .close
        case 49: return again ? .swallow : video ? .playPause : .close
        default: break
        }
        switch chars { case "+", "=": return .zoomIn; case "-": return .zoomOut; case "0": return .actualSize; default: return .swallow }
    }
}

/// 「更多」和右键里的一项。只放点了真的有用的
enum ViewerAction: String, Equatable, CaseIterable {
    case locate, forward, copy, save, saveAs, openQR, copyQR, hide
    var icon: String {
        switch self { case .locate: "text.bubble"; case .forward: "arrowshape.turn.up.right"; case .copy: "doc.on.doc"; case .save: "arrow.down.to.line"; case .saveAs: "folder"; case .openQR: "qrcode"; case .copyQR: "doc.on.doc"; case .hide: "trash" }
    }
    func title(video: Bool) -> String {
        switch self { case .locate: "回到这条消息"; case .forward: "转发…"; case .copy: "复制图片"; case .save: "存到「下载」"; case .saveAs: "另存为…"; case .openQR: "在浏览器打开二维码"; case .copyQR: "复制二维码内容"; case .hide: "在本机删除" }
    }
    var shortcut: String { self == .copy ? "⌘C" : self == .saveAs ? "⌘S" : "" }
    /// 分隔线按组画
    var group: Int { self == .locate || self == .forward ? 0 : self == .hide ? 2 : 1 }
    /// 消息会从眼前消失：再点一次才做（和消息的右键菜单一样）
    var asks: Bool { self == .hide }
    /// 「转发」转的是这张图所在的那条消息，和右键菜单里的一样。视频还发不出去，不给；头像、合并转发里的图不在哪条消息里，也没有
    static func items(_ v: Viewing, qr: QRCode? = nil) -> [ViewerAction] {
        let message = v.from.seq > 0 && !v.from.face
        return (message ? [.locate] : []) + (message && !MediaGallery.isVideo(v) ? [.forward] : []) + (MediaGallery.isVideo(v) ? [] : [.copy]) + [.save, .saveAs] + (qr == nil ? [] : qr?.url == nil ? [.copyQR] : [.openQR, .copyQR]) + (message ? [.hide] : [])
    }
}

enum ViewerMenuSize {
    static let width: CGFloat = 214, wide: CGFloat = 290, row: CGFloat = 30, rule: CGFloat = 9, pad: CGFloat = 6
    static func size(_ l: [ViewerAction]) -> CGSize {
        CGSize(width: l.contains(.openQR) ? wide : width, height: pad * 2 + CGFloat(l.count) * row + CGFloat(zip(l, l.dropFirst()).filter { $0.group != $1.group }.count) * rule)
    }
    /// 摆在哪（左上角为原点）。up：贴着「更多」按钮的上沿往上长；否则从鼠标那一点往右下长，放不下就翻过去
    static func place(_ p: CGPoint, _ s: CGSize, in all: CGSize, up: Bool) -> CGRect {
        var x = up ? p.x - s.width / 2 : p.x, y = up ? p.y - s.height : p.y
        if !up, x + s.width > all.width - 8 { x = p.x - s.width }
        if !up, y + s.height > all.height - 8 { y = p.y - s.height }
        x = min(max(8, x), max(8, all.width - s.width - 8)); y = min(max(8, y), max(8, all.height - s.height - 8))
        return CGRect(origin: CGPoint(x: x, y: y), size: s)
    }
}
