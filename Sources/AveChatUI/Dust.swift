import AppKit
import Metal
import QuartzCore
import ChatCore

/// 自己删掉、撤回的消息碎成一片小点飘走。
/// 先拍下那几行的样子，切成 1 点大的小块，从左往右一列列松开，各自飘一段、淡没。每一块此刻在哪只由「过了多久」和它自己的编号算出来，
/// 全在显卡上，主线程每帧只报一个时间。拍不到、没有显卡、开了「减弱动态效果」时照旧在原处淡出
@MainActor final class Dust {
    static let shared = Dust()
    /// 从左扫到右多久；一块飘多久（短的、长的）；最长多久全部收掉
    static let sweep = 0.8, life = (0.7, 1.5), most = 2.6
    /// 一条最高多高、一次最多几条：很长的一条、一大批一起碎，看不清也费
    static let tall: CGFloat = 300, count = 10
    /// 飘出去的地方要多留的边
    static let room: CGFloat = 70

    // ---- 只有自己动手删的才碎 ----
    private var due: [String: CFTimeInterval] = [:]
    var clock: () -> CFTimeInterval = CACurrentMediaTime
    /// 马上要删这几条了。记十秒：撤回要等服务器回话
    func expect(_ chat: String, _ seqs: [Int]) {
        let t = clock(); due = due.filter { $0.value > t }
        for s in seqs { due["\(chat)|m\(s)"] = t + 10 }
    }
    func forget(_ chat: String, _ seqs: [Int]) { for s in seqs { due["\(chat)|m\(s)"] = nil } }
    /// 这几行该不该碎。用过就去掉
    func take(_ chat: String, _ rows: [(id: String, height: CGFloat)]) -> Set<String> {
        guard !due.isEmpty else { return [] }
        let t = clock(), mine = rows.filter { due["\(chat)|\($0.id)"].map { $0 > t } == true }
        for r in mine { due["\(chat)|\(r.id)"] = nil }
        guard !Motion.reduced, mine.count <= Self.count else { return [] }
        return Set(mine.filter { $0.height < Self.tall && $0.height > 0 }.map(\.id))
    }

    // ---- 显卡那一半 ----
    struct Kit { let device: MTLDevice, queue: MTLCommandQueue, pipe: MTLRenderPipelineState }
    private enum State { case none, making, ready(Kit), failed }
    private var state = State.none
    var kit: Kit? { if case let .ready(k) = state { return k }; return nil }
    /// 着色器要现编一次（几十毫秒）：在后台编。菜单一打开就先备着，真点删除时已经好了；没好就这一次先淡出
    func warm() {
        guard case .none = state, !Motion.reduced else { return }
        state = .making
        Task.detached(priority: .userInitiated) { let k = Self.build(); await MainActor.run { self.state = k.map(State.ready) ?? .failed } }
    }
    nonisolated static func build() -> Kit? {
        guard let d = MTLCreateSystemDefaultDevice(), let q = d.makeCommandQueue(), let lib = try? d.makeLibrary(source: source, options: nil),
              let v = lib.makeFunction(name: "dust_place"), let f = lib.makeFunction(name: "dust_paint") else { return nil }
        let p = MTLRenderPipelineDescriptor(); p.vertexFunction = v; p.fragmentFunction = f
        let c = p.colorAttachments[0]!; c.pixelFormat = .bgra8Unorm; c.isBlendingEnabled = true
        // 图里的颜色已经乘过透明度
        c.sourceRGBBlendFactor = .one; c.sourceAlphaBlendFactor = .one; c.destinationRGBBlendFactor = .oneMinusSourceAlpha; c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        guard let pipe = try? d.makeRenderPipelineState(descriptor: p) else { return nil }
        return Kit(device: d, queue: q, pipe: pipe)
    }
    struct Uniform {
        /// 整块画布多大（点）；这一行的图放在画布里哪；图多大
        var canvas: SIMD2<Float>, origin: SIMD2<Float>, size: SIMD2<Float>
        /// 一行几块；过了多久；一点是几个像素；这一行的编号（每行飘得不一样）
        var columns: UInt32, time: Float, scale: Float, seed: UInt32
    }
    nonisolated private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Uniform { float2 canvas; float2 origin; float2 size; uint columns; float time; float scale; uint seed; };
    struct Grain { float4 at [[position]]; float size [[point_size]]; float2 from; float alpha; };
    // 编号搅乱成 0…1 的数：同一块每一帧拿到的都一样
    static float chance(uint a, uint b) {
        uint h = a * 374761393u + b * 668265263u; h = (h ^ (h >> 13)) * 1274126177u; h ^= h >> 16;
        return float(h & 0xffffffu) / 16777215.0;
    }
    vertex Grain dust_place(uint id [[vertex_id]], constant Uniform &u [[buffer(0)]], texture2d<float> look [[texture(0)]]) {
        Grain g;
        float2 cell = float2(id % u.columns, id / u.columns) + 0.5;
        g.from = cell / u.size;
        constexpr sampler near(filter::nearest);
        float solid = look.sample(near, g.from, level(0)).a;
        float a = chance(id, u.seed), b = chance(id, u.seed + 17u), c = chance(id, u.seed + 41u), d = chance(id, u.seed + 97u);
        float wait = cell.x / u.size.x * 0.68 + a * 0.12, life = 0.7 + 0.8 * b;
        float t = clamp((u.time - wait) / life, 0.0, 1.0), run = 1.0 - (1.0 - t) * (1.0 - t);
        // 往右上飘，越到后面越散；带一点打旋
        float turn = c * 6.2832;
        float2 way = float2(14.0 + 26.0 * d, -10.0 - 30.0 * a) + float2(cos(turn), sin(turn)) * (6.0 + 16.0 * b);
        float2 p = u.origin + cell + way * run + float2(sin(t * 5.0 + turn), cos(t * 4.0 + turn)) * 2.5 * t;
        g.at = solid < 0.004 ? float4(2, 2, 0, 1) : float4(p.x / u.canvas.x * 2.0 - 1.0, 1.0 - p.y / u.canvas.y * 2.0, 0, 1);
        // 没松开的时候严丝合缝，拼起来就是原来那张图；松开以后慢慢变小
        g.size = u.scale * (t <= 0.0 ? 1.0 : mix(1.0, 0.45, t));
        g.alpha = 1.0 - t * t * t;
        if (t >= 1.0) g.at = float4(2, 2, 0, 1);
        return g;
    }
    fragment float4 dust_paint(Grain g [[stage_in]], float2 inside [[point_coord]], constant Uniform &u [[buffer(0)]], texture2d<float> look [[texture(0)]]) {
        constexpr sampler soft(filter::linear);
        return look.sample(soft, g.from + (inside - 0.5) / u.size) * g.alpha;
    }
    """
}

/// 盖在列表上的那一层碎屑：跟着列表一起滚，不接鼠标，走完自己走开
final class DustView: NSView {
    private struct Part { let look: MTLTexture, uniform: Dust.Uniform, grains: Int }
    private let kit: Dust.Kit, face = CAMetalLayer()
    private var parts: [Part] = [], link: CADisplayLink?
    private let begin = CACurrentMediaTime()
    /// 还有几层在走（测试看有没有漏收）
    static private(set) var alive = 0

    /// rows：每一行的图和它在列表里的位置（y 朝下）
    init?(_ rows: [(image: CGImage, frame: NSRect)], scale: CGFloat, _ kit: Dust.Kit) {
        // 一整行大多是空的：只留画着东西的那一段。扫过去的时间按这一段算，短的一条也是从左到右一点点散
        let rows = rows.map { Self.trim($0.image, $0.frame, scale) }
        guard let first = rows.first else { return nil }
        self.kit = kit
        let room = Dust.room, box = rows.dropFirst().reduce(first.frame) { $0.union($1.frame) }.insetBy(dx: -room, dy: -room)
        super.init(frame: box)
        wantsLayer = true; setAccessibilityElement(false)
        face.device = kit.device; face.pixelFormat = .bgra8Unorm; face.isOpaque = false; face.framebufferOnly = true; face.contentsScale = scale
        face.frame = bounds; face.drawableSize = CGSize(width: bounds.width * scale, height: bounds.height * scale); layer?.addSublayer(face); layer?.zPosition = 10
        for (i, r) in rows.enumerated() {
            guard let t = Self.texture(r.image, kit.device) else { return nil }
            let w = max(1, Int(r.frame.width.rounded())), h = max(1, Int(r.frame.height.rounded()))
            parts.append(Part(look: t, uniform: .init(canvas: [Float(box.width), Float(box.height)], origin: [Float(r.frame.minX - box.minX), Float(r.frame.minY - box.minY)], size: [Float(w), Float(h)],
                                                      columns: UInt32(w), time: 0, scale: Float(scale), seed: UInt32(i * 131 + 7)), grains: w * h))
        }
        Self.alive += 1
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }

    /// 挂上去以后调：头一帧马上画好，中间不会空一下
    func start() {
        paint(0)
        let l = displayLink(target: self, selector: #selector(step)); l.add(to: .main, forMode: .common); link = l
        // 窗口被整个盖住时一格都不会来：到点了自己收
        DispatchQueue.main.asyncAfter(deadline: .now() + Dust.most) { [weak self] in MainActor.assumeIsolated { self?.leave() } }
    }
    @objc private func step() { let t = CACurrentMediaTime() - begin; if t >= Dust.sweep + Dust.life.1 { leave() } else { paint(t) } }
    func leave() { guard !gone else { return }; gone = true; link?.invalidate(); link = nil; Self.alive -= 1; removeFromSuperview() }
    private var gone = false

    private func paint(_ time: Double) {
        guard let d = face.nextDrawable(), let b = kit.queue.makeCommandBuffer() else { return }
        draw(time, to: d.texture, b); b.present(d); b.commit()
    }
    private func draw(_ time: Double, to t: MTLTexture, _ b: MTLCommandBuffer) {
        let p = MTLRenderPassDescriptor(), c = p.colorAttachments[0]!
        c.texture = t; c.loadAction = .clear; c.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0); c.storeAction = .store
        guard let e = b.makeRenderCommandEncoder(descriptor: p) else { return }
        e.setRenderPipelineState(kit.pipe)
        for x in parts {
            var u = x.uniform; u.time = Float(time)
            e.setVertexBytes(&u, length: MemoryLayout<Dust.Uniform>.stride, index: 0); e.setFragmentBytes(&u, length: MemoryLayout<Dust.Uniform>.stride, index: 0)
            e.setVertexTexture(x.look, index: 0); e.setFragmentTexture(x.look, index: 0)
            e.drawPrimitives(type: .point, vertexStart: 0, vertexCount: x.grains)
        }
        e.endEncoding()
    }
    /// 不上屏，画出某个时刻的样子（测试、截图检查用）：每个像素四个字节
    func still(_ time: Double) -> (bytes: [UInt8], width: Int, height: Int)? {
        let w = Int(face.drawableSize.width), h = Int(face.drawableSize.height), d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        d.usage = [.renderTarget]; d.storageMode = .shared
        guard let t = kit.device.makeTexture(descriptor: d), let b = kit.queue.makeCommandBuffer() else { return nil }
        draw(time, to: t, b); b.commit(); b.waitUntilCompleted()
        var out = [UInt8](repeating: 0, count: w * h * 4)
        t.getBytes(&out, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        return (out, w, h)
    }
    /// 去掉左右两边透明的部分。按整点切，和屏幕上的位置对得齐
    static func trim(_ img: CGImage, _ f: NSRect, _ scale: CGFloat) -> (image: CGImage, frame: NSRect) {
        let w = Int(f.width.rounded()), k = CGFloat(img.width) / max(1, f.width)
        // 压成一行：每一列一个数，有没有东西一眼看得出来
        guard w > 1, let ctx = CGContext(data: nil, width: w, height: 8, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return (img, f) }
        ctx.interpolationQuality = .medium; ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: 8))
        guard let p = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return (img, f) }
        let on = (0..<w).filter { x in (0..<8).contains { p[($0 * w + x) * 4 + 3] > 2 } }
        guard let a = on.first, let z = on.last else { return (img, f) }
        let from = max(0, a - 2), to = min(w, z + 3)
        guard to - from < w, let cut = img.cropping(to: CGRect(x: (CGFloat(from) * k).rounded(), y: 0, width: (CGFloat(to - from) * k).rounded(), height: CGFloat(img.height))) else { return (img, f) }
        return (cut, NSRect(x: f.minX + CGFloat(from), y: f.minY, width: CGFloat(to - from), height: f.height))
    }
    private static func texture(_ img: CGImage, _ dev: MTLDevice) -> MTLTexture? {
        let w = img.width, h = img.height
        guard w > 0, h > 0, let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false); d.usage = .shaderRead
        guard let data = ctx.data, let t = dev.makeTexture(descriptor: d) else { return nil }
        t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: data, bytesPerRow: w * 4); return t
    }
}
