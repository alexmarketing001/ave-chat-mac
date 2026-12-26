import SwiftUI
import AppKit
import ChatCore

/// 列表宽度、左右滑、预览、分类搜索、密码锁的截图检查命令：
/// - listwidth:340 / narrow / reset → 当作把列表右边那条线拖到这么宽、拖到只剩头像、双击复位；frame: 打印现在多宽、是哪种
/// - show:名字 → 点开列表里的这个会话（单栏时聊天滑进来）；tolist: → 回到列表；slimsearch: → 头像列里点搜索
/// - reveal:名字,位移 → 这一行滑出去这么多点，停在手里（左滑是负数）；reveal:名字,位移,go 松手；reveal:off 收回
/// - carry:名字,分组名 → 当作把会话拖到这个分组上，停在手里；carry:go 松手
/// - peek:名字 → 打开预览；peek:off 收起
/// - kind:photo / video / link / voice / file / chats → 搜索里选这一类；from:n → 群内搜索只看最近第 n 个说话的人
/// - lock:set=密码 设好；lock:now 锁上；lock:try=密码 输一次；lock:type=字 只填不交；lock:forget 点「忘记密码」；lock:panel=set / change / off 打开面板；lock: 打印状态
extension Probe {
    /// 回 true：这条命令归这里管，已经做了
    static func side(_ cmd: String, _ arg: String, _ app: AppModel) async -> Bool {
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        func find(_ s: String) -> String? { app.store.groups.first { $0.name.contains(s) }?.id }
        let ui = app.ui, f = ui.frame, parts = arg.split(separator: ",").map(String.init), kv = arg.split(separator: "=", maxSplits: 1).map(String.init), v = kv.count > 1 ? kv[1] : ""
        switch cmd {
        case "listwidth":
            if arg == "reset" { f.restore(app.settings) } else { f.drag(to: arg == "narrow" ? 0 : CGFloat(Double(arg) ?? 316)); f.drop(app.settings) }
            await wait(0.6)
        case "frame": print("PROBE 列表宽=\(Int(f.box.list)) 样子=\(f.box.mode) 盖着=\(f.detail) 展开搜索=\(f.peeking)"); fflush(stdout)
        // hit:x,y → 这个点上鼠标归哪个视图，它在窗口里占哪一块
        case "hit":
            let n = arg.split(separator: ",").compactMap { Double($0) }
            if n.count == 2, let (w, at) = target(CGPoint(x: n[0], y: n[1])), let root = w.contentView?.superview, let v = root.hitTest(root.convert(at, from: nil)) { let r = v.convert(v.bounds, to: nil); print("PROBE \(arg) 归 \(type(of: v)) 横着从 \(r.minX) 到 \(r.maxX)"); fflush(stdout) }
        case "show": if let id = find(arg) { app.open(id); await wait(1) }
        case "tolist": ui.toList(); await wait(0.7)
        case "slimsearch": ui.searchTick += 1; await wait(0.7)
        case "reveal":
            let r = RowReveal.shared
            guard arg != "off", let id = find(parts.first ?? "") else { r.close(); await wait(0.6); return true }
            r.begin(id, width: f.box.list - 16, acts: RevealAct.pair(id, app)); r.drag(CGFloat(Double(parts.count > 1 ? parts[1] : "") ?? -100))
            if parts.count > 2 { r.release(speed: 0, cancelled: false) }
            await wait(0.6)
        case "carry":
            let c = ChatCarry.shared
            if arg == "go" { c.end(app); await wait(0.5); return true }
            guard parts.count > 1, let id = find(parts[0]), let folder = (ChatListLogic.folderOrder(app.local.data) + ["archived"]).first(where: { ChatListLogic.folderName($0, app.local.data).contains(parts[1]) }), let p = c.middle(of: folder) else { print("PROBE carry：没有这个会话或分组"); return true }
            print("PROBE carry 到 \(Int(p.x)),\(Int(p.y)) 那里是 \(c.target(p) ?? "-")"); fflush(stdout)
            c.move(id, by: CGSize(width: 60, height: 0), at: p, pin: false, app); await wait(0.4)
        case "peek": if arg == "off" { ChatPeek.shared.close() } else if let id = find(arg) { ChatPeek.shared.open(id, app, from: RevealListener.V.middle(of: id)) }; await wait(1)
        case "kind": if let k = SearchKind(rawValue: arg) { ChatListState.shared.kind = k; await wait(0.8) }
        case "from":
            guard let id = app.store.selected else { return true }
            let l = ChatSearch.speakers(app.store.conversations[id]?.messages ?? []), n = Int(arg) ?? 1
            if ui.chatSearch == nil { ui.chatSearch = "" }; if l.indices.contains(n - 1) { ui.chatSearchFrom = l[n - 1] }; await wait(0.6)
        case "lock":
            let l = app.lock
            switch kv.first ?? "" {
            case "set": _ = await l.put(v)
            case "now": l.lock()
            case "try": await l.unlock(v)
            case "type": (window?.firstResponder as? NSTextInputClient)?.insertText(v, replacementRange: NSRange(location: NSNotFound, length: 0))
            case "forget": app.forgetPass()
            case "finger": l.touch = v != "off"
            case "panel": ui.sheet = PassStep(rawValue: v).map(SheetKind.passcode)
            default: print("PROBE 密码锁=\(l.on) 锁着=\(l.locked) 提示=\(l.note) 还要等=\(l.wait()) 登录=\(app.store.phase) 焦点=\(window?.firstResponder.map { "\(type(of: $0))" } ?? "-")"); fflush(stdout)
            }
            await wait(0.6)
        default: return false
        }
        return true
    }
}
