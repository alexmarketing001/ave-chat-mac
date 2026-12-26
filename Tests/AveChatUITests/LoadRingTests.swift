import Testing
import SwiftUI
import AppKit
@testable import AveChatUI
@testable import ChatCore

/// 一点一点回内容的假服务器：放一次行才往下发一块，不联网
final class DripStub: URLProtocol, @unchecked Sendable {
    struct Plan { var status = 200, data = Data(), parts = 4, sized = true, hold = true, type = "image/png" }
    static let lock = NSLock()
    nonisolated(unsafe) static var plans: [String: Plan] = [:]
    nonisolated(unsafe) static var open: [String: Int] = [:]
    nonisolated(unsafe) static var asked: [String: Int] = [:]
    static func set(_ key: String, _ p: Plan) { lock.withLock { plans[key] = p; open[key] = 0; asked[key] = 0 } }
    static func let_(_ key: String, _ n: Int) { lock.withLock { open[key] = n } }
    static func count(_ key: String) -> Int { lock.withLock { asked[key] ?? 0 } }
    private var stopped = false
    override class func canInit(with r: URLRequest) -> Bool { true }
    override class func canonicalRequest(for r: URLRequest) -> URLRequest { r }
    override func stopLoading() { Self.lock.withLock { stopped = true } }
    override func startLoading() {
        let url = request.url!.absoluteString.removingPercentEncoding ?? "", key = Self.lock.withLock { Self.plans.keys.filter { url.contains($0) }.max { $0.count < $1.count } } ?? ""
        let p = Self.lock.withLock { () -> Plan in Self.asked[key, default: 0] += 1; return Self.plans[key] ?? Plan(status: 404) }
        Thread.detachNewThread { [self] in
            var h = ["Content-Type": p.type]; if p.sized { h["Content-Length"] = "\(p.data.count)" }
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: p.status, httpVersion: "HTTP/1.1", headerFields: h)!, cacheStoragePolicy: .notAllowed)
            let size = max(1, (p.data.count + p.parts - 1) / p.parts)
            for i in 0..<p.parts where i * size < p.data.count {
                while p.hold, Self.lock.withLock({ !stopped && Self.open[key]! <= i }) { usleep(3000) }
                if Self.lock.withLock({ stopped }) { return }
                client?.urlProtocol(self, didLoad: p.data.subdata(in: i * size..<min(p.data.count, (i + 1) * size)))
            }
            client?.urlProtocolDidFinishLoading(self)
        }
    }
}

@MainActor @Suite(.serialized) struct 加载进度 {
    private func until(_ ok: () -> Bool) async { for _ in 0..<800 where !ok() { try? await Task.sleep(for: .milliseconds(5)) } }
    private func loader() -> ImageLoader { ImageLoader(api: ChatAPI(base: ServerBase("http://127.0.0.1:9")!, protocols: [DripStub.self])) }
    /// 左边红右边蓝、带噪点的图：噪点让文件大一点，好分块
    private func picture(_ w: Int, _ h: Int) throws -> Data {
        let c = try #require(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let p = try #require(c.data).bindMemory(to: UInt8.self, capacity: w * h * 4); var seed: UInt32 = 7
        for y in 0..<h { for x in 0..<w { seed = seed &* 1664525 &+ 1013904223; let n = UInt8(seed >> 27), i = (y * w + x) * 4; p[i] = x < w / 2 ? 220 + n : n; p[i + 1] = n; p[i + 2] = x < w / 2 ? n : 220 + n; p[i + 3] = 255 } }
        let img = try #require(c.makeImage()); return try #require(NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]))
    }

    @Test func 边取边报走了多少_取完收起() async throws {
        let l = loader(), key = "k-\(UUID().uuidString.prefix(6))"; DripStub.set(key, .init(data: try picture(120, 80)))
        let s = l.state("/m?u=" + key); #expect(s.phase == .idle)
        let t = Task { await l.load("/m?u=" + key) }
        await until { s.phase == .loading }; #expect(s.phase == .loading && s.share == 0)
        DripStub.let_(key, 1); await until { s.share > 0.2 }; #expect(abs(s.share - 0.25) < 0.02)
        DripStub.let_(key, 3); await until { s.share > 0.7 }; #expect(abs(s.share - 0.75) < 0.02)
        DripStub.let_(key, 9); let img = await t.value; #expect(img != nil && s.phase == .idle)
    }
    @Test func 对方没报大小就不编数字() async throws {
        let l = loader(), key = "n-\(UUID().uuidString.prefix(6))"; DripStub.set(key, .init(data: try picture(60, 40), sized: false))
        let s = l.state("/m?u=" + key), t = Task { await l.load("/m?u=" + key) }
        DripStub.let_(key, 2); await until { s.phase == .loading }; try await Task.sleep(for: .milliseconds(60)); #expect(s.share == 0)
        DripStub.let_(key, 9); #expect(await t.value != nil)
        #expect(TransferWatch.share(5, -1) == nil && TransferWatch.share(0, 10) == nil && TransferWatch.share(30, 10) == 1)
    }
    @Test func 按停就不取了_再点一次马上重来() async throws {
        let l = loader(), key = "s-\(UUID().uuidString.prefix(6))", path = "/m?u=" + key; DripStub.set(key, .init(data: try picture(120, 80)))
        let s = l.state(path), t = Task { await l.load(path) }
        await until { s.phase == .loading && DripStub.count(key) == 1 }
        l.stop(path); #expect(s.phase == .off)
        #expect(await t.value == nil); #expect(await l.load(path) == nil); #expect(DripStub.count(key) == 1, "按停的不自己再取")
        // 刚按停马上又点：接的是新的一次，不是正在收场的那次
        l.again(path); #expect(s.phase == .loading && s.turn == 1); DripStub.let_(key, 9)
        #expect(await l.load(path) != nil); #expect(s.phase == .idle && DripStub.count(key) == 2)
        let t2 = Task { await l.load(path) }; #expect(await t2.value != nil); #expect(DripStub.count(key) == 2)
    }
    @Test func 糊图又小又匀_颜色还在() throws {
        let cg = try #require(NSBitmapImageRep(data: try picture(198, 132))?.cgImage), out = try #require(SoftImage.make(cg))
        #expect(out.width == 90 && out.height == 60)
        let r = NSBitmapImageRep(cgImage: out), a = try #require(r.colorAt(x: 2, y: 30)), b = try #require(r.colorAt(x: 87, y: 30)), mid = try #require(r.colorAt(x: 45, y: 30))
        #expect(a.redComponent > 0.75 && a.blueComponent < 0.25 && b.blueComponent > 0.75 && b.redComponent < 0.25)
        #expect(mid.redComponent > 0.25 && mid.redComponent < 0.75, "交界抹开了，看不出边")
        let dot = try #require(NSBitmapImageRep(data: try picture(2, 1))?.cgImage), tiny = try #require(SoftImage.make(dot)); #expect(tiny.width == 2 && tiny.height == 1)
    }
    @Test func 环_最少留一小段_只往前长_离开窗口就不转() throws {
        #expect(LoadRing.shown(0) == 0.05 && LoadRing.shown(0.4) == 0.4 && LoadRing.shown(3) == 1 && LoadRing.shown(.nan) == 0.05)
        Motion.forced = false; defer { Motion.forced = nil }
        let v = LoadRing.V(side: 40, plate: true); v.set(0.3, .cross, true, moving: false)
        #expect(v.turner.animation(forKey: LoadRing.V.spin) == nil, "没进窗口")
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 60, height: 60), styleMask: [.borderless], backing: .buffered, defer: false); w.isReleasedWhenClosed = false; defer { w.close() }
        w.contentView!.addSubview(v); let a = try #require(v.turner.animation(forKey: LoadRing.V.spin) as? CABasicAnimation); #expect(a.duration == 2 && a.repeatCount == .infinity)
        v.set(0.6, .cross, true, moving: true); #expect(v.arc.strokeEnd == 0.6 && v.turner.animation(forKey: LoadRing.V.spin) != nil)
        v.set(0, .arrow, false, moving: true); #expect(v.arc.opacity == 0 && v.turner.animation(forKey: LoadRing.V.spin) == nil, "变成箭头就不转了")
        Motion.forced = true; v.set(0.2, .cross, true, moving: true); #expect(v.turner.animation(forKey: LoadRing.V.spin) == nil, "减弱动态效果：不转，照样看得出走了多少")
        Motion.forced = false; v.set(0.2, .cross, true, moving: true); v.removeFromSuperview(); #expect(v.turner.animation(forKey: LoadRing.V.spin) == nil)
    }
    @Test func 消息里的图_先糊后清楚_环跟着走() async throws {
        setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1); let app = AppModel(); await app.store.start()
        let l = loader(), id = String(UUID().uuidString.prefix(6)), host = "https://\(DemoMsg.mediaHost)/", big = "big\(id)", low = "low\(id)"
        DripStub.set(big, .init(data: try picture(600, 400))); DripStub.set(low, .init(data: try picture(198, 132), parts: 1, hold: false))
        let piece = Piece.image(thumb: host + big, full: host + "full\(id)", width: 600, height: 400, small: host + low), path = try #require(app.store.mediaPath(host + big))
        let v = NSHostingView(rootView: MediaPiece(piece: piece, ctx: PieceContext(chat: "c")).environment(app).environment(\.imageLoader, l))
        v.frame = NSRect(origin: .zero, size: v.fittingSize); #expect(abs(v.frame.width - 300) < 1 && abs(v.frame.height - 200) < 1, "图没到也按消息里的宽高占好位置")
        let w = NSWindow(contentRect: v.frame, styleMask: [.borderless], backing: .buffered, defer: false); w.isReleasedWhenClosed = false; w.alphaValue = 0; w.ignoresMouseEvents = true; w.contentView = v; w.orderBack(nil); defer { w.close() }
        func ring(_ x: NSView) -> LoadRing.V? { x as? LoadRing.V ?? x.subviews.lazy.compactMap(ring).first }
        await until { ring(v) != nil && l.softened(app.store.mediaPath(host + low)!) != nil }
        let r = try #require(ring(v)); #expect(r.frame.width == 40 && r.arc.strokeEnd == 0.05)
        // 图层里的上下和屏幕上的一致：箭头的尖要在下面，弧从正上方开始
        let root = try #require(w.contentView?.superview?.layer), top = r.mark.convert(CGPoint(x: 20, y: 4), to: root), low20 = r.mark.convert(CGPoint(x: 20, y: 36), to: root)
        #expect((top.y > low20.y) != root.contentsAreFlipped(), "图层的 y 往下是大的那头")
        let at = r.convert(r.bounds, to: v); #expect(abs(at.midX - 150) < 1 && abs(at.midY - 100) < 1, "在正中")
        DripStub.let_(big, 2); await until { r.arc.strokeEnd > 0.4 }; #expect(abs(r.arc.strokeEnd - 0.5) < 0.03)
        try await Task.sleep(for: .milliseconds(300)); try shot(v, "ring")
        l.stop(path); try await Task.sleep(for: .milliseconds(300)); #expect(r.arc.opacity == 0); try shot(v, "stopped")
        DripStub.let_(big, 9); l.again(path); await until { l.cached(path) != nil && ring(v) == nil }; #expect(ring(v) == nil, "图到了环就收掉")
        try await Task.sleep(for: .milliseconds(300)); try shot(v, "done")
    }
    private func show<V: View>(_ v: V, _ size: CGSize = CGSize(width: 100, height: 80)) -> (NSHostingView<AnyView>, NSWindow) {
        let h = NSHostingView(rootView: AnyView(v.frame(width: size.width, height: size.height))); h.frame = NSRect(origin: .zero, size: size)
        let w = NSWindow(contentRect: h.frame, styleMask: [.borderless], backing: .buffered, defer: false); w.isReleasedWhenClosed = false; w.alphaValue = 0; w.ignoresMouseEvents = true; w.contentView = h; w.orderBack(nil); return (h, w)
    }
    private func find<T: NSView>(_ x: NSView, _ t: T.Type) -> T? { x as? T ?? x.subviews.lazy.compactMap { find($0, t) }.first }
    @Test func 取得快就不出环_也不白取小的那档() async throws {
        // 机器忙的时候真会慢过等的那一下，那时出环是对的：换一张再来
        for _ in 0..<8 {
            let l = loader(), key = "q-\(UUID().uuidString.prefix(6))", low = "z-\(UUID().uuidString.prefix(6))", path = "/m?u=" + key; DripStub.set(key, .init(data: try picture(30, 20), hold: false)); DripStub.set(low, .init(data: try picture(9, 6), hold: false))
            let from = Date(), (v, w) = show(ZStack { RemoteImage(path: path, ringed: true) { SoftBase(path: "/m?u=" + low, main: path) { Color.gray } }; MediaRing(path: path) }.environment(\.imageLoader, l)); defer { w.close() }
            var seen = false; while l.cached(path) == nil, Date().timeIntervalSince(from) < 3 { seen = seen || find(v, LoadRing.V.self) != nil; try await Task.sleep(for: .milliseconds(2)) }
            guard Date().timeIntervalSince(from) < 0.08 else { continue }
            for _ in 0..<60 { seen = seen || find(v, LoadRing.V.self) != nil; try await Task.sleep(for: .milliseconds(5)) }
            #expect(!seen && DripStub.count(low) == 0 && DripStub.count(key) == 1); return
        }
        print("跳过「取得快就不出环」：机器太忙，八次都没能在 0.08 秒内取到")
    }
    @Test func 别处取到了_这里也换上_不剩一块灰() async throws {
        let l = loader(), key = "g-\(UUID().uuidString.prefix(6))", path = "/m?u=" + key; DripStub.set(key, .init(status: 502, data: Data([1]), hold: false))
        struct Two: View { let path: String; var body: some View { HStack(spacing: 0) { ZStack { RemoteImage(path: path, ringed: true) { Text("甲") }; MediaRing(path: path) }; RemoteImage(path: path) { Text("乙") } } } }
        let (v, w) = show(Two(path: path).environment(\.imageLoader, l)); defer { w.close() }
        await until { l.state(path).phase == .off && self.find(v, LoadRing.V.self) != nil }; #expect(find(v, LoadRing.V.self) != nil, "没取到：箭头")
        func lit() throws -> [Bool] { let r = try #require(v.bitmapImageRepForCachingDisplay(in: v.bounds)); v.cacheDisplay(in: v.bounds, to: r); let k = r.pixelsWide / 100; return [10, 60].map { x in (r.colorAt(x: x * k, y: 12 * k)?.redComponent ?? 0) > 0.6 && (r.colorAt(x: x * k, y: 12 * k)?.greenComponent ?? 1) < 0.4 } }
        #expect(try lit() == [false, false])
        // 大图里点了「再试一次」：走的是同一个地址，但不经过这两处
        DripStub.set(key, .init(data: try picture(50, 80), hold: false)); l.forget(path); #expect(await l.load(path) != nil)
        for _ in 0..<100 where try lit() != [true, true] { try await Task.sleep(for: .milliseconds(10)) }
        #expect(try lit() == [true, true]); try await Task.sleep(for: .milliseconds(400)); #expect(find(v, LoadRing.V.self) == nil)
    }
    @Test func 缓存被挤掉_还画着的认得回来_环不会一直转() async throws {
        let l = loader(), key = "e-\(UUID().uuidString.prefix(6))", path = "/m?u=" + key, s = l.state(path); DripStub.set(key, .init(data: try picture(30, 20), hold: false))
        var img = await l.load(path); #expect(img != nil); l.evict(); #expect(l.cached(path) === img && DripStub.count(key) == 1)
        l.again(path); #expect(s.phase == .idle, "手里有图，不用再取")
        s.phase = .loading; l.stop(path); #expect(s.phase == .idle, "没人在取也停得下来"); img = nil
        // 没人等着的地址点了箭头：也有人收尾
        let bad = "b-\(UUID().uuidString.prefix(6))"; DripStub.set(bad, .init(status: 502, data: Data([1]), hold: false)); l.again("/m?u=" + bad); await until { l.state("/m?u=" + bad).phase == .off }; #expect(l.state("/m?u=" + bad).phase == .off)
        // 正下着，自己发的那张先交过来了：不再下，也不算没取到
        let own = "o-\(UUID().uuidString.prefix(6))", at = "/m?u=" + own; DripStub.set(own, .init(data: try picture(30, 20))); let t = Task { await l.load(at) }, t2 = Task { await l.load(at) }; await until { DripStub.count(own) == 1 }; try await Task.sleep(for: .milliseconds(20))
        let mine = NSImage(size: NSSize(width: 4, height: 4)); l.adopt(at, mine); #expect(await t.value === mine); #expect(await t2.value === mine, "跟着等的那一处也要拿到"); #expect(l.state(at).phase == .idle)
    }
    @Test func 换数据源_旧的那套不许再发() async throws {
        setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1); let app = AppModel(), old = app.store; old.allowSend = true; old.allowRead = true
        app.switchMode(demo: !app.demo); #expect(app.store !== old && !old.allowSend && !old.allowRead); app.store.stop()
    }
    @Test func 链接卡片的图_转着等_到了淡进来() async throws {
        setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1); let app = AppModel(); await app.store.start()
        final class Slow: PreviewSource, @unchecked Sendable {
            let data: Data, gate = DispatchSemaphore(value: 0); init(_ d: Data) { data = d }
            func preview(_ t: PreviewTarget) async -> PreviewResult { .nothing }
            func image(_ url: String) async -> Data? { nil }
            func image(_ url: String, progress: @escaping @Sendable (Double) -> Void) async -> Data? {
                if url.contains("bad") { return nil }
                progress(0.4); await withCheckedContinuation { k in DispatchQueue.global().async { self.gate.wait(); k.resume() } }; return data
            }
        }
        let src = Slow(try picture(300, 200)); app.previews.serve(src); let url = "https://example.com/a.png", box = CGSize(width: 300, height: 200)
        let v = NSHostingView(rootView: PreviewPicture(url: url, box: box, ring: LoadRing.big) { Color.gray }.environment(app).frame(width: 300, height: 200)); v.frame = NSRect(origin: .zero, size: box)
        let w = NSWindow(contentRect: v.frame, styleMask: [.borderless], backing: .buffered, defer: false); w.isReleasedWhenClosed = false; w.alphaValue = 0; w.contentView = v; w.orderBack(nil); defer { w.close() }
        func find<T: NSView>(_ x: NSView, _ t: T.Type) -> T? { x as? T ?? x.subviews.lazy.compactMap { find($0, t) }.first }
        await until { (find(v, LoadRing.V.self)?.arc.strokeEnd ?? 0) > 0.3 }; #expect(find(v, LoadRing.V.self)?.arc.strokeEnd == 0.4)
        src.gate.signal(); await until { find(v, FadeInImage.V.self) != nil }; #expect(find(v, FadeInImage.V.self) != nil, "淡进来，不是硬切")
        try await Task.sleep(for: .milliseconds(500)); #expect(find(v, FadeInImage.V.self) == nil && find(v, LoadRing.V.self) == nil)
        #expect(await app.previews.images.load("https://example.com/bad.png", box) == nil); #expect(app.previews.images.state("https://example.com/bad.png", box).phase == .off)
    }
    @Test func 视频写已取多少_语音的波形从旧的长到新的() {
        #expect(VideoStage.line(0.25, 48 << 20) == "12 MB / 48 MB" && VideoStage.line(0.1, 0) == "正在取视频…")
        var b = WaveBars(heights: [0.2, 0.4]); let to = WaveBars.Heights(v: [1, 0.8]); var d = to - b.animatableData; d.scale(by: 0.5); b.animatableData = b.animatableData + d
        #expect(abs(b.heights[0] - 0.6) < 0.001 && abs(b.heights[1] - 0.6) < 0.001)
        #expect((WaveBars.Heights.zero + to).v == [1, 0.8], "空的那一头不越界")
        #expect(b.path(in: CGRect(x: 0, y: 0, width: 8, height: 20)).boundingRect.height > 11)
    }
    @Test func 视频边取边报大小_关掉再开不串() async throws {
        let api = ChatAPI(base: ServerBase("http://127.0.0.1:9")!, protocols: [DripStub.self]), key = "v-\(UUID().uuidString.prefix(6))"
        DripStub.set(key, .init(data: Data(count: 4000), type: "video/mp4")); let s = VideoSession()
        s.open(path: "/m?u=" + key, api: api, muted: true); #expect(s.state.phase == .loading && s.total == 0)
        DripStub.let_(key, 2); await until { s.state.share > 0.4 }; #expect(abs(s.state.share - 0.5) < 0.03 && s.total == 4000)
        let two = key + "x"; DripStub.set(two, .init(data: Data(count: 100), type: "video/mp4")); s.open(path: "/m?u=" + two, api: api, muted: true); #expect(s.state.share == 0 && s.total == 0)
        DripStub.let_(key, 9); try await Task.sleep(for: .milliseconds(60)); #expect(s.state.share == 0, "上一个晚到的数字不算"); s.close()
    }
    @Test func 视频标签_地方够才写大小() {
        #expect(MediaPiece.videoTag(16, 2_516_582, roomy: true) == "0:16 · 2.4 MB" && MediaPiece.videoTag(16, 2_516_582, roomy: false) == "0:16")
        #expect(MediaPiece.videoTag(16, 0, roomy: true) == "0:16" && MediaPiece.videoTag(0, 0, roomy: true).isEmpty)
    }
    @Test func 表情的扫光_到了窗口里才走_减弱动态时只留底() {
        Motion.forced = false; defer { Motion.forced = nil }
        let v = Gleam.V(10); v.frame = NSRect(x: 0, y: 0, width: 120, height: 120); v.layoutSubtreeIfNeeded(); #expect(v.light.animation(forKey: Gleam.V.key) == nil)
        let w = NSWindow(contentRect: v.frame, styleMask: [.borderless], backing: .buffered, defer: false); w.isReleasedWhenClosed = false; defer { w.close() }
        w.contentView!.addSubview(v); v.needsLayout = true; v.layoutSubtreeIfNeeded(); #expect(v.light.animation(forKey: Gleam.V.key) != nil)
        v.on = false; #expect(v.light.animation(forKey: Gleam.V.key) == nil); Motion.forced = true; v.on = true; #expect(v.light.animation(forKey: Gleam.V.key) == nil && v.layer?.backgroundColor != nil)
    }
    @Test func 看大图_原图慢时先垫糊图再换清楚的() async throws {
        setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1); let app = AppModel(); await app.store.start()
        let g = try #require(app.store.groups.first { $0.name.contains("新人问答") }); await app.store.open(g.id)
        let v = try #require(MediaGallery.items(app).last { !MediaGallery.isVideo($0) })
        #expect(v.small != nil && v.small != v.thumb, "看大图时手里有最小那一档的地址")
    }
    /// 要看样子时设 AVE_CHAT_SHOTS=文件夹
    private func shot(_ v: NSView, _ name: String) throws {
        guard let dir = ProcessInfo.processInfo.environment["AVE_CHAT_SHOTS"] else { return }
        let c = try #require(CGContext(data: nil, width: Int(v.bounds.width * 2), height: Int(v.bounds.height * 2), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.translateBy(x: 0, y: v.bounds.height * 2); c.scaleBy(x: 2, y: -2); (v.layer?.presentation() ?? v.layer)?.render(in: c)
        let img = try #require(c.makeImage()); try NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + "/\(name).png"))
    }
}
