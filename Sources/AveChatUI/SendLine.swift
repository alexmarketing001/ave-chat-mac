import AppKit
import ChatCore

/// 点了发送、还排着队没轮到、会话里又看不出来的条数：转发、全部重发都是一条有了结果再发下一条。
/// 一次发好几张图的不记在这里：它们已经摆在会话里了，ChatStore.sending 数得到，再记就重了。
/// 只用来在退出时问一句（见 QuitAsk）：没轮到的退出就没了
@MainActor final class SendLine {
    static let shared = SendLine()
    private(set) var left = 0
    /// 一批里还没轮到的。轮到一条去掉一条；半路停了，close 把剩下的一起去掉
    @MainActor final class Hold {
        private let line: SendLine
        private var n = 0
        init(_ line: SendLine) { self.line = line }
        func add(_ k: Int) { n += k; line.left += k }
        func take() { if n > 0 { n -= 1; line.left -= 1 } }
        func close() { line.left -= n; n = 0 }
    }
    func hold(_ n: Int) -> Hold { let h = Hold(self); h.add(n); return h }
}

/// 还没发完就退出：先问一句。确认框开着的时候接着发，发完了再点退出也没事
@MainActor enum QuitAsk {
    static func left(_ store: ChatStore, line: SendLine? = nil) -> Int { (line ?? .shared).left + store.sending }
    /// 回真 = 可以直接退。quit：点了「仍然退出」以后做什么
    static func pass(_ app: AppModel, line: SendLine? = nil, confirm: ConfirmCenter? = nil, quit: @escaping () -> Void) -> Bool {
        let n = left(app.store, line: line)
        guard n > 0 else { return true }
        // 确认框画在主窗口里，面板、右键菜单开着会挡住它
        app.ui.sheet = nil; app.ui.menu = nil
        (confirm ?? .shared).ask(ConfirmRequest(title: "还有 \(n) 条没发完", detail: "现在退出，没发完的就不发了，重新打开也找不回来。", ok: "仍然退出", danger: true, then: quit))
        return false
    }
}
