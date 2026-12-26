import SwiftUI
import AppKit
import ChatCore

/// 截图是离屏画的，拍不到动画中间的样子：这里在动画途中每隔几毫秒读一次「屏幕上此刻」的位置打印出来，
/// 同时量主线程有没有长停顿。用法（都要先 open 一个会话）：
///   motion:open / back        打开最近一个发言人的资料 / 返回
///   motion:tap                快速开关好几次
///   motion:send=文字 / recv=文字 / burst / settle     自己发 / 别人发 / 连发三条 / 发完等正式消息换上来
///   motion:click=x,y          点资料页上的某处，看它怎么滑出去
///   motion:enter / esc / goto=名字   真的按回车发送 / 按 Esc 返回 / 从资料页去另一个会话
///   motion:info               打开（再来一次就收起）群资料
///   motion:folders / edit=分组名 / popped   打开（再来一次就收起）聊天分组页 / 再进这个分组的编辑页 / 退一层
///   motion:foldertap          分组页、编辑页快速开开关关，中途换标签页
///   motion:place              把分组栏换到另一边，量整个窗口挪动时的停顿（=图片路径：挪到一半画一张）
///   motion:drag=x1,y1,x2,y2,毫秒@图片路径   按住拖过去（拖分组排序用），快松手时按图层的样子画一张（路径可以不写）
///   motion:swipe=距离,毫秒     合成一次触控板横滑（负数往左；加 ,v 是竖滑）
///   motion:frame=毫秒@图片路径  发一条，在动画走到这个时间时按图层此刻的样子画一张（后面再加 @文字：改成别人说这句）
extension Probe {
    private struct Shot { var t: Double, cover: Double, pageX: Double, chatX: Double, shift: Double, rise: Double, fade: Double, wide: Double }

    static func slideView() -> SlideView? {
        func find(_ v: NSView) -> SlideView? { v as? SlideView ?? v.subviews.lazy.compactMap(find).first }
        return window?.contentView.flatMap(find)
    }
    /// 第几层滑动：0 是盖着聊天区的那一层，1 是编辑页盖着分组页的那一层
    private static func slide(_ level: Int) -> SlideView? { (0..<level).reduce(slideView()) { v, _ in v?.page as? SlideView } }
    private static func read(_ t0: CFTimeInterval, _ level: Int = 0) -> Shot {
        let sv = messageScroll(), table = sv?.documentView as? NSTableView
        func y(_ l: CALayer?) -> Double { (l?.presentation()?.value(forKeyPath: "transform.translation.y") as? Double) ?? 0 }
        var rise = 0.0, fade = 1.0
        table?.enumerateAvailableRowViews { v, _ in
            if v.layer?.animation(forKey: RowMotion.fadeKey) != nil || v.layer?.animation(forKey: RowMotion.shiftKey) != nil { rise = y(v.layer); fade = Double(v.layer?.presentation()?.opacity ?? 1) }
        }
        // 图层此刻真正画在哪（已经算上动画）
        let slide = slide(level), box = slide?.layer?.presentation()
        func x(_ v: NSView?) -> Double { v?.layer?.presentation().flatMap { l in box.map { Double(l.convert(l.bounds, to: $0).minX) } } ?? .nan }
        return Shot(t: (CACurrentMediaTime() - t0) * 1000, cover: slide?.cover ?? 0, pageX: x(slide?.page), chatX: x(slide?.subviews.first),
                    shift: y(table?.layer), rise: rise, fade: fade, wide: Double(sv?.contentView.bounds.width ?? 0))
    }
    /// 末尾第二条消息的上沿此刻画在屏幕上哪（离列表顶上多少点）：列表有没有跳，看它是不是连着走
    private static func lastRow() -> Double {
        guard let sv = messageScroll(), let t = sv.documentView as? NSTableView, t.numberOfRows > 4 else { return .nan }
        return Double(t.rect(ofRow: t.numberOfRows - 4).minY - sv.contentView.bounds.minY) + ((t.layer?.presentation()?.value(forKeyPath: "transform.translation.y") as? Double) ?? 0)
    }
    /// 一边走一边量。every：隔几次打印一行
    private static func sample(_ name: String, _ seconds: Double = 0.9, every: Int = 3, page: Bool, level: Int = 0, _ start: () -> Void) async {
        var shots: [Shot] = [], gaps: [Double] = [], bottoms: [Double] = []
        let t0 = CACurrentMediaTime(); start()
        var last = CACurrentMediaTime(); gaps.append((last - t0) * 1000)
        while CACurrentMediaTime() - t0 < seconds {
            try? await Task.sleep(for: .milliseconds(6))
            let now = CACurrentMediaTime(); gaps.append((now - last) * 1000)
            shots.append(read(t0, level)); bottoms.append(lastRow()); last = CACurrentMediaTime()
        }
        print("motion \(name)")
        // 停在原处不动的那些只打一行
        var said = ""
        for (i, s) in shots.enumerated() where i % every == 0 || i == shots.count - 1 {
            let same = page ? String(format: "%.0f %.0f", s.pageX, s.chatX) : String(format: "%.1f %.1f %.2f", s.shift, s.rise, s.fade)
            if same == said, i < shots.count - 1 { continue }
            said = same
            print(page ? String(format: "  %4.0f 毫秒  盖上 %.3f  那一页 x %4.0f  下面那层 x %4.0f  聊天区宽 %.0f", s.t, s.cover, s.pageX, s.chatX, s.wide)
                       : String(format: "  %4.0f 毫秒  整表下移 %6.1f  新气泡再下移 %5.1f  透明度 %.2f  倒数第二条在屏幕上 %5.1f", s.t, s.shift, s.rise, s.fade, bottoms[i]))
        }
        var left = 0; messageScroll()?.documentView.map { d in func walk(_ l: CALayer) { left += (l.animationKeys() ?? []).filter { $0.hasPrefix("ave.") }.count; l.sublayers?.forEach(walk) }; if let l = d.layer { walk(l) } }; for n in 0..<3 { slide(n)?.subviews.forEach { left += ($0.layer?.animationKeys() ?? []).filter { $0.hasPrefix("ave.") }.count } }
        // 前 60 毫秒是把页面 / 新行搭出来（动画还没起步或刚起步），后面才是走动画的时候，分开看
        var at = 0.0, first: [Double] = [], rest: [Double] = [], long: [String] = []
        for g in gaps { if at < 60 { first.append(g) } else { rest.append(g) }; if g > 32 { long.append(String(format: "第 %.0f 毫秒起 %.0f", at, g)) }; at += g }
        print(String(format: "  停顿：起步 60 毫秒内最长 %.0f；之后最长 %.0f，超过 32 毫秒的 %d 次（共 %d 次取样）%@。结束后剩下的动画 %d 个，那一页还在 %@", first.max() ?? 0, rest.max() ?? 0, rest.filter { $0 > 32 }.count, gaps.count, long.isEmpty ? "" : "：" + long.joined(separator: "，"), left, slide(level)?.page == nil ? "否" : "是"))
        fflush(stdout)
    }

    /// pages: → 右边盖着哪几页、焦点在哪个框、当前会话的草稿、各分组的名字（查焦点和 Esc 用）
    static func pages(_ app: AppModel) {
        let at = window.flatMap(PageFocus.view)
        print("PROBE 整页=\(app.ui.pages.map(\.key)) 焦点=\(at.map { "\(type(of: $0))" } ?? "-")\(at.map(SlideView.covers) == true ? "（被盖住）" : "") 草稿=\(app.store.selected.flatMap { app.store.drafts[$0] } ?? "") 分组=\(app.local.data.folders.map(\.name)) 通讯录=\(app.ui.contact ?? "-") 列表搜索=\(ChatListState.shared.query)"); fflush(stdout)
    }

    static func motion(_ arg: String, _ app: AppModel) async {
        let kv = arg.split(separator: "=", maxSplits: 1).map(String.init), v = kv.count > 1 ? kv[1] : "", store = app.store, ui = app.ui
        guard let id = store.selected, let who = store.conversations[id]?.messages.last(where: { $0.senderID != store.me && !$0.isTip })?.senderID else { return }
        func send(_ s: String) { store.drafts[id] = s; Task { await store.send() } }
        switch kv[0] {
        case "open": await sample("打开资料", page: true) { ui.profile = who }
        case "back": await sample("返回", page: true) { ui.profile = nil }
        case "info": await sample("群资料页", page: true) { ui.toggleInfo(id) }
        case "folders": await sample("聊天分组页", page: true) { ui.toggleFolders() }
        case "edit": if let f = app.local.data.folders.first(where: { $0.name.contains(v) }) { await sample("编辑「\(f.name)」", page: true, level: 1) { ui.openFolders(f.id) } }
        case "popped": await sample("退一层", page: true, level: max(0, ui.pages.count - 1)) { ui.back() }
        case "foldertap":
            guard let f = app.local.data.folders.first else { return }
            await sample("分组页快速开关", 2.2, every: 8, page: true) { Task {
                let steps: [() -> Void] = [{ ui.toggleFolders() }, { ui.openFolders(f.id) }, { ui.back() }, { ui.openFolders(f.id) }, { ui.closePages() }, { ui.openFolders() }, { ui.tab = .settings }, { ui.openFolders() }, { ui.tab = .chats }, { ui.openFolders(f.id) }, { ui.profile = who }, { ui.closePages() }]
                for (i, s) in steps.enumerated() { s(); try? await Task.sleep(for: .milliseconds([40, 90, 130, 60, 200, 20, 150, 80, 30, 110, 170, 0][i])) }
            } }
            print("  完：盖着 \(ui.pages.count) 页，标签=\(ui.tab)")
        case "place":
            // 改完当场就要在原来的位置上：头一帧不能先闪到终点
            func at() -> Double { slideView().map { v in Double(v.convert(v.bounds, to: nil).minX) } ?? 0 }
            func moving() -> Int { window?.contentView?.layer.map { l in var n = 0; func walk(_ l: CALayer, _ d: Int) { n += (l.animationKeys() ?? []).filter { $0.hasPrefix(RailSlide.key) }.count; if d < 4 { l.sublayers?.forEach { walk($0, d + 1) } } }; walk(l, 0); return n } ?? 0 }
            let before = at(); defer { print(String(format: "  内容区左沿 %.0f → %.0f，走完还剩 %d 个动画", before, at(), moving())) }
            await sample("换分组栏位置", page: true) { FolderActions.place(!app.settings.foldersOnTop, app, still: false); print("  挂上 \(moving()) 个动画"); if !v.isEmpty { Task { try? await Task.sleep(for: .milliseconds(70)); layerShot(v) } } }
        case "drag":
            let a = v.split(separator: "@", maxSplits: 1).map(String.init), p = (a.first ?? "").split(separator: ",").compactMap { Double($0) }
            guard p.count == 5 else { return }
            let from = CGPoint(x: p[0], y: p[1]), n = max(4, Int(p[4] / 10))
            await sample("拖过去", 0.9 + p[4] / 1000, every: 500, page: true) { Task {
                mouse(.leftMouseDown, from)
                for i in 1...n {
                    try? await Task.sleep(for: .milliseconds(10))
                    mouse(.leftMouseDragged, CGPoint(x: p[0] + (p[2] - p[0]) * Double(i) / Double(n), y: p[1] + (p[3] - p[1]) * Double(i) / Double(n)))
                }
                if a.count > 1 { try? await Task.sleep(for: .milliseconds(60)); layerShot(a[1]) }
                mouse(.leftMouseUp, CGPoint(x: p[2], y: p[3]))
            } }
            print("  顺序：\(app.local.data.folders.map(\.name).joined(separator: "、"))")
        case "tap":
            await sample("快速开关", 1.6, every: 6, page: true) { Task { for i in 0..<7 { ui.profile = i % 2 == 0 ? who : nil; try? await Task.sleep(for: .milliseconds([40, 90, 130, 60, 200, 20, 0][i])) }; ui.profile = nil } }
        case "send": await sample("自己发一条", page: false) { send(v.isEmpty ? "收到，我看一下" : v) }
        // 真的按一下回车（先用 draft: 写好几行）：看输入框从好几行缩回一行时列表跳不跳
        case "enter": await sample("输入框里按回车", page: false) { Task { await exec("key", "return", app) } }
        // 从资料页去另一个会话：资料页滑出去的同时下面换会话
        case "goto": if let g = store.groups.first(where: { $0.name.contains(v) }) { await sample("从资料页去「\(g.name)」", page: true) { ui.profile = nil; app.open(g.id) } }
        case "esc": await sample("按 Esc 返回", page: true) { Task { await exec("key", "escape", app) } }
        // 点一下资料页上的某处（x,y）：返回钮、发消息、共同的群
        case "click": let p = v.split(separator: ",").compactMap { Double($0) }; if p.count == 2 { await sample("点 \(v)", page: true) { Task { await exec("click", v, app) } }; print("  点完：profile=\(ui.profile ?? "无") 会话=\(store.group(store.selected)?.name ?? "-") 标签=\(ui.tab)") }
        case "recv": await sample("别人发一条", page: false) { DemoBackend.say(v.isEmpty ? "刚看到，我这边也是一样的" : v, in: id); Task { await store.poll() } }
        case "burst": await sample("连发三条", 1.0, page: false) { Task { for i in 1...3 { send("连着发第 \(i) 条"); try? await Task.sleep(for: .milliseconds(110)) } } }
        case "settle": await sample("发一条，等正式消息换上来", 2.2, every: 8, page: false) { send(v.isEmpty ? "这条会被正式消息换掉" : v) }
        case "swipe":
            let p = v.split(separator: ",").map(String.init), far = Double(p.first ?? "") ?? 400, ms = Double(p.count > 1 ? p[1] : "") ?? 200, up = p.count > 2
            await sample("触控板滑 \(v)", 0.8 + ms / 1000, every: 4, page: true) { Task { await swipe(far, ms, vertical: up) } }
        case "frame":
            let p = v.split(separator: "@", maxSplits: 2).map(String.init)
            guard p.count >= 2, let ms = Double(p[0]) else { return }
            if p.count > 2 { DemoBackend.say(p[2], in: id); Task { await store.poll() } } else { send("收到，我看一下，晚点把结果发到群里") }
            for _ in 0..<200 where !((messageScroll()?.documentView?.layer?.animationKeys() ?? []).contains(RowMotion.shiftKey)) { try? await Task.sleep(for: .milliseconds(1)) }
            try? await Task.sleep(for: .milliseconds(Int(ms))); let s = read(0); print(String(format: "motion frame：整表下移 %.1f 新气泡再下移 %.1f 透明度 %.2f", s.shift, s.rise, s.fade)); layerShot(p[1]); try? await Task.sleep(for: .seconds(2))
        default: print("PROBE 不认识的动画：\(arg)")
        }
    }

    /// 往内容区中间合成一串触控板事件（只进自己的事件队列，不动系统鼠标）
    private static func swipe(_ far: Double, _ ms: Double, vertical: Bool) async {
        guard let w = window, let h = w.contentView?.bounds.height else { return }
        let n = max(3, Int(ms / 8)), at = NSPoint(x: AppShell.listWidth + 300, y: h / 2)
        for i in 0...(n + 1) {
            guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: 0, wheel3: 0) else { return }
            let step = i > n ? 0 : far / Double(n + 1)
            e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            e.setDoubleValueField(vertical ? .scrollWheelEventPointDeltaAxis1 : .scrollWheelEventPointDeltaAxis2, value: step)
            e.setDoubleValueField(vertical ? .scrollWheelEventFixedPtDeltaAxis1 : .scrollWheelEventFixedPtDeltaAxis2, value: step)
            e.setIntegerValueField(.scrollWheelEventScrollPhase, value: i == 0 ? 1 : i > n ? 4 : 2)
            let p = w.convertPoint(toScreen: at); e.location = CGPoint(x: p.x, y: (NSScreen.screens.first?.frame.height ?? 0) - p.y)
            e.timestamp = CGEventTimestamp(ProcessInfo.processInfo.systemUptime * 1e9)
            if let ns = NSEvent(cgEvent: e) {
                NSApp.postEvent(ns, atStart: false)
            }
            try? await Task.sleep(for: .milliseconds(8))
        }
    }

    /// 按图层「此刻」的样子画（带着走到一半的位移和透明度）。毛玻璃画不出来，那几块是空的
    static func layerShot(_ path: String) {
        guard let root = front?.contentView?.superview, let l = root.layer?.presentation() ?? root.layer else { return }
        let size = root.bounds.size
        guard let ctx = CGContext(data: nil, width: Int(size.width * 2), height: Int(size.height * 2), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.scaleBy(x: 2, y: 2); l.render(in: ctx)
        if let img = ctx.makeImage() { try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path)) }
    }
}
