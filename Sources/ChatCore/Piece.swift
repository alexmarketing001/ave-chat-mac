import Foundation

/// 一条消息里的一段。和网页版 chatPiece 同一套分类
public enum Piece: Equatable, Sendable {
    case text(String)
    /// small：最小的那一档，几 KB。只拿来糊成底，等 thumb 到
    case image(thumb: String, full: String, width: Double, height: Double, small: String = "")
    /// bytes：文件多大，没说就是 0
    case video(cover: String, url: String, width: Double, height: Double, seconds: Int, bytes: Int = 0)
    case voice(url: String, seconds: Int)
    case file(name: String, size: Int, url: String)
    /// 画不出专门样子的卡片：种类 + 标题 + 一行说明（靠它自带的摘要「[直播] 标题」拆出来）
    case card(kind: String, title: String, detail: String)
    /// 红包通知、禁言这类：列表中间一行小字
    case tip(String)
    case unknown(String)
    /// 表情包贴纸（ave_sticker）
    case sticker(url: String, width: Double, height: Double)
    case location(title: String, latitude: Double?, longitude: Double?)
    case token(TokenCard)
    case redPacket(RedPacketCard)
    case live(LiveCard)
    case group(GroupCard)
    case dapp(DappCard)
    case template(TemplateCard)
    /// 合并转发：里面还是一条条消息，可以再套
    case relay(RelayCard)

    /// 一行中文摘要（和网页版 chatSummary 对得上）
    public var summary: String {
        func titled(_ tag: String, _ name: String) -> String { name.isEmpty ? tag : "\(tag) \(name)" }
        switch self {
        case let .text(s): return s
        case .image: return "[图片]"
        case .video: return "[视频]"
        case let .voice(_, s): return s > 0 ? "[语音] \(s) 秒" : "[语音]"
        case let .file(n, _, _): return titled("[文件]", n)
        case let .card(k, t, _): return titled("[\(k)]", t)
        case let .tip(s): return s
        case let .unknown(s): return s.isEmpty ? "[消息]" : s
        case .sticker: return "[表情包]"
        case let .location(t, _, _): return titled("[位置]", t)
        case let .token(c): return titled(c.stock ? "[股票]" : "[代币]", c.name)
        case let .redPacket(c): return titled("[红包]", c.greeting)
        case let .live(c): return titled(c.voice ? "[语聊房]" : "[直播]", c.title)
        case let .group(c): return titled("[社群名片]", c.name)
        case let .dapp(c): return titled("[DApp]", c.name)
        case let .template(c): return c.summary.isEmpty ? titled("[卡片]", c.title) : c.summary
        case let .relay(c): return titled("[合并转发]", c.title)
        }
    }
    public var isTip: Bool { if case .tip = self { return true }; return false }
    /// 图片、视频、贴纸：不套气泡，直接画
    public var isMedia: Bool { switch self { case .image, .video, .sticker: return true; default: return false } }
}

/// 标签的色调：好（绿）、提醒（黄）、危险（红）、主色、普通（灰）
public enum Tone: String, Equatable, Sendable { case plain, good, warn, crit, accent }

public struct TokenCard: Equatable, Sendable {
    public var stock = false
    public var name = ""
    /// 链的显示名（BSC、Solana……）；股票是市场
    public var chain = ""
    /// 合约地址：点卡片复制的就是它
    public var address = ""
    public var logo = ""
    /// 已经排好的价格（「$0.0005123」），没有就是空
    public var price = ""
    /// 24 小时涨跌，百分数，已经保留两位
    public var change: Double?
    public var marketCap = ""
    public var risk = ""
    public var riskTone = Tone.plain
    public init() {}
    public var changeText: String { change.map { PieceFormat.changeText($0) } ?? "" }
}

public struct RedPacketCard: Equatable, Sendable {
    public var greeting = "", symbol = "", chain = ""
    /// 拼手气红包 / 普通红包 / 专属红包 / 红包
    public var kind = "红包"
    /// 过期时间，秒；0 = 没给
    public var expiresAt = 0
    public init() {}
}

public struct LiveCard: Equatable, Sendable {
    public var title = ""
    /// 语聊房（不是视频直播）
    public var voice = false
    public var host = "", hostAvatar = ""
    /// live / scheduled / 别的原样留着
    public var status = ""
    /// 预约的开播时间，毫秒；0 = 没给
    public var startAt = 0.0
    public var hasPassword = false
    /// 持币门槛：「≥ 100 DEMO」
    public var hold = ""
    public init() {}
}

public struct GroupCard: Equatable, Sendable {
    public var name = "", avatar = "", intro = ""
    public var official = false
    public var members: Int?
    /// 入群方式，已经写成一句话
    public var join = ""
    public init() {}
}

public struct DappCard: Equatable, Sendable {
    public var name = "", domain = "", url = "", logo = "", intro = "", category = ""
    public var chains: [String] = []
    public init() {}
}

public struct TemplateCard: Equatable, Sendable {
    public struct Label: Equatable, Sendable { public var text: String; public var tone: Tone; public init(text: String, tone: Tone = .plain) { self.text = text; self.tone = tone } }
    public struct Line: Equatable, Sendable { public var label: String, value: String; public init(label: String, value: String) { self.label = label; self.value = value } }
    /// url 空的：只能在 App 里点
    public struct Action: Equatable, Sendable { public var text: String, url: String; public init(text: String, url: String) { self.text = text; self.url = url } }
    public var title = "", body = "", summary = ""
    public var badges: [Label] = []
    public var tags: [String] = []
    public var rows: [Line] = []
    public var banner = ""
    public var bannerWidth = 0.0, bannerHeight = 0.0
    public var buttons: [Action] = []
    /// 失效时间，毫秒；0 = 不会失效
    public var expiresAt = 0.0
    public init() {}
}

public struct RelayCard: Equatable, Sendable {
    public struct Item: Equatable, Sendable {
        public var sender: String, name: String
        /// 秒；0 = 没给
        public var time: Int
        public var pieces: [Piece]
        public init(sender: String = "", name: String, time: Int = 0, pieces: [Piece]) { self.sender = sender; self.name = name; self.time = time; self.pieces = pieces }
        public var summary: String { let s = pieces.map(\.summary).joined(separator: " "); return s.isEmpty ? "[空消息]" : s }
    }
    public var title = ""
    public var count = 0
    /// 只带了摘要（「昵称: 内容」）没带原文时用
    public var abstracts: [String] = []
    public var items: [Item] = []
    /// 套得太深，里面的不再解
    public var truncated = false
    public init() {}
    /// 卡片上先露出来的几行
    public func preview(_ n: Int = 3) -> [String] {
        if !items.isEmpty { return items.prefix(n).map { "\($0.name)：\($0.summary.replacingOccurrences(of: "\n", with: " "))" } }
        return Array(abstracts.prefix(n))
    }
}

/// 数字怎么写：和网页版 chatPrice / chatBig / chatChange / chatSize / chatClock 同一套
public enum PieceFormat {
    private static func trimZeros(_ s: String) -> String {
        guard s.contains(".") else { return s }
        var t = Substring(s); while t.hasSuffix("0") { t = t.dropLast() }; if t.hasSuffix(".") { t = t.dropLast() }
        return String(t)
    }
    private static func grouped(_ n: Double, digits: Int) -> String {
        let neg = n < 0, s = trimZeros(String(format: "%.\(digits)f", abs(n))), parts = s.split(separator: ".", maxSplits: 1)
        var head = "", k = 0
        for ch in (parts.first ?? "0").reversed() { if k > 0, k % 3 == 0 { head.append(",") }; head.append(ch); k += 1 }
        return (neg ? "-" : "") + String(head.reversed()) + (parts.count > 1 ? "." + parts[1] : "")
    }
    /// 价格：≥ 1 最多 4 位小数加千分位；< 1 留 4 位有效数字（0.00051234 → $0.0005123）。App 的代币价格按美元算
    public static func price(_ v: Double?) -> String {
        guard let n = v, n.isFinite else { return "" }
        let a = abs(n)
        if a >= 1 || a == 0 { return "$" + grouped(n, digits: a >= 1000 ? 2 : 4) }
        let digits = min(20, 3 - Int(floor(log10(a))))
        return "$" + trimZeros(String(format: "%.\(digits)f", n))
    }
    /// 市值这类大数：73.4 万 / 13.5 亿。进位到了下一档就升一档（99995000 → 1 亿）
    public static func big(_ v: Double?) -> String {
        guard let n = v, n.isFinite else { return "" }
        let steps: [(Double, String)] = [(1, ""), (1e4, " 万"), (1e8, " 亿")]
        func round(_ x: Double) -> Double { Double(String(format: "%.\(abs(x) >= 100 ? 0 : abs(x) >= 10 ? 1 : 2)f", x)) ?? x }
        var i = steps.count - 1
        while i > 0, abs(n) < steps[i].0 { i -= 1 }
        var x = round(n / steps[i].0)
        while i < steps.count - 1, abs(x) >= steps[i + 1].0 / steps[i].0 { i += 1; x = round(n / steps[i].0) }
        return trimZeros(String(format: "%.2f", x == 0 ? 0 : x)) + steps[i].1
    }
    /// 24 小时涨跌：按保留两位以后的数定正负（-0.004 → 0，不标红）
    public static func change(_ raw: String) -> Double? {
        guard !raw.isEmpty, let n = Double(raw.replacingOccurrences(of: "%", with: "")), n.isFinite else { return nil }
        let r = (n * 100).rounded() / 100
        return r == 0 ? 0 : r
    }
    public static func changeText(_ r: Double) -> String { (r > 0 ? "+" : "") + String(format: "%.2f%%", r) }
    public static func size(_ n: Int) -> String {
        if n < 0 { return "" }
        if n < 1024 { return "\(n) B" }
        if n < 1_048_576 { return "\(max(1, Int((Double(n) / 1024).rounded()))) KB" }
        return String(format: n < 10_485_760 ? "%.1f MB" : "%.0f MB", Double(n) / 1_048_576)
    }
    /// 时长：7 → 0:07
    public static func clock(_ seconds: Int) -> String { let s = max(0, seconds); return "\(s / 60):" + String(format: "%02d", s % 60) }
}
