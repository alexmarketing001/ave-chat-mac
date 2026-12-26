import AppKit
import SwiftUI
import Testing
@testable import ChatCore
@testable import AveChatUI

// 几组改动合到一起以后复查出来的漏洞：动画半路被打断时留下的位移和遮罩、同一句提示连着来、分组菜单白算

/// 高度写在 time 里：「h40」就是 40 点高
private func row(_ n: Int, _ h: Int = 60) -> Row {
    .message(ChatMessage(try! JSONValue(data: Data(#"{"msg_seq":\#(n),"sender_user_id":"b","sent_at":5,"body":[{"type":"text","text":"x"}]}"#.utf8))), mine: false, joined: false, time: "h\(h)", atMe: false)
}
private final class Clock { var t: CFTimeInterval = 1000 }
@MainActor private func make(_ r: [Row]) -> (MessageTableDriver, NSWindow, Clock) {
    Motion.forced = false
    let d = MessageTableDriver(), k = Clock(); d.clock = { k.t }
    d.view = { r in if case let .message(_, _, _, t, _) = r { return AnyView(Color.gray.frame(height: CGFloat(Int(t.dropFirst()) ?? 60))) }; return AnyView(Color.gray.frame(height: 30)) }
    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 400), styleMask: [.borderless], backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false; w.contentView!.wantsLayer = true; d.scroll.frame = w.contentView!.bounds; w.contentView!.addSubview(d.scroll); w.contentView!.layoutSubtreeIfNeeded()
    d.update(r, toEnd: 0); w.contentView!.layoutSubtreeIfNeeded(); d.table.layoutSubtreeIfNeeded(); k.t += 5
    return (d, w, k)
}
@MainActor private func ready() async -> AppModel { setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1); let app = AppModel(); await app.store.start(); return app }

@MainActor @Suite(.serialized) struct 动画半路被打断 {
    @Test func 左滑到一半那条被撤掉_行视图不留在偏着的地方() throws {
        let (d, w, _) = make((1...5).map { row($0) }), i = 2
        let v = try #require(d.table.rowView(atRow: i, makeIfNecessary: true))
        d.swipe.begin("m3"); d.swipe.drag(80); #expect(v.layer?.animation(forKey: SwipeReply.key) != nil)
        d.update([1, 2, 4, 5].map { row($0) }, toEnd: 0)
        #expect(d.swipe.row == nil && v.layer?.animation(forKey: SwipeReply.key) == nil, "这个视图还会拿去画别的消息")
        d.table.enumerateAvailableRowViews { v, _ in #expect(v.layer?.animation(forKey: SwipeReply.key) == nil) }; _ = w
    }
    @Test func 左滑到一半整页换掉_滚走了也不留() throws {
        let (d, w, _) = make((1...60).map { row($0) }), v = try #require(d.table.rowView(atRow: 58, makeIfNecessary: true))
        d.swipe.begin("m59"); d.swipe.drag(80); #expect(v.layer?.animation(forKey: SwipeReply.key) != nil)
        d.go(0); d.table.layoutSubtreeIfNeeded(); d.table.enumerateAvailableRowViews { v, i in #expect(d.rows.indices.contains(i) && d.rows[i].id == "m59" || v.layer?.animation(forKey: SwipeReply.key) == nil) }
        d.update((200...205).map { row($0) }, toEnd: 0); d.table.layoutSubtreeIfNeeded()
        #expect(d.swipe.row == nil && v.layer?.animation(forKey: SwipeReply.key) == nil); _ = w
    }
    @Test func 变高刚走完又来一次改动_遮罩不留在行上() {
        let old = (1...5).map { row($0) }, (d, w, k) = make(old)
        for i in 0..<5 { _ = d.table.rowView(atRow: i, makeIfNecessary: true) }
        var new = old; new[2] = row(3, 100); d.update(new, toEnd: 0)
        var masks = 0; d.table.enumerateAvailableRowViews { v, _ in if v.layer?.mask != nil { masks += 1 } }; #expect(masks == 1)
        // 走完了、收尾那一下还没轮到，又变了一次，而且这一次不走动画（开了减弱动态效果）
        k.t += 1; Motion.forced = true; new[2] = row(3, 160); d.update(new, toEnd: 0); Motion.forced = false
        d.table.enumerateAvailableRowViews { v, i in #expect(v.layer?.mask == nil, "第 \(i) 行：旧遮罩还在的话，长出来的那截看不见") }; _ = w
    }
}

@MainActor @Suite struct 合并后的零碎 {
    @Test func 同一句提示连着来两次_第二次重新数时间() async {
        let app = await ready(); app.toast("已在本机删除 1 条消息", button: "撤销") {}; let a = app.ui.toastTick
        app.toast("已在本机删除 1 条消息", button: "撤销") {}; #expect(app.ui.toastTick == a + 1 && app.ui.toastButton?.title == "撤销")
        app.ui.toast = nil; #expect(app.ui.toastTick == a + 1, "收掉不算")
    }
    @Test func 资料页顶栏只在那一小段里跟着动_名字后量出来也对得上() {
        let h = PageHead(); h.scrolled(900); #expect(h.pose == PageHeadMath.Pose(), "还不知道名字在哪：不画")
        // 名字比滚动位置来得晚：马上补上，不等下一次滚动
        h.measured(CGRect(x: 0, y: 148, width: 100, height: 24)); #expect(h.pose.nameY == PageHeadMath.nameAt && h.pose.opacity == 1)
        let end = h.offset; h.scrolled(1200); #expect(h.offset == end, "过了那一段不再写，顶栏不重画"); h.scrolled(0); #expect(h.pose.opacity == 0)
    }
    @Test func 跨月连选_拖的时候才去问各个月在哪() {
        let pic = { (n: Int) in Contacts.Media(id: "\(n)", seq: n, thumb: "", full: "", video: false, seconds: 0, sender: "a", at: n) }
        let l = [Contacts.Month(id: 2, title: "", items: [pic(4), pic(3)]), Contacts.Month(id: 1, title: "1月", items: [pic(2), pic(1)])]
        let root = SweepPlace.V(frame: NSRect(x: 0, y: 0, width: 700, height: 600))
        let w = NSWindow(contentRect: root.frame, styleMask: [.borderless], backing: .buffered, defer: false); w.isReleasedWhenClosed = false; w.contentView = root; defer { w.close() }
        let s = InfoSweep(), ui = UIState(); ui.mediaPicking = true
        for (i, m) in l.enumerated() { let v = SweepPlace.V(frame: NSRect(x: 20, y: 100 + 200 * CGFloat(i), width: 600, height: 119)); root.addSubview(v); s.put(v, for: m.id) }
        // 位置是相对按下去的那个月的格子算的：第二张按下，往下 200 点就到了下个月的同一格
        s.drag(CGPoint(x: 125, y: 10), CGPoint(x: 125, y: 210), in: l[0].id, l, ui)
        let ids = l.flatMap { $0.items.map(\.id) }; #expect(ui.mediaPicked == Set(ids[1...3]))
        s.drag(CGPoint(x: 125, y: 10), CGPoint(x: 5, y: 10), in: l[0].id, l, ui); #expect(ui.mediaPicked == Set(ids[0...1]), "往回拖")
    }
    @Test func 图片淡进来由图层自己走_走完换回普通的图() async throws {
        let app = await ready()
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 60, height: 60), styleMask: [.borderless], backing: .buffered, defer: false); w.isReleasedWhenClosed = false; w.alphaValue = 0; w.ignoresMouseEvents = true; defer { w.close() }
        func find(_ v: NSView) -> FadeInImage.V? { v as? FadeInImage.V ?? v.subviews.lazy.compactMap(find).first }
        var v: FadeInImage.V?, got: CABasicAnimation?
        // 淡入只有零点几秒，电脑忙的时候等看到它已经放完了：没赶上就换一张图再来
        for _ in 0..<8 where got == nil {
            let path = try #require(app.store.mediaPath("https://\(DemoMsg.mediaHost)/fade\(UUID().uuidString.prefix(5))_64x32.png"))
            w.contentView = NSHostingView(rootView: RemoteImage(path: path) { Color.green }.environment(\.imageLoader, app.loader).frame(width: 60, height: 60)); w.orderBack(nil)
            for _ in 0..<400 { v = find(w.contentView!); if v != nil { break }; try await Task.sleep(for: .milliseconds(5)) }
            got = v?.layer?.animation(forKey: FadeInImage.key) as? CABasicAnimation
        }
        let l = try #require(v?.layer), a = try #require(got)
        #expect(a.fromValue as? Int == 0 && a.toValue as? Int == 1 && a.duration == (Motion.reduced ? Motion.Time.fade : Motion.Time.row) && l.opacity == 1 && l.contents != nil)
        w.contentView!.layoutSubtreeIfNeeded(); let f = try #require(v).frame; #expect(abs(f.height - 60) < 1 && abs(f.width - 120) < 1, "和普通的图一样铺满、比例不变")
        try await Task.sleep(for: .milliseconds(500)); #expect(find(w.contentView!) == nil)
    }
    @Test func 输入框还没长到时不把露出来的部分当成新的() throws {
        let box = ComposerBox(), tv = ComposerTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 60)); box.scroll.documentView = tv
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 200), styleMask: [.borderless], backing: .buffered, defer: false); w.isReleasedWhenClosed = false; defer { w.close() }
        box.clipsToBounds = true; w.contentView!.addSubview(box); box.frame = NSRect(x: 0, y: 0, width: 200, height: 20); box.final = NSSize(width: 200, height: 60)
        #expect(tv.visibleRect.height == 60, "外框才 20 高，字已经按 60 高整块画好，长高的过程里不用再画")
        box.setFrameSize(NSSize(width: 200, height: 45)); #expect(tv.visibleRect.height == 60)
    }
    @Test func 多选的圈在最右边_不压着字() async throws {
        let app = await ready(), pad = MessageTableDriver.side; app.ui.selecting = true; app.ui.selection = [3]
        let v = NSHostingView(rootView: RowView(row: row(3), chat: "c").environment(app).environment(\.imageLoader, app.loader).padding(.horizontal, pad).frame(width: 440).background(Color.white))
        v.appearance = NSAppearance(named: .aqua); v.frame = NSRect(origin: .zero, size: v.fittingSize); v.layoutSubtreeIfNeeded()
        let w = NSWindow(contentRect: v.frame, styleMask: [.borderless], backing: .buffered, defer: false); w.isReleasedWhenClosed = false; w.contentView = v; defer { w.close() }
        try await Task.sleep(for: .milliseconds(300)); let rep = try #require(v.bitmapImageRepForCachingDisplay(in: v.bounds)); v.cacheDisplay(in: v.bounds, to: rep)
        // 实心的圈比整行那层浅底深得多。沿中线找它从哪到哪（避开里面白色的勾：看圈的最外沿）
        let k = CGFloat(rep.pixelsWide) / v.bounds.width
        let dark = (Int(200 * k)..<rep.pixelsWide).filter { (rep.colorAt(x: $0, y: rep.pixelsHigh / 2)?.usingColorSpace(.deviceRGB)?.redComponent ?? 1) < 0.5 }.map { CGFloat($0) / k }
        let left = try #require(dark.first), right = try #require(dark.last)
        #expect(abs(right - (440 - SelectCover.edge)) < 2 && abs(right - left - CheckMark.side) < 3)
    }
    @Test func 分组菜单平时不算() async throws {
        let app = await ready(); app.local.data.folders = [.init(id: "f1", name: "甲"), .init(id: "f2", name: "乙")]
        let h = NSHostingView(rootView: FolderRail().environment(app).environment(\.imageLoader, app.loader).frame(width: 80, height: 600)); h.frame = NSRect(x: 0, y: 0, width: 80, height: 600)
        let n = FolderMenu.built; h.layoutSubtreeIfNeeded(); app.local.data.folders[0].name = "丙"; h.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(50))
        #expect(FolderMenu.built == n, "点开才算")
    }
}
