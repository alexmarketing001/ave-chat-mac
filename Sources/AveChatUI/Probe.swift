import SwiftUI
import AppKit
import ChatCore

/// 截图检查用的小脚本解释器。只在设了环境变量 AVE_CHAT_DO 时工作，那时一律用演示数据、设置和本机状态只放内存。
/// AVE_CHAT_DO 是一串用分号隔开的「命令:参数」，按顺序做完就退出。用法见 scripts/scene.sh
@MainActor enum Probe {
    private static var ran = false
    static var window: NSWindow? { NSApp.windows.first { $0.canBecomeMain } }
    /// 鼠标、键盘发给谁：看大图时是大图窗口
    static var front: NSWindow? { ViewerStage.shared.open ? ViewerStage.shared.window : window }

    static func run(_ app: AppModel) {
        guard app.probing, !ran, let script = ProcessInfo.processInfo.environment["AVE_CHAT_DO"] else { return }
        ran = true
        // 不能成为当前应用的进程，系统不会替它把窗口摆出来：自己摆，还是在所有窗口底下（见 Backstage）
        if let w = window { Backstage.place(w); w.orderFrontRegardless(); Backstage.place(w) }
        Task {
            if script.contains("winshot") || script.contains("burst"), let w = window { lookActive(w) }
            try? await Task.sleep(for: .seconds(1.2))
            for step in script.split(separator: ";") {
                let parts = step.split(separator: ":", maxSplits: 1).map(String.init)
                await exec(parts[0].trimmingCharacters(in: .whitespacesAndNewlines), parts.count > 1 ? parts[1] : "", app)
            }
            // 有面板开着时 terminate 退不掉，截图检查直接退。直接退不会发「要退出了」的通知：自己发一次，让播放时落到临时文件夹的语音 / 视频照常清掉
            NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: NSApp)
            fflush(stdout); exit(0)
        }
    }

    private static func pause(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
    private static func point(_ a: String) -> CGPoint? { let p = a.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }; return p.count == 2 ? CGPoint(x: p[0], y: p[1]) : nil }

    static func exec(_ cmd: String, _ arg: String, _ app: AppModel) async {
        let store = app.store, ui = app.ui
        switch cmd {
        case "wait": await pause(Double(arg) ?? 1)
        case "size": if let p = point(arg.replacingOccurrences(of: "x", with: ",")) { window?.setContentSize(NSSize(width: p.x, height: p.y)); await pause(0.4) }
        case "look": app.settings.appearance = arg; await pause(0.4)
        // 打开名字里带这几个字的会话
        case "open": if let g = store.groups.first(where: { $0.name.contains(arg) }) { ui.tab = .chats; await store.open(g.id); await pause(0.8) } else { print("PROBE 没有会话：\(arg)") }
        // set:名字=值 → UIState.apply；setting:名字=值 → 设置
        case "set":
            let kv = arg.split(separator: "=", maxSplits: 1).map(String.init), v = kv.count > 1 ? kv[1] : ""
            // set:inspector=on / off / 分栏名（members、media、files、links）→ 现在这个会话的资料页
            if kv[0] == "inspector" { if v == "off" { if ui.info != nil { ui.closePages() } } else if let id = store.selected { ui.openInfo(id, v == "on" || v.isEmpty ? nil : v) } } else { ui.apply(kv[0], v) }
            await pause(0.5)
        case "setting":
            let kv = arg.split(separator: "=", maxSplits: 1).map(String.init), v = kv.count > 1 ? kv[1] : "", s = app.settings
            switch kv[0] {
            case "accent": s.accent = v
            case "wallpaper": s.wallpaper = v
            case "textSize": s.textSize = Double(v) ?? 14
            case "compactList": s.compactList = v == "1"
            case "sendWithEnter": s.sendWithEnter = v == "1"
            default: s.extra[kv[0]] = v
            }
            await pause(0.5)
        case "command": AppCommands.run(arg, app); await pause(0.4)
        // 直接回到登录页（演示数据，不用确认）。command:logout 和真的一样会先弹确认框，要再点一下「退出登录」
        case "logout": if app.realShots { print("PROBE 真实账号出截图：不退出登录") } else { await store.signOut(); await pause(0.8) }
        // 列出群（给真实账号出截图时挑画面用）；openn:序号 打开列表里的第几个
        case "groups": for (i, g) in store.groups.enumerated() { print("PROBE 群 \(i + 1)：\(g.name)｜\(g.memberCount) 人｜未读 \(store.unread(g))｜\(g.isDirect ? "私聊" : "群")") }
        case "openn": if let n = Int(arg), store.groups.indices.contains(n - 1) { ui.tab = .chats; await store.open(store.groups[n - 1].id); await pause(1.2) }
        case "draft": if let id = store.selected { store.drafts[id] = arg.replacingOccurrences(of: "\\n", with: "\n"); await pause(0.3) }   // 写 \n 是换行
        case "quick": app.local.data.quickReplies.append(arg)
        // 不知道序号时用的几条（真实账号出截图时消息是什么事先不知道）：都按「最近第 n 条别人发的普通消息」算，n 默认 1
        // govern:menu|silence|forever|unsilence|recall|mute：最近一条普通成员的消息：弹菜单、开禁言面板（永久那档）、两个确认框、真的禁言 7 天（只在演示数据里）
        case "govern":
            guard let id = store.selected, app.demo, let m = store.conversations[id]?.messages.last(where: { !$0.recalled && !$0.isTip && store.canSilence($0.senderID, in: id, role: $0.role) }) else { return }
            switch arg {
            case "menu": ui.menu = MenuTarget(chat: id, message: m, mine: false, point: CGPoint(x: 620, y: 380))
            case "person": ui.menu = MenuTarget(chat: id, message: m, mine: false, point: CGPoint(x: 420, y: 480), kind: .person)
            case "silence": GovernActions.askSilence(m.senderID, m.name, in: id, app)
            case "unsilence": GovernActions.askUnsilence(m.senderID, m.name, in: id, app)
            case "recall": GovernActions.askRecall(m, in: id, app)
            case "recalled": await GovernActions.recall(m, m.name, in: id, app)
            case "mute": await store.silence(m.senderID, name: m.name, in: id, span: .week); await store.poll()
            default: break
            }
            await pause(0.8)
        case "who", "whoc", "replyto", "pick", "pinlast", "reactlast", "forwardlast", "forwardpick", "viewlast", "seqs":
            guard let id = store.selected, let all = store.conversations[id]?.messages else { return }
            let ms = all.filter { !$0.recalled && !$0.isTip && $0.senderID != store.me }
            let parts = arg.split(separator: ",", maxSplits: 1).map(String.init), n = max(1, Int(parts.first ?? "") ?? 1)
            guard ms.count >= n else { return }
            let m = ms[ms.count - n]
            switch cmd {
            case "who": ui.profile = m.senderID
            case "whoc": ui.tab = .contacts; ui.contact = m.senderID
            case "replyto": app.reply(to: m, in: id)
            case "pick": ui.selecting = true; ui.selection = Set(ms.suffix(n).map(\.seq))
            case "pinlast": app.local.togglePin(id, m.seq)
            case "reactlast": app.local.toggleReaction(id, m.seq, parts.count > 1 ? parts[1] : "👍")
            case "forwardlast": ui.sheet = .forward(chat: id, seqs: [m.seq])
            // 最近 n 条一起转发（多选条上点「转发」的样子）
            case "forwardpick": ui.selecting = true; ui.selection = Set(ms.suffix(n).map(\.seq)); MenuActions.forwardSelection(id, app)
            case "viewlast":
                // 最近一张图片，直接点开看大图
                for x in all.reversed() { for p in x.pieces { if case let .image(thumb, full, _, _) = p, let f = store.mediaPath(full) { ui.viewer = Viewing(thumb: store.mediaPath(thumb), full: f, title: x.nickname); await pause(1.5); return } } }
            default: print("PROBE 最近的消息：" + ms.suffix(12).map { "\($0.seq)=\($0.plainText.prefix(14))" }.joined(separator: " ｜ "))
            }
            await pause(0.6)
        // preview:名字 或 preview:名字,第几条 → 给最近第几条带链接 / 合约地址的消息（自己的也算）挂上一张编好的预览。名字见 PreviewSamples.names
        case "preview":
            let p = arg.split(separator: ",").map(String.init), n = max(1, Int(p.count > 1 ? p[1] : "") ?? 1)
            let found = store.selected.flatMap { store.conversations[$0]?.messages }?.compactMap { PreviewPick.target($0) } ?? []
            guard let sample = PreviewSamples.make(p.first ?? ""), found.count >= n else { print("PROBE preview：没有「\(arg)」这张，或者没有这么多条带链接的消息（\(found.count) 条）。能用的名字：\(PreviewSamples.names.joined(separator: " "))"); return }
            if !app.previews.sampled { app.previews.serve(PreviewSamples(base: PreviewSources.make(demo: true))) }
            app.previews.stage(found[found.count - n], sample, at: Date() - PreviewSamples.age(p[0])); await pause(0.6)
        case "send": if app.realShots { print("PROBE 真实账号出截图：不发消息") } else if let id = store.selected { store.drafts[id] = arg; await store.send() }
        // menu:序号 或 menu:last / menu:mine → 在那条消息上打开右键菜单（位置固定在窗口中间偏右；要真实位置用 rclick）
        case "menu":
            guard let id = store.selected, let ms = store.conversations[id]?.messages.filter({ !$0.recalled && !$0.isTip }) else { return }
            let m = arg == "mine" ? ms.last { $0.senderID == store.me } : arg == "last" || arg.isEmpty ? ms.last : ms.first { $0.seq == Int(arg) }
            if let m { ui.menu = MenuTarget(chat: id, message: m, mine: m.senderID == store.me, point: CGPoint(x: 620, y: 380)); await pause(0.5) }
        case "jump": if let id = store.selected, let n = Int(arg) { app.jump(to: n, in: id); await pause(1) }
        case "react": let kv = arg.split(separator: "=", maxSplits: 1).map(String.init); if let id = store.selected, kv.count == 2, let n = Int(kv[0]) { app.local.toggleReaction(id, n, kv[1]); await pause(0.4) }
        // 鼠标、键盘：坐标是窗口里的点（左上角为原点，= 截图像素 ÷ 2）
        case "click": if let p = point(arg) { mouse(.leftMouseDown, p); mouse(.leftMouseUp, p); await pause(0.5) }
        // clicks:x,y,x,y → 隔 0.1 秒连着点两处（前一处的动画还没走完）
        case "clicks":
            let n = arg.split(separator: ",").compactMap { Double($0) }
            if n.count == 4 { for p in [CGPoint(x: n[0], y: n[1]), CGPoint(x: n[2], y: n[3])] { mouse(.leftMouseDown, p); mouse(.leftMouseUp, p); await pause(0.1) }; await pause(0.7) }
        case "dclick": if let p = point(arg) { mouse(.leftMouseDown, p); mouse(.leftMouseUp, p); mouse(.leftMouseDown, p, clicks: 2); mouse(.leftMouseUp, p, clicks: 2); await pause(0.5) }
        // 正文选字，见 ProbePick.swift
        case "tclick", "drag", "dragword", "sclick", "find", "picked", "copykey", "copymenu", "jitter", "cclick", "fieldall": await pick(cmd, arg, app)
        case "rclick": if let p = point(arg) { mouse(.rightMouseDown, p); mouse(.rightMouseUp, p); await pause(0.5) }
        case "type": (window?.firstResponder as? NSTextInputClient)?.insertText(arg, replacementRange: NSRange(location: NSNotFound, length: 0)); await pause(0.3)
        case "key":
            let codes: [String: (UInt16, String)] = ["return": (36, "\r"), "escape": (53, "\u{1b}"), "tab": (48, "\t"), "delete": (51, "\u{7f}"), "up": (126, ""), "down": (125, ""), "left": (123, ""), "right": (124, "")]
            if let k = codes[arg], let w = front { for t in [NSEvent.EventType.keyDown, .keyUp] { if let e = NSEvent.keyEvent(with: t, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: k.1, charactersIgnoringModifiers: k.1, isARepeat: false, keyCode: k.0) { NSApp.postEvent(e, atStart: false) } }; await pause(0.4) }
        // scroll:数字 → 消息列表往上滚这么多点（负数往下）；scroll:top 一直滚到顶
        case "scroll":
            guard let sv = messageScroll() else { return }
            if arg == "top" { for _ in 0..<60 { wheel(sv, 400); await pause(0.02) } } else { wheel(sv, Int32(arg) ?? 300) }
            await pause(0.6)
        case "viewer": await viewer(arg, app)
        case "wheel": await wheelAt(arg); await pause(0.5)
        case "shot": await pause(0.3); shot(arg)
        case "winshot": await pause(0.3); await winShot(arg)
        case "burst": await burst(arg, app)
        case "state": print("PROBE tab=\(ui.tab.rawValue) 会话=\(store.group(store.selected)?.name ?? "-") 群=\(store.groups.count) 人=\(store.people.count) 菜单=\(ui.menu != nil) 资料=\(ui.info != nil) 多选=\(ui.selection.sorted()) 群内搜索=\(ui.chatSearch == nil ? "关" : "开") 面板=\(ui.sheet.map { "\($0)".split(separator: "(")[0] } ?? "-") 跳转=\(ui.jump.map { "\($0.seq)" } ?? "-") 提示=\(ui.toast ?? "-")")
        // unread: → 打印右下角两个按钮背后的数、列表停在哪
        case "unread":
            guard let id = store.selected, let d = messageScroll()?.documentView.flatMap({ ($0 as? NSTableView)?.delegate as? MessageTableDriver }) else { return }
            print("PROBE 还没看到的新消息=\(d.dock?.below ?? -1) 没看过的 @=\(app.unseenMentions(id)) 在底部=\(d.atBottom) 看得见=\(d.visible().map { "\($0.lowerBound)–\($0.upperBound)" } ?? "-") 分界线在=\(store.conversations[id]?.unreadAfter.map(String.init) ?? "-") 之后 列表里有 @ 标记的=\(app.chatListInput.mentions.count)")
        // recv:文字 → 别人马上说一句（演示数据）
        case "recv": if app.demo, let id = store.selected { DemoBackend.say(arg.isEmpty ? "刚看到，我这边也是一样的" : arg, in: id); await store.poll() }
        // crowd:群名,条数 → 别的群里一下来了这么多条（中间一条 @ 我），再刷新群列表：看「手里缺最新几条」时点进去的样子
        case "crowd":
            let p = arg.split(separator: ",").map(String.init), n = max(1, Int(p.count > 1 ? p[1] : "") ?? 20)
            if app.demo, let g = store.groups.first(where: { $0.name.contains(p.first ?? "") }) { for i in 1...n { DemoBackend.say(i == n / 2 ? "@示例运营 看一下这条" : "接着聊，这是第 \(i) 条", in: g.id) }; await store.refreshGroups() }
        // 动画检查，见 ProbeMotion.swift
        case "motion": await motion(arg, app)
        case "layershot": layerShot(arg)
        case "pages": pages(app)
        case "cover": if let v = Double(arg) { slideView()?.top.hold(v); await pause(0.3) }
        case "perf": await perf(store)
        // warm: → 等后台把各会话都取好，打印各自什么时候取到（从进程启动算起）、再取一页要多久
        case "warm":
            var kp = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride, mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
            sysctl(&mib, 4, &kp, &size, nil, 0)
            let born = Double(kp.kp_proc.p_starttime.tv_sec) + Double(kp.kp_proc.p_starttime.tv_usec) / 1e6
            print(String(format: "PROBE 界面出来、开始登录：启动后 %.2f 秒", Date().timeIntervalSince1970 - born))
            var done: [String] = []
            for _ in 0..<600 where done.count < store.groups.count || store.groups.isEmpty {
                for g in store.groups where !done.contains(g.id) && store.conversations[g.id]?.loaded == true { done.append(g.id); print(String(format: "PROBE 第 %d 个会话取好：启动后 %.2f 秒", done.count, Date().timeIntervalSince1970 - born)) }
                await pause(0.02)
            }
            for _ in 0..<3 { let t = Date(); await store.refreshGroups(); print(String(format: "PROBE 取一次群列表：%.2f 秒", Date().timeIntervalSince(t))) }
            for g in store.groups.prefix(3) { let t = Date(); await store.loadLatest(g.id); print(String(format: "PROBE 单独取一页：%.2f 秒", Date().timeIntervalSince(t))) }
        // switchbench:群A,群B,次数 → 在两个会话之间来回切，量每切一次主线程要算多久（处理器时间，不受机器忙闲影响）
        case "switchbench":
            let p = arg.split(separator: ",").map(String.init)
            guard p.count >= 2, let a = store.groups.first(where: { $0.name.contains(p[0]) }), let b = store.groups.first(where: { $0.name.contains(p[1]) }) else { print("PROBE switchbench：找不到这两个会话"); return }
            let n = max(2, Int(p.count > 2 ? p[2] : "") ?? 20)
            // 两边都先打开过一次：量的是「再次切过去」，不含第一次取消息
            ui.tab = .chats; await store.open(a.id); await pause(1.2); await store.open(b.id); await pause(1.2)
            let m0 = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID), a0 = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
            for i in 0..<n { await store.open(i % 2 == 0 ? a.id : b.id); try? await Task.sleep(for: .milliseconds(250)) }
            let m1 = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID), a1 = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)
            print(String(format: "PROBE 切换会话 %d 次：主线程每次 %.1f 毫秒，整个进程每次 %.1f 毫秒", n, Double(m1 - m0) / 1e6 / Double(n), Double(a1 - a0) / 1e6 / Double(n))); fflush(stdout)
        // 输入框的几条（lines:、mark:、grow:、typebench:）在 ProbeComposer.swift；消息区、会话列表、资料页的各在 ProbeRows、ProbeList、ProbeInfo
        default:
            for f in [composer, rows, list, info] where await f(cmd, arg, app) { return }
            print("PROBE 不认识的命令：\(cmd)")
        }
    }

    /// 点主窗口里的一个点；这个点落在开着的面板（sheet）上时，事件发给面板
    static func target(_ p: CGPoint) -> (NSWindow, NSPoint)? {
        guard let w = front, let h = w.contentView?.bounds.height else { return nil }
        let inMain = NSPoint(x: p.x, y: h - p.y), onScreen = w.convertPoint(toScreen: inMain)
        if let s = w.attachedSheet ?? w.sheets.last, s.frame.contains(onScreen) { return (s, s.convertPoint(fromScreen: onScreen)) }
        return (w, inMain)
    }
    static func mouse(_ type: NSEvent.EventType, _ p: CGPoint, clicks: Int = 1, flags: NSEvent.ModifierFlags = []) {
        guard let (w, at) = target(p),
              let e = NSEvent.mouseEvent(with: type, location: at, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1) else { return }
        NSApp.postEvent(e, atStart: false)
    }
    /// wheel:x,y,dy → 滚这个点下面的滚动区（会话列表、通讯录、成员列表、设置页、面板里的列表都行）；正数往上
    static func wheelAt(_ arg: String) async {
        let n = arg.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard n.count == 3, let (w, at) = target(CGPoint(x: n[0], y: n[1])), let root = w.contentView?.superview else { return }
        guard let sv = scrollArea(root, at) else { print("PROBE 这个点下面没有能滚的滚动区"); return }
        if sv.documentView is MessageTableView { wheel(sv, Int32(n[2])); return }
        // SwiftUI 的滚动区不理合成的滚轮事件：直接挪内容的位置（和真滚到头一样，不会滚出界）。
        // 一小段一小段挪：懒加载的列表滚到了才把后面的内容排出来，一步到位会被当时的内容高度卡住
        let clip = sv.contentView, sign: CGFloat = (sv.documentView?.isFlipped ?? true) ? -1 : 1
        var left = CGFloat(n[2]), stuck = 0
        while abs(left) > 0.5, stuck < 4 {
            var b = clip.bounds; b.origin.y += max(-80, min(80, left)) * sign
            let to = clip.constrainBoundsRect(b).origin.y, moved = (to - clip.bounds.minY) * sign
            clip.setBoundsOrigin(NSPoint(x: clip.bounds.minX, y: to)); sv.reflectScrolledClipView(clip)
            left -= moved; stuck = abs(moved) < 0.5 ? stuck + 1 : 0
            await pause(0.03)
        }
    }
    /// 盖住窗口里这个点、能上下滚的滚动区里最里面（最上面）的那个。
    /// 不能用 hitTest：SwiftUI 画的内容只回最外面那个视图，顺着父视图往上找不到滚动区
    static func scrollArea(_ root: NSView, _ at: NSPoint) -> NSScrollView? {
        var found: NSScrollView?
        func walk(_ v: NSView) {
            guard !v.isHidden, v.alphaValue > 0 else { return }
            if let s = v as? NSScrollView, s.convert(s.bounds, to: nil).contains(at), let d = s.documentView, d.frame.height > s.contentView.bounds.height + 0.5 { found = s }
            v.subviews.forEach(walk)
        }
        walk(root)
        return found
    }
    static func messageScroll() -> NSScrollView? {
        guard let root = window?.contentView else { return nil }
        func find(_ v: NSView) -> NSScrollView? { if let s = v as? NSScrollView, s.documentView is MessageTableView { return s }; return v.subviews.lazy.compactMap(find).first }
        return find(root)
    }
    /// 发一个真的滚轮事件给这个滚动区（只给自己的窗口，不动系统鼠标）；正数往上
    static func wheel(_ sv: NSScrollView, _ dy: Int32) {
        guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: dy, wheel2: 0, wheel3: 0).flatMap(NSEvent.init(cgEvent:)) else { return }
        sv.scrollWheel(with: e)
    }

    /// 把主窗口连同开着的弹层（另开窗口的面板、菜单）一起存成一张图。
    /// 这是在进程里离屏画的，不是屏幕上真正合成出来的画面：毛玻璃、阴影的细处会和屏幕上略有出入，拿不准的要在真窗口里再看一眼
    static func shot(_ path: String) {
        // 看大图时拍大图那个窗口（锁屏时拍不了真窗口，靠这个看摆得对不对）
        guard let w = front, let root = w.contentView?.superview else { return }
        let scale: CGFloat = 2, size = root.bounds.size
        guard let out = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0), let ctx = NSGraphicsContext(bitmapImageRep: out) else { return }
        out.size = size
        func image(_ v: NSView) -> NSBitmapImageRep? {
            guard let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return nil }
            let fixed = v.layer.map(roundEnds) ?? []
            v.cacheDisplay(in: v.bounds, to: r)
            for l in fixed { l.cornerCurve = .continuous }
            return r
        }
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = ctx
        ctx.cgContext.scaleBy(x: CGFloat(out.pixelsWide) / size.width / max(1, ctx.cgContext.ctm.a), y: CGFloat(out.pixelsHigh) / size.height / max(1, ctx.cgContext.ctm.d))
        image(root)?.draw(in: NSRect(origin: .zero, size: size))
        var extra = (w.sheets + (w.childWindows ?? []))
        if !(w is ViewerWindow) { extra += NSApp.windows.filter { $0 !== w && $0.isVisible && !extra.contains($0) && $0.frame.intersects(w.frame) && !($0.className.contains("StatusBar")) } }
        for o in extra { if let v = o.contentView?.superview ?? o.contentView, let r = image(v) { r.draw(in: NSRect(x: o.frame.minX - w.frame.minX, y: o.frame.minY - w.frame.minY, width: o.frame.width, height: o.frame.height)) } }
        NSGraphicsContext.restoreGraphicsState()
        try? out.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    /// 离屏画「圆角 = 半高」的连续圆角图层（胶囊、圆）时，系统会在两头多画一根切线、把圆画成方圆，屏幕上没有这个毛病。
    /// 截图前把这种图层临时换成普通圆角（圆角到了半高，两种画法在屏幕上本来就一样），画完由调用的地方换回去。回：换过的图层
    static func roundEnds(_ root: CALayer) -> [CALayer] {
        var out: [CALayer] = []
        func walk(_ l: CALayer) {
            if l.cornerCurve == .continuous, l.cornerRadius > 0, l.cornerRadius * 2 >= min(l.bounds.width, l.bounds.height) - 0.5 { l.cornerCurve = .circular; out.append(l) }
            if let m = l.mask { walk(m) }
            l.sublayers?.forEach(walk)
        }
        walk(root)
        return out
    }

    /// 把整个群往上翻到头，再滚动，量主线程每一帧隔多久
    static func perf(_ store: ChatStore) async {
        let t0 = Date()
        while store.conversations[store.selected ?? ""]?.hasOlder == true { await store.loadOlder() }
        let n = store.conversations[store.selected ?? ""]?.messages.count ?? 0
        let loaded = Date().timeIntervalSince(t0)
        await pause(1)
        guard let sv = messageScroll(), let doc = sv.documentView else { return }
        func round(_ n: Int, _ move: (Int) -> Double?) async -> String {
            var gaps: [Double] = []; var last = CACurrentMediaTime()
            for i in 0..<n {
                if let y = move(i) { sv.contentView.scroll(to: NSPoint(x: 0, y: max(0, y))); sv.reflectScrolledClipView(sv.contentView) }
                try? await Task.sleep(for: .milliseconds(8))
                let now = CACurrentMediaTime(); gaps.append((now - last) * 1000); last = now
            }
            gaps.sort()
            return String(format: "中位 %.1f  95%% %.1f  99%% %.1f  最大 %.0f 毫秒", gaps[n / 2], gaps[n * 95 / 100], gaps[n * 99 / 100], gaps[n - 1])
        }
        print("PERF 空转：" + (await round(300) { _ in nil }))
        print("PERF 一般滚动：" + (await round(300) { _ in sv.contentView.bounds.minY - 60 }))
        print("PERF 猛拉到顶：" + (await round(300) { i in doc.frame.height * (1 - Double(i) / 300) }))
        var info = mach_task_basic_info(); var c = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / 4)
        _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(c)) { task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &c) } }
        print(String(format: "PERF 条数 %d，全部取完 %.1f 秒，内存 %.0f MB", n, loaded, Double(info.resident_size) / 1_048_576)); fflush(stdout)
    }
}
