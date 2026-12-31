import AppKit
import CoreImage
import ChatCore

// 图片里的二维码：在这台电脑上认，用系统自带的识别，不联网。右键（或看大图时）才认，认过的记着

/// 图里的一个二维码
struct QRCode: Equatable, Sendable {
    var text: String
    /// 在图上的位置：0…1，左上角为原点
    var box: CGRect
    /// 能用浏览器打开的网址。二维码是群里的人发的：只认 http、https，别的（钱包地址、别的应用的跳转、一段字）只给复制
    var url: URL? { Self.url(text) }
    /// 给人看的去处，去掉开头的 www.
    var host: String { let h = url?.host ?? ""; return h.lowercased().hasPrefix("www.") ? String(h.dropFirst(4)) : h }

    static func url(_ s: String) -> URL? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.utf8.count <= 4096, !t.contains(where: \.isNewline), let u = URL(string: t), ["http", "https"].contains(u.scheme?.lowercased() ?? ""), u.host?.isEmpty == false else { return nil }
        return u
    }
    /// 一张图里有好几个时要哪个：鼠标在哪个上就是哪个，都不在就要最近的；不知道鼠标在哪时要最大的
    static func pick(_ l: [QRCode], at p: CGPoint?) -> QRCode? {
        guard let p else { return l.max { $0.box.width * $0.box.height < $1.box.width * $1.box.height } }
        func far(_ r: CGRect) -> CGFloat { hypot(max(r.minX - p.x, 0, p.x - r.maxX), max(r.minY - p.y, 0, p.y - r.maxY)) }
        return l.min { far($0.box) < far($1.box) }
    }
    /// 鼠标点在画出来的那一块的哪里（左上角为原点）→ 在原图的哪里。图铺满那一块、多出来的裁掉
    static func spot(_ p: CGPoint, in box: CGSize, image: CGSize) -> CGPoint? {
        guard box.width > 0, box.height > 0, image.width > 0, image.height > 0 else { return nil }
        let k = max(box.width / image.width, box.height / image.height), w = image.width * k, h = image.height * k
        return CGPoint(x: (p.x + (w - box.width) / 2) / w, y: (p.y + (h - box.height) / 2) / h)
    }
    /// 看大图时往左转过几个 90 度：转完以后的位置 → 原图上的位置
    static func unturn(_ p: CGPoint, _ turns: Int) -> CGPoint {
        var p = p
        for _ in 0..<(((turns % 4) + 4) % 4) { p = CGPoint(x: 1 - p.y, y: p.x) }
        return p
    }

    /// 认一张图。不要在主线程上叫：大照片要几十毫秒
    static func read(_ cg: CGImage) -> [QRCode] {
        let first = detect(CIImage(cgImage: cg))
        if !first.isEmpty { return first }
        // 透明底的、贴着边裁的认不出：垫一层白、四边留白再认一遍
        let w = CGFloat(cg.width), h = CGFloat(cg.height), m = (max(w, h) * 0.08).rounded(.up), all = CGRect(x: 0, y: 0, width: w + m * 2, height: h + m * 2)
        let on = CIImage(cgImage: cg).transformed(by: CGAffineTransform(translationX: m, y: m)).composited(over: CIImage(color: .white).cropped(to: all))
        return detect(on).map { q in
            var q = q
            q.box = CGRect(x: (q.box.minX * all.width - m) / w, y: (q.box.minY * all.height - m) / h, width: q.box.width * all.width / w, height: q.box.height * all.height / h)
            return q
        }
    }
    private static func detect(_ i: CIImage) -> [QRCode] {
        let e = i.extent
        guard e.width >= 16, e.height >= 16, let d = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]) else { return [] }
        return d.features(in: i).compactMap { f in
            guard let q = f as? CIQRCodeFeature, let s = q.messageString, !s.isEmpty else { return nil }
            return QRCode(text: s, box: CGRect(x: (q.bounds.minX - e.minX) / e.width, y: (e.maxY - q.bounds.maxY) / e.height, width: q.bounds.width / e.width, height: q.bounds.height / e.height))
        }
    }
}

/// 认过的图：按中转地址记着，再点右键马上就有
@MainActor final class QRBook {
    static let shared = QRBook()
    private var known: [String: [QRCode]] = [:]
    private var busy: [String: Task<[QRCode]?, Never>] = [:]
    static let most = 400
    /// 认过的结果；没认过回 nil
    func seen(_ path: String) -> [QRCode]? { known[path] }
    /// 取到图、认一遍。图没取到回 nil，不记：下次再试
    func look(_ path: String, _ loader: ImageLoader) async -> [QRCode]? {
        if let k = known[path] { return k }
        if let t = busy[path] { return await t.value }
        let t = Task { () -> [QRCode]? in
            guard let cg = await loader.load(path)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
            return await Task.detached(priority: .userInitiated) { QRCode.read(cg) }.value
        }
        busy[path] = t
        let r = await t.value
        busy[path] = nil
        if let r { if known.count >= Self.most { known = [:] }; known[path] = r }
        return r
    }
    /// 先认手里有的那张（聊天里画的），认不出再认原图：码很小的时候只有原图看得清
    func look(_ paths: [String], _ loader: ImageLoader) async -> [QRCode] {
        for p in paths { if let l = await look(p, loader), !l.isEmpty { return l } }
        return []
    }
}

/// 右键菜单、看大图的菜单里那两项最后都走这里
@MainActor enum QRActions {
    static func open(_ q: QRCode, _ app: AppModel) { if let u = q.url { app.openExternal(u) } }
    static func copy(_ q: QRCode, _ app: AppModel) { app.copy(q.text); app.toast(q.url == nil ? "二维码内容已复制" : "二维码里的链接已复制") }

    /// 菜单对着的那张图：先聊天里画的那张，再原图
    static func paths(_ t: MenuTarget, _ store: ChatStore) -> [String] {
        guard t.kind == .message, !t.message.recalled, case let .image(thumb, full, _, _, _)? = MenuBuilder.media(t.message, at: t.piece) else { return [] }
        let l = [store.mediaPath(thumb), store.mediaPath(full)].compactMap { $0 }
        return l.count == 2 && l[0] == l[1] ? [l[0]] : l
    }
    static func find(_ t: MenuTarget, _ app: AppModel) async -> QRCode? { pick(await QRBook.shared.look(paths(t, app.store), app.loader), t, app) }
    /// 认过的马上给：菜单一出来就带着
    static func ready(_ t: MenuTarget, _ app: AppModel) -> QRCode? {
        for p in paths(t, app.store) { if let l = QRBook.shared.seen(p), !l.isEmpty { return pick(l, t, app) } }
        return nil
    }
    /// 好几个时看鼠标在哪个上。换算只要图的长宽比：手里有图照图的，图已经从内存里清掉了照消息里写的
    private static func pick(_ l: [QRCode], _ t: MenuTarget, _ app: AppModel) -> QRCode? {
        guard l.count > 1, let at = t.at, case let .image(_, _, w, h, _)? = MenuBuilder.media(t.message, at: t.piece) else { return QRCode.pick(l, at: nil) }
        let size = paths(t, app.store).lazy.compactMap { app.loader.cached($0)?.size }.first ?? CGSize(width: w, height: h)
        return QRCode.pick(l, at: QRCode.spot(at.point, in: at.box, image: size))
    }
}
