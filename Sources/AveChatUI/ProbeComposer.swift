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
        case "photos": photos(arg, app)
        case "voice": await voice(arg, app)
        // 转发的撤销条：把最新一条转到下一个会话（演示数据）
        case "later": if app.demo, let id = app.store.selected, let m = app.store.conversations[id]?.messages.last, let to = app.store.groups.first(where: { $0.id != id }) { ForwardTargets.send(m, to: to.id, app) }
        case "over": if let id = app.store.selected { app.store.drafts[id] = String(repeating: "字", count: ChatStore.maxText + (Int(arg) ?? 12)); try? await Task.sleep(for: .milliseconds(500)); await exec("key", "return", app) }
        case "typebench": await typeBench(arg, app); return true
        default: return false
        }
        try? await Task.sleep(for: .milliseconds(400))
        return true
    }

    /// 预览窗。photos:张数 打开；photos:hover=1 鼠标停在第几张上；photos:crop=0 / paint=0 裁剪、涂画第几张；photos:list 回到拼图
    private static func photos(_ arg: String, _ app: AppModel) {
        guard let id = app.store.selected else { return }
        let d = ComposerMemory.draft(id, store: app.store), kv = arg.split(separator: "=").map(String.init), n = kv.count > 1 ? Int(kv[1]) ?? 0 : 0, desk = PhotoDesk.shared
        switch kv.first ?? "" {
        case "hover": desk.probeHover = n
        case "crop": if d.images.indices.contains(n) { desk.editing = .init(id: d.images[n].id, tool: .crop) }
        case "paint": if d.images.indices.contains(n) { desk.editing = .init(id: d.images[n].id, tool: .paint) }
        case "list": desk.editing = nil
        default: d.images = (0..<(Int(arg) ?? 3)).compactMap(sample); PhotoDesk.show(app)
        }
    }
    /// 编出来的图：渐变加几个圆，长宽各不一样
    static func sample(_ i: Int) -> PendingImage? {
        let s = [CGSize(width: 1200, height: 800), CGSize(width: 800, height: 1100), CGSize(width: 1000, height: 1000), CGSize(width: 1600, height: 700)][i % 4]
        guard let c = CGContext(data: nil, width: Int(s.width), height: Int(s.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let hue = CGFloat(i) * 0.17 + 0.55, a = NSColor(hue: hue.truncatingRemainder(dividingBy: 1), saturation: 0.55, brightness: 0.95, alpha: 1), b = NSColor(hue: (hue + 0.12).truncatingRemainder(dividingBy: 1), saturation: 0.7, brightness: 0.6, alpha: 1)
        if let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [a.cgColor, b.cgColor] as CFArray, locations: [0, 1]) { c.drawLinearGradient(g, start: .zero, end: CGPoint(x: s.width, y: s.height), options: []) }
        for k in 0..<4 { c.setFillColor(CGColor(gray: 1, alpha: 0.12 + CGFloat(k) * 0.05)); let r = min(s.width, s.height) * (0.5 - CGFloat(k) * 0.1); c.fillEllipse(in: CGRect(x: s.width * 0.6 - r / 2, y: s.height * 0.45 - r / 2, width: r, height: r)) }
        guard let img = c.makeImage(), let d = NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:]) else { return nil }
        return PendingImage.make(d, name: "示例图 \(i + 1).png")
    }
    /// 听写的样子：换成假的识别，不碰麦克风。voice:要写进去的字；voice:off 停
    private static func voice(_ arg: String, _ app: AppModel) async {
        guard let id = app.store.selected, let v = composerField() else { return }
        if arg == "off" { Dictation.shared.stop(); return }
        let fake = StagedDictation(); Dictation.shared.make = { fake }
        var spot = DictationSpot(at: v.selectedRange().location)
        await Dictation.shared.toggle(id, app) { s, done in
            guard let put = spot.hear(s, done: done, in: v.string) else { return false }
            v.insertText(put.text, replacementRange: put.range); return true
        }
        fake.level(0.8); if !arg.isEmpty { fake.heard(arg, false) }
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

/// 假的识别：截图检查和测试用，不碰麦克风、不要权限
@MainActor final class StagedDictation: DictationEngine {
    var block: Dictation.Block?, broken: Error?
    /// 问权限时停在这里，等测试放行
    var gate: (() async -> Void)?
    private(set) var started = 0, stopped = 0
    var heard: @MainActor (String, Bool) -> Void = { _, _ in }, level: @MainActor (Double) -> Void = { _ in }, failed: @MainActor (String) -> Void = { _ in }
    func ready() async -> Dictation.Block? { await gate?(); return block }
    func start(heard: @escaping @MainActor (String, Bool) -> Void, level: @escaping @MainActor (Double) -> Void, failed: @escaping @MainActor (String) -> Void) throws {
        if let broken { throw broken }
        started += 1; self.heard = heard; self.level = level; self.failed = failed
    }
    func stop() { stopped += 1 }
}
