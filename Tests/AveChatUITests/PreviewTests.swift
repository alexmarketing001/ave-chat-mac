import AppKit
import SwiftUI
import Testing
@testable import ChatCore
@testable import AveChatUI

private let evm = "0x00000000000000000000000000000000000000d3", sol = "7EcDhSYGxXyscszYEp35KHN8vvw3svAuLKTzXwCFLtV"
private func message(_ seq: Int, _ body: String, sender: String = "demo-2001", quote: String = "") -> ChatMessage {
    ChatMessage(try! JSONValue(data: Data(#"{"msg_seq":\#(seq),"sender_user_id":"\#(sender)","sender_nickname":"示例用户","sent_at":5,"body":[\#(body)]\#(quote)}"#.utf8)))
}
private func text(_ s: String) -> String { #"{"MsgType":"TIMTextElem","MsgContent":{"Text":"\#(s)"}}"# }
private func says(_ s: String, seq: Int = 7, sender: String = "demo-2001") -> ChatMessage { message(seq, text(s), sender: sender) }
private func info(_ f: (inout TokenInfo) -> Void = { _ in }) -> TokenInfo { var i = TokenInfo(); i.address = evm; i.chain = "bsc"; i.symbol = "DEMO"; i.price = 0.5; f(&i); return i }

/// 假的来源：记下问了几次，每次回什么由测试定
private final class FakeSource: PreviewSource, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [PreviewTarget] = []
    private var reply: @Sendable (PreviewTarget, Int) -> PreviewResult
    var delay = 0
    var picture: Data?
    init(_ r: @escaping @Sendable (PreviewTarget, Int) -> PreviewResult) { reply = r }
    var asked: [PreviewTarget] { lock.withLock { log } }
    func preview(_ t: PreviewTarget) async -> PreviewResult {
        let n = lock.withLock { log.append(t); return log.filter { $0 == t }.count }
        if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
        return reply(t, n)
    }
    func image(_ url: String) async -> Data? { picture }
}
@MainActor private func until(_ ok: () -> Bool) async { for _ in 0..<500 where !ok() { try? await Task.sleep(for: .milliseconds(10)) } }

@MainActor @Suite struct 挑预览什么 {
    @Test func 先看合约地址再看第一个链接() {
        #expect(PreviewPick.target(says("合约 \(evm) 对吧")) == .token(address: evm, chain: nil))
        #expect(PreviewPick.target(says(sol)) == .token(address: sol, chain: nil), "Solana 地址分大小写，原样留着")
        #expect(PreviewPick.target(text: evm.replacingOccurrences(of: "d3", with: "D3")) == .token(address: evm, chain: nil), "EVM 地址大小写算同一个")
        #expect(PreviewPick.target(says("先看 https://example.com/a 再看 \(evm)")) == .token(address: evm, chain: nil), "有地址时链接不管排在前面还是后面都让给地址")
        #expect(PreviewPick.target(says("https://example.com/a 和 https://example.com/b")) == .page(URL(string: "https://example.com/a")!))
        #expect(PreviewPick.target(says("看 https://x.com/demo/status/123")) == .post(id: "123", url: URL(string: "https://x.com/demo/status/123")!))
    }
    @Test func 几个候选的顺序() {
        func all(_ s: String) -> [PreviewTarget] { PreviewPick.targets(says(s)) }
        let web = PreviewTarget.page(URL(string: "https://example.com/a")!), big = evm.replacingOccurrences(of: "d3", with: "D3"), other = "0x" + String(repeating: "0", count: 38) + "e4"
        #expect(all("https://example.com/a 买 \(evm) https://pump.fun/coin/\(sol)") == [.token(address: sol, chain: "solana"), .token(address: evm, chain: nil), web], "写明是代币的链接最前，普通链接最后")
        #expect(all("\(big) https://ave.ai/token/\(evm)-bsc") == [.token(address: evm, chain: "bsc")], "同一个地址，带上链接里写明的那条链；大小写不分")
        #expect(all("\(evm) https://gmgn.ai/base/token/\(big)") == [.token(address: evm, chain: "base")])
        #expect(all("\(sol) \(sol) \(evm) \(big)") == [.token(address: sol, chain: nil), .token(address: evm, chain: nil)], "重复的只算一个")
        #expect(all("\(evm) \(other) \(sol) https://example.com/a").count == 3, "最多三个")
        #expect(all("https://example.com/a https://x.com/demo/status/123") == [web], "普通链接只要第一个")
        #expect(all("今天行情怎么样").isEmpty)
        #expect(PreviewPick.targets(text: "\(evm) https://example.com/a") == all("\(evm) https://example.com/a"), "发出去的和回来的一样")
        var m = says("x"); m.pieces = [.text("https://example.com/a \(evm)"), .text("https://ave.ai/token/\(evm)-eth")]
        #expect(PreviewPick.targets(m) == [.token(address: evm, chain: "eth"), web], "分在几段字里也一样")
    }
    @Test func 交易哈希不是合约() {
        let hash = "0x" + String(repeating: "ab", count: 32)
        #expect(PreviewPick.target(says("交易 \(hash)")) == nil)
        #expect(PreviewPick.target(says("交易 \(hash) 买的是 \(evm)")) == .token(address: evm, chain: nil))
    }
    @Test func 普通的字和自带卡片的没有() {
        #expect(PreviewPick.target(says("今天行情怎么样")) == nil && PreviewPick.target(says("@小周 看一下")) == nil)
        #expect(PreviewPick.target(says("a@www.example.com")) == nil)
        let packet = Piece.redPacket(RedPacketCard()), card = Piece.token(TokenCard()), link = Piece.text("https://example.com/a")
        for p in [packet, card, .dapp(DappCard()), .template(TemplateCard())] { var m = says("x"); m.pieces = [link, p]; #expect(PreviewPick.target(m) == nil) }
        var m = says("x"); m.pieces = [.image(thumb: "", full: "", width: 1, height: 1), .text("看图 \(evm)")]
        #expect(PreviewPick.target(m) == .token(address: evm, chain: nil), "带图的文字照样有")
        m.pieces = [link, .text(evm)]; #expect(PreviewPick.target(m) == .token(address: evm, chain: nil), "几段字里也是地址优先")
    }
}

@MainActor @Suite struct 预览的结果 {
    private func store(_ s: PreviewSource) -> PreviewStore { let p = PreviewStore(source: s, settings: AppSettings(nil)); p.hold = 20; return p }
    private let coin = PreviewTarget.token(address: evm, chain: nil), page = PreviewTarget.page(URL(string: "https://example.com/a")!)

    @Test func 同一个同时只取一次_取到以后才公布() async {
        let s = FakeSource { _, _ in .found(.token(info())) }; s.delay = 30
        let p = store(s)
        for _ in 0..<5 { p.want(coin) }
        #expect(p.found(coin) == nil && p.layout(coin) == 0 && !p.any)
        await until { p.found(coin) != nil }
        #expect(s.asked.count == 1 && p.found(coin) == .token(info()) && p.layout(coin) != 0 && p.any)
        p.want(coin); try? await Task.sleep(for: .milliseconds(40)); #expect(s.asked.count == 1, "没旧就不再取")
        #expect(p.layout(nil) == 0)
    }
    @Test func 没取到的隔一分钟再试_确定没有的不再问() async {
        let failing = FakeSource { _, n in n == 1 ? .failed : .found(.token(info())) }, p = store(failing)
        var t = Date(); p.now = { t }
        p.want(coin); await until { p.count == 1 }
        p.want(coin); try? await Task.sleep(for: .milliseconds(40)); #expect(failing.asked.count == 1, "刚失败：先歇着")
        t += 61; p.want(coin); await until { p.found(coin) != nil }; #expect(failing.asked.count == 2 && p.found(coin) != nil)
        let none = FakeSource { _, _ in .nothing }, q = store(none); q.now = { t }
        q.want(page); await until { q.count == 1 }
        t += 9999; q.want(page); try? await Task.sleep(for: .milliseconds(40)); #expect(none.asked.count == 1 && q.found(page) == nil && !q.any)
    }
    @Test func 代币两分钟后刷新_刷新失败旧的还在_网页不刷新() async {
        let s = FakeSource { t, n in
            guard case .token = t else { return .found(.page(PageInfo(url: URL(string: "https://example.com/a")!))) }
            return n == 1 ? .found(.token(info())) : n == 2 ? .failed : .found(.token(info { $0.price = 0.6 }))
        }
        let p = store(s); var t = Date(); p.now = { t }
        p.want(coin); p.want(page); await until { p.count == 2 }
        let shape = p.layout(coin)
        t += 121; p.want(coin); p.want(page); await until { s.asked.count == 3 }; await until { p.idle }
        #expect(s.asked.count == 3 && p.found(coin) == .token(info()), "没刷到：旧的照样显示；网页不重取")
        // 主线程忙时上一次「没取到」可能这时才记下，得从那时起再过一分钟：没刷到就再等一分钟，不能只等一次
        await until { if p.found(coin) == .token(info()) { t += 61; p.want(coin) }; return p.found(coin) != .token(info()) }
        #expect(p.found(coin) == .token(info { $0.price = 0.6 }) && p.layout(coin) == shape, "价格变了，版面没变")
    }
    @Test func 价格变了不惊动消息列表_版面变了才惊动() async {
        let s = FakeSource { _, n in .found(.token(info { $0.price = Double(n); if n >= 3 { $0.intro = "多了一段简介" } })) }
        let p = store(s); var t = Date(); p.now = { t }
        p.want(coin); await until { p.any }
        final class Flag: @unchecked Sendable { var hit = false }
        func watch() -> Flag { let f = Flag(); withObservationTracking { _ = p.any; _ = p.layout(coin) } onChange: { f.hit = true }; return f }
        let a = watch(); t += 121; p.want(coin); await until { p.found(coin) == .token(info { $0.price = 2 }) }
        #expect(p.found(coin) == .token(info { $0.price = 2 }) && !a.hit)
        let old = p.layout(coin), b = watch(); t += 121; p.want(coin); await until { b.hit }
        #expect(b.hit && p.layout(coin) != old)
    }
    @Test func 一批一起公布() async {
        let s = FakeSource { t, _ in if case let .page(u) = t { return .found(.page(PageInfo(url: u))) }; return .nothing }
        let p = store(s); p.hold = 80
        final class Count: @unchecked Sendable { var n = 0 }; let c = Count()
        @MainActor func watch() { withObservationTracking { _ = p.any } onChange: { c.n += 1; DispatchQueue.main.async { MainActor.assumeIsolated { watch() } } } }
        watch()
        let all = (0..<5).map { PreviewTarget.page(URL(string: "https://example.com/\($0)")!) }
        all.forEach(p.want); await until { p.count == 5 }; try? await Task.sleep(for: .milliseconds(30))
        #expect(c.n == 1 && all.allSatisfy { p.layout($0) != 0 })
    }
    @Test func 最多留三百个_丢最久没用的() async {
        let s = FakeSource { t, _ in if case let .page(u) = t { return .found(.page(PageInfo(url: u))) }; return .nothing }, p = store(s); p.hold = 1
        let all = (0..<(PreviewStore.keep + 20)).map { PreviewTarget.page(URL(string: "https://example.com/\($0)")!) }
        for some in stride(from: 0, to: all.count, by: 20) { let part = all[some..<(some + 20)]; part.forEach(p.want); await until { part.allSatisfy { p.found($0) != nil } } ; p.want(all[0]) }
        #expect(p.count == PreviewStore.keep && p.found(all[0]) != nil && p.found(all[1]) == nil && p.found(all.last!) != nil)
    }
    @Test func 关掉不取也不显示_清空后旧结果不要() async {
        let s = FakeSource { t, _ in if case .token = t { return .found(.token(info())) }; return .found(.page(PageInfo(url: URL(string: "https://example.com/a")!))) }
        let set = AppSettings(nil), p = PreviewStore(source: s, settings: set); p.hold = 10
        p.want(coin); p.want(page); await until { p.found(coin) != nil && p.found(page) != nil }
        set.setFlag(PreviewStore.tokenFlag, false)
        #expect(p.found(coin) == nil && p.layout(coin) == 0 && p.layout(page) != 0, "只关代币，网页还在")
        set.setFlag(PreviewStore.linkFlag, false); #expect(p.layout(page) == 0)
        p.want(.token(address: sol, chain: nil)); try? await Task.sleep(for: .milliseconds(30)); #expect(s.asked.count == 2, "关着不取")
        set.setFlag(PreviewStore.tokenFlag, true); #expect(p.found(coin) != nil, "打开又回来")
        // 还在路上时换了数据源：回来的不要
        s.delay = 60; p.want(.token(address: sol, chain: nil)); await until { s.asked.count == 3 }
        p.reset(FakeSource { _, _ in .nothing }); #expect(p.count == 0 && p.found(coin) == nil)
        try? await Task.sleep(for: .milliseconds(120)); #expect(p.count == 0)
    }
    @Test func 排队中的关掉开关就不取了() async {
        let s = FakeSource { t, _ in if case let .page(u) = t { return .found(.page(PageInfo(url: u))) }; return .nothing }; s.delay = 60
        let set = AppSettings(nil), p = PreviewStore(source: s, settings: set); p.hold = 10
        for n in 0..<12 { p.want(.page(URL(string: "https://example.com/\(n)")!)) }
        await until { s.asked.count == PreviewStore.parallel }
        set.setFlag(PreviewStore.linkFlag, false)
        try? await Task.sleep(for: .milliseconds(400)); #expect(s.asked.count == PreviewStore.parallel, "后面排着的 6 个不再去取：问了 \(s.asked.count) 个")
    }
    @Test func 刷新时有一路没取到_沿用上一次的() async {
        let s = FakeSource { _, n in
            n == 1 ? .found(.token(info { $0.honeypot = true; $0.riskKnown = true; $0.sellTax = 99; $0.liquidity = 5; $0.buys24h = 3; $0.sells24h = 1 }))
                : .found(.token(info { $0.price = 0.6; $0.contractMissing = true; $0.detailMissing = true }))
        }
        let p = store(s); var t = Date(); p.now = { t }
        p.want(coin); await until { p.found(coin) != nil }; let shape = p.layout(coin)
        t += 121; p.want(coin); await until { p.found(coin) == .token(info { $0.price = 0.6; $0.honeypot = true; $0.riskKnown = true; $0.sellTax = 99; $0.liquidity = 5; $0.buys24h = 3; $0.sells24h = 1 }) }
        guard case let .token(i)? = p.found(coin) else { Issue.record("没有卡片"); return }
        #expect(i.price == 0.6 && i.honeypot && i.riskKnown && i.sellTax == 99 && i.liquidity == 5 && i.buys24h == 3 && p.layout(coin) == shape, "貔貅提醒不能因为这次没查到就没了")
    }
    @Test func 有一路一直没取到的_一分钟后就再要() async {
        let s = FakeSource { _, n in .found(.token(info { $0.price = Double(n); $0.contractMissing = n < 3 })) }, p = store(s); var t = Date(); p.now = { t }
        func price(_ v: Double) -> Bool { if case let .token(i)? = p.found(coin) { return i.price == v }; return false }
        p.want(coin); await until { price(1) }
        t += 59; p.want(coin); #expect(s.asked.count == 1)
        t += 2; p.want(coin); await until { price(2) }; #expect(price(2))
        t += 61; p.want(coin); await until { price(3) }; #expect(price(3))
        t += 61; p.want(coin); try? await Task.sleep(for: .milliseconds(40)); #expect(s.asked.count == 3, "取全了就还是两分钟一次")
    }
    @Test func 代币没收录的过一阵再问_越隔越久_最多五次() async {
        let s = FakeSource { _, _ in .nothing }, p = store(s); var t = Date(); p.now = { t }
        func ask(_ n: Int, after: TimeInterval) async {
            t += after - 1; p.want(coin); try? await Task.sleep(for: .milliseconds(40)); #expect(s.asked.count == n - 1, "第 \(n) 次：还没到时候")
            t += 2; p.want(coin); await until { s.asked.count == n && p.idle }; #expect(s.asked.count == n)
        }
        p.want(coin); await until { p.count == 1 }; #expect(s.asked.count == 1)
        await ask(2, after: 60); await ask(3, after: 300); await ask(4, after: 1800); await ask(5, after: 1800)
        t += 999_999; p.want(coin); try? await Task.sleep(for: .milliseconds(40)); #expect(s.asked.count == 5, "五次都没有就算了")
    }
    @Test func 新币收录了就出卡片() async {
        let s = FakeSource { _, n in n < 2 ? .nothing : .found(.token(info())) }, p = store(s); var t = Date(); p.now = { t }
        p.want(coin); await until { p.count == 1 }; #expect(p.found(coin) == nil)
        t += 61; p.want(coin); await until { p.found(coin) != nil }; #expect(p.found(coin) == .token(info()) && p.any)
    }
    @Test func 太大的图不解() {
        func gray(_ w: Int, _ h: Int) -> Data {
            let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
            return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
        }
        let box = CGSize(width: 40, height: 40)
        #expect(PreviewImages.shrink(gray(5000, 5000), box) != nil && PreviewImages.shrink(gray(5100, 5000), box) == nil, "最多两千五百万像素")
    }
    @Test func 前一个确定没有才看下一个() async {
        let pair = [coin, page]
        let s = FakeSource { t, n in if case let .page(u) = t { return .found(.page(PageInfo(url: u))) }; return n == 1 ? .failed : n == 2 ? .nothing : .found(.token(info())) }
        let p = store(s); var t = Date(); p.now = { t }
        p.look(pair); await until { p.count == 1 && p.idle }; #expect(p.current(pair) == coin)
        p.look(pair); #expect(s.asked == [coin], "没取到不等于没有：不换下一个")
        final class Flag: @unchecked Sendable { var hit = false }
        func watch(_ c: [PreviewTarget]) -> Flag { let f = Flag(); withObservationTracking { _ = p.layout(c) } onChange: { f.hit = true }; return f }
        let two = watch(pair), one = watch([page])
        t += 61; p.look(pair); await until { p.idle && p.current(pair) == page }
        #expect(p.current(pair) == page && two.hit && !one.hit, "只惊动有后备的那几行")
        p.look(pair); await until { p.card(pair) != nil }
        #expect(p.card(pair)?.preview == .page(PageInfo(url: URL(string: "https://example.com/a")!)) && p.card(pair)?.at == nil && p.layout(pair) == p.layout(page) && p.layout(pair) != 0)
        // 再问的路上链接的卡片一直在；收录了就换成代币
        t += 61; p.look(pair); #expect(p.current(pair) == page); await until { p.current(pair) == coin }
        #expect(p.card(pair)?.preview == .token(info()) && p.card(pair)?.at == t && p.layout(pair) == p.layout(coin))
    }
    @Test func 代币连着两次没取到_先显示后面的链接() async {
        let s = FakeSource { t, n in if case let .page(u) = t { return .found(.page(PageInfo(url: u))) }; return n == 3 ? .found(.token(info())) : .failed }, p = store(s); p.hold = 1; var t = Date(); p.now = { t }
        let pair = [coin, page]
        p.look(pair); await until { s.asked.count == 1 && p.idle }; try? await Task.sleep(for: .milliseconds(20)); #expect(p.current(pair) == coin && p.card(pair) == nil, "只失败一次：再等等")
        t += 61; p.look(pair); await until { p.current(pair) == page }; #expect(s.asked == [coin, coin])
        p.look(pair); await until { p.card(pair) != nil }; #expect(p.layout(pair) == p.layout(page))
        // 后面照样再试，取到了换回代币
        t += 61; p.look(pair); await until { p.current(pair) == coin }; #expect(p.card(pair)?.preview == .token(info()) && p.layout(pair) == p.layout(coin))
        // 取到过的，后来刷新失败多少次都不让位
        for n in 4...6 { t += 200; p.look(pair); await until { s.asked.filter { $0 == coin }.count == n && p.idle }; #expect(p.current(pair) == coin && p.found(coin) != nil) }
    }
    /// 单写一个合约地址的消息：没取到、或者还没收录时重画过一次，后来取到了也要再叫它重画
    @Test func 后来才取到的_行会跟着重画() async {
        final class Flag: @unchecked Sendable { private let l = NSLock(); private var v = false; func set() { l.withLock { v = true } }; var on: Bool { l.withLock { v } } }
        for miss in [PreviewResult.failed, .nothing] {
            let s = FakeSource { _, n in n <= 2 ? miss : .found(.token(info())) }, p = store(s); p.hold = 1; var t = Date(); p.now = { t }
            for n in 1...2 { p.look([coin]); await until { s.asked.count == n && p.idle }; try? await Task.sleep(for: .milliseconds(20)); t += 400 }
            #expect(p.current([coin]) == nil)
            let told = Flag(); withObservationTracking { #expect(p.card([coin]) == nil) } onChange: { told.set() }
            p.look([coin]); await until { p.found(coin) != nil }; #expect(told.on, "\(miss)")
        }
    }
    @Test func 关着代币_直接用链接() async {
        let s = FakeSource { t, _ in if case let .page(u) = t { return .found(.page(PageInfo(url: u))) }; return .found(.token(info())) }, set = AppSettings(nil)
        set.setFlag(PreviewStore.tokenFlag, false)
        let p = PreviewStore(source: s, settings: set); p.hold = 1
        let pair = [coin, page]
        #expect(p.current(pair) == page && p.current([coin]) == nil); p.look(pair); p.want(coin); await until { p.card(pair) != nil }
        #expect(s.asked == [page] && p.layout(pair) == p.layout(page))
        set.setFlag(PreviewStore.tokenFlag, true); p.look(pair); await until { p.found(coin) != nil }; #expect(p.card(pair)?.preview == .token(info()))
        set.setFlag(PreviewStore.tokenFlag, false); #expect(p.current(pair) == page && p.layout(pair) == p.layout(page))
    }
    @Test func 窗口看不见时不取_不在前台时只取没取过的() async {
        let s = FakeSource { _, _ in .found(.token(info())) }, p = store(s); var t = Date(), sight = PreviewStore.Sight.hidden
        p.now = { t }; p.sight = { sight }
        p.look([coin]); try? await Task.sleep(for: .milliseconds(40)); #expect(s.asked.isEmpty)
        sight = .behind; p.look([coin]); await until { p.found(coin) != nil }; #expect(s.asked.count == 1)
        t += 999; p.look([coin]); try? await Task.sleep(for: .milliseconds(40)); #expect(s.asked.count == 1, "不在前台：不花钱刷新")
        sight = .front; p.look([coin]); await until { s.asked.count == 2 }; #expect(s.asked.count == 2)
        // 只在变得更看得见时补要：切走、别的窗口动了都不算
        p.sightChanged(); let w = p.wake; p.sightChanged(); sight = .behind; p.sightChanged(); #expect(p.wake == w); sight = .front; p.sightChanged(); #expect(p.wake == w + 1)
    }
    @Test func 取数时刻只在刷新成功时更新() async {
        let s = FakeSource { _, n in n == 1 ? .found(.token(info())) : n == 2 ? .failed : n == 3 ? .nothing : .found(.token(info())) }, p = store(s); var t = Date(); p.now = { t }
        let first = t; p.want(coin); await until { p.found(coin) != nil }
        t += 121; p.want(coin); await until { s.asked.count == 2 && p.idle }; #expect(p.card([coin])?.at == first)
        t += 61; p.want(coin); await until { s.asked.count == 3 && p.idle }; #expect(p.card([coin])?.at == first && p.found(coin) != nil, "这次说没有：旧的还在，但不能写成刚取的")
        t += 121; p.want(coin); await until { p.card([coin])?.at == t }; #expect(p.card([coin])?.at == t)
    }
    @Test func 图片同时最多解两张() async {
        final class Peak: @unchecked Sendable { private let l = NSLock(); private var n = 0, top = 0, all = 0; func go() { l.withLock { n += 1; top = max(top, n); all += 1 }; Thread.sleep(forTimeInterval: 0.02); l.withLock { n -= 1 } }; var seen: (Int, Int) { l.withLock { (top, all) } } }
        let turns = Turns(2), k = Peak()
        await withTaskGroup(of: Void.self) { g in for _ in 0..<8 { g.addTask { await turns.run { k.go() } } } }
        #expect(k.seen.0 <= 2 && k.seen.1 == 8, "同时 \(k.seen.0) 张，一共 \(k.seen.1) 张")
    }
    @Test func 换界面状态时跟着清空() async {
        setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1)
        let app = AppModel(); app.previews.stage(coin, .token(info())); #expect(app.previews.any)
        app.ui.reset(); #expect(!app.previews.any && app.previews.found(coin) == nil)
    }
    @Test func 演示数据不联网() {
        let api = ChatAPI(base: .production)
        #expect(PreviewSources.make(demo: true, api: api) is DemoPreviews && PreviewSources.make(demo: false, api: api) is LivePreviews)
    }
    @Test func 图片缩到要画的两倍() async {
        let s = PreviewSamples(base: DemoPreviews()), d = await s.image("sample:pic")!
        let a = PreviewImages.shrink(d, CGSize(width: 100, height: 100))!
        #expect(a.height == 200 && a.width == 300, "1200×800 的图铺满 100 见方：短边正好两倍")
        #expect(PreviewImages.shrink(Data("不是图片".utf8), CGSize(width: 10, height: 10)) == nil)
        let box = CGSize(width: 296, height: 260), i = PreviewImages(s), img = await i.load("sample:pic", box)
        #expect(img != nil && i.cached("sample:pic", box) === img && i.cached("sample:pic", CGSize(width: 10, height: 10)) == nil)
    }
}

@MainActor @Suite struct 预览的指纹 {
    private func shape(_ f: (inout TokenInfo) -> Void) -> Int { PreviewStore.shape(.token(info(f))) }
    @Test func 数变了不变_行多行少才变() {
        let base = shape { $0.change24h = 1; $0.marketCap = 5e6; $0.buys24h = 1; $0.sells24h = 2 }
        #expect(base == shape { $0.price = 9; $0.change24h = -3; $0.marketCap = 7e8; $0.buys24h = 100; $0.sells24h = 5 })
        #expect(base != shape { $0.change24h = 1; $0.marketCap = 5e6 }, "少了买卖比例条")
        #expect(base != shape { $0.change24h = 1; $0.marketCap = 5e6; $0.buys24h = 1; $0.sells24h = 2; $0.intro = "简介" })
        #expect(base != shape { $0.change24h = 1; $0.marketCap = 5e6; $0.buys24h = 1; $0.sells24h = 2; $0.honeypot = true })
        #expect(shape { _ in } != shape { $0.riskKnown = true } && shape { _ in } != shape { $0.sellTest = .init(ok: 0, bad: 9) }, "风险那一行有没有")
        #expect(shape { $0.riskKnown = true; $0.marketCap = 1 } == shape { $0.riskKnown = true; $0.marketCap = 1; $0.capIsFDV = true })
        var a = PostInfo(url: URL(string: "https://x.com/d/status/1")!); a.text = "一"; a.likes = 1; var b = a; b.likes = 99
        #expect(PreviewStore.shape(.post(a)) == PreviewStore.shape(.post(b))); b.images = [PreviewImage(url: "x", width: 2, height: 1)]
        #expect(PreviewStore.shape(.post(a)) != PreviewStore.shape(.post(b)))
    }
    /// 指纹一样，量出来的高度就得一样；每一种样子都量一遍
    @Test func 指纹一样高度就一样() {
        setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1)
        let app = AppModel()
        func height(_ p: LinkPreview) -> CGFloat { NSHostingController(rootView: PreviewCard(preview: p).environment(app).frame(width: 318)).sizeThatFits(in: CGSize(width: 318, height: CGFloat.greatestFiniteMagnitude)).height }
        func big(_ i: inout TokenInfo) { i.price = 123_456.789; i.change24h = -98_765.4; i.marketCap = 9.99e11; i.liquidity = 0; i.volume24h = 1; i.holders = 98_765_432; i.buys24h = 9_999_999; i.sells24h = 1; i.symbol = "一个很长很长很长很长很长很长的符号"; i.name = String(repeating: "长", count: 60); i.amm = String(repeating: "x", count: 60) }
        let small = info { $0.change24h = 0.1; $0.marketCap = 1; $0.liquidity = 1; $0.volume24h = 1; $0.holders = 1; $0.buys24h = 1; $0.sells24h = 1; $0.amm = "pump"; $0.name = "x" }
        var large = small; big(&large)
        #expect(PreviewStore.shape(.token(small)) == PreviewStore.shape(.token(large)) && height(.token(small)) == height(.token(large)))
        for n in PreviewSamples.names { let p = PreviewSamples.make(n)!; #expect(height(p) > 40, "\(n)") }
        // 写上几点的价格、变成旧价，都不能改变高低和宽窄
        for n in ["token", "tiny", "norisk"] {
            let p = PreviewSamples.make(n)!, bare = height(p)
            for at in [Date(), Date() - 600, Date() - 86400 * 3] {
                let s = NSHostingController(rootView: PreviewCard(preview: p, at: at).environment(app).frame(maxWidth: 318)).sizeThatFits(in: CGSize(width: 318, height: CGFloat.greatestFiniteMagnitude))
                #expect(s.height == bare && s.width == 318, "\(n)")
            }
        }
        #expect(height(PreviewSamples.make("token")!) > height(PreviewSamples.make("norisk")!) + 15 && height(PreviewSamples.make("fdv")!) == height(PreviewSamples.make("token")!))
        // 卡片不能被里面的字撑宽：数字再长也一样
        func width(_ p: LinkPreview) -> CGFloat { NSHostingController(rootView: PreviewCard(preview: p).environment(app).frame(maxWidth: 318)).sizeThatFits(in: CGSize(width: 318, height: CGFloat.greatestFiniteMagnitude)).width }
        for n in PreviewSamples.names { #expect(width(PreviewSamples.make(n)!) == 318, "\(n)") }
        if case var .post(p)? = PreviewSamples.make("post") { p.replies = 123_456_789; p.reposts = 123_456_789; p.likes = 123_456_789; p.views = 1_234_567_890; #expect(width(.post(p)) == 318) }
        #expect(width(.token(large)) == 318)
        if case let .post(p)? = PreviewSamples.make("photo") {
            var q = p; q.images = [PreviewImage(url: "sample:没有这张")]
            #expect(height(.post(q)) == height(.post(p)) - PagePreview.pictureHeight(p.images[0]) + PagePreview.pictureHeight(q.images[0]) && PagePreview.pictureHeight(q.images[0]) == 167, "没给宽高占 16:9")
        }
        #expect(PagePreview.pictureHeight(PreviewImage(url: "", width: 720, height: 1280)) == 260)
    }
}

@MainActor @Suite struct 预览的写法 {
    @Test func 价格() {
        #expect(TokenPreview.price(0.0000039396) == "$0.0₅39396" && TokenPreview.price(0.00005) == "$0.0₄5" && TokenPreview.price(0.0005123) == "$0.0005123")
        #expect(TokenPreview.price(0.00009999999) == "$0.0001", "进位以后只剩三个 0")
        #expect(TokenPreview.price(1.2e-13) == "$0.0₁₂12" && TokenPreview.price(1234.5) == "$1,234.5" && TokenPreview.price(1) == "$1")
        #expect(TokenPreview.price(nil) == "" && TokenPreview.price(.nan) == "" && TokenPreview.price(0) == "$0")
    }
    @Test func 大数() {
        #expect(TokenPreview.money(1_630_000_000) == "$1.63B" && TokenPreview.money(23_940_000) == "$23.9M" && TokenPreview.money(88_400) == "$88.4K" && TokenPreview.money(512_300) == "$512K")
        #expect(TokenPreview.money(999_950) == "$1M" && TokenPreview.money(532) == "$532" && TokenPreview.money(0.534) == "$0.53" && TokenPreview.money(0) == "$0" && TokenPreview.money(100) == "$100")
    }
    @Test func 几点的价格() {
        let c = Calendar.current, at = c.date(bySettingHour: 17, minute: 5, second: 0, of: Date(timeIntervalSince1970: 1_790_000_000))!
        #expect(TokenPreview.stamp(at, now: at + 299) == ("17:05 的价格", false) && TokenPreview.stamp(at, now: at + 300) == ("17:05 的旧价", true))
        let p = c.dateComponents([.month, .day], from: at)
        #expect(TokenPreview.stamp(at, now: at + 86400) == ("\(p.month!)/\(p.day!) 的旧价", true), "隔天的写日子")
    }
    @Test func 双击只认鼠标() {
        func mouse(_ n: Int) -> NSEvent { NSEvent.mouseEvent(with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: n, pressure: 0)! }
        let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)!
        #expect(AppModel.clicks(mouse(1)) == 1 && AppModel.clicks(mouse(2)) == 2 && AppModel.clicks(key) == 0 && AppModel.clicks(nil) == 0, "键盘事件不能去读点了几下")
    }
    @Test func 设置里的说明() {
        #expect(PrivacyPage.tokenNote.contains("mkt.ave.ai 代查") && !PrivacyPage.tokenNote.contains("key"))
        for w in ["FxTwitter", "直接问 X", "头像和图片直接从 X 取", "网络地址"] { #expect(PrivacyPage.linkNote.contains(w)) }
    }
    @Test func 涨跌地址链名() {
        #expect(TokenPreview.change(12.4) == "+12.40%" && TokenPreview.change(-3) == "-3.00%" && TokenPreview.change(12_345.6) == "+12,346%")
        #expect(TokenPreview.short(evm) == "0x0000…00d3" && TokenPreview.short("0xabc") == "0xabc")
        #expect(TokenPreview.chain("bsc") == "BSC" && TokenPreview.chain("newone") == "NEWONE" && TokenPreview.amm("uniswapv2") == "Uniswap V2" && TokenPreview.amm("别的") == "别的")
    }
    @Test func 模拟卖出的结果() {
        func t(_ ok: Int, _ bad: Int, _ f: (inout TokenInfo) -> Void = { _ in }) -> TokenInfo { info { $0.sellTest = .init(ok: ok, bad: bad); f(&$0) } }
        #expect(TokenPreview.fine(t(721, 0) { $0.buyTax = 3; $0.sellTax = 3 }) == "模拟卖出正常 · 买入税 3% · 卖出税 3%")
        #expect(TokenPreview.fine(t(5224, 17) { $0.buyTax = 0; $0.sellTax = 0 }) == "模拟卖出正常 · 买卖都不收税" && TokenPreview.fine(t(30, 0)) == "模拟卖出正常")
        #expect(TokenPreview.fine(info { $0.riskKnown = true }) == "没查出貔貅")
        #expect(TokenPreview.fine(t(5, 0)) == nil && TokenPreview.warning(t(5, 0)) == nil && TokenPreview.warning(t(0, 3)) == nil, "人太少，说明不了问题")
        #expect(TokenPreview.fine(t(60, 40)) == nil && TokenPreview.warning(t(60, 40)) == nil, "有成有败，两边都不说")
        #expect(TokenPreview.warning(t(2, 5)) == .init(text: "可能卖不掉：模拟 7 人卖出，5 人失败", severe: true) && TokenPreview.stuck(t(2, 5)))
        #expect(TokenPreview.fine(t(300, 0) { $0.honeypot = true }) == nil && TokenPreview.warning(t(300, 0) { $0.honeypot = true })?.text.hasPrefix("貔貅") == true, "接口明确说是貔貅，以它为准")
        #expect(TokenPreview.fine(t(300, 0) { $0.sellTax = 25 }) == nil, "税很高时只说税，不说正常")
    }
    @Test func 缺的不写_提醒() {
        #expect(TokenPreview.cells(info()).isEmpty && !TokenPreview.hasTrades(info()) && !TokenPreview.hasTrades(info { $0.buys24h = 3 }), "只有一边不画比例")
        #expect(TokenPreview.cells(info { $0.marketCap = 0; $0.liquidity = 5; $0.holders = 0 }).map(\.label) == ["流动性"])
        #expect(TokenPreview.fine(info()) == nil && TokenPreview.warning(info()) == nil, "没查到就什么都不写")
        #expect(TokenPreview.warning(info { $0.sellTax = 25 })?.text == "税很高：卖出税 25%", "没查清但有税的数：照常写")
        let fdv = TokenPreview.cells(info { $0.marketCap = 5; $0.capIsFDV = true })
        #expect(fdv.map(\.label) == ["FDV"] && fdv[0].help.contains("完全稀释估值") && fdv[0].help.contains("流通市值没取到"))
        #expect(TokenPreview.warning(info { $0.buyTax = 3; $0.sellTax = 9.9 }) == nil)
        #expect(TokenPreview.warning(info { $0.sellTax = 10 }) == .init(text: "税很高：卖出税 10%", severe: false))
        #expect(TokenPreview.warning(info { $0.honeypot = true })?.severe == true)
        #expect(PostPreview.date(86400 * 10, now: Date(timeIntervalSince1970: 86400 * 800)).hasPrefix("1970/") && PostPreview.date(0).isEmpty && !PostPreview.day(Int(Date().timeIntervalSince1970)).contains(":"))
    }
}

/// 放进真的一行里：高度跟着卡片变，关掉就收起，列表里的位置不跳
@MainActor @Suite(.serialized) struct 预览在消息行里 {
    private func app() -> AppModel { setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1); return AppModel() }
    private func height<V: View>(_ v: V, _ w: CGFloat = 640) -> CGFloat { NSHostingController(rootView: v.frame(width: w)).sizeThatFits(in: CGSize(width: w, height: CGFloat.greatestFiniteMagnitude)).height }
    private let coin = PreviewTarget.token(address: evm, chain: nil)

    @Test func 刚发出去的和回来后的一样高() {
        let app = app()
        for s in ["看 \(evm) 对吗", "https://example.com/a", "https://example.com/a " + String(repeating: "很长的一段话", count: 20)] {
            let sent = Row.outgoing(Outgoing(id: "a", text: s, state: .sent, at: Date(), after: 0), joined: false, time: "12:30")
            let back = Row.message(says(s), mine: true, joined: false, time: "12:30")
            app.previews.reset(DemoPreviews())
            let before = (height(RowView(row: sent, chat: "c").environment(app)), height(RowView(row: back, chat: "c").environment(app)))
            #expect(before.0 == before.1)
            for n in ["token", "post", "page"] {
                app.previews.stage(PreviewPick.target(text: s)!, PreviewSamples.make(n)!)
                let a = height(RowView(row: sent, chat: "c").environment(app)), b = height(RowView(row: back, chat: "c").environment(app))
                #expect(a == b && a > before.0 + 60, "\(n)")
            }
        }
    }
    @Test func 多选不改高度_关掉就收起() {
        let app = app(), r = Row.message(says("看 \(evm)"), mine: false, joined: false, time: "12:30")
        func h() -> CGFloat { height(RowView(row: r, chat: "c").environment(app)) }
        let bare = h(); app.previews.stage(coin, PreviewSamples.make("token")!)
        let full = h(); #expect(full > bare + 100)
        app.ui.selecting = true; #expect(h() == full); app.ui.stopSelecting()
        app.settings.setFlag(PreviewStore.tokenFlag, false); #expect(h() == bare)
    }

    /// 和聊天区一样把版面指纹并进去
    private func table(_ app: AppModel, _ rows: [Row]) -> (MessageTableDriver, NSWindow, () -> Void) {
        let d = MessageTableDriver()
        d.view = { AnyView(RowView(row: $0, chat: "c").environment(app)) }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 600), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = d.scroll; w.layoutIfNeeded()
        let push = { d.update(rows, toEnd: 0, extra: { r in if case let .message(m, _, _, _) = r { return app.previews.layout(PreviewPick.targets(m)) }; return 0 }); w.layoutIfNeeded() }
        push(); return (d, w, push)
    }
    private func y(_ d: MessageTableDriver, _ i: Int) -> CGFloat { d.table.rect(ofRow: i).minY - d.scroll.contentView.bounds.minY }
    private func end(_ d: MessageTableDriver) -> CGFloat { d.table.rect(ofRow: d.rows.count - 1).maxY + MessageTableDriver.foot - d.scroll.contentView.bounds.maxY }
    private func rows(_ marked: Int...) -> [Row] { (1...40).map { n in .message(says(marked.contains(n) ? "第 \(n) 条 \(evm)" : "第 \(n) 条普通的字", seq: n), mine: n % 3 == 0, joined: false, time: "12:30") } }

    @Test func 贴着底时卡片来了仍然贴底_换一张也重新量() {
        let app = app(), (d, w, push) = table(app, rows(10, 40))
        #expect(d.atBottom && abs(end(d)) < 1)
        // 最后量过的就是这一行，紧接着它变了：不能拿刚才那次的高度
        let bare = d.table.rect(ofRow: 39).height
        app.previews.stage(coin, PreviewSamples.make("bare")!); push()
        let small = d.table.rect(ofRow: 39).height
        #expect(small > bare + 60 && d.atBottom && abs(end(d)) < 1)
        app.previews.stage(coin, PreviewSamples.make("token")!); push()
        let big = d.table.rect(ofRow: 39).height
        #expect(big > small + 40 && d.atBottom && abs(end(d)) < 1)
        #expect(big == height(RowView(row: d.rows[39], chat: "c").environment(app), 580).rounded(.up), "和单独新量的一样")
        _ = w
    }
    @Test func 往上看时卡片来了看着的那条不动() {
        let app = app(), (d, w, push) = table(app, rows(3, 20, 40))
        d.scroll.contentView.scroll(to: NSPoint(x: 0, y: d.table.rect(ofRow: 9).minY + 7)); d.scroll.reflectScrolledClipView(d.scroll.contentView)
        #expect(!d.atBottom); let before = y(d, 9)
        app.previews.stage(coin, PreviewSamples.make("photos4")!); push()
        #expect(d.table.rect(ofRow: 2).height > 200 && abs(y(d, 9) - before) < 1 && !d.atBottom)
        app.settings.setFlag(PreviewStore.tokenFlag, false); push()
        #expect(d.table.rect(ofRow: 2).height < 100 && abs(y(d, 9) - before) < 1)
        _ = w
    }
    /// 第 20 条跳过来以后，上面看得见的几条里卡片陆续取到、变高
    private func jumped() -> (AppModel, MessageTableDriver, NSWindow, () -> Void) {
        let app = app(), (d, w, push) = table(app, rows(16, 17, 18))
        d.jump(to: "m20", tick: 1); #expect(abs(d.table.rect(ofRow: 19).midY - d.scroll.contentView.bounds.midY) < 1)
        return (app, d, w, push)
    }
    private func seen(_ d: MessageTableDriver, _ i: Int) -> Bool { d.table.rect(ofRow: i).intersects(d.scroll.contentView.bounds) }
    @Test func 跳过去以后上面的卡片变高_目标不被挤走() {
        let (app, d, w, push) = jumped(), before = y(d, 19), old = d.table.rect(ofRow: 15).height
        #expect(seen(d, 15) && seen(d, 17), "几张卡片都在屏幕里、在目标上面")
        app.previews.stage(coin, PreviewSamples.make("photos4")!); push()
        #expect(d.table.rect(ofRow: 15).height > old + 200 && abs(y(d, 19) - before) < 1, "从 \(before) 到了 \(y(d, 19))")
        app.previews.stage(coin, PreviewSamples.make("token")!); push(); #expect(abs(y(d, 19) - before) < 1, "再变一次也不动")
        _ = w
    }
    @Test func 跳到靠近最底下的一条_卡片变高也不改成贴底() {
        let app = app(), (d, w, push) = table(app, rows(36, 40))
        d.jump(to: "m38", tick: 1); #expect(d.atBottom); let before = y(d, 37)
        app.previews.stage(coin, PreviewSamples.make("photos4")!); push(); #expect(abs(y(d, 37) - before) < 1 && !d.atBottom)
        _ = w
    }
    @Test func 用户自己滚动_回到最新_自己发一条_过了时候_就不再守着() {
        func moved(_ why: Comment, _ f: (MessageTableDriver, @escaping () -> Void) -> Void) {
            // 不守着以后，锚点换成屏幕正中那条，目标正好在正中附近时照样不动，所以看记号、不看位置
            let (app, d, w, push) = jumped(); #expect(d.aimedAt == "m20", "刚跳过来是守着的"); f(d, push)
            app.previews.stage(coin, PreviewSamples.make("photos4")!); push(); #expect(d.aimedAt == nil, why); _ = w
        }
        // 真的滚轮事件：普通滚轮和触控板
        func wheel(_ d: MessageTableDriver, _ dy: Int32, phase: Int64) {
            let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: dy, wheel2: 0, wheel3: 0)!
            e.setIntegerValueField(.scrollWheelEventIsContinuous, value: phase == 0 ? 0 : 1); e.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            d.scroll.scrollWheel(with: NSEvent(cgEvent: e)!)
        }
        moved("滚轮") { d, _ in wheel(d, 4, phase: 0); #expect(d.aimedAt == nil, "滚轮") }
        moved("触控板") { d, _ in wheel(d, 4, phase: 1); wheel(d, 4, phase: 2); wheel(d, 0, phase: 4); #expect(d.aimedAt == nil, "触控板") }
        moved("过了十五秒") { d, _ in let t = d.clock(); d.clock = { t + MessageTableDriver.aimFor + 1 } }
        moved("回到最新") { d, _ in d.update(d.rows, toEnd: 1); #expect(d.aimedAt == nil) }
        let (_, d, w, _) = jumped(); #expect(d.aimedAt == "m20")
        d.jumpCleared(); #expect(d.aimedAt == "m20", "外面两秒后清掉跳转，不影响守着它")
        d.update(d.rows + [.message(says("别人说的", seq: 41), mine: false, joined: false, time: "12:30")], toEnd: 0); #expect(d.aimedAt == "m20")
        d.update(d.rows + [.outgoing(Outgoing(id: "a", text: "我说的", state: .sending, at: Date(), after: 41), joined: false, time: "12:30")], toEnd: 0); #expect(d.aimedAt == nil, "自己发了一条")
        _ = w
    }
    @Test func 屏幕上的行隔一阵来要一次_滚走了就停() async {
        let s = FakeSource { _, n in .found(.token(info { $0.price = Double(n) })) }, app = app(); app.previews.reset(s); app.previews.hold = 1
        // 每来一次都当成已经过了两分钟
        var t = Date(); app.previews.now = { t += 121; return t }; app.previews.every = .milliseconds(30)
        let (d, w, _) = table(app, rows(39)); w.displayIfNeeded()
        await until { s.asked.count >= 4 }; #expect(s.asked.count >= 4, "一直在屏幕上：反复刷新")
        d.scroll.contentView.scroll(to: .zero); d.scroll.reflectScrolledClipView(d.scroll.contentView); d.scroll.layoutSubtreeIfNeeded(); w.displayIfNeeded()
        try? await Task.sleep(for: .milliseconds(300)); let n = s.asked.count
        try? await Task.sleep(for: .milliseconds(300)); #expect(s.asked.count == n, "滚走了还在要：多问了 \(s.asked.count - n) 次")
        _ = w
    }
    @Test func 回到前台马上补要一次() async {
        let s = FakeSource { _, _ in .found(.token(info())) }, app = app(); app.previews.reset(s); app.previews.hold = 1
        var t = Date(), sight = PreviewStore.Sight.front; app.previews.now = { t }; app.previews.sight = { sight }; app.previews.sightChanged()
        let (d, w, _) = table(app, rows(39)); w.displayIfNeeded(); await until { app.previews.found(coin) != nil }
        sight = .behind; app.previews.sightChanged(); t += 600; try? await Task.sleep(for: .milliseconds(60)); #expect(s.asked.count == 1)
        sight = .front; app.previews.sightChanged(); await until { s.asked.count == 2 }; #expect(s.asked.count == 2)
        _ = (d, w)
    }
    @Test func 钱包地址查完不是代币_换成链接的卡片_两种行一样高() {
        let app = app(), s = "\(evm) 看 https://example.com/a", web = PreviewTarget.page(URL(string: "https://example.com/a")!)
        let sent = Row.outgoing(Outgoing(id: "a", text: s, state: .sent, at: Date(), after: 0), joined: false, time: "12:30"), back = Row.message(says(s), mine: true, joined: false, time: "12:30")
        func h(_ r: Row) -> CGFloat { height(RowView(row: r, chat: "c").environment(app)) }
        app.previews.reset(DemoPreviews()); let bare = h(back)
        app.previews.stage(web, PreviewSamples.make("page")!); #expect(h(back) == bare && h(sent) == bare, "还不知道是不是代币：先不出")
        app.settings.setFlag(PreviewStore.tokenFlag, false); #expect(h(back) > bare + 60 && h(back) == h(sent), "代币卡片关着：直接用链接")
    }
    @Test func 只有看得见的行才去要() async {
        let s = FakeSource { _, _ in .nothing }, app = app(); app.previews.reset(s)
        let all: [Row] = (0..<60).map { n in .message(says("第 \(n) 条 https://example.com/\(n)", seq: n + 1), mine: false, joined: false, time: "12:30") }
        let (d, w, _) = table(app, all)
        w.displayIfNeeded(); await until { s.asked.count > 0 }; try? await Task.sleep(for: .milliseconds(200))
        // 60 行每一行都量过高度；去要的只有屏幕上那十几行（表格会多备几行）
        #expect(s.asked.count > 0 && s.asked.count < 40, "要了 \(s.asked.count) 个")
        _ = (d, w)
    }
}
