import SwiftUI
import AppKit
import ChatCore

/// 消息区的截图检查命令。要加就写在下面的 switch 里，并在这里写一行怎么用：
/// swipe:x,y,多远[,hold] 在这一点上左滑这么远（hold = 停在那里不松手）；floatday: 让浮动日期露出来停住；fail:几条 在当前会话里塞几条没发出去的；
/// shiftpick:序号,序号 按住 Shift 从前一条选到后一条；arm: 多选条等着确认删除；page:-1 / page:1 翻一屏；findtext:词 群内搜索并等它跳到；
/// faces: 浮着的头像在哪；sweep:x1,y1,x2,y2[,hold] 按住拖着连选；calendar: 打开「跳到某一天」；goday:几天前 真的去找那天；
/// reactfly:表情[,图片路径] 给最后一条加回应并飞过去（图是飞到一半时按图层画的）；dust:几条[,毫秒,图片路径] 仅本机删掉末尾几条，过这么久按碎屑此刻的样子单独画一张；
/// reedit:[ask] 撤回自己最后一条并把原文放回来（ask = 只弹确认框）；fly:文字,毫秒,图片路径[,layer] 发一条，飞到这个时刻时定住拍真窗口（layer = 锁着屏时按图层画）
extension Probe {
    /// 回 true：这条命令归这里管，已经做了
    static func rows(_ cmd: String, _ arg: String, _ app: AppModel) async -> Bool {
        let driver = MenuAnchor.table(in: MenuAnchor.window)?.dataSource as? MessageTableDriver, chat = app.store.selected ?? ""
        func pause(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        switch cmd {
        case "swipe":
            let n = arg.split(separator: ",").map(String.init), v = n.compactMap(Double.init)
            guard let d = driver, v.count >= 3, let h = MenuAnchor.window?.contentView?.bounds.height, let r = d.row(under: NSPoint(x: v[0], y: h - v[1]))?.0 else { return true }
            d.swipe.begin(r.id); for i in 1...20 { d.swipe.drag(v[2] * Double(i) / 20); await pause(0.012) }
            if n.last != "hold" { d.swipe.release(cancelled: true) }
            await pause(0.4); return true
        case "floatday": driver?.floating.nudge(); await pause(0.3); print("PROBE 浮动日期「\(driver?.floating.label ?? "")」\(driver?.floating.frame.map { "\($0)" } ?? "没出来") 滚到 \(driver?.scroll.contentView.bounds.minY ?? -1)"); return true
        case "fail":
            for i in 1...max(1, Int(arg) ?? 1) { await app.store.post("失败的一条 \(i)", to: chat) }
            await pause(0.3); return true
        case "shiftpick":
            let n = arg.split(separator: ",").compactMap { Int($0) }
            if n.count == 2 { MenuActions.pick(n[0], chat, app); MenuActions.pick(n[1], chat, app, shift: true) }
            await pause(0.5); return true
        case "arm": MenuActions.askHide(chat, app); await pause(0.2); return true
        case "page": NotificationCenter.default.post(name: .chatPage, object: Int(arg) ?? 1); await pause(0.5); return true
        case "faces": print("PROBE 浮着的头像 \(driver?.faces.who ?? "没有") \(driver?.faces.frame.map { "\($0)" } ?? "")"); return true
        case "sweep":
            let n = arg.split(separator: ",").map(String.init), v = n.compactMap(Double.init)
            guard let d = driver, v.count == 4, let h = MenuAnchor.window?.contentView?.bounds.height else { return true }
            let a = NSPoint(x: v[0], y: h - v[1]), b = NSPoint(x: v[2], y: h - v[3]), took = d.sweep.down(a, clicks: 1, shift: false)
            for i in 1...20 { d.sweep.drag(NSPoint(x: a.x + (b.x - a.x) * Double(i) / 20, y: a.y + (b.y - a.y) * Double(i) / 20)); await pause(0.012) }
            if n.last != "hold" { d.sweep.up(b) }
            await pause(0.4); print("PROBE 拖着连选 接了=\(took) 选中 \(app.ui.selection.sorted())"); return true
        case "calendar": RowPanelState.shared.open(.calendar(chat: chat)); await pause(0.6); return true
        case "goday":
            let day = Calendar.current.date(byAdding: .day, value: -(Int(arg) ?? 3), to: Date())!
            RowPanelState.shared.open(.calendar(chat: chat)); await pause(0.3); let t0 = CACurrentMediaTime()
            DayJump.shared.go(DayMonth(day), Calendar.current.component(.day, from: day), in: chat, app)
            while DayJump.shared.busy != nil { await pause(0.05) }
            print(String(format: "PROBE 找那天用了 %.1f 秒，单独摆出来=\(app.store.conversations[chat]?.aside == true)，提示「\(app.ui.toast ?? "")」", CACurrentMediaTime() - t0)); await pause(1); return true
        case "reactfly":
            guard let d = driver, let w = MenuAnchor.window, let m = app.store.conversations[chat]?.messages.last(where: { !$0.recalled && !$0.isTip }), let i = d.rows.firstIndex(where: { $0.id == "m\(m.seq)" }) else { return true }
            let r = d.table.convert(d.table.rect(ofRow: i), to: nil)
            let q = arg.split(separator: ",").map(String.init), e = q.first ?? "👍"
            EmojiFlight.shared.aim(chat, m.seq, e, from: NSPoint(x: r.midX, y: r.maxY + 120), in: w); MenuActions.react(e, chat: chat, seq: m.seq, app)
            var seen = 0; for _ in 0..<40 { await pause(0.01); if seen == 0, EmojiFlight.shared.flying > 0 { seen = 1; if q.count > 1 { await pause(0.13); layerShot(q[1]) } } }
            print("PROBE 飞过 \(seen) 个，还在飞 \(EmojiFlight.shared.flying)")
            return true
        case "dust":
            let n = arg.split(separator: ",").map(String.init), ms = (app.store.conversations[chat]?.messages ?? []).filter { !$0.recalled && !$0.isTip }.suffix(Int(n.first ?? "") ?? 1)
            Dust.shared.warm(); for _ in 0..<100 where Dust.shared.kit == nil { await pause(0.02) }
            MenuActions.hide(chat, ms.map(\.seq), app); await pause(0.06)
            let v = driver?.table.subviews.lazy.compactMap { $0 as? DustView }.first
            print("PROBE 碎屑 \(DustView.alive) 层，位置 \(v.map { "\($0.frame)" } ?? "没有")")
            if n.count > 2, let s = v?.still((Double(n[1]) ?? 400) / 1000) { pixels(s, n[2]) }
            return true
        case "reedit":
            guard let m = app.store.conversations[chat]?.messages.last(where: { $0.senderID == app.store.me && Reedit.fits($0) }) else { print("PROBE 没有自己发的字"); return true }
            if arg == "ask" { Reedit.ask(m, in: chat, app) } else { print("PROBE 撤回并编辑 \(await Reedit.run(m, in: chat, app)) 草稿「\(app.store.drafts[chat] ?? "")」") }
            await pause(0.5); return true
        case "fly":
            let n = arg.split(separator: ",").map(String.init); guard n.count >= 3, let d = driver else { return true }
            app.store.drafts[chat] = n[0]; app.ui.focusTick += 1; await pause(0.5); SendFlight.held = (Double(n[1]) ?? 100) / 1000
            await exec("key", "return", app); await pause(0.7)
            print("PROBE 飞着 \(d.sends.rows) \(d.sends.stages.first.map { v in "\(String(describing: v.superview.map { type(of: $0) })) \(v.frame) \(v.isHidden) \(String(describing: v.layer?.superlayer)) \(v.layer?.presentation() != nil)" } ?? "") \(d.sends.stages.first?.layer?.sublayers?.map { "\($0.presentation()?.frame ?? .zero)" } ?? [])"); n.count > 3 ? layerShot(n[2]) : await winShot(n[2]); SendFlight.held = nil; d.sends.cancel(); return true
        case "findtext": app.ui.chatSearch = arg; await pause(1.2); return true
        default: return false
        }
    }
    /// 把不上屏画出来的碎屑垫上灰底存成图
    private static func pixels(_ s: (bytes: [UInt8], width: Int, height: Int), _ path: String) {
        guard let ctx = CGContext(data: nil, width: s.width, height: s.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let p = CGDataProvider(data: Data(s.bytes) as CFData), let img = CGImage(width: s.width, height: s.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: s.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), provider: p, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return }
        let all = CGRect(x: 0, y: 0, width: s.width, height: s.height)
        ctx.setFillColor(gray: 0.82, alpha: 1); ctx.fill(all); ctx.draw(img, in: all)
        if let out = ctx.makeImage() { try? NSBitmapImageRep(cgImage: out).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path)) }
    }
}
