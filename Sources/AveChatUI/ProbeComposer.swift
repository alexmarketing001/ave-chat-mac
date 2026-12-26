import SwiftUI
import AppKit
import ChatCore

/// 输入框的截图检查命令（都要先 open 一个会话）：
///   lines:n              往草稿里放 n 行字（lines:0 清空）
///   mark:拼音 / mark:     输入法拼字拼到一半的样子 / 不拼了
///   select:从第几个字,几个   在草稿里选中一段（接着 mark: 就是「选中一段直接拼字替换它」）
///   grow:动作             做一个动作，把每一次真正交给屏幕的画面里「输入框多高、外框长到多高、滚到哪、消息列表在哪」打印出来，看有没有抖、有没有先矮后高。
///                         动作：lines=n、paste=n（像粘贴一样插 n 行）、type=字、mark=拼音、enter、click=x,y、open=群名、size=宽x高
///   typebench:次数,草稿字数  草稿里先有这么多字，再一个一个敲，量每敲一下主线程要算多久
extension Probe {
    static func composerField() -> ComposerTextView? {
        func find(_ v: NSView) -> ComposerTextView? { v as? ComposerTextView ?? v.subviews.lazy.compactMap(find).first }
        return window?.contentView.flatMap(find)
    }
    private static func lines(_ n: Int) -> String { (0..<n).map { "第 \($0 + 1) 行：这是一段示例草稿" }.joined(separator: "\n") }
    private static func insert(_ s: String) { composerField()?.insertText(s, replacementRange: NSRange(location: NSNotFound, length: 0)) }
    private static func mark(_ s: String) {
        guard let v = composerField() else { return }
        v.setMarkedText(s, selectedRange: NSRange(location: (s as NSString).length, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
    }

    /// 回 true：这条命令归这里管，已经做了
    static func composer(_ cmd: String, _ arg: String, _ app: AppModel) async -> Bool {
        switch cmd {
        case "lines": if let id = app.store.selected { app.store.drafts[id] = lines(Int(arg) ?? 5) }
        case "mark": mark(arg)
        case "select":
            let p = arg.split(separator: ",").compactMap { Int($0) }
            if p.count == 2, let v = composerField() { v.setSelectedRange(NSRange(location: p[0], length: p[1])) }
        case "grow": await grow(arg, app); return true
        case "typebench": await typeBench(arg, app); return true
        default: return false
        }
        try? await Task.sleep(for: .milliseconds(400))
        return true
    }

    /// 此刻的样子：输入框高（字排好的）、外框画到多高（慢慢跟过去的）、框里滚到哪、字有多高；列表里最上面看得见的那条在哪、列表离底多远
    private static func state() -> String {
        guard let tv = composerField(), let box = tv.enclosingScrollView else { return "没有输入框" }
        var s = String(format: "框高 %5.1f  外框 %5.1f  框里滚到 %6.1f / 字高 %6.1f", box.frame.height, box.superview?.frame.height ?? 0, box.contentView.bounds.minY - tv.frame.minY, tv.frame.height)
        if let sv = messageScroll(), let t = sv.documentView as? NSTableView, t.numberOfRows > 3 {
            let b = sv.contentView.bounds, i = max(1, t.row(at: NSPoint(x: 1, y: b.minY + 120)))
            s += String(format: "  列表离底 %6.1f  第 %d 行在 %6.1f", t.rect(ofRow: t.numberOfRows - 1).maxY - b.maxY, i, t.rect(ofRow: i).minY - b.minY)
        }
        return s
    }
    private static func grow(_ arg: String, _ app: AppModel) async {
        let kv = arg.split(separator: "=", maxSplits: 1).map(String.init), v = kv.count > 1 ? kv[1] : "", store = app.store
        var seen: [String] = [state()], at = [CACurrentMediaTime()]
        // 排在系统「把这一轮画面交出去」（次序 2000000）后面：读到的就是屏幕上真正出现过的样子，中间算过又改掉的不算。两个画面隔得比一帧（约 8 毫秒）短的，屏幕多半只来得及显示后一个
        let eye = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 2_000_001) { _, _ in
            MainActor.assumeIsolated { let s = state(); if s != seen.last { seen.append(s); at.append(CACurrentMediaTime()) } }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), eye, .commonModes)
        switch kv.first ?? "" {
        case "lines": if let id = store.selected { store.drafts[id] = lines(Int(v) ?? 5) }
        case "paste": insert(lines(Int(v) ?? 5))
        case "type": insert(v)
        case "mark": mark(v)
        case "enter": await exec("key", "return", app)
        case "click": await exec("click", v, app)
        case "open": if let g = store.groups.first(where: { $0.name.contains(v) }) { await store.open(g.id) }
        case "size": await exec("size", v, app)
        default: print("PROBE 不认识的动作：\(arg)")
        }
        try? await Task.sleep(for: .seconds(0.7))
        CFRunLoopRemoveObserver(CFRunLoopGetMain(), eye, .commonModes)
        print("grow \(arg)：\(seen.count - 1) 个不同的画面"); for (i, s) in seen.enumerated() { print(String(format: "  %5.1f 毫秒  ", (at[i] - at[0]) * 1000) + s) }; fflush(stdout)
    }
    private static func typeBench(_ arg: String, _ app: AppModel) async {
        let p = arg.split(separator: ",").compactMap { Int($0) }, n = p.first ?? 60, long = p.count > 1 ? p[1] : 0
        guard let id = app.store.selected else { return }
        app.store.drafts[id] = String(repeating: "这是一段很长的示例草稿，用来量打字卡不卡。\n", count: long / 21)
        try? await Task.sleep(for: .seconds(1))
        guard let tv = composerField() else { return }
        var worst = 0.0, sum = 0.0
        for i in 0..<n {
            let a = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            tv.insertText(i % 12 == 11 ? "\n" : "字", replacementRange: NSRange(location: NSNotFound, length: 0))
            // 等这一下引起的重画做完
            try? await Task.sleep(for: .milliseconds(30))
            let ms = Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - a) / 1e6
            worst = max(worst, ms); sum += ms
        }
        print(String(format: "PROBE 草稿 %d 字，敲 %d 下：主线程每下 %.1f 毫秒，最长 %.1f 毫秒", long, n, sum / Double(n), worst)); fflush(stdout)
    }
}
