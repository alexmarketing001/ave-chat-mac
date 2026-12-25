import SwiftUI
import AppKit
import ChatCore

/// 截图检查：正文选字。坐标和 click 一样，是窗口里的点（左上角为原点）。
///   find:片段                打印屏幕上最靠下的那条带这几个字的消息里，这几个字画在哪（窗口坐标）
///   drag:片段A,片段B  或 drag:x1,y1,x2,y2     从 A 的开头按住拖到 B 的末尾（同一条消息里）
///   dragword:…               同上，不过是双击不放再拖（按词扩）
///   tclick:x,y / sclick:x,y  三击 / 按住 Shift 点一下。dclick、tclick、sclick、click 的 x,y 都可以先用 find 问
///   jitter:片段,dx,dy        在这几个字中间按下，手抖挪一点再松开，打印选中的和提示
///   cclick:片段              按住 Control 点（等于右键）
///   fieldall:                把输入框里的字全选（等于在那里按 ⌘A）
///   picked:                  打印现在选中的字
///   copykey: / copymenu:     按 ⌘C / 点菜单栏「编辑 › 拷贝」，打印会复制什么（截图检查时不动真的剪贴板）
extension Probe {
    /// 这几个字在窗口里画在哪几块。从最靠下的消息往上找
    static func locate(_ s: String) -> [CGRect] {
        guard let sv = messageScroll(), let t = sv.documentView as? MessageTableView, let d = t.dataSource as? MessageTableDriver, let h = window?.contentView?.bounds.height else { return [] }
        let seen = t.rows(in: sv.contentView.bounds)
        for i in (seen.lowerBound..<min(seen.upperBound, d.rows.count)).reversed() {
            let at = (PickSource.joined(d.rows[i]) as NSString).range(of: s)
            guard at.location != NSNotFound, let l = d.picker.layout(d.rows[i]) else { continue }
            let o = t.rect(ofRow: i).origin
            return l.frames(at).map { r in let w = t.convert(r.offsetBy(dx: o.x, dy: o.y), to: nil); return CGRect(x: w.minX, y: h - w.maxY, width: w.width, height: w.height) }
        }
        return []
    }
    private static func say(_ what: String) { let p = TextPicker.live?.picked; print("PROBE \(what)：" + (p.map { "「\($0.string.replacingOccurrences(of: "\n", with: "⏎"))」 行=\($0.row) 范围=\($0.range.location)+\($0.range.length)" } ?? "没有选中") + " 焦点=\(window?.firstResponder is ComposerTextView ? "输入框" : "别处")"); fflush(stdout) }

    static func pick(_ cmd: String, _ arg: String, _ app: AppModel) async {
        let n = arg.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        func rest(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        switch cmd {
        case "find": print("PROBE 「\(arg)」在 " + (locate(arg).map { String(format: "%.1f,%.1f 宽 %.1f 高 %.1f", $0.midX, $0.midY, $0.width, $0.height) }.joined(separator: " ｜ "))); fflush(stdout)
        case "drag", "dragword":
            var a = CGPoint.zero, b = CGPoint.zero
            if n.count == 4 { a = CGPoint(x: n[0], y: n[1]); b = CGPoint(x: n[2], y: n[3]) }
            else {
                let p = arg.split(separator: ",").map(String.init)
                guard let f = locate(p.first ?? "").first, let l = locate(p.last ?? "").last else { print("PROBE \(cmd)：屏幕上没有「\(arg)」"); return }
                a = CGPoint(x: f.minX + 1, y: f.midY); b = CGPoint(x: l.maxX - 1, y: l.midY)
            }
            let clicks = cmd == "drag" ? 1 : 2
            if clicks == 2 { mouse(.leftMouseDown, a); mouse(.leftMouseUp, a) }
            mouse(.leftMouseDown, a, clicks: clicks)
            for i in 1...8 { let k = Double(i) / 8; mouse(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k), clicks: clicks); await rest(0.02) }
            mouse(.leftMouseUp, b, clicks: clicks); await rest(0.4)
        case "tclick":
            guard let p = n.count == 2 ? CGPoint(x: n[0], y: n[1]) : locate(arg).first.map({ CGPoint(x: $0.midX, y: $0.midY) }) else { return }
            for i in 1...3 { mouse(.leftMouseDown, p, clicks: i); mouse(.leftMouseUp, p, clicks: i) }; await rest(0.4)
        case "sclick":
            guard let p = n.count == 2 ? CGPoint(x: n[0], y: n[1]) : locate(arg).last.map({ CGPoint(x: $0.maxX - 1, y: $0.midY) }) else { return }
            mouse(.leftMouseDown, p, flags: .shift); mouse(.leftMouseUp, p, flags: .shift); await rest(0.4)
        case "jitter":
            let p = arg.split(separator: ",").map(String.init)
            guard p.count == 3, let dx = Double(p[1]), let dy = Double(p[2]), let f = locate(p[0]).first else { return }
            let a = CGPoint(x: f.midX, y: f.midY), b = CGPoint(x: a.x + dx, y: a.y + dy)
            app.ui.toast = nil; mouse(.leftMouseDown, a); await rest(0.03); mouse(.leftMouseDragged, b); await rest(0.03); mouse(.leftMouseUp, b); await rest(0.4); say("手抖点「\(p[0])」，提示=\(app.ui.toast ?? "-")")
        case "cclick":
            guard let f = locate(arg).first else { return }
            let p = CGPoint(x: f.midX, y: f.midY)
            app.ui.toast = nil; mouse(.leftMouseDown, p, flags: .control); mouse(.leftMouseUp, p, flags: .control); await rest(0.5); say("Control 点「\(arg)」，菜单=\(app.ui.menu != nil)，提示=\(app.ui.toast ?? "-")")
        case "fieldall": (window?.firstResponder as? NSTextView)?.selectAll(nil); await rest(0.3); say("输入框里全选了 \((window?.firstResponder as? NSTextView)?.selectedRange().length ?? 0) 个字")
        case "copykey":
            app.ui.toast = nil
            guard let w = window, let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: "c", charactersIgnoringModifiers: "c", isARepeat: false, keyCode: 8) else { return }
            NSApp.postEvent(e, atStart: false); await rest(0.3); say("按 ⌘C，提示=\(app.ui.toast ?? "-")")
        case "copymenu":
            app.ui.toast = nil
            guard let main = NSApp.mainMenu else { return }
            // 照着系统点开菜单的步骤走一遍：先说菜单开了，再各自刷新、判断灰不灰
            NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: main)
            let mine = #selector(CopyMenu.copyPicked), plain = #selector(NSText.copy(_:))
            guard let m = (CopyMenu.find(main, mine) ?? CopyMenu.find(main, plain))?.menu else { print("PROBE 菜单里没有「拷贝」"); return }
            m.delegate?.menuNeedsUpdate?(m); m.delegate?.menuWillOpen?(m); m.update()
            guard let it = CopyMenu.find(main, mine) ?? CopyMenu.find(main, plain) else { return }
            let took = it.action == mine, on = it.isEnabled
            if on { m.performActionForItem(at: m.index(of: it)) }
            NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: main); await rest(0.3)
            say("菜单「\(it.title)」\(on ? "能点" : "是灰的")，复制的是\(took ? "消息里选中的" : "输入框里的")，提示=\(app.ui.toast ?? "-")，还回去=\(CopyMenu.find(main, mine) == nil)")
        default: say("选中")
        }
    }
}
