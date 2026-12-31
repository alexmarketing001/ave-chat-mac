import AppKit
import CoreImage
import Testing
@testable import ChatCore
@testable import AveChatUI

// 图片里的二维码：认不认得出、一张图里好几个时要哪个、菜单里给什么。图都是现画的

private func code(_ s: String, _ px: Int, flip: Bool = false, clear: Bool = false) -> CGImage {
    let f = CIFilter(name: "CIQRCodeGenerator", parameters: ["inputMessage": Data(s.utf8), "inputCorrectionLevel": "M"])!, o = f.outputImage!, g = CIContext().createCGImage(o, from: o.extent)!
    // 去掉自带的一圈白：贴着边裁的那种
    let t = g.cropping(to: CGRect(x: 1, y: 1, width: g.width - 2, height: g.height - 2))!, n = t.width
    var dark = [Bool](repeating: false, count: n * n)
    let gray = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
    gray.draw(t, in: CGRect(x: 0, y: 0, width: n, height: n)); let raw = gray.data!.assumingMemoryBound(to: UInt8.self)
    for i in 0..<n * n { dark[i] = raw[i] < 128 }
    let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!, k = CGFloat(px) / CGFloat(n)
    c.setShouldAntialias(false)
    if !clear { c.setFillColor(CGColor(gray: flip ? 0 : 1, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: px, height: px)) }
    c.setFillColor(CGColor(gray: flip ? 1 : 0, alpha: 1))
    for y in 0..<n { for x in 0..<n where dark[y * n + x] { c.fill(CGRect(x: CGFloat(x) * k, y: CGFloat(n - 1 - y) * k, width: k, height: k)) } }
    return c.makeImage()!
}
private func page(_ w: Int, _ h: Int, _ gray: CGFloat = 1, _ put: [(CGImage, CGRect)] = []) -> CGImage {
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.setFillColor(CGColor(gray: gray, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
    // 位置按左上角为原点给
    for (i, r) in put { c.draw(i, in: CGRect(x: r.minX, y: CGFloat(h) - r.maxY, width: r.width, height: r.height)) }
    return c.makeImage()!
}
private func q(_ s: String, _ box: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1)) -> QRCode { QRCode(text: s, box: box) }
private let link = "https://www.example.com/s/abc?x=1"
private let picture: [String: Any] = ["MsgType": "TIMImageElem", "MsgContent": ["ImageInfoArray": [["URL": "https://demo.rich.my-imcloud.com/fake/a_40x30.png", "Type": 1, "Width": 40, "Height": 30]]]]
private func message(_ body: [[String: Any]]) -> ChatMessage {
    ChatMessage(try! JSONValue(data: JSONSerialization.data(withJSONObject: ["msg_seq": 1, "sender_user_id": "demo-1", "sender_nickname": "示例", "sent_at": 1_000_000, "body": body, "recalled": false] as [String: Any])))
}

@Suite struct 认二维码 {
    @Test func 各种样子的都认得出() {
        #expect(QRCode.read(page(500, 500, 1, [(code(link, 400), CGRect(x: 50, y: 50, width: 400, height: 400))])).map(\.text) == [link])
        #expect(QRCode.read(code(link, 400)).map(\.text) == [link], "贴着边裁的")
        #expect(QRCode.read(code(link, 400, clear: true)).map(\.text) == [link], "透明底的")
        #expect(QRCode.read(page(500, 500, 0, [(code(link, 400, flip: true), CGRect(x: 50, y: 50, width: 400, height: 400))])).map(\.text) == [link], "黑底白码")
        #expect(QRCode.read(page(720, 1280, 0.3, [(page(200, 200, 1, [(code(link, 170), CGRect(x: 15, y: 15, width: 170, height: 170))]), CGRect(x: 480, y: 1040, width: 200, height: 200))])).map(\.text) == [link], "海报角上的")
        #expect(QRCode.read(code("你好，钱包", 300)).map(\.text) == ["你好，钱包"])
        #expect(QRCode.read(page(600, 400)).isEmpty && QRCode.read(page(8, 8)).isEmpty)
    }
    @Test func 位置对得上_两个的按鼠标要() throws {
        let l = QRCode.read(page(1000, 600, 1, [(code("https://a.example/1", 200), CGRect(x: 50, y: 50, width: 200, height: 200)), (code("https://b.example/2", 300), CGRect(x: 600, y: 250, width: 300, height: 300))]))
        #expect(Set(l.map(\.text)) == ["https://a.example/1", "https://b.example/2"])
        let a = try #require(l.first { $0.text.hasSuffix("1") })
        #expect(abs(a.box.midX - 0.15) < 0.02 && abs(a.box.midY - 0.25) < 0.02, "左上角为原点")
        #expect(QRCode.pick(l, at: CGPoint(x: 0.15, y: 0.25))?.text == "https://a.example/1")
        #expect(QRCode.pick(l, at: CGPoint(x: 0.75, y: 0.7))?.text == "https://b.example/2")
        #expect(QRCode.pick(l, at: CGPoint(x: 0.3, y: 0.1))?.text == "https://a.example/1", "都不在：最近的")
        #expect(QRCode.pick(l, at: nil)?.text == "https://b.example/2", "不知道鼠标在哪：最大的")
        #expect(QRCode.pick([], at: nil) == nil)
        // 垫了白边再认的，位置要换回原图上
        let t = try #require(QRCode.read(code(link, 400, clear: true)).first)
        #expect(abs(t.box.midX - 0.5) < 0.03 && abs(t.box.midY - 0.5) < 0.03 && t.box.width > 0.9)
    }
    @Test func 换算位置() {
        // 宽图铺满方格：左右各裁掉一截
        #expect(QRCode.spot(CGPoint(x: 0, y: 50), in: CGSize(width: 100, height: 100), image: CGSize(width: 400, height: 200)) == CGPoint(x: 0.25, y: 0.5))
        #expect(QRCode.spot(.zero, in: .zero, image: CGSize(width: 1, height: 1)) == nil)
        let p = CGPoint(x: 0.2, y: 0.1)
        #expect(QRCode.unturn(p, 0) == p && QRCode.unturn(p, 4) == p)
        // 往左转一下：原来右上角的到了左上角
        #expect(QRCode.unturn(.zero, 1) == CGPoint(x: 1, y: 0) && QRCode.unturn(.zero, 2) == CGPoint(x: 1, y: 1) && QRCode.unturn(.zero, 3) == CGPoint(x: 0, y: 1))
    }
    @Test func 只有网址能打开() {
        #expect(q(link).url?.absoluteString == link && q(" HTTPS://Example.com/a \n").url != nil && q("http://example.com").url != nil)
        for s in ["ave://link/x", "javascript:alert(1)", "file:///etc/hosts", "TXyz123", "tel:10086", "https://", "", "weixin://a", "https://a.example\nhttps://b.example", "smb://a.example/x"] { #expect(q(s).url == nil, "\(s)") }
        #expect(q("https://ave.ai@evil.example/x").host == "evil.example", "写的是真正会去的网站")
    }
}

@Suite @MainActor struct 二维码菜单 {
    @Test func 右键里的两项() throws {
        let m = message([picture])
        func l(_ c: QRCode?) -> [MenuItem] { MenuBuilder.items(m, mine: false, MenuContext(qr: c, now: 1_000_100)) }
        let on = l(q(link)), off = l(nil), text = l(q("TXyz123"))
        #expect(!off.contains { $0.action == .openQR || $0.action == .copyQR })
        #expect(on.filter { $0.group == 1 }.map(\.action) == [.copyImage, .saveMedia, .openQR, .copyQR] && on.count == off.count + 2)
        #expect(on.first { $0.action == .openQR }?.note == "example.com" && on.first { $0.action == .openQR }?.hint == link)
        #expect(text.contains { $0.action == .copyQR } && !text.contains { $0.action == .openQR })
        #expect(MenuMetrics.panel(on, footerLines: 1).width == MenuMetrics.wide && MenuMetrics.panel(text, footerLines: 1).width == MenuMetrics.width)
        #expect(MenuMetrics.panel(on, footerLines: 1).height == MenuMetrics.panel(off, footerLines: 1).height + MenuMetrics.row * 2)
        #expect(!MenuBuilder.items(message([["MsgType": "TIMTextElem", "MsgContent": ["Text": "好"]]]), mine: false, MenuContext(qr: q(link), now: 0)).contains { $0.action == .openQR })
    }
    @Test func 看大图里也有() {
        let v = Viewing(thumb: nil, full: "/m?u=a", title: "示例", from: ViewSource(chat: "c", seq: 7))
        #expect(ViewerAction.items(v, qr: q(link)) == [.locate, .forward, .copy, .save, .saveAs, .openQR, .copyQR, .hide])
        #expect(ViewerAction.items(v, qr: q("abc")) == [.locate, .forward, .copy, .save, .saveAs, .copyQR, .hide])
        #expect(ViewerMenuSize.size(ViewerAction.items(v, qr: q(link))).width == ViewerMenuSize.wide)
    }
    /// 认得晚了要等鼠标离开整个菜单：停在两组中间的分隔线上也算还在里面
    @Test func 鼠标在菜单里就先不加() {
        let bar = CGRect(x: 100, y: 40, width: 300, height: 46), panel = CGRect(x: 100, y: 94, width: 232, height: 400)
        #expect(MenuSession.holds([bar, panel], CGPoint(x: 200, y: 150)) && MenuSession.holds([bar, panel], CGPoint(x: 390, y: 60)))
        #expect(!MenuSession.holds([bar, panel], CGPoint(x: 100, y: 94)), "右键那一下鼠标就贴在角上，不算")
        #expect(!MenuSession.holds([bar, panel], CGPoint(x: 360, y: 200)) && !MenuSession.holds([], .zero))
    }
    /// 演示数据里那张打卡海报：从消息到认出来走一遍
    @Test func 从消息里认出来() async throws {
        setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1)
        let app = AppModel()
        try #require(app.probing && app.demo)
        await app.store.start(); app.store.stop()
        func img(_ n: String, _ w: Int, _ h: Int) throws -> ChatMessage { ChatMessage(try JSONValue(data: JSONSerialization.data(withJSONObject: ["msg_seq": 9, "sender_user_id": "demo-1", "sent_at": 1_000_000, "body": [DemoMsg.image(n, w, h)], "recalled": false] as [String: Any]))) }
        let m = try img("poster-checkin", 720, 1280), t = MenuTarget(chat: "g", message: m, mine: false, point: .zero)
        #expect(!QRActions.paths(t, app.store).isEmpty)
        #expect(await QRActions.find(t, app)?.text == "https://www.example.com/checkin")
        #expect(QRActions.ready(t, app)?.host == "example.com", "认过的马上给")
        let none = MenuTarget(chat: "g", message: try img("photo-office", 1280, 800), mine: false, point: .zero)
        #expect(await QRActions.find(none, app) == nil && QRActions.ready(none, app) == nil)
        var face = t; face.kind = .person; #expect(QRActions.paths(face, app.store).isEmpty)
        // 截图检查时不真的打开，只提示
        MenuActions.run(.openQR, t, app, qr: q(link)); #expect(app.ui.toast?.contains("www.example.com") == true)
        MenuActions.run(.copyQR, t, app, qr: q("abc")); #expect(app.ui.toast == "二维码内容已复制")
    }
}
