import SwiftUI
import AppKit
import ChatCore

/// 链接预览：接在气泡里正文下面的一张卡片（代币、推文、网页）。左边一道主色竖线、浅主色底，时间在卡片下面。
/// 行高是表格先量好的，所以这里每一样东西的高度都只看 PreviewStore.shape 收进去的那些：图没到时占着同样大的位置
struct PreviewCard: View {
    let preview: LinkPreview
    /// 代币的数是什么时候取的
    var at: Date? = nil
    /// 双击推文、网页卡片：整张卡片是个按钮，双击落不到消息列表上，由它转告
    var onDouble: () -> Void = {}
    /// 卡片（也就是有卡片时正文）最宽多少：加上气泡两边的留白正好 340
    static let width: CGFloat = 318
    /// 竖线、左右留白，和里面能用的宽
    static let bar: CGFloat = 3, lead: CGFloat = 9, trail: CGFloat = 10
    static var inner: CGFloat { width - bar - lead - trail }
    /// 卡片下面单独一行时间占多高（普通气泡是 8：那里上面是图或别的内容，这里上面是带底色的卡片，要多让一点）
    static let stampLine: CGFloat = 11
    var body: some View {
        Group {
            switch preview {
            case let .token(i): TokenPreview(info: i, at: at)
            case let .post(i): PostPreview(info: i, onDouble: onDouble)
            case let .page(i): PagePreview(info: i, onDouble: onDouble)
            }
        }
        .padding(EdgeInsets(top: 8, leading: Self.bar + Self.lead, bottom: 9, trailing: Self.trail))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.accentInk.opacity(0.07)).overlay(alignment: .leading) { Theme.accent.frame(width: Self.bar) }
        .clipShape(.rect(cornerRadius: 6))
        .padding(.top, 2)
    }
}

/// 看不见的一小块：这一行在屏幕上时替它去要预览，之后隔一阵再来一次（价格会旧、没取到的要重试），离开屏幕就停。
/// 设置里关着时外面不放它，重新打开时放回来就会再要一次
struct PreviewAsk: View {
    let targets: [PreviewTarget]
    @Environment(AppModel.self) private var app
    private struct Turn: Hashable { var targets: [PreviewTarget], now: PreviewTarget?, wake: Int }
    var body: some View {
        let p = app.previews
        // 轮到下一个候选、应用回到前台：从头来，马上要一次
        Color.clear.task(id: Turn(targets: targets, now: p.current(targets), wake: p.wake)) {
            while !Task.isCancelled { p.look(targets); try? await Task.sleep(for: p.every) }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// 预览里的一张图：位置先占好，到了再填上去（铺满、居中裁）
struct PreviewPicture<Fallback: View>: View {
    let url: String, box: CGSize
    /// 大图取的时候正中有进度环；头像、图标只淡入
    var ring: CGFloat? = nil
    @ViewBuilder let fallback: () -> Fallback
    @Environment(AppModel.self) private var app
    @State private var image: (url: String, picture: NSImage)?
    @State private var fading = false
    var body: some View {
        Color.clear
            .overlay {
                // 手里那张对得上地址就一直画着；缓存被挤掉也不闪回占位
                let img = image.flatMap { $0.url == url ? $0.picture : nil } ?? app.previews.images.cached(url, box)
                ZStack {
                    if img == nil || fading { fallback().transition(.identity) }
                    if let img { if fading { FadeInImage(image: img).aspectRatio(img.size, contentMode: .fill).transition(.identity) } else { Image(nsImage: img).resizable().aspectRatio(contentMode: .fill).transition(.identity) } }
                }
            }
            .overlay { if let ring { QuietRing(state: app.previews.images.state(url, box), side: ring) } }
            .clipped()
            .task(id: url) {
                fading = false
                if image?.url == url { return }
                if let hit = app.previews.images.cached(url, box) { image = (url, hit); return }
                let img = await app.previews.images.load(url, box)
                guard !Task.isCancelled, let img else { return }
                fading = true; image = (url, img)
                try? await Task.sleep(for: .seconds(Motion.Time.row + 0.05)); if !Task.isCancelled { fading = false }
            }
    }
}

// ---- 代币 ----

struct TokenPreview: View {
    let info: TokenInfo
    var at: Date? = nil
    @Environment(AppModel.self) private var app
    /// 买入、卖出按钮的底：上面压白字，深浅色都要够深
    static let buy = RowStyle.dyn(0x1c8a62, 0x23855f), sell = RowStyle.dyn(0xcb4238, 0xb9443b)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            head
            if info.price != nil || info.change24h != nil { priceLine }
            if !info.intro.isEmpty { Text(info.intro).font(.system(size: 12.5)).foregroundStyle(Theme.text2).lineSpacing(1.5).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
            let cells = Self.cells(info)
            if !cells.isEmpty { grid(cells) }
            if Self.hasTrades(info), let b = info.buys24h, let s = info.sells24h { trades(b, s) }
            if let w = Self.warning(info) { banner(w) }
            if let s = Self.fine(info) { calm(s) }
            if let url = info.webURL { buttons(url) }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("代币卡片 \(title)" + (info.price == nil ? "" : "，价格 \(Self.price(info.price))"))
    }
    private var title: String { info.symbol.isEmpty ? (info.name.isEmpty ? "代币" : info.name) : info.symbol }

    private var head: some View {
        HStack(spacing: 10) {
            PreviewPicture(url: info.logo, box: CGSize(width: 40, height: 40)) {
                let c = RowAvatar.colors(info.address)
                Text(RowAvatar.letter(title)).font(.system(size: 16, weight: .medium)).foregroundStyle(c.ink).frame(width: 40, height: 40).background(c.bg)
            }.frame(width: 40, height: 40).clipShape(.circle).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(title).font(.system(size: 16, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1).layoutPriority(1)
                    if !info.name.isEmpty, info.name != title { Text(info.name).font(.system(size: 12.5)).foregroundStyle(Theme.muted).lineLimit(1) }
                }
                HStack(spacing: 6) {
                    if !info.chain.isEmpty { Tag(text: Self.chain(info.chain), tone: Theme.accentInk, fill: Theme.accentSoft).fixedSize() }
                    if !info.address.isEmpty {
                        Button { app.copy(info.address); app.toast("已复制合约地址") } label: {
                            HStack(spacing: 3) { Text(Self.short(info.address)).font(.system(size: 11.5, design: .monospaced)); Image(systemName: "doc.on.doc").font(.system(size: 9.5)) }.foregroundStyle(Theme.muted).contentShape(.rect)
                        }.buttonStyle(.plain).help("点一下复制合约地址：\(info.address)").accessibilityLabel("复制合约地址").fixedSize()
                    }
                    if !info.amm.isEmpty { Text(Self.amm(info.amm)).font(.system(size: 11.5)).foregroundStyle(Theme.muted).lineLimit(1).help("主交易对在 \(Self.amm(info.amm))") }
                }.frame(height: 16)
            }
            Spacer(minLength: 0)
        }
    }
    private var priceLine: some View {
        // 一行放不下时：先把「24 小时」写短，再收紧间距，再把取价时间写短，最后才把价格缩小。「24h」不省：没有它看不出是多久的涨跌
        ViewThatFits(in: .horizontal) { priceParts("24 小时"); priceParts("24h"); priceParts("24h", gap: 4); priceParts("24h", gap: 4, brief: true) }.frame(height: 24)
    }
    private func priceParts(_ day: String, gap: CGFloat = 7, brief: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: gap) {
            if info.price != nil { Text(Self.price(info.price)).font(.system(size: 20, weight: .medium).monospacedDigit()).foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.6).layoutPriority(1) }
            if let raw = info.change24h {
                let ch = PieceFormat.change(String(raw)) ?? 0, c = ch > 0 ? Theme.good : ch < 0 ? Theme.crit : Theme.muted
                Text(Self.change(ch)).font(.system(size: 12.5, weight: .medium).monospacedDigit()).foregroundStyle(c).padding(.horizontal, 5).frame(height: 19).background(c.opacity(0.13), in: .rect(cornerRadius: 5)).fixedSize().help("24 小时涨跌")
                Text(day).font(.system(size: 11.5)).foregroundStyle(Theme.muted).fixedSize()
            }
            Group { if info.price != nil, let at { PriceTime(at: at, brief: brief) } else { Color.clear.frame(width: 0, height: 0) } }.frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
    private func grid(_ cells: [Cell]) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(cells.enumerated()), id: \.offset) { n, c in
                VStack(alignment: .leading, spacing: 2) {
                    Text(c.label).font(.system(size: 11)).foregroundStyle(Theme.muted)
                    Text(c.value).font(.system(size: 13).monospacedDigit()).foregroundStyle(Theme.text)
                }.lineLimit(1).minimumScaleFactor(0.75).frame(maxWidth: .infinity, alignment: .leading).help(c.help)
                .accessibilityElement(children: .ignore).accessibilityLabel("\(c.help) \(c.value)")
            }
        }.frame(height: 32)
    }
    private func trades(_ b: Int, _ s: Int) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 4) {
                Text("买入 \(b.formatted()) 笔").foregroundStyle(Theme.good); Spacer(minLength: 4); Text("24 小时").foregroundStyle(Theme.muted); Spacer(minLength: 4); Text("卖出 \(s.formatted()) 笔").foregroundStyle(Theme.crit)
            }.font(.system(size: 11).monospacedDigit()).lineLimit(1)
            GeometryReader { g in
                let w = max(0, g.size.width - 2) * CGFloat(b) / CGFloat(max(1, b + s))
                HStack(spacing: 2) { Capsule().fill(Theme.good).frame(width: w); Capsule().fill(Theme.crit) }
            }.frame(height: 4)
        }.help("最近 24 小时的买入、卖出笔数").accessibilityElement(children: .ignore).accessibilityLabel("24 小时买入 \(b) 笔，卖出 \(s) 笔")
    }
    private func banner(_ w: Warning) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: w.severe ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill").font(.system(size: 12))
            Text(w.text).font(.system(size: 12.5, weight: .medium)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }.foregroundStyle(w.severe ? Theme.crit : Theme.warn).padding(.horizontal, 9).padding(.vertical, 6)
        .background(w.severe ? Theme.crit.opacity(0.14) : Theme.warn.opacity(0.15), in: .rect(cornerRadius: 6))
    }
    private func calm(_ s: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.shield").font(.system(size: 12)).foregroundStyle(Theme.good)
            Text(s).font(.system(size: 12)).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }.help(Self.fineHelp(info))
    }
    private func buttons(_ url: URL) -> some View {
        HStack(spacing: 6) {
            // 查出来是貔貅、模拟卖出多半失败：买入不做成醒目的绿色按钮
            let bad = Self.stuck(info)
            action("买入", ink: bad ? Theme.muted : .white, fill: bad ? Theme.muted.opacity(0.16) : Self.buy, help: (bad ? "买进后可能卖不掉。会" : "") + "用浏览器打开 Ave 网页版的交易页", url)
            action("卖出", ink: .white, fill: Self.sell, help: "用浏览器打开 Ave 网页版的交易页，在页面里自己切到「卖出」", url)
            Button { app.openExternal(url) } label: {
                AveLogo(size: 13).foregroundStyle(Theme.accentInk).frame(width: 40, height: 30).background(Theme.accentSoft, in: .rect(cornerRadius: 7)).contentShape(.rect)
            }.buttonStyle(.plain).help("在 Ave 网页打开").accessibilityLabel("在 Ave 网页打开")
        }.padding(.top, 1)
    }
    private func action(_ t: String, ink: Color, fill: Color, help: String, _ url: URL) -> some View {
        Button { app.openExternal(url) } label: { Text(t).font(.system(size: 13, weight: .medium)).foregroundStyle(ink).frame(maxWidth: .infinity).frame(height: 30).background(fill, in: .rect(cornerRadius: 7)).contentShape(.rect) }
            .buttonStyle(.plain).help(help).accessibilityLabel("\(t) \(title)")
    }

    // ---- 写成什么字 ----
    struct Cell: Equatable { var label: String, value: String, help: String }
    struct Warning: Equatable { var text: String; var severe: Bool }
    /// 取不到的整格不出现。市值、持币人是 0 说明没算出来，也不写；池子和成交是 0 就是真的 0
    static func cells(_ i: TokenInfo) -> [Cell] {
        var out: [Cell] = []
        if let v = i.marketCap, v > 0 { out.append(i.capIsFDV ? Cell(label: "FDV", value: money(v), help: "完全稀释估值：按全部代币都流通来算，通常比市值大。这个币的流通市值没取到") : Cell(label: "市值", value: money(v), help: "市值")) }
        if let v = i.liquidity, v >= 0 { out.append(Cell(label: "流动性", value: money(v), help: "流动性池：主交易对里两边加起来的价值")) }
        if let v = i.volume24h, v >= 0 { out.append(Cell(label: "24h 成交", value: money(v), help: "24 小时成交额")) }
        if let v = i.holders, v > 0 { out.append(Cell(label: "持币人", value: v.formatted(), help: "持币人数")) }
        return out
    }
    static func hasTrades(_ i: TokenInfo) -> Bool { (i.buys24h ?? 0) + (i.sells24h ?? 0) > 0 && i.buys24h != nil && i.sells24h != nil }
    static func stuck(_ i: TokenInfo) -> Bool { i.honeypot || i.sellTest?.stuck == true }
    /// 查过、没发现问题时的那一行。没查到就什么都不写：接口对大多数币都说「不知道」，每张都提醒等于没提醒
    static func fine(_ i: TokenInfo) -> String? {
        guard warning(i) == nil, i.riskKnown || i.sellTest?.fine == true else { return nil }
        let tax = i.buyTax == 0 && i.sellTax == 0 ? ["买卖都不收税"] : [i.buyTax.map { "买入税 \(pct($0))" }, i.sellTax.map { "卖出税 \(pct($0))" }].compactMap { $0 }
        return ([i.sellTest?.fine == true ? "模拟卖出正常" : "没查出貔貅"] + tax).joined(separator: " · ")
    }
    static func fineHelp(_ i: TokenInfo) -> String {
        (i.sellTest.map { $0.fine ? "Ave 用 \(($0.ok + $0.bad).formatted()) 个持币人的地址模拟卖出，\($0.ok.formatted()) 个能卖掉。" : "" } ?? "") + "只说明现在卖得掉，不代表没有别的风险"
    }
    private static func pct(_ v: Double) -> String { let r = (v * 10).rounded() / 10; return r == r.rounded() ? "\(Int(r))%" : "\(r)%" }
    static let highTax = 10.0
    static func warning(_ i: TokenInfo) -> Warning? {
        let tax = [i.buyTax.map { "买入税 \(pct($0))" }, i.sellTax.map { "卖出税 \(pct($0))" }].compactMap { $0 }.joined(separator: "，")
        let high = max(i.buyTax ?? 0, i.sellTax ?? 0) >= highTax
        if i.honeypot { return Warning(text: "貔貅：买进后卖不掉" + ((i.sellTax ?? 0) >= highTax ? "，卖出税 \(pct(i.sellTax ?? 0))" : ""), severe: true) }
        if let t = i.sellTest, t.stuck { return Warning(text: "可能卖不掉：模拟 \(t.ok + t.bad) 人卖出，\(t.bad) 人失败", severe: true) }
        return high ? Warning(text: "税很高：\(tax)", severe: false) : nil
    }
    /// 美元大数：$1.63B、$23.9M、$88.4K、$532。三位有效数字，进位到下一档就升一档
    static func money(_ v: Double) -> String {
        guard v.isFinite else { return "" }
        let steps: [(Double, String)] = [(1, ""), (1e3, "K"), (1e6, "M"), (1e9, "B"), (1e12, "T")]
        func round(_ x: Double) -> Double { Double(String(format: "%.\(x >= 100 ? 0 : x >= 10 ? 1 : 2)f", x)) ?? x }
        let a = abs(v)
        var i = steps.count - 1
        while i > 0, a < steps[i].0 { i -= 1 }
        var x = round(a / steps[i].0)
        if i < steps.count - 1, x >= 1000 { i += 1; x = round(a / steps[i].0) }
        var s = String(format: "%.2f", x)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return (v < 0 && x > 0 ? "-$" : "$") + s + steps[i].1
    }
    /// 价格。小数点后连着四个以上的 0，写成 $0.0₅39396：下标是几个 0
    static func price(_ v: Double?) -> String {
        guard let n = v, n.isFinite else { return "" }
        // 先按五位有效数字取整再数 0：0.0000999999 会进位成 0.0001
        let parts = String(format: "%.4e", abs(n)).components(separatedBy: "e")
        guard n != 0, parts.count == 2, let e = Int(parts[1]), e <= -5 else { return PieceFormat.price(n) }
        var digits = parts[0].replacingOccurrences(of: ".", with: "")
        while digits.hasSuffix("0") { digits.removeLast() }
        let sub = String(String(-e - 1).unicodeScalars.map { Character(Unicode.Scalar(0x2080 + $0.value - 48)!) })
        return (n < 0 ? "-" : "") + "$0.0\(sub)\(digits)"
    }
    /// 涨跌：上千的不写小数
    static func change(_ r: Double) -> String { abs(r) >= 1000 ? (r > 0 ? "+" : "") + Int(r.rounded()).formatted() + "%" : PieceFormat.changeText(r) }
    static func short(_ a: String) -> String { a.count > 13 ? "\(a.prefix(6))…\(a.suffix(4))" : a }
    private static let chains = ["bsc": "BSC", "eth": "Ethereum", "ethereum": "Ethereum", "solana": "Solana", "sol": "Solana", "base": "Base", "arbitrum": "Arbitrum", "polygon": "Polygon", "optimism": "Optimism", "avalanche": "Avalanche", "tron": "TRON", "ton": "TON", "sui": "Sui", "xlayer": "X Layer", "monad": "Monad", "blast": "Blast"]
    static func chain(_ id: String) -> String { chains[id.lowercased()] ?? id.uppercased() }
    private static let amms = ["pancakeswap": "PancakeSwap", "cakev2": "PancakeSwap V2", "cakev3": "PancakeSwap V3", "pancakeswapv2": "PancakeSwap V2", "pancakeswapv3": "PancakeSwap V3", "uniswapv2": "Uniswap V2", "uniswapv3": "Uniswap V3", "uniswapv4": "Uniswap V4", "pump": "Pump.fun", "pumpfun": "Pump.fun", "pumpswap": "PumpSwap", "raydium": "Raydium", "meteora": "Meteora", "orca": "Orca", "aerodrome": "Aerodrome", "fourmeme": "Four.meme"]
    /// 交易所：认得的写它自己的写法，不认得的原样写
    static func amm(_ id: String) -> String { amms[id.lowercased().filter { $0.isLetter || $0.isNumber }] ?? id }
}

/// 价格是几点的。隔太久没刷新成功就变成提醒色的「旧价」：到点自己变，不等下一次刷新
private struct PriceTime: View {
    let at: Date
    /// 地方不够：只写时间，「的价格」三个字在悬停提示里
    var brief = false
    @Environment(AppModel.self) private var app
    var body: some View {
        TimelineView(.explicit([at, at + PreviewStore.oldAfter])) { t in
            let l = TokenPreview.stamp(at, now: max(t.date, app.previews.now()))
            Text(brief ? String(l.text.prefix { $0 != " " }) : l.text).font(.system(size: 11, weight: l.old ? .medium : .regular).monospacedDigit()).foregroundStyle(l.old ? Theme.warn : Theme.muted).lineLimit(1)
                .help("\(l.old ? "超过 5 分钟没有刷新到新的价格了" : "价格会自动刷新")。取数时刻：\(RowTime.full(at.timeIntervalSince1970)) \(RowTime.zone)")
        }.fixedSize()
    }
}

extension TokenPreview {
    /// 「17:05 的价格」「17:05 的旧价」；不是今天取的写日子（只写几点会让人以为是今天）
    static func stamp(_ at: Date, now: Date) -> (text: String, old: Bool) {
        let old = now.timeIntervalSince(at) >= PreviewStore.oldAfter, p = RowTime.full(at.timeIntervalSince1970).split(separator: " ").map(String.init)
        return ("\((Calendar.current.isDate(at, inSameDayAs: now) ? p.last : p.first) ?? "") 的\(old ? "旧价" : "价格")", old)
    }
}

// ---- 推文 ----

struct PostPreview: View {
    let info: PostInfo
    var onDouble: () -> Void = {}
    @Environment(AppModel.self) private var app
    static let gap: CGFloat = 3
    var body: some View {
        Button { app.openCard(info.url, onDouble) } label: {
            VStack(alignment: .leading, spacing: 7) {
                head
                if !info.text.isEmpty { Text(info.text).font(.system(size: 13.5)).foregroundStyle(Theme.text).lineSpacing(2).lineLimit(8).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true) }
                if let q = info.quoted { quoted(q) }
                if !info.images.isEmpty { pictures }
                if Self.hasFoot(info) { foot }
            }.contentShape(.rect)
        }.buttonStyle(.plain).help("在浏览器里打开原推").accessibilityLabel("推文，\(info.name)：\(info.text)")
    }
    private var head: some View {
        HStack(spacing: 8) {
            PreviewPicture(url: info.avatar, box: CGSize(width: 32, height: 32)) {
                let c = RowAvatar.colors(info.handle)
                Text(RowAvatar.letter(info.name.isEmpty ? info.handle : info.name)).font(.system(size: 13, weight: .medium)).foregroundStyle(c.ink).frame(width: 32, height: 32).background(c.bg)
            }.frame(width: 32, height: 32).clipShape(.circle)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(info.name.isEmpty ? info.handle : info.name).font(.system(size: 13.5, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
                    if info.verified { VerifiedMark(size: 13).help("X 认证账号") }
                }
                Text("@\(info.handle)").font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 6)
            XMark().fill(Theme.text, style: FillStyle(eoFill: true)).frame(width: 14, height: 14).frame(maxHeight: .infinity, alignment: .top).padding(.top, 2).accessibilityLabel("X")
        }.frame(height: 34)
    }
    private func quoted(_ q: PostInfo.Quoted) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) { Text(q.name).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text).layoutPriority(1); Text("@\(q.handle)").font(.system(size: 11.5)).foregroundStyle(Theme.muted) }.lineLimit(1)
            if !q.text.isEmpty { Text(q.text).font(.system(size: 12.5)).foregroundStyle(Theme.text2).lineSpacing(1.5).lineLimit(3).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true) }
        }.padding(.horizontal, 9).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.muted.opacity(0.32), lineWidth: 1))
    }
    /// 一张：按宽高占位；两张并排；三张左边一张大的；四张两行
    private var pictures: some View {
        let s = Array(info.images.prefix(4)), g = Self.gap, h = Self.pictureHeight(s), w = PreviewCard.inner, half = (w - g) / 2, low = (h - g) / 2
        return Group {
            switch s.count {
            case 1: picture(s[0], w, h)
            case 2: HStack(spacing: g) { picture(s[0], half, h); picture(s[1], half, h) }
            case 3: HStack(spacing: g) { picture(s[0], half, h); VStack(spacing: g) { picture(s[1], half, low); picture(s[2], half, low) } }
            default: VStack(spacing: g) { HStack(spacing: g) { picture(s[0], half, low); picture(s[1], half, low) }; HStack(spacing: g) { picture(s[2], half, low); picture(s[3], half, low) } }
            }
        }
        .frame(height: h).clipShape(.rect(cornerRadius: 8))
        .overlay { if info.video != nil { PlayMark() } }
        .overlay(alignment: .bottomLeading) { if let v = info.video, v > 0 { Text(PieceFormat.clock(v)).font(.system(size: 11).monospacedDigit()).foregroundStyle(.white).padding(.horizontal, 6).frame(height: 18).background(RowStyle.onMedia, in: .capsule).padding(7) } }
    }
    private func picture(_ i: PreviewImage, _ w: CGFloat, _ h: CGFloat) -> some View {
        PreviewPicture(url: i.url, box: CGSize(width: w, height: h), ring: w > 200 ? LoadRing.big : LoadRing.small) { ZStack { Theme.muted.opacity(0.14); Image(systemName: "photo").font(.system(size: 18, weight: .light)).foregroundStyle(Theme.faint) } }.frame(maxWidth: .infinity).frame(height: h)
    }
    static func pictureHeight(_ s: [PreviewImage]) -> CGFloat {
        switch s.count {
        case 0: return 0
        case 1: return PagePreview.pictureHeight(s[0])
        case 2: return 150
        default: return 200
        }
    }
    static func hasFoot(_ i: PostInfo) -> Bool { i.at > 0 || [i.replies, i.reposts, i.likes, i.views].contains { $0 != nil } }
    private var foot: some View {
        // 数字都很长、一行放不下时先把日期写短，再去掉日期、浏览数：不能把卡片撑宽
        ViewThatFits(in: .horizontal) { footLine(views: true, date: Self.date(info.at)); footLine(views: true, date: Self.day(info.at)); footLine(views: true, date: ""); footLine(views: false, date: "") }
            .font(.system(size: 11.5).monospacedDigit()).foregroundStyle(Theme.muted).frame(height: 15)
    }
    private func footLine(views: Bool, date: String) -> some View {
        HStack(spacing: 8) {
            count("bubble.left", info.replies, "回复"); count("arrow.2.squarepath", info.reposts, "转发"); count("heart", info.likes, "喜欢"); if views { count("eye", info.views, "浏览") }
            Spacer(minLength: 0)
            if !date.isEmpty { Text(date).lineLimit(1).fixedSize().help("\(Self.date(info.at)) \(RowTime.zone)") }
        }
    }
    @ViewBuilder private func count(_ icon: String, _ n: Int?, _ name: String) -> some View {
        if let n { HStack(spacing: 3) { Image(systemName: icon).font(.system(size: 10.5)); Text(PieceFormat.big(Double(n)).replacingOccurrences(of: " ", with: "")) }.fixedSize().accessibilityLabel("\(name) \(n)") }
    }
    /// 今年的写到分钟，往年的写年月日（按这台电脑的时区）
    static func date(_ at: Int, now: Date = Date()) -> String {
        guard at > 0 else { return "" }
        let d = Date(timeIntervalSince1970: TimeInterval(at)), p = Calendar.current.dateComponents([.year, .month, .day], from: d)
        return p.year == Calendar.current.component(.year, from: now) ? RowTime.full(Double(at)) : "\(p.year ?? 0)/\(p.month ?? 0)/\(p.day ?? 0)"
    }
    /// 只要日子，不要几点
    static func day(_ at: Int) -> String { String(date(at).prefix { $0 != " " }) }
}

/// 图上的播放标记
private struct PlayMark: View {
    var body: some View { Image(systemName: "play.fill").font(.system(size: 18)).foregroundStyle(.white).offset(x: 1.5).frame(width: 44, height: 44).background(.black.opacity(0.48), in: .circle).accessibilityHidden(true) }
}

/// X 的标志（24×24 的矢量图，外圈里抠掉一条，要用奇偶填充）
struct XMark: Shape {
    func path(in r: CGRect) -> Path {
        let k = min(r.width, r.height) / 24
        var p = Path()
        p.addLines([(18.244, 2.25), (21.552, 2.25), (14.325, 10.51), (22.827, 21.75), (16.17, 21.75), (10.956, 14.933), (4.99, 21.75), (1.68, 21.75), (9.41, 12.915), (1.254, 2.25), (8.08, 2.25), (12.793, 8.481)].map { CGPoint(x: $0.0, y: $0.1) }); p.closeSubpath()
        p.addLines([(17.083, 19.77), (18.916, 19.77), (7.084, 4.126), (5.117, 4.126)].map { CGPoint(x: $0.0, y: $0.1) }); p.closeSubpath()
        return p.applying(CGAffineTransform(scaleX: k, y: k).concatenating(CGAffineTransform(translationX: r.minX, y: r.minY)))
    }
}
/// X 的认证标记：一圈花边的蓝底加白勾
struct VerifiedMark: View {
    var size: CGFloat = 13
    private struct Badge: Shape {
        func path(in r: CGRect) -> Path {
            let R = min(r.width, r.height) / 2, n = 96
            var p = Path()
            p.addLines((0..<n).map { i in let a = Double(i) / Double(n) * 2 * .pi, k = R * (0.93 + 0.07 * cos(a * 8)); return CGPoint(x: r.midX + k * cos(a), y: r.midY + k * sin(a)) }); p.closeSubpath(); return p
        }
    }
    private struct Check: Shape { func path(in r: CGRect) -> Path { var p = Path(); p.addLines([(0.30, 0.52), (0.44, 0.66), (0.71, 0.36)].map { CGPoint(x: r.minX + r.width * $0.0, y: r.minY + r.height * $0.1) }); return p } }
    var body: some View {
        Badge().fill(RowStyle.dyn(0x1d9bf0, 0x1d9bf0)).overlay { Check().stroke(.white, style: StrokeStyle(lineWidth: size * 0.12, lineCap: .round, lineJoin: .round)) }.frame(width: size, height: size).accessibilityLabel("已认证")
    }
}

// ---- 网页、X 账号主页 ----

struct PagePreview: View {
    let info: PageInfo
    var onDouble: () -> Void = {}
    @Environment(AppModel.self) private var app
    /// 小方图多大；大图最高多高
    static let thumb: CGFloat = 58, tallest: CGFloat = 260
    var body: some View {
        Button { app.openCard(info.url, onDouble) } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        if !info.site.isEmpty { Text(info.site).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.accentInk).lineLimit(1) }
                        if !info.title.isEmpty { Text(info.title).font(.system(size: 13.5, weight: .medium)).foregroundStyle(Theme.text).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
                        if !info.detail.isEmpty { Text(info.detail).font(.system(size: 12.5)).foregroundStyle(Theme.text2).lineSpacing(1.5).lineLimit(3).fixedSize(horizontal: false, vertical: true) }
                    }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                    if let i = info.image, !info.large { PreviewPicture(url: i.url, box: CGSize(width: Self.thumb, height: Self.thumb)) { blank }.frame(width: Self.thumb, height: Self.thumb).clipShape(.rect(cornerRadius: 7)).padding(.top, 2) }
                }
                if let i = info.image, info.large {
                    let h = Self.pictureHeight(i)
                    PreviewPicture(url: i.url, box: CGSize(width: PreviewCard.inner, height: h), ring: info.video ? nil : LoadRing.big) { blank }.frame(maxWidth: .infinity).frame(height: h).clipShape(.rect(cornerRadius: 8)).overlay { if info.video { PlayMark() } }
                }
            }.contentShape(.rect)
        }.buttonStyle(.plain).help("在浏览器里打开 \(info.url.absoluteString)").accessibilityLabel("网页，" + [info.site, info.title].filter { !$0.isEmpty }.joined(separator: "，"))
    }
    private var blank: some View { ZStack { Theme.muted.opacity(0.14); Image(systemName: "photo").font(.system(size: 16, weight: .light)).foregroundStyle(Theme.faint) } }
    /// 按给的宽高占位，铺满卡片的宽、最高 260；没给宽高按 16:9。图到了不再改
    static func pictureHeight(_ i: PreviewImage) -> CGFloat {
        guard i.width > 0, i.height > 0 else { return (PreviewCard.inner * 9 / 16).rounded() }
        return min(tallest, max(60, (PreviewCard.inner * i.height / i.width).rounded()))
    }
}
