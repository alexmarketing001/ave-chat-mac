import Foundation

/// 一条消息下面要预览什么：正文里的第一个合约地址，没有就看第一个链接
public enum PreviewTarget: Hashable, Sendable {
    /// chain 为 nil：只有一串地址，不知道是哪条链（EVM 地址在几条链上可能都有）
    case token(address: String, chain: String?)
    /// 推文
    case post(id: String, url: URL)
    /// X 账号主页
    case profile(handle: String, url: URL)
    case page(URL)
}

/// 代币卡片。数都是原始值（美元），怎么写成字由界面决定；取不到的是 nil / 空，界面就不写，不拿 0 充数
public struct TokenInfo: Equatable, Sendable {
    public var address = "", chain = "", name = "", symbol = "", logo = "", intro = ""
    public var price: Double?, change24h: Double?
    public var marketCap: Double?, volume24h: Double?
    /// 主交易对池子里两边加起来值多少美元（用储备量算的；接口给的 tvl 会出现离谱的数，算不出来时才用）
    public var liquidity: Double?
    /// 主交易对在哪家交易所：uniswapv2、pump……
    public var amm = ""
    public var holders: Int?
    public var buys24h: Int?, sells24h: Int?, buyVolume24h: Double?, sellVolume24h: Double?
    /// 秒
    public var createdAt: Int?
    /// 明确查出来是貔貅（买了卖不掉）
    public var honeypot = false
    /// 是不是貔貅，接口明确答了没有。实际上它几乎都答「不知道」，所以还要看 sellTest
    public var riskKnown = false
    /// 接口拿真实持币人的地址模拟卖出的结果：几个卖成了、几个没卖成。只有一部分链上的币有
    public struct SellTest: Equatable, Sendable {
        public var ok: Int, bad: Int
        public init(ok: Int, bad: Int) { self.ok = ok; self.bad = bad }
        /// 人太少说明不了问题：说「卖得掉」要 20 个人以上、九成卖成；说「卖不掉」要 5 个人以上、过半没卖成
        public var fine: Bool { ok + bad >= 20 && ok >= bad * 9 }
        public var stuck: Bool { ok + bad >= 5 && bad > ok }
    }
    public var sellTest: SellTest?
    /// marketCap 其实是完全稀释估值（没有流通市值时拿它顶上）：界面要写明是 FDV
    public var capIsFDV = false
    /// 这一次详情（流动性、买卖笔数）、合约（貔貅、税）没取到：刷新时用 keeping 沿用上一次的
    public var detailMissing = false, contractMissing = false
    /// 买卖税，百分数
    public var buyTax: Double?, sellTax: Double?
    public var website = "", twitter = "", telegram = ""
    public init() {}
    /// 刷新时有一路没取到：那一路的数沿用上一次的，不拿空值盖掉（尤其是貔貅提醒）
    public func keeping(_ old: TokenInfo) -> TokenInfo {
        guard old.address == address, old.chain == chain else { return self }
        var n = self
        if contractMissing, !old.contractMissing { n.honeypot = old.honeypot; n.riskKnown = old.riskKnown; n.sellTest = old.sellTest; n.buyTax = old.buyTax; n.sellTax = old.sellTax; n.contractMissing = false }
        if detailMissing, !old.detailMissing { n.liquidity = old.liquidity; n.amm = old.amm; n.buys24h = old.buys24h; n.sells24h = old.sells24h; n.buyVolume24h = old.buyVolume24h; n.sellVolume24h = old.sellVolume24h; if n.intro.isEmpty { n.intro = old.intro }; n.detailMissing = false }
        return n
    }
    /// Ave 网页版的代币页（买入、卖出都在这一页；网页没有直接停在「卖出」的参数）
    public var webURL: URL? {
        guard !address.isEmpty, !chain.isEmpty, address.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }), chain.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }) else { return nil }
        return URL(string: "https://ave.ai/token/\(address)-\(chain)")
    }
}

public struct PreviewImage: Equatable, Sendable {
    public var url: String, width: Double, height: Double
    public init(url: String, width: Double = 0, height: Double = 0) { self.url = url; self.width = width; self.height = height }
}

/// 推文
public struct PostInfo: Equatable, Sendable {
    public struct Quoted: Equatable, Sendable { public var name: String, handle: String, text: String; public init(name: String, handle: String, text: String) { self.name = name; self.handle = handle; self.text = text } }
    public var url: URL
    public var name = "", handle = "", avatar = "", text = ""
    public var verified = false
    /// 秒；0 = 没给
    public var at = 0
    /// 最多 4 张。视频放封面
    public var images: [PreviewImage] = []
    /// 视频有多长（秒）；nil = 不是视频，0 = 是视频但没给时长
    public var video: Int?
    public var replies: Int?, reposts: Int?, likes: Int?, views: Int?
    public var quoted: Quoted?
    public init(url: URL) { self.url = url }
}

/// 普通网页、X 账号主页
public struct PageInfo: Equatable, Sendable {
    public var url: URL
    public var site = "", title = "", detail = ""
    public var image: PreviewImage?
    /// 大图放在文字下面；否则小方图放在右边
    public var large = false
    /// 是个视频页（YouTube 这类）：图上画一个播放标记
    public var video = false
    public init(url: URL) { self.url = url }
}

public enum LinkPreview: Equatable, Sendable { case token(TokenInfo), post(PostInfo), page(PageInfo) }

public enum PreviewResult: Equatable, Sendable {
    case found(LinkPreview)
    /// 确定没有可看的（不是代币的钱包地址、网页没给信息）：这次打开期间不再问
    case nothing
    /// 没取到（断网、超时、对方忙）：过一阵可以再试
    case failed
}

/// 预览从哪来。正式：直接去取（见 LivePreviews）；演示数据：编好的（见 DemoPreviews）
public protocol PreviewSource: Sendable {
    func preview(_ t: PreviewTarget) async -> PreviewResult
    /// 预览里的图。只回图片内容；取不到、太大、不是图片回 nil
    func image(_ url: String) async -> Data?
    /// progress：走了多少（0…1），不在主线程上；对方没报大小就不回
    func image(_ url: String, progress: @escaping @Sendable (Double) -> Void) async -> Data?
}
public extension PreviewSource {
    func image(_ url: String, progress: @escaping @Sendable (Double) -> Void) async -> Data? { await image(url) }
}
