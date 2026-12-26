import SwiftUI
import AppKit
import ChatCore

/// 消息区的截图检查命令。要加就写在下面的 switch 里，并在这里写一行怎么用：
/// swipe:x,y,多远[,hold] 在这一点上左滑这么远（hold = 停在那里不松手）；floatday: 让浮动日期露出来停住；fail:几条 在当前会话里塞几条没发出去的；
/// shiftpick:序号,序号 按住 Shift 从前一条选到后一条；arm: 多选条等着确认删除；page:-1 / page:1 翻一屏；findtext:词 群内搜索并等它跳到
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
        case "findtext": app.ui.chatSearch = arg; await pause(1.2); return true
        default: return false
        }
    }
}
