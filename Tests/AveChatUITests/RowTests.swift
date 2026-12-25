import AppKit
import SwiftUI
import Testing
import AVFoundation
import ChatCore
@testable import AveChatUI

private typealias T = RichText.Token
private func link(_ s: String, _ href: String? = nil) -> T { .link(s, URL(string: href ?? s)!) }

/// 文字里的网址、合约地址、@：切法照网页版 chatRich，例子都是编的
@Suite struct 正文切分 {
    @Test func 网址到中文和标点为止() {
        #expect(RichText.tokens("看 https://example.com/a，快来") == [.text("看 "), link("https://example.com/a"), .text("，快来")])
        #expect(RichText.tokens("见 https://example.com/a.") == [.text("见 "), link("https://example.com/a"), .text(".")])
        #expect(RichText.tokens("(https://example.com/a_(b))") == [.text("("), link("https://example.com/a_(b)"), .text(")")], "成对的括号留着，多出来的不算")
        #expect(RichText.tokens("https://example.com/a\u{1F389}好") == [link("https://example.com/a"), .text("\u{1F389}好")], "后面紧跟的表情不吞进网址")
        #expect(RichText.tokens("HTTPS://Example.com/A") == [link("HTTPS://Example.com/A")])
    }
    @Test func www开头的补上https() {
        #expect(RichText.tokens("去 www.example.com/x 看") == [.text("去 "), link("www.example.com/x", "https://www.example.com/x"), .text(" 看")])
        #expect(RichText.tokens("a@www.example.com") == [.text("a@www.example.com")], "邮箱里的 www 不是网址开头")
    }
    @Test func 主机带账号的不做链接() {
        #expect(RichText.tokens("https://a.com@evil.test/x") == [.text("https://a.com@evil.test/x")])
        #expect(!RichText.tokens("https://a.com\\@evil.test/x").contains { if case .link = $0 { return true }; return false }, "反斜杠的写法也不做成链接")
        #expect(RichText.tokens("https://example.com/u/@name") == [link("https://example.com/u/@name")], "路径里的 @ 不受影响")
        #expect(RichText.tokens("javascript:alert(1) ftp://x.test") == [.text("javascript:alert(1) ftp://x.test")])
    }
    @Test func 合约地址() {
        let evm = "0x00000000000000000000000000000000000000d3", hash = "0x" + String(repeating: "ab", count: 32), sol = "7EcDhSYGxXyscszYEp35KHN8vvw3svAuLKTzXwCFLtV"
        #expect(RichText.tokens("合约 \(evm) 对吧") == [.text("合约 "), .address(evm), .text(" 对吧")])
        #expect(RichText.tokens("\(hash)，\(sol)") == [.address(hash), .text("，"), .address(sol)])
        #expect(RichText.tokens("x\(evm)") == [.text("x\(evm)")], "前面紧挨着字母的是更长的一串")
        #expect(RichText.tokens("\(evm)ff") == [.text("\(evm)ff")])
        #expect(RichText.tokens("abcdefghijkmnopqrstuvwxyzabcdefghijk") == [.text("abcdefghijkmnopqrstuvwxyzabcdefghijk")], "一长串小写英文不是地址")
        #expect(RichText.tokens("https://example.com/t/\(evm)") == [link("https://example.com/t/\(evm)")], "网址里的地址跟着网址走")
    }
    @Test func 艾特() {
        #expect(RichText.tokens("@示例运营 明白了", me: ["示例运营"]) == [.mention("@示例运营", me: true), .text(" 明白了")])
        #expect(RichText.tokens("谢谢@Demo Mia 和 @小周", nicks: ["Demo Mia"]) == [.text("谢谢"), .mention("@Demo Mia", me: false), .text(" 和 "), .mention("@小周", me: false)], "带空格的昵称靠名单才认得全")
        #expect(RichText.tokens("@Alexander 你好", nicks: ["Alex"], me: ["Alex"]) == [.mention("@Alexander", me: false), .text(" 你好")], "我叫 Alex，@Alexander 不是在叫我")
        #expect(RichText.tokens("发到 a@b.com 吧") == [.text("发到 a@b.com 吧")], "邮箱不算")
        #expect(RichText.tokens("@所有人 开会", atAll: true) == [.mention("@所有人", me: true), .text(" 开会")])
        #expect(RichText.tokens("@所有人 开会") == [.mention("@所有人", me: false), .text(" 开会")])
        #expect(RichText.tokens("@ 空的 @，也是空的") == [.text("@ 空的 @，也是空的")])
    }
    @Test func 一条里什么都有而且不丢字() {
        let s = "@甲 看 https://example.com/a 和 0x00000000000000000000000000000000000000d3。"
        let t = RichText.tokens(s)
        #expect(t.count == 6)
        #expect(t.map { tok -> String in switch tok { case let .text(x), let .address(x), let .mention(x, _): return x; case let .link(x, _): return x } }.joined() == s)
        #expect(RichText.make("见 https://example.com/a").runs.compactMap(\.link).map(\.absoluteString) == ["https://example.com/a"])
        #expect(RichText.copyTarget(URL(string: "\(RichText.copyScheme):0xabc")!) == "0xabc" && RichText.copyTarget(URL(string: "https://example.com")!) == nil)
    }
    @Test func 很长的怪消息也切得动() {
        let s = "https://example.com/" + String(repeating: ")", count: 20000) + String(repeating: "@", count: 2000)
        #expect(RichText.tokens(s).isEmpty == false)
    }
}

@Suite struct 样式 {
    /// 对比度（WCAG）：名字的颜色压在气泡底色上要看得清
    private func luminance(_ h: UInt32) -> Double {
        func c(_ v: UInt32) -> Double { let x = Double(v) / 255; return x <= 0.03928 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        return 0.2126 * c(h >> 16 & 255) + 0.7152 * c(h >> 8 & 255) + 0.0722 * c(h & 255)
    }
    private func contrast(_ a: UInt32, _ b: UInt32) -> Double { let x = luminance(a), y = luminance(b); return (max(x, y) + 0.05) / (min(x, y) + 0.05) }

    @Test func 名字颜色按账号固定深浅色都看得清() {
        #expect(NameColor.index("demo-2001") == NameColor.index("demo-2001") && (0..<NameColor.palette.count).contains(NameColor.index("")))
        #expect(Set((0..<200).map { NameColor.index("user-\($0)") }).count == NameColor.palette.count, "每种颜色都用得上")
        for c in NameColor.palette {
            #expect(contrast(c.light, 0xffffff) >= 4.5, "浅色气泡上 \(String(c.light, radix: 16))")
            #expect(contrast(c.dark, 0x212228) >= 4.5, "深色气泡上 \(String(c.dark, radix: 16))")
        }
    }
    @Test func 自己的气泡浅色下和聊天背景分得开() {
        // 靛蓝主色 + 淡紫背景最容易撞色：以前掺 15% 算出来是 (227,228,250)，对背景只有 1.02
        func fill(_ accent: UInt32, dark: Bool) -> UInt32 {
            let (base, k) = RowStyle.mineMix(dark: dark)
            func ch(_ b: CGFloat, _ shift: UInt32) -> UInt32 { UInt32((255 * (b + (CGFloat(accent >> shift & 255) / 255 - b) * k)).rounded()) }
            return ch(base.0, 16) << 16 | ch(base.1, 8) << 8 | ch(base.2, 0)
        }
        let light = fill(0x424adf, dark: false)
        #expect(light == 0xced0f7 && contrast(light, 0xe4e7f2) >= 1.2, "浅色：气泡和背景 0xe4e7f2 分得开")
        #expect(contrast(light, 0x16181f) >= 7 && contrast(light, 0x464a57) >= 4.5 && contrast(light, 0x3a41cf) >= 4.5, "正文、引用摘要、链接在更实的底色上照样看得清")
        for a: UInt32 in [0x2481cc, 0x1d9a6c, 0xd9730d, 0xd0407f] { #expect(contrast(fill(a, dark: false), 0xe4e7f2) > 1.07 && contrast(fill(a, dark: false), 0x16181f) >= 7, "\(String(a, radix: 16))") }
        #expect(RowStyle.mineMix(dark: true).k == 0.34 && fill(0x5b63ee, dark: true) == 0x303366 && contrast(0x303366, 0x0f1014) >= 1.6, "深色本来就分得开：不动")
    }
    @Test @MainActor func 同一次按键只收一层() throws {
        func key(_ code: UInt16, at t: TimeInterval) throws -> NSEvent {
            try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: t, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code))
        }
        let before = MenuCenter.shared.handledKey
        defer { MenuCenter.shared.handledKey = before }
        var closed = 0
        let esc = try key(53, at: 9001)
        #expect(KeyCatcher.take(esc) { _ in closed += 1; return true } && MenuCenter.shared.handledKey == 9001, "自己收了一层就记上")
        #expect(KeyCatcher.take(esc) { _ in closed += 1; return true } && closed == 1, "同一次 Esc 轮到下面那层：吞掉，不再收第二层")
        #expect(KeyCatcher.take(try key(53, at: 9002)) { _ in closed += 1; return true } && closed == 2, "下一次 Esc 照常")
        #expect(!KeyCatcher.take(try key(0, at: 9003)) { _ in false } && MenuCenter.shared.handledKey == 9002, "不归自己的键不记、往下传")
        // 菜单先处理过的那次 Esc（它写了记号）：看大图、面板不再收
        MenuCenter.shared.handledKey = 9004
        #expect(KeyCatcher.take(try key(53, at: 9004)) { _ in closed += 1; return true } && closed == 2)
        // 别的层记过、但不是 Esc（比如菜单让开的组合键）：不处理，也不拦
        #expect(!KeyCatcher.take(try key(40, at: 9004)) { _ in closed += 1; return true } && closed == 2)
    }
    @Test func 大表情只认一到三个表情() {
        #expect(BigEmoji.count("\u{1F44D}") == 1 && BigEmoji.count(" \u{1F389}\u{1F389} ") == 2 && BigEmoji.count("\u{2764}\u{FE0F}\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}\u{1F1E8}\u{1F1F3}") == 3)
        for no in ["", "好", "\u{1F44D}好", "123", "#", "\u{1F44D}\u{1F44D}\u{1F44D}\u{1F44D}", "\u{1F44D} \u{1F44D}", "\u{798F}"] { #expect(BigEmoji.count(no) == nil, "\(no)") }
    }
    @Test func 气泡最宽跟着窗口变有上限() {
        #expect(RowStyle.bubbleWidth(row: 500) == 360 && RowStyle.bubbleWidth(row: 751) == 540 && RowStyle.bubbleWidth(row: 2000) == RowStyle.widthLimit && RowStyle.bubbleWidth(row: 100) == 180)
        #expect(RowStyle.fit(1280, 800, maxWidth: 300, maxHeight: 340) == CGSize(width: 300, height: 188) && RowStyle.fit(100, 80, maxWidth: 300, maxHeight: 340) == CGSize(width: 100, height: 80), "只缩不放")
        #expect(RowStyle.fit(0, 0, maxWidth: 300, maxHeight: 340) == CGSize(width: 200, height: 140) && RowStyle.fit(4000, 10, maxWidth: 300, maxHeight: 340).height == 48)
    }
    @Test func 尾巴只在一组的最后一条() {
        #expect(BubbleShape(mine: false, joined: false, end: true).tail == .left && BubbleShape(mine: true, joined: true, end: true).tail == .right && BubbleShape(mine: true, joined: false, end: false).tail == .none)
        let mid = BubbleShape(mine: false, joined: true, end: false)
        #expect(mid.tl == RowStyle.tight && mid.bl == RowStyle.tight && mid.tr == RowStyle.radius && mid.br == RowStyle.radius, "连着的那一侧收紧")
        let box = BubbleShape(mine: false, joined: false, end: true).path(in: CGRect(x: 0, y: 0, width: 120, height: 40)).boundingRect
        #expect(box.minX < 0 && box.maxX <= 120.01 && box.height <= 40.01, "尾巴伸到左边外面，别处不出框")
    }
}

/// 只回固定内容的假服务器：不联网
private final class MediaStub: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var reply: (status: Int, type: String, data: Data) = (200, "audio/wav", Data())
    override class func canInit(with r: URLRequest) -> Bool { true }
    override class func canonicalRequest(for r: URLRequest) -> URLRequest { r }
    override func stopLoading() {}
    override func startLoading() {
        let r = Self.reply
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: r.status, httpVersion: nil, headerFields: ["Content-Type": r.type])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: r.data); client?.urlProtocolDidFinishLoading(self)
    }
}
/// 现编一段 0.6 秒的声音（16 位单声道 WAV）
private func wav(seconds: Double = 0.6, rate: Int = 8000) -> Data {
    let n = Int(seconds * Double(rate))
    var d = Data()
    func le<I: FixedWidthInteger>(_ v: I) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
    d.append(contentsOf: Array("RIFF".utf8)); le(UInt32(36 + n * 2)); d.append(contentsOf: Array("WAVEfmt ".utf8)); le(UInt32(16)); le(UInt16(1)); le(UInt16(1)); le(UInt32(rate)); le(UInt32(rate * 2)); le(UInt16(2)); le(UInt16(16))
    d.append(contentsOf: Array("data".utf8)); le(UInt32(n * 2))
    for i in 0..<n { le(Int16(sin(Double(i) / Double(rate) * 2 * .pi * 440) * 9000 * Double(i) / Double(n))) }
    return d
}

@MainActor @Suite(.serialized) struct 媒体 {
    private var api: ChatAPI { ChatAPI(base: ServerBase("http://127.0.0.1:9")!, protocols: [MediaStub.self]) }
    // 等久一点：电脑长时间没人用时，系统的声音输出要十几二十秒才起得来（系统自带的 afplay 播半秒静音也要 15–20 秒）
    private func until(_ ok: () -> Bool) async { for _ in 0..<2500 where !ok() { try? await Task.sleep(for: .milliseconds(20)) } }

    @Test func 文件后缀先看类型再看地址() {
        #expect(MediaFile.ext(mime: "audio/mpeg", path: "/x", fallback: "m4a") == "mp3" && MediaFile.ext(mime: "Video/MP4; codecs=avc1", path: "/x", fallback: "bin") == "mp4")
        #expect(MediaFile.ext(mime: "application/octet-stream", path: "/social/api/chat/media?u=https%3A%2F%2Fa.test%2Fv%2Fclip.MOV%3Fsign%3D1&t=video", fallback: "mp4") == "mov")
        #expect(MediaFile.ext(mime: "", path: "/social/api/chat/media?u=https%3A%2F%2Fa.test%2Fnoext", fallback: "m4a") == "m4a" && MediaFile.ext(mime: "", path: "乱写", fallback: "m4a") == "m4a")
    }
    @Test func 波形固定不乱跳() {
        #expect(VoiceShape.count(0) == 18 && VoiceShape.count(7) == 24 && VoiceShape.count(600) == 46)
        let a = VoiceShape.make(seed: "https://a.test/voice.m4a", count: 24)
        #expect(a == VoiceShape.make(seed: "https://a.test/voice.m4a", count: 24) && a != VoiceShape.make(seed: "https://a.test/other.m4a", count: 24))
        #expect(a.count == 24 && a.allSatisfy { $0 >= 0.14 && $0 <= 1 })
        #expect(VoiceShape.fit([0, 0.5, 1, 0.2], count: 2) == [0.5, 1] && VoiceShape.fit([], count: 4).isEmpty && VoiceShape.fit([0.01], count: 3) == [0.12, 0.12, 0.12])
    }
    @Test func 语音时间窄的时候只写已播的() {
        // 7 秒的语音那一行只有 94.5 点宽：「0:02 / 0:07」加倍速按钮放不下，会被截成「0:02 / 0:…」
        let narrow = CGFloat(VoiceShape.count(7)) * 4 - 1.5, wide = CGFloat(VoiceShape.count(30)) * 4 - 1.5
        #expect(narrow < VoiceShape.roomy && VoiceShape.clock(elapsed: 2.2, duration: 7, width: narrow) == "0:02")
        #expect(wide >= VoiceShape.roomy && VoiceShape.clock(elapsed: 2.2, duration: 30.4, width: wide) == "0:02 / 0:30")
    }
    @Test func 会动的表情留着原件静态图不留() async throws {
        func gif(_ frames: Int) throws -> Data {
            let out = NSMutableData(), d = try #require(CGImageDestinationCreateWithData(out, "com.compuserve.gif" as CFString, frames, nil))
            for i in 0..<frames {
                let c = try #require(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                c.setFillColor(CGColor(red: i == 0 ? 1 : 0, green: 0, blue: 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
                CGImageDestinationAddImage(d, try #require(c.makeImage()), nil)
            }
            #expect(CGImageDestinationFinalize(d)); return out as Data
        }
        let loader = ImageLoader(api: api), two = try gif(2)
        MediaStub.reply = (200, "image/gif", two)
        let a = await loader.load("/m?u=move")
        #expect(a?.size == NSSize(width: 4, height: 4) && loader.movingData("/m?u=move") == two)
        MediaStub.reply = (200, "image/gif", try gif(1))
        let b = await loader.load("/m?u=still")
        #expect(b != nil && loader.movingData("/m?u=still") == nil)
        // 不在窗口里（滚出去了）就不播
        #expect(!MovingImage.Player(two).playing)
    }
    @Test func 图片取不到过一阵或点重试能再取() async throws {
        let png = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 3, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)?.representation(using: .png, properties: [:]))
        let loader = ImageLoader(api: api)
        var clock = Date(timeIntervalSince1970: 1000)
        loader.now = { clock }
        MediaStub.reply = (502, "application/json", Data(#"{"ok":false}"#.utf8))
        let a1 = await loader.load("/m?u=a"), b1 = await loader.load("/m?u=b")
        #expect(a1 == nil && b1 == nil)
        MediaStub.reply = (200, "image/png", png)
        let a2 = await loader.load("/m?u=a")
        #expect(a2 == nil, "刚失败过：先不重取，免得滚动时反复打")
        loader.forget("/m?u=a")
        let a3 = await loader.load("/m?u=a")
        #expect(a3?.size == NSSize(width: 4, height: 3), "点了「再试一次」马上重取")
        clock += ImageLoader.retryAfter - 1
        let b2 = await loader.load("/m?u=b")
        #expect(b2 == nil)
        clock += 2
        let b3 = await loader.load("/m?u=b")
        #expect(b3 != nil, "过了一阵自己恢复，不用重开应用")   // 不查缓存里还在不在：内存紧的时候系统会把缓存清掉
    }
    /// 系统的声音输出现在起得来吗：电脑长时间没人用时，系统自己的 afplay 播半秒静音也要 15–20 秒，这时真播的测试没法判
    private static let audioReady: Bool = {
        let t = Date()
        guard let p = try? AVAudioPlayer(data: wav(seconds: 0.2)) else { return false }
        p.volume = 0
        let ok = p.prepareToPlay() && p.play(); p.stop()
        let took = Date().timeIntervalSince(t)
        if !ok || took > 2 { print(String(format: "跳过真播放的测试：系统声音输出起播用了 %.1f 秒", took)) }
        return ok && took <= 2
    }()
    @Test func 语音取到本机再播播完文件删掉() async throws {
        guard Self.audioReady else { return }
        MediaStub.reply = (200, "audio/wav", wav())
        let p = VoicePlayer(); p.volume = 0
        p.toggle(key: "k1", path: "/social/api/chat/media?u=x&t=audio", api: api)
        #expect(p.phase == .loading && p.key == "k1")
        await until { p.phase == .playing }
        #expect(p.phase == .playing && p.duration > 0.5)
        let file = try #require(p.file)
        #expect(file.pathExtension == "wav" && FileManager.default.fileExists(atPath: file.path))
        p.toggle(key: "k1", path: nil, api: api); #expect(p.phase == .paused)
        p.seek(0.5); #expect(abs(p.elapsed - p.duration / 2) < 0.05)
        p.nextRate(); #expect(p.rate == 1.5); p.nextRate(); p.nextRate(); #expect(p.rate == 1)
        p.toggle(key: "k1", path: nil, api: api); #expect(p.phase == .playing)
        await until { p.phase == .idle }
        #expect(p.phase == .idle && p.key == nil && p.file == nil && !FileManager.default.fileExists(atPath: file.path), "播完收起来，临时文件删掉")
        await until { p.peaks["k1"] != nil }
        #expect(p.peaks["k1"]?.count == 64)
    }
    @Test func 换一条前一条就停取不到写清原因() async {
        guard Self.audioReady else { return }
        MediaStub.reply = (200, "audio/wav", wav(seconds: 3))
        let p = VoicePlayer(); p.volume = 0
        p.toggle(key: "a", path: "/m?u=a", api: api)
        await until { p.phase == .playing }
        let first = p.file
        MediaStub.reply = (502, "application/json", Data(#"{"ok":false}"#.utf8))
        p.toggle(key: "b", path: "/m?u=b", api: api)
        #expect(p.key == "b" && first.map { !FileManager.default.fileExists(atPath: $0.path) } == true, "同一时间只播一条")
        await until { if case .failed = p.phase { return true }; return false }
        #expect(p.phase == .failed("内容取不到") && p.key == "b" && p.file == nil)
        MediaStub.reply = (200, "audio/mpeg", Data("这不是声音".utf8))
        p.toggle(key: "c", path: "/m?u=c", api: api)
        await until { if case .failed = p.phase { return true }; return false }
        #expect(p.phase == .failed("这种格式播不了") && p.file == nil)
        p.toggle(key: "d", path: nil, api: api)
        #expect(p.phase == .failed("地址不在允许的范围里，播不了"))
        p.stop(); #expect(p.phase == .idle && p.key == nil)
    }
    @Test func 视频取不到不卡住写清原因() async {
        MediaStub.reply = (502, "application/json", Data(#"{"ok":false}"#.utf8))
        let s = VideoSession()
        s.open(path: "/social/api/chat/media?u=x&t=video", api: api, muted: true)
        #expect(s.phase == .loading)
        await until { s.phase != .loading }
        #expect(s.phase == .failed("内容取不到") && s.file == nil)
        MediaStub.reply = (200, "video/mp4", Data("这不是视频".utf8))
        s.open(path: "/social/api/chat/media?u=y&t=video", api: api, muted: true)
        await until { if case .failed = s.phase { return true }; return false }
        #expect({ if case .failed = s.phase { return true }; return false }(), "格式不对也要有个说法")
        let file = s.file
        s.close(); #expect(s.file == nil && file.map { !FileManager.default.fileExists(atPath: $0.path) } != false, "关掉以后临时文件删掉")
    }
    @Test func 存图片的名字和格式() throws {
        #expect(MediaSave.kind(of: Data([0x89, 0x50, 0x4E, 0x47, 0, 0])) == "png" && MediaSave.kind(of: Data([0xFF, 0xD8, 0xFF, 0xE0])) == "jpg" && MediaSave.kind(of: Data("GIF89a".utf8)) == "gif")
        #expect(MediaSave.kind(of: Data("RIFF0000WEBPVP8 ".utf8)) == "webp" && MediaSave.kind(of: Data("hello".utf8)) == nil && MediaSave.kind(of: Data()) == nil)
        #expect(MediaSave.name(path: "/social/api/chat/media?u=https%3A%2F%2Fa.test%2Fimg%2Fposter_720x1280.jpeg%3Fs%3D1", ext: "jpg") == "poster_720x1280.jpg")
        #expect(MediaSave.name(path: "/social/api/chat/media?u=https%3A%2F%2Fa.test%2F", ext: "png", now: Date(timeIntervalSince1970: 0)).hasPrefix("Ave 图片 "))
        #expect(!MediaSave.name(path: "/m?u=https%3A%2F%2Fa.test%2F..%252F..%252Fx%3Ay", ext: "png").contains("/"))
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("AveChatTest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = MediaSave.free("a.png", in: dir); try Data([1]).write(to: a)
        let b = MediaSave.free("a.png", in: dir); try Data([2]).write(to: b)
        #expect(a.lastPathComponent == "a.png" && b.lastPathComponent == "a 2.png" && MediaSave.free("a.png", in: dir).lastPathComponent == "a 3.png", "同名的不盖掉")
    }
}

/// 行高是表格先量好的：量完以后不该再变的东西（进出多选、画不画头像）都不能影响高度
@MainActor @Suite struct 行高 {
    private func height<V: View>(_ v: V, width: CGFloat = 711) -> CGFloat {
        NSHostingController(rootView: v.frame(width: width)).sizeThatFits(in: CGSize(width: width, height: CGFloat.greatestFiniteMagnitude)).height
    }
    @Test func 画不画头像行高一样() {
        let body = Color.red.frame(width: 120, height: 21)
        let bare = height(RowAlign(trailing: false, inset: 42) { body }), with = height(RowAlign(trailing: false, inset: 42) { body; Color.blue.frame(width: 34, height: 34) })
        #expect(bare == 21 && with == 21, "头像比气泡高也不撑高这一行")
        #expect(height(RowAlign(trailing: false, lead: 30, inset: 42) { body }) == 21 && height(RowAlign(trailing: true) { body }) == 21)
    }
    @Test func 进出多选文字不重新折行() {
        // 气泡最宽只看整行多宽：左边多出一个勾（lead）不会让它变窄
        let long = Text(String(repeating: "示例文字", count: 60)).font(.system(size: 14))
        #expect(height(RowAlign(trailing: false, lead: 0, inset: 42) { long }) == height(RowAlign(trailing: false, lead: 30, inset: 42) { long }))
        #expect(height(RowAlign(trailing: false, inset: 42) { long }, width: 500) > height(RowAlign(trailing: false, inset: 42) { long }, width: 711), "窗口窄了才会多折几行")
    }
    @Test func 整行消息进出多选高度不变() {
        let app = AppModel()
        func row(_ text: String, mine: Bool, joined: Bool) -> Row {
            let m = ChatMessage(try! JSONValue(data: Data(#"{"msg_seq":7,"sender_user_id":"demo-2001","sender_nickname":"示例用户","sent_at":5,"body":[{"MsgType":"TIMTextElem","MsgContent":{"Text":"\#(text)"}}]}"#.utf8)))
            return .message(m, mine: mine, joined: joined, time: "12:30", atMe: !mine)
        }
        let texts = ["好", String(repeating: "示例文字", count: 40), "看 https://example.com/a 和 0x00000000000000000000000000000000000000d3", "\u{1F389}"]
        for t in texts { for mine in [false, true] { for joined in [false, true] {
            let r = row(t, mine: mine, joined: joined)
            app.ui.selecting = false
            let off = height(RowView(row: r, chat: "c").environment(app))
            app.ui.selecting = true; app.ui.selection = [7]
            let on = height(RowView(row: r, chat: "c").environment(app))
            #expect(off == on && off > 20, "\(t.prefix(6)) mine=\(mine) joined=\(joined)")
        } } }
        app.ui.stopSelecting()
    }
}

/// 行内容没变、但行外的东西变了：高度要跟着重新量
@MainActor @Suite(.serialized) struct 高度还看行外 {
    @Test func 正文带艾特看昵称本卡片看有效期() async {
        setenv("AVE_CHAT_DO", "wait:0", 1); setenv("AVE_CHAT_LIVE", "0", 1)
        let app = AppModel(); await app.store.start(); app.store.stop()
        let id = app.store.selected!, g = RowGroups.shared
        let (rows, ends) = g.rows(id, app: app)
        #expect(!rows.isEmpty && ends == Timeline.groupEnds(rows))
        let ms = rows.compactMap { r -> ChatMessage? in if case let .message(m, _, _, _, _) = r { return m }; return nil }
        let named = ms.first { $0.plainText.contains("@") }, plain = ms.first { !$0.plainText.contains("@") && $0.atIDs.isEmpty && !$0.atAll }
        #expect(named != nil && plain != nil && g.hasOutside)
        #expect(g.outside(named!.seq, names: 1, now: 0) != g.outside(named!.seq, names: 2, now: 0), "认得的昵称多了，要重新量")
        #expect(g.outside(plain!.seq, names: 1, now: 0) == 0 && g.outside(plain!.seq, names: 2, now: 0) == 0, "没有 @ 的不受影响")
    }
}
