import AppKit
import SwiftUI
import Testing
@testable import ChatCore
@testable import AveChatUI

// 发图时的环、发完换成正式消息、发送中的小钟、引用里的小图：真的画出来看，窗口全透明、不抢焦点

@MainActor @Suite(.serialized) struct 发送的加载细节 {
    private func until(_ ok: () -> Bool) async { for _ in 0..<800 where !ok() { try? await Task.sleep(for: .milliseconds(5)) } }
    private func find<V: NSView>(_ x: NSView, _: V.Type) -> V? { x as? V ?? x.subviews.lazy.compactMap { find($0, V.self) }.first }
    private func show(_ v: NSView, _ size: NSSize? = nil) -> NSWindow {
        v.frame = NSRect(origin: .zero, size: size ?? v.fittingSize)
        let w = NSWindow(contentRect: v.frame, styleMask: [.borderless], backing: .buffered, defer: false); w.isReleasedWhenClosed = false; w.alphaValue = 0; w.ignoresMouseEvents = true
        w.contentView = v; w.orderBack(nil); v.layoutSubtreeIfNeeded(); return w
    }
    private func picture(_ w: Int, _ h: Int, dpi: Int = 72) throws -> Data {
        let cg = try #require(NSBitmapImageRep(data: ProbeArt.png(seed: 3, width: w, height: h))?.cgImage), out = NSMutableData()
        let d = try #require(CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil)); CGImageDestinationAddImage(d, cg, [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary); CGImageDestinationFinalize(d); return out as Data
    }
    private func item(_ s: Outgoing.State, _ image: Data?, quote: Quote? = nil) -> Outgoing { var o = Outgoing(id: UUID().uuidString, text: image == nil ? "好" : "", quote: quote, state: s, at: Date(), after: 0); o.image = image; return o }
    private func row(_ o: Outgoing, _ app: AppModel) -> some View { OutgoingRow(item: o, joined: false, time: "09:30", chat: app.store.selected ?? "").environment(app).environment(\.imageLoader, app.loader).frame(width: 520) }

    @Test func 待发的图按真实像素算大小_和正式消息一样() throws {
        // 144 dpi 的截图：NSImage 会说它只有一半大
        let shot = try picture(560, 400, dpi: 144); #expect(NSImage(data: shot)?.size.width == 280 && OutgoingThumb.pixels(shot) == CGSize(width: 560, height: 400))
        let s = try #require(OutgoingThumb.decode(shot)); #expect(s.size == CGSize(width: 560, height: 400) && s.image.size.width == 560)
        #expect(try #require(OutgoingThumb.decode(picture(3000, 1000))).image.size.width == CGFloat(OutgoingThumb.side) && OutgoingThumb.decode(Data([1, 2])) == nil)
        // 横着存的照片：宽高换过来
        let cg = try #require(NSBitmapImageRep(data: shot)?.cgImage), out = NSMutableData(), d = try #require(CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(d, cg, [kCGImagePropertyOrientation: 6] as CFDictionary); CGImageDestinationFinalize(d)
        let turned = try #require(OutgoingThumb.decode(out as Data)); #expect(turned.size == CGSize(width: 400, height: 560) && turned.image.size == turned.size)
    }
    @Test func 环跟着传_传完收掉叉_发成了淡掉_不压黑() async throws {
        let app = await ComposerStand.ready(); var o = item(.sending, try picture(600, 400)); let up = app.store.upload(o.id)
        let v = NSHostingView(rootView: row(o, app)), w = show(v); defer { w.close() }
        await until { find(v, LoadRing.V.self) != nil }; let r = try #require(find(v, LoadRing.V.self))
        let at = r.convert(r.bounds, to: v); #expect(r.frame.width == 40 && r.arc.strokeEnd == 0.05 && find(v, NSProgressIndicator.self) == nil)
        #expect(at.midX > 520 - 300 && abs(at.midX - (520 - 150)) < 40, "压在图正中")
        up.note(0.5); await until { r.arc.strokeEnd > 0.4 }; #expect(abs(r.arc.strokeEnd - 0.425) < 0.01)
        let cross = r.glyph; #expect(cross == .cross); up.note(1); await until { r.glyph == .none }; #expect(r.glyph == .none && abs(r.arc.strokeEnd - 0.85) < 0.01)
        try shot(v, "send-ring")
        o.state = .sent; v.rootView = row(o, app); await until { r.arc.strokeEnd == 1 }; #expect(r.arc.strokeEnd == 1, "先走满")
        await until { find(v, LoadRing.V.self) == nil }; #expect(find(v, LoadRing.V.self) == nil); try shot(v, "send-done")
    }
    @Test func 没发成的环直接收掉_还没轮到的转着() async throws {
        let app = await ComposerStand.ready(); var o = item(.sending, try picture(600, 400)); o.waiting = true
        let v = NSHostingView(rootView: row(o, app)), w = show(v, NSSize(width: 520, height: 320)); defer { w.close() }
        await until { find(v, LoadRing.V.self) != nil }; #expect(find(v, LoadRing.V.self)?.glyph == .cross && find(v, SendClock.V.self) != nil)
        try shot(v, "send-wait"); o.waiting = false; o.state = .failed("网络不通"); v.rootView = row(o, app)
        await until { find(v, LoadRing.V.self) == nil }; #expect(find(v, LoadRing.V.self) == nil && find(v, SendClock.V.self) == nil); try await Task.sleep(for: .milliseconds(250)); try shot(v, "send-failed")
    }
    @Test func 正式消息回来_第一帧就有图_大小不变() async throws {
        let app = await ComposerStand.ready(), s = app.store; s.afterSend = []; let g = try #require(s.selected), png = try picture(560, 400, dpi: 144)
        #expect(await s.sendImage(png, to: g) == .sent); let o = try #require(s.conversations[g]?.outgoing.last), seq = try #require(o.seq)
        let old = NSHostingView(rootView: row(o, app)); let before = old.fittingSize
        for _ in 0..<5 where s.conversations[g]?.messages.last?.seq != seq { await s.poll() }
        let m = try #require(s.conversations[g]?.messages.last { $0.seq == seq }); #expect(s.conversations[g]?.outgoing.isEmpty == true)
        guard case let .image(thumb, _, _, _, _) = m.pieces.first else { Issue.record("不是图片"); return }
        let path = try #require(s.mediaPath(thumb)); #expect(app.loader.cached(path)?.size.width == 560 && app.loader.state(path).phase == .idle, "手里那张已经交过去了")
        let v = NSHostingView(rootView: MessageRow(m: m, mine: true, joined: false, time: "09:30", chat: g).environment(app).environment(\.imageLoader, app.loader).frame(width: 520)), w = show(v); defer { w.close() }
        #expect(abs(v.fittingSize.height - before.height) < 1.5, "换行时不变高：\(before.height) → \(v.fittingSize.height)")
        for _ in 0..<40 { #expect(find(v, LoadRing.V.self) == nil); try await Task.sleep(for: .milliseconds(5)) }
    }
    @Test func 序号对不上的不交图() async throws {
        let app = await ComposerStand.ready(), s = app.store, m = ChatMessage(try JSONValue(data: Data(#"{"msg_seq":5,"sender_user_id":"a","sent_at":1,"body":[]}"#.utf8))); var with = m
        let url = "https://\(DemoMsg.mediaHost)/x\(UUID().uuidString.prefix(5))", path = try #require(s.mediaPath(url)), o = item(.sent, try picture(60, 40))
        with.pieces = [.text("看"), .image(thumb: url, full: url, width: 60, height: 40)]; OutgoingThumb.hand(o, to: with, s, app.loader); #expect(app.loader.cached(path) == nil, "一条里还有别的：认不准是不是它")
        with.pieces = [.image(thumb: url, full: url, width: 60, height: 40)]; OutgoingThumb.hand(o, to: with, s, app.loader); let mine = try #require(app.loader.cached(path))
        OutgoingThumb.hand(item(.sent, try picture(80, 40)), to: with, s, app.loader); #expect(app.loader.cached(path) === mine, "已经有的不换")
    }
    @Test func 小钟和原来的图标一样大_停一秒才转() throws {
        Motion.forced = false; defer { Motion.forced = nil }
        func size(_ i: String?) -> CGSize { NSHostingView(rootView: Stamp(time: "09:30", mine: true, icon: i)).fittingSize }
        let plain = NSHostingView(rootView: HStack(spacing: 0) { Image(systemName: "clock").font(.system(size: 9.5, weight: .semibold)) }).fittingSize
        let v = NSHostingView(rootView: Stamp(time: "09:30", mine: true, icon: Stamp.clock)), w = show(v); defer { w.close() }
        let c = try #require(find(v, SendClock.V.self)); #expect(abs(c.frame.width - plain.width) < 0.6 && abs(c.frame.height - plain.height) < 0.6 && size(Stamp.clock).height == size("checkmark").height)
        let a = try #require(c.long.animation(forKey: SendClock.V.key) as? CABasicAnimation), b = try #require(c.short.animation(forKey: SendClock.V.key) as? CABasicAnimation)
        #expect(a.duration == 1 && b.duration == 6 && a.repeatCount == .infinity && a.toValue as? Double == Double.pi * 2)
        #expect(a.beginTime > c.long.convertTime(CACurrentMediaTime(), from: nil) + 0.5, "发得快的看不到它动"); #expect(c.isFlipped && c.long.path != nil && c.ring.path != nil)
        try shot(v, "clock")
        c.removeFromSuperview(); #expect(c.long.animation(forKey: SendClock.V.key) == nil)
        Motion.forced = true; w.contentView!.addSubview(c); #expect(c.long.animation(forKey: SendClock.V.key) == nil && c.short.animation(forKey: SendClock.V.key) == nil)
    }
    /// 角标上有没有很红 / 很橙的点
    @Test func 没发成的角标是红的_不确定的是橙的() async throws {
        let app = await ComposerStand.ready()
        for (state, name) in [(Outgoing.State.failed("网络不通"), "红"), (.unknown, "橙")] {
            let o = item(state, try picture(600, 400)), v = NSHostingView(rootView: Stamp(time: "09:30", mine: true, onMedia: true, icon: state == .unknown ? "questionmark.circle.fill" : "exclamationmark.circle.fill", tint: state == .unknown ? Theme.warn : Theme.crit)), w = show(v); defer { w.close() }
            let rep = try #require(v.bitmapImageRepForCachingDisplay(in: v.bounds)); v.cacheDisplay(in: v.bounds, to: rep); var hot = 0
            for x in 0..<rep.pixelsWide { for y in 0..<rep.pixelsHigh { if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB), c.alphaComponent > 0.9, c.redComponent > 0.75, c.redComponent - c.blueComponent > 0.3 { hot += 1 } } }
            #expect(hot > 15, "\(name)：\(hot)"); let r = NSHostingView(rootView: row(o, app)), k = show(r); defer { k.close() }; try await Task.sleep(for: .milliseconds(100)); try shot(r, "badge-\(name)")
        }
    }
    @Test func 引用图片的带小图_撤回和找不到的只有字_行高跟着对() async throws {
        let app = await ComposerStand.ready(), s = app.store, g = try #require(s.selected), url = "https://\(DemoMsg.mediaHost)/q\(UUID().uuidString.prefix(5))"
        func msg(_ n: Int, _ p: [Piece], _ q: Quote? = nil) throws -> ChatMessage { var m = ChatMessage(try JSONValue(data: Data(#"{"msg_seq":\#(n),"sender_user_id":"a","sender_nickname":"甲","sent_at":\#(n),"body":[]}"#.utf8))); m.pieces = p; m.quote = q; return m }
        func q(_ n: Int, recalled: Bool = false) -> Quote { var q = Quote(seq: n, name: "甲", summary: "[图片]"); q.recalled = recalled; return q }
        let pic = try msg(3, [.image(thumb: url, full: url, width: 60, height: 40)]), a = try msg(5, [.text("好")], q(3)), b = try msg(6, [.text("好")], q(4)), c = try msg(7, [.text("好")], q(3, recalled: true))
        s.conversations[g] = { var x = s.conversations[g]!; x.messages = [a, b, c]; x.outgoing = [item(.sent, nil, quote: q(3))]; return x }()
        _ = RowGroups.shared.rows(g, app: app); #expect(RowGroups.shared.picture(q(3), chat: g) == nil && RowGroups.shared.outside(quoting: q(3)) == 0, "原消息还没取到")
        func width(_ m: ChatMessage) -> CGFloat { NSHostingView(rootView: QuoteBlock(quote: m.quote!, chat: g).environment(app).environment(\.imageLoader, app.loader).fixedSize()).fittingSize.width }
        let bare = width(a)
        s.conversations[g]!.messages = [pic, a, b, c]; _ = RowGroups.shared.rows(g, app: app)
        #expect(RowGroups.shared.picture(q(3), chat: g) == s.mediaPath(url) && RowGroups.shared.outside(quoting: q(3)) != 0 && RowGroups.shared.hasOutside, "取到了：这个数变了，行会重画、重新量")
        #expect(RowGroups.shared.picture(q(4), chat: g) == nil && RowGroups.shared.picture(c.quote!, chat: g) == nil && RowGroups.shared.picture(q(3), chat: "别的群") == nil)
        #expect(abs(width(a) - bare - QuoteBlock.side - QuoteBlock.gap) < 0.6 && width(b) == bare, "正好多出小图和间距")
        app.loader.adopt(try #require(s.mediaPath(url)), try #require(NSImage(data: picture(60, 40))))
        // 表格里量的高度和画出来的一样
        let stand = ComposerStand(app, whole: true); defer { stand.window.close() }; stand.window.alphaValue = 0; stand.window.orderBack(nil); stand.view.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(300))
        let t = try #require(find(stand.view, NSTableView.self)); var seen = 0
        t.enumerateAvailableRowViews { r, i in guard let h = r.subviews.lazy.compactMap({ self.find($0, NSView.self) }).first else { return }; seen += 1; #expect(abs(h.fittingSize.height - r.frame.height) < 1.5 || h.fittingSize.height == 0, "第 \(i) 行") }
        #expect(seen > 0); try shot(stand.view, "quotes")
        // 再撤回：小图收掉
        let at = try #require(s.conversations[g]!.messages.firstIndex { $0.seq == 3 }); s.conversations[g]!.messages[at].recalled = true; s.conversations[g]!.messages[at].pieces = []; _ = RowGroups.shared.rows(g, app: app); #expect(RowGroups.shared.picture(q(3), chat: g) == nil)
    }
    /// 要看样子时设 AVE_CHAT_SHOTS=文件夹
    private func shot(_ v: NSView, _ name: String) throws {
        guard let dir = ProcessInfo.processInfo.environment["AVE_CHAT_SHOTS"] else { return }
        let c = try #require(CGContext(data: nil, width: Int(v.bounds.width * 2), height: Int(v.bounds.height * 2), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.scaleBy(x: 2, y: 2); (v.layer?.presentation() ?? v.layer)?.render(in: c)
        let img = try #require(c.makeImage()); try NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + "/\(name).png"))
    }
}
