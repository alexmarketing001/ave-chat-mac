import AppKit
import ChatCore

/// 截图检查、测试用的几张编好的预览，和它们的图（现画的，不联网）。平时用不到
struct PreviewSamples: PreviewSource {
    let base: PreviewSource
    func preview(_ t: PreviewTarget) async -> PreviewResult { await base.preview(t) }
    func image(_ url: String) async -> Data? { url.hasPrefix("sample:") ? Self.draw(url) : await base.image(url) }

    static let names = ["token", "tiny", "honeypot", "tax", "norisk", "riskytax", "fdv", "stale", "bare", "post", "photo", "photos2", "photos3", "photos4", "video", "quote", "long", "page", "large", "watch", "profile"]
    static func make(_ name: String) -> LinkPreview? {
        let url = URL(string: "https://example.com/demo")!
        func token(_ f: (inout TokenInfo) -> Void = { _ in }) -> LinkPreview {
            var i = TokenInfo(); i.address = "0x00000000000000000000000000000000fa4e0010"; i.chain = "bsc"; i.symbol = "DEMO"; i.name = "Demo Coin"; i.logo = "sample:logo"; i.amm = "pancakeswap"
            i.intro = "一个编出来的示例代币，只用来看卡片的样子。社区自己发起，没有团队持仓，合约已经放弃权限，更多说明写在这里会被截断成两行。"
            i.price = 0.0005123; i.change24h = 12.4; i.marketCap = 23_940_000; i.liquidity = 1_630_000; i.volume24h = 88_400; i.holders = 18_420; i.buys24h = 6204; i.sells24h = 4107; i.riskKnown = true
            f(&i); return .token(i)
        }
        func post(_ f: (inout PostInfo) -> Void = { _ in }) -> LinkPreview {
            var i = PostInfo(url: url); i.name = "示例账号"; i.handle = "demo_account"; i.avatar = "sample:face"; i.verified = true; i.at = Int(Date().timeIntervalSince1970) - 7200
            i.text = "这是一条编出来的推文，用来看卡片的样子。\n\n新版本今天上线：行情更快、图表更清楚。"; i.replies = 128; i.reposts = 342; i.likes = 5120; i.views = 128_400
            f(&i); return .post(i)
        }
        func pics(_ n: Int) -> [PreviewImage] { (0..<n).map { PreviewImage(url: "sample:pic\($0)", width: 1200, height: 800) } }
        func page(_ f: (inout PageInfo) -> Void = { _ in }) -> LinkPreview {
            var i = PageInfo(url: url); i.site = "示例网站"; i.title = "怎么看懂一个代币的流动性"; i.detail = "池子有多深，决定了你买卖时价格会被推多远。这篇用几个编出来的例子讲清楚流动性、滑点和市值之间的关系。"; i.image = PreviewImage(url: "sample:thumb", width: 400, height: 400)
            f(&i); return .page(i)
        }
        switch name {
        case "token": return token()
        case "tiny": return token { $0.symbol = "LONGSYMBOLNAME"; $0.name = "一个名字特别长的示例代币"; $0.price = 0.0000039396; $0.change24h = -38.217; $0.marketCap = 1_630_000_000; $0.logo = ""; $0.address = "DemoFake" + String(repeating: "1", count: 35); $0.chain = "solana"; $0.amm = "pump"; $0.intro = "" }
        case "honeypot": return token { $0.honeypot = true; $0.buyTax = 5; $0.sellTax = 99; $0.intro = "" }
        case "tax": return token { $0.buyTax = 3; $0.sellTax = 12.5; $0.intro = "" }
        // 模拟卖出卖得掉；多半卖不掉
        case "sells": return token { $0.riskKnown = false; $0.sellTest = .init(ok: 721, bad: 0); $0.buyTax = 3; $0.sellTax = 3 }
        case "stuck": return token { $0.riskKnown = false; $0.sellTest = .init(ok: 1, bad: 46); $0.intro = "" }
        // 风险没查到（那一行不出现）；没查到但有税的数
        case "norisk": return token { $0.riskKnown = false }
        case "riskytax": return token { $0.riskKnown = false; $0.sellTax = 25; $0.intro = "" }
        case "fdv": return token { $0.capIsFDV = true }
        // 好久没刷新成功（见 age）
        case "stale": return token()
        // 只取到了最基本的几样
        case "bare": return token { $0.intro = ""; $0.change24h = nil; $0.marketCap = nil; $0.holders = nil; $0.buys24h = nil; $0.sells24h = nil; $0.amm = ""; $0.logo = "" }
        case "post": return post()
        case "photo": return post { $0.images = pics(1) }
        case "photos2": return post { $0.images = pics(2) }
        case "photos3": return post { $0.images = pics(3) }
        case "photos4": return post { $0.images = pics(4) }
        case "video": return post { $0.images = [PreviewImage(url: "sample:clip", width: 720, height: 1280)]; $0.video = 83; $0.text = "竖着拍的视频，最高只占这么多。" }
        case "quote": return post { $0.quoted = .init(name: "另一个示例账号", handle: "demo_other", text: "被引用的那一条，写得比较长的时候只露出前三行，后面的点开原推再看。这里多写几句凑够长度，让它真的折到第三行以后被截断，看看省略号的位置对不对。"); $0.verified = false }
        case "long": return post { $0.text = (1...14).map { "第 \($0) 行：编出来的内容" }.joined(separator: "\n") }
        case "page": return page()
        case "large": return page { $0.large = true; $0.image = PreviewImage(url: "sample:wide", width: 1200, height: 630) }
        case "watch": return page { $0.large = true; $0.video = true; $0.site = "示例视频站"; $0.title = "三分钟看完本周行情"; $0.detail = ""; $0.image = PreviewImage(url: "sample:watch") }
        case "profile": return page { $0.site = "X"; $0.title = "示例账号（@demo_account）"; $0.detail = "只用来看样子的账号。1.2 万人关注"; $0.image = PreviewImage(url: "sample:face", width: 400, height: 400) }
        default: return nil
        }
    }
    /// 里面的数算是多久以前取的
    static func age(_ name: String) -> TimeInterval { name == "stale" ? 1200 : 0 }
    /// 按名字配色的渐变图
    private static func draw(_ name: String) -> Data? {
        let square = name.contains("logo") || name.contains("face") || name.contains("thumb"), w = square ? 400 : 1200, h = square ? 400 : 800
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let hue = CGFloat(name.unicodeScalars.reduce(UInt32(7)) { $0 &* 31 &+ $1.value } % 360) / 360
        let a = NSColor(hue: hue, saturation: 0.55, brightness: 0.95, alpha: 1).cgColor, b = NSColor(hue: (hue + 0.12).truncatingRemainder(dividingBy: 1), saturation: 0.7, brightness: 0.6, alpha: 1).cgColor
        c.drawLinearGradient(CGGradient(colorsSpace: nil, colors: [a, b] as CFArray, locations: nil)!, start: .zero, end: CGPoint(x: w, y: h), options: [])
        c.setFillColor(CGColor(gray: 1, alpha: 0.28)); c.fillEllipse(in: CGRect(x: w / 2 - h / 5, y: h * 3 / 10, width: h * 2 / 5, height: h * 2 / 5))
        return c.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }
}
