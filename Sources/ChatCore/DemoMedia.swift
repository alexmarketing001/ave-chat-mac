import Foundation
import CoreGraphics
import CoreText
import ImageIO
import AVFoundation
import CoreImage

/// 演示数据里的图片、语音、视频、文件：都按地址现做，不带任何素材文件、不联网。
/// 地址的写法（见 DemoMsg）：图片「名字_宽x高.png」、视频「名字_宽x高_N s.mp4」、语音「名字_Ns.wav」、文件「files/名字」
enum DemoMedia {
    static let sampleRate = 8000
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: Data] = [:]
    nonisolated(unsafe) private static var cacheBytes = 0
    /// 做视频要一会儿：同一时间只做一段，第二个要同一段的人等着拿现成的
    private static let videoLock = NSLock()

    private static func cached(_ key: String, _ make: () -> Data?) -> Data? {
        if let d = lock.withLock({ cache[key] }) { return d }
        guard let d = make(), !d.isEmpty else { return nil }
        lock.withLock {
            // 画过的留着，滚回来不用再画；攒多了就全清掉
            if cacheBytes > 96 << 20 { cache = [:]; cacheBytes = 0 }
            if cache[key] == nil { cache[key] = d; cacheBytes += d.count }
        }
        return d
    }
    private static func fail(_ status: Int, _ why: String) -> DemoReply { .json(status, ["ok": false, "error": why]) }

    /// 要不要放到后台线程去回（做视频慢，别堵着别的请求）
    static func isSlow(kind: String) -> Bool { kind == "video" }

    /// kind：""（图片、文件）/ video / audio。range：请求头里的 Range（视频拖进度）
    static func reply(url raw: String, kind: String, range: String?) -> DemoReply {
        let what = kind == "video" ? "视频" : kind == "audio" ? "语音" : "图片"
        guard !raw.isEmpty else { return fail(400, "缺少\(what)地址") }
        guard let u = URL(string: raw), u.scheme == "https", u.user == nil, u.port == nil, let host = u.host?.lowercased(),
              ["my-imcloud.com", "ave.family", "iconaves.com"].contains(where: { host == $0 || host.hasSuffix(".\($0)") }) else { return fail(403, "这个\(what)地址不在允许的范围里") }
        let gone = fail(502, "\(what)取不到（HTTP 404）")
        guard host == DemoMsg.mediaHost else { return gone }
        let ext = u.pathExtension.lowercased(), parts = u.deletingPathExtension().lastPathComponent.split(separator: "_").map(String.init)
        func size(_ s: String) -> (Int, Int)? { let p = s.split(separator: "x"); guard p.count == 2, let w = Int(p[0]), let h = Int(p[1]), w > 0, h > 0 else { return nil }; return (w, h) }
        func seconds(_ s: String) -> Int? { s.hasSuffix("s") ? Int(s.dropLast()).flatMap { $0 > 0 ? $0 : nil } : nil }
        switch kind {
        case "video":
            guard ext == "mp4", parts.count >= 3, let wh = size(parts[parts.count - 2]), let sec = seconds(parts[parts.count - 1]) else { return gone }
            let name = parts.dropLast(2).joined(separator: "_")
            let made = videoLock.withLock { () -> Result<Data, DemoMediaError> in
                if let d = lock.withLock({ cache[u.path] }) { return .success(d) }
                let r = Result { try video(name, wh.0, wh.1, seconds: sec) }.mapError { $0 as? DemoMediaError ?? DemoMediaError("\($0.localizedDescription)") }
                if case let .success(d) = r { lock.withLock { cache[u.path] = d; cacheBytes += d.count } }
                return r
            }
            switch made {
            case let .success(d): return ranged(d, type: "video/mp4", range: range)
            case let .failure(e): return fail(502, "演示视频没有生成出来：\(e.why)")
            }
        case "audio":
            guard ext == "wav", parts.count >= 2, let sec = seconds(parts[parts.count - 1]) else { return gone }
            let name = parts.dropLast().joined(separator: "_")
            guard let d = cached(u.path, { wav(name, seconds: sec) }) else { return gone }
            return ranged(d, type: "audio/wav", range: range)
        default:
            if u.path.contains("/files/") { return DemoReply(status: 200, type: ext == "pdf" ? "application/pdf" : "application/octet-stream", data: file(u.lastPathComponent), headers: ["Cache-Control": "private, max-age=3600"]) }
            guard ext == "png", parts.count >= 2, let wh = size(parts[parts.count - 1]) else { return gone }
            let name = parts.dropLast().joined(separator: "_")
            // 大图按需画，最长边不超过 1600：再大也看不出区别，只会慢
            let k = min(1, 1600 / Double(max(wh.0, wh.1))), w = max(8, Int(Double(wh.0) * k)), h = max(8, Int(Double(wh.1) * k))
            guard let d = cached("\(name)_\(w)x\(h)", { png(name, w, h) }) else { return gone }
            return DemoReply(status: 200, type: "image/png", data: d, headers: ["Cache-Control": "private, max-age=3600"])
        }
    }

    /// 认 Range: bytes=a-b（只认单段，和真的中转一样），别的整段回
    private static func ranged(_ d: Data, type: String, range: String?) -> DemoReply {
        var h = ["Accept-Ranges": "bytes", "Cache-Control": "private, max-age=3600"]
        guard let range, range.hasPrefix("bytes="), !range.contains(",") else { return DemoReply(status: 200, type: type, data: d, headers: h) }
        let p = range.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard p.count == 2 else { return DemoReply(status: 200, type: type, data: d, headers: h) }
        var from = Int(p[0]) ?? -1, to = Int(p[1]) ?? d.count - 1
        if p[0].isEmpty, let tail = Int(p[1]) { from = max(0, d.count - tail); to = d.count - 1 }
        to = min(to, d.count - 1)
        guard from >= 0, from <= to else { return DemoReply(status: 416, type: "application/json; charset=utf-8", data: Data(#"{"ok":false,"error":"没有这一段"}"#.utf8), headers: ["Content-Range": "bytes */\(d.count)"]) }
        h["Content-Range"] = "bytes \(from)-\(to)/\(d.count)"
        return DemoReply(status: 206, type: type, data: d.subdata(in: from..<to + 1), headers: h)
    }

    // ---- 文件 ----
    /// 一小段字节就够：PDF 是一份真能打开的单页空白文档，别的是一段说明文字
    static func file(_ name: String) -> Data {
        guard name.lowercased().hasSuffix(".pdf") else { return Data("Ave 群聊演示数据里的示例文件（\(name)），内容是编的。\n".utf8) }
        let objs = ["<< /Type /Catalog /Pages 2 0 R >>", "<< /Type /Pages /Kids [3 0 R] /Count 1 >>", "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Contents 4 0 R >>", "<< /Length 44 >>\nstream\n0.9 g 60 700 475 60 re f 60 620 300 20 re f\nendstream"]
        var out = "%PDF-1.4\n", at: [Int] = []
        for (i, o) in objs.enumerated() { at.append(out.utf8.count); out += "\(i + 1) 0 obj\n\(o)\nendobj\n" }
        let xref = out.utf8.count
        out += "xref\n0 \(objs.count + 1)\n0000000000 65535 f \n" + at.map { String(format: "%010d 00000 n \n", $0) }.joined() + "trailer\n<< /Size \(objs.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
        return Data(out.utf8)
    }

    // ---- 语音 ----
    /// 一段真的能播的声音：五声音阶上一串带衰减的音，每个名字的旋律不一样。8 kHz、16 位、单声道
    static func wav(_ name: String, seconds: Int) -> Data {
        let sec = min(max(seconds, 1), 120), n = sampleRate * sec
        var rng = DemoRNG("wav:" + name)
        let scale = [261.63, 293.66, 329.63, 392.0, 440.0, 523.25, 587.33, 659.25, 783.99]
        var mix = [Float](repeating: 0, count: n)
        var t = 0.0, last = rng.int(0...scale.count - 1)
        while t < Double(sec) - 0.2 {
            // 相邻的音只差一两级，听起来像一句话的起伏，不是乱跳
            last = min(max(last + rng.int(-2...2), 0), scale.count - 1)
            let f = scale[last], start = Int(t * Double(sampleRate)), len = min(Int(0.7 * Double(sampleRate)), n - start)
            for i in 0..<max(0, len) {
                let x = Double(i) / Double(sampleRate), env = min(1, x * 80) * exp(-x * 5.5)
                mix[start + i] += Float(env * (sin(2 * .pi * f * x) + 0.28 * sin(4 * .pi * f * x) + 0.1 * sin(6 * .pi * f * x)))
            }
            t += rng.pick([0.22, 0.3, 0.3, 0.45])
        }
        var d = Data(capacity: 44 + n * 2)
        func put32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { d.append(contentsOf: $0) } }
        func put16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); put32(36 + n * 2); d.append(contentsOf: Array("WAVEfmt ".utf8))
        put32(16); put16(1); put16(1); put32(sampleRate); put32(sampleRate * 2); put16(2); put16(16)
        d.append(contentsOf: Array("data".utf8)); put32(n * 2)
        let fade = sampleRate / 8
        var pcm = [Int16](repeating: 0, count: n)
        for i in 0..<n { let edge = Float(min(1, Double(n - i) / Double(fade))); pcm[i] = Int16(max(-1, min(1, mix[i] * 0.42 * edge)) * 30000) }
        pcm.withUnsafeBytes { d.append(contentsOf: $0) }
        return d
    }

    // ---- 视频 ----
    /// 一段真的能播的小视频：颜色慢慢变、几个圆在飘、底下一条走着的进度。第一次要的时候现做，存在临时目录里，下次直接读
    static func video(_ name: String, _ width: Int, _ height: Int, seconds: Int) throws -> Data {
        let sec = min(max(seconds, 1), 60), fps = 10
        let k = min(1, 640 / Double(max(width, height))), w = max(32, Int(Double(width) * k) / 2 * 2), h = max(32, Int(Double(height) * k) / 2 * 2)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ave-chat-demo", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let kept = dir.appendingPathComponent("v3-\(name)_\(w)x\(h)_\(sec)s.mp4")
        if let d = try? Data(contentsOf: kept), d.count > 1024 { return d }
        // 先写到一个只有自己知道的名字，写完再挪过去：两个进程同时做也不会读到半截的
        let tmp = dir.appendingPathComponent("\(UUID().uuidString).mp4")
        // 写的过程中系统还会在旁边放一个同名开头的临时文件，一起清掉
        defer { for f in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] where f.lastPathComponent.hasPrefix(tmp.lastPathComponent) { try? FileManager.default.removeItem(at: f) } }
        let writer = try AVAssetWriter(outputURL: tmp, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h, AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 320_000, AVVideoMaxKeyFrameIntervalKey: fps * 2]])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h, kCVPixelBufferCGBitmapContextCompatibilityKey as String: true])
        guard writer.canAdd(input) else { throw DemoMediaError("这台电脑不能编 H.264") }
        writer.add(input)
        guard writer.startWriting() else { throw DemoMediaError(writer.error?.localizedDescription ?? "写不了临时文件") }
        writer.startSession(atSourceTime: .zero)
        let seed = DemoRNG.hash(name), frames = sec * fps
        for i in 0..<frames {
            var waited = 0
            while !input.isReadyForMoreMediaData { usleep(2000); waited += 2; if waited > 8000 || writer.status == .failed { throw DemoMediaError(writer.error?.localizedDescription ?? "编码器一直没准备好") } }
            guard let pool = adaptor.pixelBufferPool else { throw DemoMediaError("没有拿到画面缓冲") }
            var pb: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
            guard let pb else { throw DemoMediaError("没有拿到画面缓冲") }
            CVPixelBufferLockBaseAddress(pb, [])
            if let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpaceCreateDeviceRGB(),
                                   bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) { frame(ctx, CGFloat(w), CGFloat(h), seed: seed, t: Double(i) / Double(fps), total: Double(sec)) }
            CVPixelBufferUnlockBaseAddress(pb, [])
            guard adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: CMTimeScale(fps))) else { throw DemoMediaError(writer.error?.localizedDescription ?? "有一帧没写进去") }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(frames), timescale: CMTimeScale(fps)))
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        guard done.wait(timeout: .now() + 20) == .success, writer.status == .completed else { throw DemoMediaError(writer.error?.localizedDescription ?? "没有写完") }
        let d = try Data(contentsOf: tmp)
        try? d.write(to: kept, options: .atomic)
        return d
    }

    // ---- 画图 ----
    private static let palettes: [(UInt32, UInt32)] = [(0x6A8DFF, 0x9B6BFF), (0xFF8A65, 0xFF5E8A), (0x43C6AC, 0x2F80ED), (0xF7B733, 0xFC4A1A), (0x56CCF2, 0x2F80ED), (0xA18CD1, 0xF29BCB), (0x11998E, 0x38D27D),
                                                      (0x667EEA, 0x764BA2), (0xF093FB, 0xF5576C), (0x4FACFE, 0x00B4DB), (0x30B8C0, 0x4B3F9E), (0xFDA085, 0xE8B84A), (0x5ED0C7, 0x8E7CC3), (0xE96D71, 0xB06AB3)]
    private static func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor { CGColor(red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a) }
    private static func white(_ a: CGFloat) -> CGColor { CGColor(red: 1, green: 1, blue: 1, alpha: a) }
    private static func gradient(_ ctx: CGContext, _ a: CGColor, _ b: CGColor, from: CGPoint, to: CGPoint) {
        if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [a, b] as CFArray, locations: nil) { ctx.drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]) }
    }
    private static func round(_ ctx: CGContext, _ r: CGRect, _ radius: CGFloat, _ c: CGColor) { ctx.setFillColor(c); ctx.addPath(CGPath(roundedRect: r, cornerWidth: min(radius, r.width / 2, r.height / 2), cornerHeight: min(radius, r.width / 2, r.height / 2), transform: nil)); ctx.fillPath() }
    private static func disc(_ ctx: CGContext, _ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ c: CGColor) { ctx.setFillColor(c); ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)) }
    /// 写一行字。x：左边（center 为真时是中心），y：字的中线
    private static func write(_ ctx: CGContext, _ s: String, x: CGFloat, y: CGFloat, size: CGFloat, color: CGColor, bold: Bool = true, center: Bool = false) {
        let font = CTFontCreateWithName((bold ? "PingFangSC-Semibold" : "PingFangSC-Regular") as CFString, size, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): color]))
        let b = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        ctx.textPosition = CGPoint(x: (center ? x - b.width / 2 : x) - b.minX, y: y - b.height / 2 - b.minY)
        CTLineDraw(line, ctx)
    }
    /// 地址里「-u65b0」这样的尾巴 → 那个字（头像、代币图标上的首字）
    private static func glyph(_ name: String) -> String? {
        guard let tail = name.split(separator: "-").last, tail.hasPrefix("u"), let v = UInt32(tail.dropFirst(), radix: 16), let s = Unicode.Scalar(v) else { return nil }
        return String(Character(s)).uppercased()
    }
    /// 图片上写的字：按图片的名字取，没有的不写
    private static let captions: [String: [String]] = [
        "poster-ama": ["周五 AMA", "新手怎么看 K 线", "20:00 · 直播间见"], "poster-checkin": ["打卡 7 天", "奖励翻倍", "每天一笔交易即可签到"],
        "shot-points": ["活动中心", "我的积分", "1,280"], "shot-dark": ["持仓", "总资产", "— —"], "chart-4h": ["DEMO / USDT · 4H"], "chart-index": ["示例指数 · 日线"], "chart-fees": ["手续费收入 · 日"], "chart-channels": ["各渠道新增 · 周"], "chart-relay": ["DEMO / USDT · 15m"],
    ]

    static func png(_ name: String, _ w: Int, _ h: Int) -> Data {
        let kind = String(name.prefix { $0 != "-" })
        let alpha = kind == "sticker" || kind == "token"
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: (alpha ? CGImageAlphaInfo.premultipliedLast : CGImageAlphaInfo.noneSkipLast).rawValue) else { return Data() }
        let W = CGFloat(w), H = CGFloat(h), seed = DemoRNG.hash(name)
        switch kind {
        case "face", "avatar": avatar(ctx, W, H, name, seed, group: kind == "avatar")
        case "token": coin(ctx, W, H, name, seed)
        case "sticker": sticker(ctx, W, H, name)
        case "shot": screenshot(ctx, W, H, name, seed)
        case "chart": chart(ctx, W, H, name, seed)
        case "poster": poster(ctx, W, H, name, seed)
        case "photo": photo(ctx, W, H, seed)
        case "clip": frame(ctx, W, H, seed: seed, t: 0, total: 1, bar: false)
        default:
            let p = palettes[Int(seed % UInt64(palettes.count))]
            gradient(ctx, rgb(p.0), rgb(p.1), from: CGPoint(x: 0, y: H), to: CGPoint(x: W, y: 0))
            disc(ctx, W * 0.66, H * 0.6, min(W, H) * 0.24, white(0.2)); disc(ctx, W * 0.26, H * 0.3, min(W, H) * 0.14, white(0.13))
        }
        let out = NSMutableData()
        guard let img = ctx.makeImage(), let dest = CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil) else { return Data() }
        CGImageDestinationAddImage(dest, img, nil); CGImageDestinationFinalize(dest)
        return out as Data
    }

    /// 头像：渐变底 + 一块柔光 + 名字的第一个字；每五个里有一个不写字，画个小风景，看起来不那么整齐划一
    private static func avatar(_ ctx: CGContext, _ W: CGFloat, _ H: CGFloat, _ name: String, _ seed: UInt64, group: Bool) {
        let p = palettes[Int(seed % UInt64(palettes.count))]
        gradient(ctx, rgb(p.0), rgb(p.1), from: CGPoint(x: 0, y: H), to: CGPoint(x: W, y: 0))
        disc(ctx, W * 0.78, H * 0.82, W * 0.42, white(0.14))
        if !group, seed % 5 == 0 {
            // 太阳 + 两层深色的山：山用深色才像山，用白的像一团云
            disc(ctx, W * (0.3 + CGFloat((seed >> 9) % 5) * 0.1), H * 0.64, W * 0.15, white(0.9))
            hills(ctx, W, H, base: 0.44, color: CGColor(red: 0.08, green: 0.1, blue: 0.25, alpha: 0.28), seed: seed); hills(ctx, W, H, base: 0.3, color: CGColor(red: 0.08, green: 0.1, blue: 0.25, alpha: 0.5), seed: seed >> 7)
            return
        }
        if group { disc(ctx, W * 0.2, H * 0.16, W * 0.3, white(0.1)) }
        if let g = glyph(name) { write(ctx, g, x: W / 2, y: H / 2, size: H * (g.unicodeScalars.first?.isASCII == true ? 0.5 : 0.44), color: white(0.96), center: true) }
    }
    private static func coin(_ ctx: CGContext, _ W: CGFloat, _ H: CGFloat, _ name: String, _ seed: UInt64) {
        let p = palettes[Int(seed % UInt64(palettes.count))], r = min(W, H) / 2
        ctx.saveGState(); ctx.addEllipse(in: CGRect(x: W / 2 - r, y: H / 2 - r, width: r * 2, height: r * 2)); ctx.clip()
        gradient(ctx, rgb(p.0), rgb(p.1), from: CGPoint(x: 0, y: H), to: CGPoint(x: W, y: 0))
        ctx.restoreGState()
        ctx.setStrokeColor(white(0.55)); ctx.setLineWidth(r * 0.09); ctx.strokeEllipse(in: CGRect(x: W / 2 - r * 0.8, y: H / 2 - r * 0.8, width: r * 1.6, height: r * 1.6))
        if let g = glyph(name) { write(ctx, g, x: W / 2, y: H / 2, size: r * 0.95, color: white(0.97), center: true) }
    }
    /// 表情包：透明底上一张圆脸，名字不同表情不同
    private static func sticker(_ ctx: CGContext, _ W: CGFloat, _ H: CGFloat, _ name: String) {
        let r = min(W, H) * 0.42, cx = W / 2, cy = H / 2
        disc(ctx, cx, cy - r * 0.04, r, rgb(0xE9A800)); disc(ctx, cx, cy, r * 0.97, rgb(0xFFD23F)); disc(ctx, cx - r * 0.3, cy + r * 0.42, r * 0.36, white(0.25))
        let ink = rgb(0x5A3A00)
        ctx.setStrokeColor(ink); ctx.setLineWidth(r * 0.09); ctx.setLineCap(.round)
        if name.hasSuffix("clap") || name.hasSuffix("happy") {
            // 眯着笑的眼睛
            for dx in [-0.36, 0.36] { ctx.addArc(center: CGPoint(x: cx + r * dx, y: cy + r * 0.12), radius: r * 0.16, startAngle: .pi * 0.1, endAngle: .pi * 0.9, clockwise: false); ctx.strokePath() }
        } else { for dx in [-0.36, 0.36] { disc(ctx, cx + r * dx, cy + r * 0.2, r * 0.1, ink) } }
        ctx.addArc(center: CGPoint(x: cx, y: cy - r * 0.08), radius: r * 0.46, startAngle: .pi * 1.15, endAngle: .pi * 1.85, clockwise: false); ctx.strokePath()
        for dx in [-0.6, 0.6] { disc(ctx, cx + r * dx, cy - r * 0.12, r * 0.13, rgb(0xFF7A59, 0.55)) }
        if name.hasSuffix("ok") { round(ctx, CGRect(x: cx + r * 0.42, y: cy - r * 0.95, width: r * 0.5, height: r * 0.62), r * 0.2, rgb(0xFFD23F)); round(ctx, CGRect(x: cx + r * 0.52, y: cy - r * 0.45, width: r * 0.2, height: r * 0.5), r * 0.1, rgb(0xFFD23F)) }
        if name.hasSuffix("clap") { for (dx, dy) in [(-0.95, 0.75), (0.95, 0.8), (0.8, -0.85)] { write(ctx, "✦", x: cx + r * dx, y: cy + r * dy, size: r * 0.34, color: rgb(0xFF9F1C), center: true) } }
    }
    /// 一张像 App 截图的图：顶栏、一张主卡片、几行列表
    private static func screenshot(_ ctx: CGContext, _ W: CGFloat, _ H: CGFloat, _ name: String, _ seed: UInt64) {
        let dark = name.contains("dark"), text = captions[name] ?? ["示例页面", "标题", "—"], p = palettes[Int(seed % UInt64(palettes.count))]
        let u = min(W, H) / 40, pad = u * 2
        ctx.setFillColor(dark ? rgb(0x14161C) : rgb(0xF3F4F8)); ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        ctx.setFillColor(dark ? rgb(0x1C1F27) : rgb(0xFFFFFF)); ctx.fill(CGRect(x: 0, y: H - u * 5, width: W, height: u * 5))
        write(ctx, text[0], x: pad, y: H - u * 2.5, size: u * 1.6, color: dark ? white(0.92) : rgb(0x1C1F27))
        disc(ctx, W - pad - u, H - u * 2.5, u * 1.1, dark ? white(0.12) : rgb(0xE4E6EE))
        let card = CGRect(x: pad, y: H - u * 17, width: W - pad * 2, height: u * 10)
        ctx.saveGState(); ctx.addPath(CGPath(roundedRect: card, cornerWidth: u * 1.4, cornerHeight: u * 1.4, transform: nil)); ctx.clip()
        gradient(ctx, rgb(p.0), rgb(p.1), from: CGPoint(x: card.minX, y: card.maxY), to: CGPoint(x: card.maxX, y: card.minY)); disc(ctx, card.maxX - u * 4, card.maxY, u * 7, white(0.14))
        ctx.restoreGState()
        write(ctx, text[1], x: card.minX + pad, y: card.maxY - u * 3, size: u * 1.3, color: white(0.85), bold: false)
        write(ctx, text[2], x: card.minX + pad, y: card.maxY - u * 6.3, size: u * 3.2, color: white(1))
        var y = card.minY - u * 5.5, i = 0
        while y > -u * 4 {
            round(ctx, CGRect(x: pad, y: y, width: W - pad * 2, height: u * 4.2), u, dark ? rgb(0x1C1F27) : rgb(0xFFFFFF))
            disc(ctx, pad + u * 2.1, y + u * 2.1, u * 1.2, rgb(palettes[(Int(seed % 7) + i) % palettes.count].0, 0.9))
            // 灰的字在深色底上对比度不够：「产品反馈」群里说的就是这个
            round(ctx, CGRect(x: pad + u * 4.4, y: y + u * 2.3, width: (W - pad * 2) * (0.22 + CGFloat((seed >> UInt64(i * 3)) % 5) * 0.05), height: u * 0.9), u * 0.45, dark ? white(0.5) : rgb(0x2A2E3A, 0.8))
            round(ctx, CGRect(x: pad + u * 4.4, y: y + u * 0.9, width: (W - pad * 2) * 0.16, height: u * 0.7), u * 0.35, dark ? white(0.16) : rgb(0xB4B9C8))
            round(ctx, CGRect(x: W - pad - u * 7, y: y + u * 1.6, width: u * 5.4, height: u * 1), u * 0.5, i % 3 == 1 ? rgb(0xE5484D, 0.85) : rgb(0x30A46C, 0.85))
            y -= u * 5.2; i += 1
        }
    }
    /// 一张像 K 线的图：深色底、网格、几十根蜡烛、一条虚线通道
    private static func chart(_ ctx: CGContext, _ W: CGFloat, _ H: CGFloat, _ name: String, _ seed: UInt64) {
        var rng = DemoRNG(seed)
        let u = min(W, H) / 40
        ctx.setFillColor(rgb(0x12151C)); ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        ctx.setStrokeColor(white(0.06)); ctx.setLineWidth(max(1, u * 0.06))
        for i in 1..<6 { let y = H * CGFloat(i) / 6; ctx.move(to: CGPoint(x: 0, y: y)); ctx.addLine(to: CGPoint(x: W, y: y)) }
        for i in 1..<8 { let x = W * CGFloat(i) / 8; ctx.move(to: CGPoint(x: x, y: 0)); ctx.addLine(to: CGPoint(x: x, y: H)) }
        ctx.strokePath()
        let n = 46, step = (W - u * 4) / CGFloat(n), up = rgb(0x30A46C), down = rgb(0xE5484D)
        var price = 0.42, lows: [CGPoint] = [], highs: [CGPoint] = []
        for i in 0..<n {
            let open = price, move = rng.double(-0.05...0.056)
            price = min(0.86, max(0.14, price + move))
            let hi = max(open, price) + rng.double(0...0.03), lo = min(open, price) - rng.double(0...0.03), x = u * 2 + step * (CGFloat(i) + 0.5), c = price >= open ? up : down
            ctx.setStrokeColor(c); ctx.setLineWidth(max(1, step * 0.12)); ctx.move(to: CGPoint(x: x, y: H * (0.1 + lo * 0.8))); ctx.addLine(to: CGPoint(x: x, y: H * (0.1 + hi * 0.8))); ctx.strokePath()
            ctx.setFillColor(c); ctx.fill(CGRect(x: x - step * 0.32, y: H * (0.1 + min(open, price) * 0.8), width: step * 0.64, height: max(1.5, H * abs(price - open) * 0.8)))
            if i % 9 == 4 { lows.append(CGPoint(x: x, y: H * (0.1 + lo * 0.8) - u)); highs.append(CGPoint(x: x, y: H * (0.1 + hi * 0.8) + u)) }
        }
        ctx.setStrokeColor(rgb(0xF5A524, 0.8)); ctx.setLineWidth(max(1, u * 0.12)); ctx.setLineDash(phase: 0, lengths: [u * 0.8, u * 0.6])
        for pts in [lows, highs] where pts.count > 1 { ctx.move(to: pts[0]); for p in pts.dropFirst() { ctx.addLine(to: p) }; ctx.strokePath() }
        ctx.setLineDash(phase: 0, lengths: [])
        if let t = captions[name]?.first { write(ctx, t, x: u * 2, y: H - u * 2.4, size: u * 1.5, color: white(0.86)) }
    }
    /// 海报：大色块、几个圆、两行大字、底下一个按钮
    private static func poster(_ ctx: CGContext, _ W: CGFloat, _ H: CGFloat, _ name: String, _ seed: UInt64) {
        let p = palettes[Int(seed % UInt64(palettes.count))], u = min(W, H) / 20, text = captions[name] ?? ["示例活动", "敬请期待", "详情见公告"]
        gradient(ctx, rgb(p.0), rgb(p.1), from: CGPoint(x: 0, y: H), to: CGPoint(x: W, y: 0))
        disc(ctx, W * 0.86, H * 0.84, W * 0.42, white(0.13)); disc(ctx, W * 0.1, H * 0.2, W * 0.34, white(0.1)); disc(ctx, W * 0.7, H * 0.36, W * 0.12, white(0.18))
        round(ctx, CGRect(x: u * 1.6, y: H - u * 5, width: u * 5.4, height: u * 1.8), u * 0.9, white(0.24))
        write(ctx, "示例活动", x: u * 2.2, y: H - u * 4.1, size: u * 0.9, color: white(0.95))
        write(ctx, text[0], x: u * 1.6, y: H * 0.64, size: u * 3, color: white(1))
        write(ctx, text[1], x: u * 1.6, y: H * 0.64 - u * 3.8, size: u * 2.1, color: white(0.96))
        round(ctx, CGRect(x: u * 1.6, y: H * 0.64 - u * 6.3, width: u * 3.2, height: u * 0.36), u * 0.18, white(0.9))
        round(ctx, CGRect(x: u * 1.6, y: u * 2.4, width: W - u * 3.2, height: u * 3), u * 1.5, white(0.94))
        write(ctx, text[2], x: W / 2, y: u * 3.9, size: u * 1.1, color: rgb(p.1), center: true)
        // 打卡海报上有个二维码：右键能直接打开
        if name == "poster-checkin", let q = code("https://www.example.com/checkin") {
            let box = CGRect(x: u * 1.6, y: u * 6.6, width: u * 7, height: u * 7)
            round(ctx, box, u * 0.6, white(1)); ctx.saveGState(); ctx.interpolationQuality = .none; ctx.draw(q, in: box.insetBy(dx: u * 0.4, dy: u * 0.4)); ctx.restoreGState()
        }
    }
    private static func code(_ s: String) -> CGImage? {
        guard let f = CIFilter(name: "CIQRCodeGenerator", parameters: ["inputMessage": Data(s.utf8), "inputCorrectionLevel": "M"]), let o = f.outputImage else { return nil }
        return CIContext(options: [.useSoftwareRenderer: true]).createCGImage(o, from: o.extent)
    }
    private static func hills(_ ctx: CGContext, _ W: CGFloat, _ H: CGFloat, base: CGFloat, color: CGColor, seed: UInt64) {
        let a = CGFloat(seed % 7) * 0.6, path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: 0))
        for i in 0...40 { let x = W * CGFloat(i) / 40; path.addLine(to: CGPoint(x: x, y: H * (base + 0.07 * sin(CGFloat(i) * 0.33 + a) + 0.035 * sin(CGFloat(i) * 0.9 + a * 2)))) }
        path.addLine(to: CGPoint(x: W, y: 0)); path.closeSubpath()
        ctx.setFillColor(color); ctx.addPath(path); ctx.fillPath()
    }
    /// 随手拍的风景：天、太阳、几层山
    private static func photo(_ ctx: CGContext, _ W: CGFloat, _ H: CGFloat, _ seed: UInt64) {
        let skies: [(UInt32, UInt32, UInt32)] = [(0x2B3A67, 0xF2A65A, 0x1B2440), (0x4A90D9, 0xBFE3F5, 0x2C5F4B), (0x5B3A82, 0xF58E7E, 0x2A1F3D)], s = skies[Int(seed % 3)]
        gradient(ctx, rgb(s.0), rgb(s.1), from: CGPoint(x: 0, y: H), to: CGPoint(x: 0, y: H * 0.3))
        disc(ctx, W * (0.3 + CGFloat(seed % 5) * 0.1), H * 0.5, min(W, H) * 0.16, white(0.2)); disc(ctx, W * (0.3 + CGFloat(seed % 5) * 0.1), H * 0.5, min(W, H) * 0.09, rgb(0xFFF1C9, 0.95))
        hills(ctx, W, H, base: 0.42, color: rgb(s.2, 0.45), seed: seed); hills(ctx, W, H, base: 0.3, color: rgb(s.2, 0.75), seed: seed >> 5); hills(ctx, W, H, base: 0.17, color: rgb(s.2), seed: seed >> 11)
    }
    /// 视频的一帧（封面用第 0 帧）。t：第几秒
    static func frame(_ ctx: CGContext, _ W: CGFloat, _ H: CGFloat, seed: UInt64, t: Double, total: Double, bar: Bool = true) {
        let p = palettes[Int(seed % UInt64(palettes.count))], q = palettes[Int((seed >> 8) % UInt64(palettes.count))], a = CGFloat(t) * 0.5
        gradient(ctx, rgb(p.0), rgb(q.1), from: CGPoint(x: W / 2 - cos(a) * W, y: H / 2 - sin(a) * H), to: CGPoint(x: W / 2 + cos(a) * W, y: H / 2 + sin(a) * H))
        for i in 0..<4 {
            let k = CGFloat(i), ph = CGFloat(t) * (0.5 + k * 0.17) + k * 1.7
            disc(ctx, W * (0.5 + 0.34 * cos(ph)), H * (0.5 + 0.32 * sin(ph * 1.3)), min(W, H) * (0.1 + k * 0.035), white(0.14 + k * 0.03))
        }
        guard bar else { return }
        let m = min(W, H) * 0.06
        round(ctx, CGRect(x: m, y: m, width: W - m * 2, height: m * 0.35), m * 0.18, white(0.3))
        round(ctx, CGRect(x: m, y: m, width: max(m * 0.35, (W - m * 2) * CGFloat(t / max(total, 0.1))), height: m * 0.35), m * 0.18, white(0.95))
    }
}

struct DemoMediaError: Error { var why: String; init(_ why: String) { self.why = why } }
