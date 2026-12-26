import SwiftUI
import AppKit
import ChatCore

/// 会话列表、分组、标签栏、快捷键的截图检查命令：
/// - offline: → 摆出连不上服务器的样子（左下角的圆钮、顶栏第二行）；offline:wait 电脑没网；offline:update 刚连上正在补；offline:open 圆钮展开着
/// - archive:名字 → 归档名字里带这几个字的会话（下面出撤销条）；undo: 点「撤销」
/// - recent:名字,名字 → 当作刚打开过这几个；switcher:n → 打开 ⌃Tab 切换器，再往后挪 n 个；switcher:go 松开
/// - words:词,词 → 摆出最近搜过的词；searchfocus: → 光标进搜索框
/// - mute:名字,小时 → 定时免打扰；draft2:名字,字 → 给别的会话放草稿
/// - dropin:名字,张数 → 当作把几张图拖到这个会话的行上松了手；sendpics: → 把待发区里的图发出去（演示数据）
/// - listframes:名字 → 这个会话来一条新消息，接着每一帧打印选中那一行的底在哪，看它怎么让位
/// - holddrag:x,y,x,y → 按住 0.35 秒再拖过去松手；后面多写一个数就先不松，截完图用 letgo:x,y 松开
/// - addchats:分组名 → 从右键菜单点「添加会话」；listperf:每步几点 → 会话列表来回滚，量每一帧用多久、花多少指令（指令数不受别的程序影响）
/// - chord:修饰键,键码,字 → 按一次组合键（c ⌃、o ⌥、s ⇧、m ⌘，例 chord:m,18,1 是 ⌘1）；松开 ⌃ 用 chord:up
/// - cost:名字 → 从上一次 cost: 到现在，主线程用了多久、整个进程花了多少指令；比较两个版本快慢用（指令数不受机器忙闲影响）
/// - liststate: → 打印分组、选中的会话、列表滚到哪、搜索词、焦点在哪
extension Probe {
    private static var spent = (0.0, 0.0)
    /// 主线程到现在用了多少毫秒，整个进程花了多少百万条指令
    private static func used() -> (Double, Double) {
        var r = rusage_info_v4(); _ = withUnsafeMutablePointer(to: &r) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) } }
        return (Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e6, Double(r.ri_instructions) / 1e6)
    }
    /// 回 true：这条命令归这里管，已经做了
    static func list(_ cmd: String, _ arg: String, _ app: AppModel) async -> Bool {
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        func find(_ s: String) -> String? { app.store.groups.first { $0.name.contains(s) }?.id }
        let store = app.store
        let parts = arg.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        switch cmd {
        case "offline": app.settings.setFlag("probe.offline", arg != "off"); app.settings.extra["probe.offline.as"] = arg; if arg == "open" { app.settings.setFlag("probe.offline.open", true) }; await wait(0.6)
        case "archive": if let id = find(arg) { ListActions.archive(id, app); await wait(0.5) }
        case "undo": UndoCenter.shared.undo(); await wait(0.5)
        case "recent": for n in parts.reversed() { if let id = find(n) { RecentChats.shared.note(id) } }
        case "switcher":
            if arg == "go" { SwitcherKeys.commit(app) } else { QuickSwitcher.shared.press(back: false, RecentChats.shared.chats(app)); QuickSwitcher.shared.move(Int(arg) ?? 0) }
            await wait(0.5)
        case "words": for w in parts.reversed() { SearchHistory.add(w, app) }
        case "searchfocus": app.ui.searchTick += 1; await wait(0.7)
        case "mute": if let id = find(parts[0]) { app.local.mute(id, until: Date().addingTimeInterval((parts.count > 1 ? Double(parts[1]) ?? 1 : 1) * 3600)); await wait(0.3) }
        case "draft2": if parts.count > 1, let id = find(parts[0]) { app.store.drafts[id] = parts[1]; await wait(0.3) }
        case "dropin":
            let ps = (1...max(1, parts.count > 1 ? Int(parts[1]) ?? 1 : 1)).map { NSItemProvider(item: ProbeArt.png(seed: $0) as NSData, typeIdentifier: "public.png") }
            if let id = find(parts[0]) { await ChatRowDrop.put(ps, into: id, app); await wait(0.8) }
        case "sendpics": if let id = store.selected { let d = ComposerMemory.draft(id, store: store); for i in d.images { await store.sendImage(i.data, to: id) }; d.images = []; await wait(0.8) }
        case "holddrag":
            let n = arg.split(separator: ",").compactMap { Double($0) }; guard n.count >= 4 else { return true }
            mouse(.leftMouseDown, CGPoint(x: n[0], y: n[1])); await wait(0.35)
            for i in 1...10 { let k = Double(i) / 10; mouse(.leftMouseDragged, CGPoint(x: n[0] + (n[2] - n[0]) * k, y: n[1] + (n[3] - n[1]) * k)); await wait(0.02) }
            if n.count > 4 { await wait(0.4); return true }   // 第五个数随便写：停在手里不松，好截图；松手用 letgo:x,y
            mouse(.leftMouseUp, CGPoint(x: n[2], y: n[3])); await wait(0.6)
        case "letgo": let n = arg.split(separator: ",").compactMap { Double($0) }; if n.count == 2 { mouse(.leftMouseUp, CGPoint(x: n[0], y: n[1])); await wait(0.6) }
        case "addchats": if let f = app.local.data.folders.first(where: { $0.name == arg }) { FolderMenu.addChats(f.id, app); await wait(1.2) }
        // 左边列表来回滚，量每一帧主线程用了多久
        case "listperf":
            func list(_ v: NSView) -> NSScrollView? {
                if let s = v as? NSScrollView, let d = s.documentView, abs(s.frame.width - app.ui.frame.inner) < 1, d.frame.height > 300 { return s }
                return v.subviews.lazy.compactMap(list).first
            }
            guard let v = NSApp.windows.lazy.compactMap({ $0.contentView.flatMap(list) }).first else { return true }
            var work = 0.0, steps = 0.0
            var ms: [Double] = []; let top = v.contentView.bounds.minY
            for i in 0..<240 {
                let u = used(), t = CACurrentMediaTime(); v.contentView.setBoundsOrigin(NSPoint(x: 0, y: top + CGFloat(i % 80 < 40 ? i % 40 : 40 - i % 40) * (CGFloat(Double(arg) ?? 18)))); v.reflectScrolledClipView(v.contentView); v.layoutSubtreeIfNeeded(); CATransaction.flush()
                ms.append((CACurrentMediaTime() - t) * 1000); let e = used(); work += e.0 - u.0; steps += e.1 - u.1; await wait(0.008)
            }
            ms.sort(); print(String(format: "PERF 会话列表滚动：中位 %.2f  95%% %.2f  最大 %.1f 毫秒，主线程每帧 %.3f 毫秒、%.2f 百万条指令", ms[120], ms[228], ms[239], work / 240, steps / 240)); fflush(stdout)
        case "cost":
            let now = used(); if !arg.isEmpty { print(String(format: "COST %@：主线程 %.1f 毫秒、%.1f 百万条指令", arg, now.0 - spent.0, now.1 - spent.1)); fflush(stdout) }
            spent = used()
        case "listframes":
            guard app.demo, let id = find(arg), let root = ListScroll.shared.view?.documentView?.layer else { return true }
            func chosen(_ l: CALayer) -> [CGFloat] {
                let here = abs(l.bounds.height - 76) < 1 && abs(l.bounds.width - (app.ui.frame.inner - 16)) < 20 ? [(l.presentation() ?? l).convert(CGPoint.zero, to: root.presentation() ?? root).y] : []
                return here + (l.sublayers ?? []).flatMap(chosen)
            }
            print("PROBE 之前 \(chosen(root).map { Int($0) })")
            DemoBackend.say("新来的一句", in: id); await store.refreshGroups(); let t0 = CACurrentMediaTime()
            for _ in 0..<16 { await wait(0.016); print("PROBE \(Int((CACurrentMediaTime() - t0) * 1000)) 毫秒 \(chosen(root).map { Int($0) })") }
            fflush(stdout)
        case "chord":
            guard let w = front else { return true }
            func send(_ t: NSEvent.EventType, _ m: NSEvent.ModifierFlags, _ code: UInt16, _ s: String) {
                if let e = NSEvent.keyEvent(with: t, location: .zero, modifierFlags: m, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code) { NSApp.sendEvent(e) }
            }
            if arg == "up" { send(.flagsChanged, [], 59, ""); await wait(0.6); return true }
            guard parts.count == 3, let code = UInt16(parts[1]) else { return true }
            var m: NSEvent.ModifierFlags = []
            for c in parts[0] { switch c { case "c": m.insert(.control); case "o": m.insert(.option); case "s": m.insert(.shift); case "m": m.insert(.command); default: break } }
            send(.keyDown, m, code, parts[2]); await wait(0.6)
        case "liststate":
            let s = ChatListState.shared, sc = ListScroll.shared
            print("PROBE 分组=\(app.listFolder) 会话=\(app.store.group(app.store.selected)?.name ?? "-") 滚了=\(Int(s.offset)) 在顶上=\(sc.atTop) 过半屏=\(sc.far) 有滚动区=\(sc.view != nil) 搜索=\(s.query) 焦点=\(s.focused) 切换器=\(QuickSwitcher.shared.open) 撤销=\(UndoCenter.shared.item?.text ?? "-") 置顶=\(app.local.data.pinnedChats.compactMap { app.store.group($0)?.name.prefix(4) }.joined(separator: "、")) 分组=\(app.local.data.folders.map(\.name).joined(separator: "、"))"); fflush(stdout)
        default: return await side(cmd, arg, app)   // 见 ProbeSide.swift
        }
        return true
    }
}
