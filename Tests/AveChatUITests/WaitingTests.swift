import Testing
import SwiftUI
import AppKit
@testable import AveChatUI
@testable import ChatCore

/// 列表、整页在等的时候：转圈、骨架、断线提示、网回来自己补图
@MainActor @Suite(.serialized) struct 等待的样子 {
    /// 透明、不接鼠标、压在最底下的窗口
    private final class Stage {
        let w: NSWindow, h: NSHostingView<AnyView>
        init(_ v: some View, _ size: CGSize, dark: Bool = false) {
            h = NSHostingView(rootView: AnyView(v)); h.sizingOptions = []
            w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false); w.isReleasedWhenClosed = false
            w.alphaValue = 0; w.ignoresMouseEvents = true; w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); w.contentView = h; w.setContentSize(size); w.orderBack(nil); h.layoutSubtreeIfNeeded()
        }
        func all<V: NSView>(_ t: V.Type) -> [V] { func f(_ v: NSView) -> [V] { (v as? V).map { [$0] } ?? v.subviews.flatMap(f) }; return f(h) }
        func until(_ ok: () -> Bool) async { for _ in 0..<300 where !ok() { h.layoutSubtreeIfNeeded(); try? await Task.sleep(for: .milliseconds(10)) } }
        func nap(_ s: Double) async { try? await Task.sleep(for: .seconds(s)); h.layoutSubtreeIfNeeded() }
        func close() { w.contentView = nil; w.close() }
        /// 要看样子时设 AVE_CHAT_SHOTS=文件夹
        func shot(_ name: String) throws {
            guard let dir = ProcessInfo.processInfo.environment["AVE_CHAT_SHOTS"] else { return }
            h.displayIfNeeded(); CATransaction.flush()
            let c = try #require(CGContext(data: nil, width: Int(h.bounds.width * 2), height: Int(h.bounds.height * 2), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            c.translateBy(x: 0, y: CGFloat(c.height)); c.scaleBy(x: 2, y: -2); (h.layer?.presentation() ?? h.layer)?.render(in: c)
            let img = try #require(c.makeImage()); try NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir + "/\(name).png"))
        }
    }
    /// 真的动起来：测试窗口是透明的，系统不会说它露着
    private func moving() { RollingView.seen = { _ in true }; Motion.forced = false }
    private func still() { RollingView.seen = { $0.occlusionState.contains(.visible) }; Motion.forced = nil }
    private func ready() async -> AppModel { setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1); let app = AppModel(); await app.store.start(); return app }
    private func dress(_ v: some View, _ app: AppModel) -> some View { v.environment(app).environment(\.imageLoader, app.loader) }

    // ---- 转圈 ----
    @Test func 转圈_三档_一圈一秒半_弧长出来再收回去() throws {
        moving(); defer { still() }
        #expect([Spinner.Size.line, .item, .page].map(\.rawValue) == [12, 20, 30])
        let v = Spinner.V(side: 20, wait: 0.2), w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 40, height: 40), styleMask: [.borderless], backing: .buffered, defer: false); w.isReleasedWhenClosed = false; defer { w.close() }
        #expect(!v.rolling, "没进窗口不转")
        w.contentView!.addSubview(v); #expect(v.rolling)
        let t = try #require(v.turner.animation(forKey: Spinner.V.turn) as? CABasicAnimation); #expect(t.duration == 1.5 && t.repeatCount == .infinity)
        let g = try #require(v.arc.animation(forKey: Spinner.V.breathe) as? CAAnimationGroup), parts = (g.animations ?? []).compactMap { $0 as? CABasicAnimation }
        #expect(g.duration == 2.5 && parts.map(\.keyPath) == ["strokeEnd", "strokeStart"] && parts.map(\.beginTime) == [0, 1.25] && parts.allSatisfy { $0.duration == 1.25 })
        #expect(v.arc.lineCap == .round)
        let come = try #require(v.turner.animation(forKey: RollingView.come)); #expect(come.duration == 0.2 && come.beginTime > CACurrentMediaTime() + 0.1, "等够 0.2 秒才淡进来")
        v.removeFromSuperview(); #expect(!v.rolling && v.turner.animation(forKey: Spinner.V.turn) == nil && v.arc.animation(forKey: Spinner.V.breathe) == nil)
    }
    @Test func 看不见_减弱动态_省电_都不转() {
        moving(); defer { still() }
        let v = Spinner.V(side: 20, wait: 0), s = Skeleton.V(.members(6), .card, wait: 0), w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 312), styleMask: [.borderless], backing: .buffered, defer: false); w.isReleasedWhenClosed = false; defer { w.close() }
        s.frame = NSRect(x: 0, y: 0, width: 300, height: 312); w.contentView!.addSubview(s); w.contentView!.addSubview(v); s.layoutSubtreeIfNeeded(); #expect(v.rolling && s.rolling)
        func note() { NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: w) }
        RollingView.seen = { _ in false }; note(); #expect(!v.rolling && !s.rolling && s.light.isHidden, "窗口被挡住、收起来")
        RollingView.seen = { _ in true }; note(); #expect(v.rolling && s.rolling && !s.light.isHidden)
        w.contentView!.isHidden = true; #expect(!v.rolling && !s.rolling); w.contentView!.isHidden = false; #expect(v.rolling)
        Motion.forced = true; note(); #expect(!v.rolling && !s.rolling && v.arc.strokeEnd == 0.78, "停着时缺一截，看得出是在等")
        Motion.forced = nil; let set = AppSettings(nil); set.setFlag(PowerSave.key, true); PowerSave.follow(set); defer { set.setFlag(PowerSave.key, false); PowerSave.follow(set) }
        #expect(!v.rolling, "省电")
    }
    @Test func 转圈走的时候淡掉_不是一下没了() async {
        moving(); defer { still() }
        struct Probe: View { let f: LoadState; var body: some View { ZStack { if f.turn == 0 { Spinner(wait: 0) } }.frame(width: 60, height: 60) } }
        let f = LoadState(), s = Stage(Probe(f: f), CGSize(width: 60, height: 60)); defer { s.close() }
        await s.until { !s.all(Spinner.V.self).isEmpty }; await s.nap(0.1)
        // 看它从该走到真走隔了多久：不去赶某一刻，机器忙的时候赶不上
        let from = CACurrentMediaTime(); f.turn = 1; await s.until { s.all(Spinner.V.self).isEmpty }; let took = CACurrentMediaTime() - from
        #expect(s.all(Spinner.V.self).isEmpty && took >= 0.12, "\(took)")
    }

    // ---- 骨架 ----
    @Test func 骨架气泡_从下往上_四档宽三档高() {
        let b = Bones.bubbles(CGSize(width: 760, height: 780), top: 72, bottom: 58), faces = b.enumerated().filter { $0.offset % 2 == 0 }.map(\.element), bodies = b.enumerated().filter { $0.offset % 2 == 1 }.map(\.element)
        #expect(bodies.count == 8 && faces.allSatisfy { $0.rect.width == 34 && $0.rect.minX == 20 && $0.radius == 17 })
        #expect(Set(bodies.prefix(4).map { ($0.rect.width / (760 - 62 - 20) * 100).rounded() }) == [36, 47, 58, 69] && Set(bodies.map(\.rect.height)) == [44, 62, 84])
        #expect(bodies[0].rect.maxY == 780 - 58 - 6 && zip(bodies, bodies.dropFirst()).allSatisfy { $1.rect.maxY == $0.rect.minY - 10 } && bodies.last!.rect.minY >= 76, "一个挨一个往上，不伸到顶栏底下")
        #expect(zip(faces, bodies).allSatisfy { $0.rect.maxY == $1.rect.maxY }, "头像和气泡底对齐，和真的一样")
        #expect(Bones.bubbles(CGSize(width: 1600, height: 900), top: 72, bottom: 58).map(\.rect.width).max()! <= RowStyle.widthLimit + 1)
        #expect(Bones.bubbles(CGSize(width: 420, height: 300), top: 72, bottom: 58).count == 4 && Bones.bubbles(.zero, top: 72, bottom: 58).isEmpty)
    }
    @Test func 别的骨架_尺寸跟着真的行() {
        #expect(Bones.height(.members(6), width: 500) == 312 && Bones.height(.files(3), width: 500) == 174 && Bones.height(.chats(compact: false, slim: false), width: 316) == nil)
        let m = Bones.make(.members(6), CGSize(width: 500, height: 312)); #expect(m.count == 12 && m[2].rect == CGRect(x: 14, y: 60, width: 36, height: 36) && [m[1], m[3], m[5]].map(\.rect.width) == [90, 130, 110])
        for compact in [false, true] {
            let c = Bones.chats(CGSize(width: 316, height: 700), compact: compact, slim: false), row = ChatListRow.height(compact)
            #expect(c.filter { $0.rect.width == $0.rect.height }.count == Int((700 / row).rounded(.up)) && c.allSatisfy { $0.rect.maxX <= 300 && $0.rect.width > 0 })
        }
        let w: CGFloat = 640, g = Bones.make(.grid(3), CGSize(width: w, height: 0)), n = InfoGrid.columns(w)
        #expect(g.count == 1 + 3 * n && abs(g.last!.rect.maxX - w) < 0.01 && abs(g.last!.rect.maxY - Bones.height(.grid(3), width: w)!) < 0.01)
    }
    @Test func 骨架只有一层在扫光_一趟一秒六() throws {
        moving(); defer { still() }
        let v = Skeleton.V(.bubbles(top: 72, bottom: 58), .wall, wait: 0.2), w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 700), styleMask: [.borderless], backing: .buffered, defer: false); w.isReleasedWhenClosed = false; defer { w.close() }
        v.frame = NSRect(x: 0, y: 0, width: 700, height: 700); w.contentView!.addSubview(v); v.layoutSubtreeIfNeeded()
        func loops(_ l: CALayer) -> [CAAnimation] { (l.animationKeys() ?? []).compactMap { l.animation(forKey: $0) }.filter { $0.repeatCount == .infinity } + (l.sublayers ?? []).flatMap(loops) }
        let a = loops(v.layer!); #expect(a.count == 1 && a[0].duration == 1.6)
        func end(_ x: CAAnimation?) -> Double? { ((x as? CABasicAnimation)?.toValue as? NSNumber)?.doubleValue }
        #expect(end(a[0]) == 840); #expect(v.body.mask === v.cut)
        v.frame.size.width = 900; v.layoutSubtreeIfNeeded(); #expect(end(v.light.animation(forKey: Skeleton.V.run)) == 1040, "窗口拉宽了，扫到新的边")
    }

    @Test func 进没取过的群_先出骨架_取到了淡进来() async throws {
        moving(); defer { still() }
        let app = await ready(), id = try #require(app.store.groups.first { !$0.isDirect && $0.lastSeq > 0 }?.id); await app.store.open(id); app.store.stop()
        let real = try #require(app.store.conversations[id]), g = try #require(app.store.group(id))
        for (dark, wall) in [(false, "pattern"), (true, "pattern"), (false, "gradient"), (true, "gradient"), (false, "plain")] {
            app.settings.wallpaper = wall; app.store.conversations[id] = Conversation()
            let s = Stage(dress(ZStack { ChatWallpaper(style: wall); ConversationPane(group: g) }, app), CGSize(width: 760, height: 700), dark: dark); defer { s.close() }
            await s.until { !s.all(Skeleton.V.self).isEmpty }
            let v = try #require(s.all(Skeleton.V.self).first), come = try #require(v.body.animation(forKey: RollingView.come)); #expect(come.beginTime > CACurrentMediaTime() - 0.2 && come.fillMode == .backwards)
            await s.nap(0.9); try s.shot("chat-\(wall)-\(dark ? "dark" : "light")")
            app.store.conversations[id] = real
            await s.until { !s.all(NSTableView.self).isEmpty }; #expect(!s.all(Skeleton.V.self).isEmpty, "骨架还在淡出去")
            #expect(!faint(try #require(s.all(NSTableView.self).first)).isEmpty, "列表是淡进来的，不是一下蹦出来")
            await s.until { s.all(Skeleton.V.self).isEmpty }; #expect(s.all(Skeleton.V.self).isEmpty && !s.all(NSTableView.self).isEmpty)
            await s.nap(0.3); try s.shot("chat-\(wall)-\(dark ? "dark" : "light")-done")
        }
        app.settings.wallpaper = "pattern"
    }
    /// 消息列表最外面那几层里最淡的有多淡
    private func faint(_ v: NSView) -> [String] { var a: [String] = [], l = v.layer; while let x = l { let o = (x.presentation() ?? x).opacity; if o < 1 { a.append("\(type(of: x)) \(x.delegate.map { "\(type(of: $0))" } ?? "") \(o) \(x.animationKeys() ?? [])") }; l = x.superlayer }; return a }
    @Test func 手里有的会话_打开就在_不淡() async throws {
        moving(); defer { still() }
        let app = await ready(), l = app.store.groups.filter { !$0.isDirect && $0.lastSeq > 0 }; app.store.stop()
        for g in l.prefix(2) { await app.store.open(g.id) }
        struct Pane: View { @Environment(AppModel.self) var app; var body: some View { if let g = app.store.group(app.store.selected) { ConversationPane(group: g).id(g.id) } } }
        let s = Stage(dress(Pane(), app), CGSize(width: 760, height: 700)); defer { s.close() }
        await s.until { !s.all(NSTableView.self).isEmpty }; #expect(s.all(Skeleton.V.self).isEmpty)
        let old = s.all(NSTableView.self).first; await app.store.open(l[0].id); await s.until { s.all(NSTableView.self).contains { $0 !== old } }
        let t = try #require(s.all(NSTableView.self).first { $0 !== old }); await s.nap(0.03); let pale = faint(t); #expect(pale == [], "\(pale)"); #expect(s.all(Skeleton.V.self).isEmpty)
    }

    // ---- 断线提示 ----
    @Test func 断线只换顶栏第二行_不推下面的东西() async throws {
        let app = await ready(), id = try #require(app.store.groups.first { !$0.isDirect && $0.lastSeq > 0 }?.id); await app.store.open(id); app.store.stop()
        let g = try #require(app.store.group(id)), s = Stage(dress(ZStack { ChatWallpaper(style: "pattern"); ConversationPane(group: g) }, app), CGSize(width: 760, height: 700)); defer { s.close() }
        await s.nap(0.4); let was = try #require(ConversationLayout.insets[id]?.top); try s.shot("link-fine")
        #expect(app.linkState == .fine && ChatStore.LinkState.fine.words == nil)
        for (kind, words) in [("", "正在连接…"), ("wait", "等待网络…"), ("update", "正在更新…")] {
            app.settings.setFlag("probe.offline", true); app.settings.extra["probe.offline.as"] = kind
            #expect(app.linkState.words == words && app.linkState.note != nil); await s.nap(0.35)
            #expect(ConversationLayout.insets[id]?.top == was, "高度不变，置顶条和消息不动"); try s.shot("link-\(kind.isEmpty ? "connect" : kind)")
        }
        app.settings.setFlag("probe.offline", false)
    }
    @Test func 左下角圆钮_断着才在_正在更新时已经收了() async {
        let app = await ready(), s = Stage(dress(LinkKnob(), app), CGSize(width: 200, height: 60)); defer { s.close() }
        await s.nap(0.1); #expect(s.all(Spinner.V.self).isEmpty)
        app.settings.setFlag("probe.offline", true); await s.until { !s.all(Spinner.V.self).isEmpty }; #expect(s.all(Spinner.V.self).count == 1)
        app.settings.extra["probe.offline.as"] = "update"; await s.until { s.all(Spinner.V.self).isEmpty }; #expect(s.all(Spinner.V.self).isEmpty)
    }

    // ---- 启动 ----
    @Test func 启动_有登录信息先画架子_到了淡掉() async throws {
        moving(); defer { still() }
        let app = await ready(), key = "/social/api/chat/groups"
        DripStub.set(key, .init(data: Data(#"{"ok":true,"connected":true,"mapped":true,"imUserId":"me","mediaHosts":[],"groups":[]}"#.utf8), parts: 1))
        let store = ChatStore(api: ChatAPI(base: ServerBase("http://127.0.0.1:9")!, protocols: [DripStub.self]), vault: MemoryVault("tok")); app.store = store
        struct Root: View { @Environment(AppModel.self) var app; var body: some View { Color.clear.overlay { ShellGate() } } }
        for dark in [false, true] {
            let s = Stage(dress(Root().modifier(ListMeasure(app: app)), app), CGSize(width: 1180, height: 780), dark: dark); defer { s.close() }
            if !dark { await s.nap(0.1); #expect(store.phase == .checking && !store.known && s.all(Skeleton.V.self).isEmpty, "还不知道有没有登录：不画") }
            DripStub.let_(key, 0); let t = Task { await store.signedIn(token: "tok") }
            await s.until { !s.all(Skeleton.V.self).isEmpty }; #expect(s.all(Skeleton.V.self).count == 1); await s.nap(0.9); try s.shot("launch-\(dark ? "dark" : "light")")
            DripStub.let_(key, 1); await t.value; #expect(store.phase == .ready); let from = CACurrentMediaTime()
            await s.until { s.all(Skeleton.V.self).isEmpty }; let took = CACurrentMediaTime() - from; #expect(s.all(Skeleton.V.self).isEmpty && took >= 0.15, "\(took)")
        }
        store.stop()
    }
    /// 深色的会话页离屏画不出来（毛玻璃），壁纸和骨架单独叠起来看
    @Test func 骨架在各种壁纸上的样子() async throws {
        guard ProcessInfo.processInfo.environment["AVE_CHAT_SHOTS"] != nil else { return }
        moving(); defer { still() }; let app = await ready(); app.store.stop()
        for dark in [false, true] { for wall in ["pattern", "gradient", "plain"] {
            let s = Stage(dress(ZStack { ChatWallpaper(style: wall); Skeleton(.bubbles(top: 72, bottom: 58), tone: .wall, wait: 0) }, app), CGSize(width: 500, height: 500), dark: dark)
            await s.nap(0.9); try s.shot("wall-\(wall)-\(dark ? "dark" : "light")"); s.close()
        } }
    }
    /// 和真的主界面对一对
    @Test func 架子和真的主界面对得上() async throws {
        guard ProcessInfo.processInfo.environment["AVE_CHAT_SHOTS"] != nil else { return }
        let app = await ready(); app.store.stop()
        let s = Stage(dress(AppShell(), app), CGSize(width: 1180, height: 780)); await s.nap(0.6); try s.shot("launch-real"); s.close()
        for (name, w, top, compact) in [("single", 640.0, false, false), ("top", 1180, true, true), ("slim", 730, false, false)] {
            app.settings.foldersOnTop = top; app.settings.compactList = compact
            let s = Stage(dress(ShellSkeleton().modifier(ListMeasure(app: app)), app), CGSize(width: w, height: 780)); await s.nap(0.6); try s.shot("launch-\(name)"); s.close()
        }
    }

    // ---- 群资料 ----
    @Test func 往前找着的时候不说没有() async {
        var c = Conversation(); let f = InfoFeed()
        #expect(InfoWait.now(nil, f, hold: false) == .first && InfoWait.now(c, f, hold: false) == .first)
        c.error = "断了"; #expect(InfoWait.now(c, f, hold: false) == .none); c.error = nil
        c.loaded = true; #expect(InfoWait.now(c, f, hold: true) == .first, "还在滑进来"); #expect(InfoWait.now(c, f, hold: false) == .none, "都在手里，真的没有")
        c.hasOlder = true; #expect(InfoWait.now(c, f, hold: false) == .more, "还没开始找，也不先说没有")
        var go = false; f.older = { while !go { try? await Task.sleep(for: .milliseconds(5)) }; return false }
        f.set(near: true); f.set(on: true); #expect(f.busy && InfoWait.now(c, f, hold: false) == .more)
        go = true; for _ in 0..<200 where f.busy { try? await Task.sleep(for: .milliseconds(5)) }; #expect(f.tried && InfoWait.now(c, f, hold: false) == .none, "找过一口气了，还没有")
        c.loadingOlder = true; #expect(InfoWait.now(c, f, hold: false) == .more); c.loadingOlder = false
        f.set(on: false); #expect(!f.tried, "换到另一栏重新找"); #expect(InfoWait.more.found("没有文件") == "还没有找到" && InfoWait.none.found("没有文件") == "没有文件")
    }
    @Test func 成员第一页没到_六行骨架_到了行不跳() async throws {
        moving(); defer { still() }
        let app = await ready(), g = try #require(app.store.groups.first { !$0.isDirect && $0.memberCount > 6 }); app.store.stop()
        await app.store.loadMembers(g.id); let real = try #require(app.store.members[g.id])
        for tab in ["members", "media", "files"] {
            app.ui.infoTab = tab; app.store.members[g.id] = nil; let conv = app.store.conversations[g.id]; app.store.conversations[g.id] = Conversation()
            let s = Stage(dress(ScrollView { LazyVStack(spacing: 0) {
                switch tab {
                case "members": GroupInfoMembers(group: g, found: nil)
                case "media": GroupInfoMedia(group: g, shelf: InfoShelf(), feed: InfoFeed(), sweep: InfoSweep())
                default: GroupInfoFiles(group: g, shelf: InfoShelf(), feed: InfoFeed())
                }
            }.padding(20) }.background(Theme.page), app), CGSize(width: 640, height: 480), dark: tab == "media")
            await s.until { !s.all(Skeleton.V.self).isEmpty }; let v = try #require(s.all(Skeleton.V.self).first)
            #expect(abs(v.frame.height - [ "members": 312, "media": Bones.height(.grid(3), width: 600)!, "files": 174 ][tab]!) < 1); await s.nap(0.9); try s.shot("info-\(tab)")
            if tab == "members" { app.store.members[g.id] = real; await s.until { s.all(Skeleton.V.self).isEmpty }; #expect(s.all(Skeleton.V.self).isEmpty); await s.nap(0.2); try s.shot("info-members-done") }
            app.store.conversations[g.id] = conv; s.close()
        }
        app.ui.infoTab = "members"
    }

    // ---- 网回来自己补图 ----
    @Test func 网回来_没取到的图自己补_有图的和按停的不动() async throws {
        let l = ImageLoader(api: ChatAPI(base: ServerBase("http://127.0.0.1:9")!, protocols: [DripStub.self])), tag = UUID().uuidString.prefix(6)
        let img = NSImage(size: NSSize(width: 8, height: 8), flipped: false) { NSColor.red.setFill(); $0.fill(); return true }, png = try #require(NSBitmapImageRep(data: img.tiffRepresentation!)?.representation(using: .png, properties: [:]))
        let bad = "bad\(tag)", good = "good\(tag)", off = "off\(tag)"; DripStub.set(bad, .init(status: 502, hold: false)); DripStub.set(good, .init(data: png, hold: false)); DripStub.set(off, .init(data: png))
        let v = HStack { ForEach([bad, good, off], id: \.self) { RemoteImage(path: "/m?u=" + $0, ringed: true) { Color.gray }.frame(width: 20, height: 20) } }.environment(\.imageLoader, l), s = Stage(v, CGSize(width: 100, height: 40)); defer { s.close() }
        await s.until { l.cached("/m?u=" + good) != nil && l.state("/m?u=" + bad).phase == .off && DripStub.count(off) == 1 }
        l.stop("/m?u=" + off); await s.nap(0.05)
        DripStub.set(bad, .init(data: png, hold: false)); l.revive()
        await s.until { l.cached("/m?u=" + bad) != nil }; #expect(l.cached("/m?u=" + bad) != nil); await s.nap(0.1)
        #expect(DripStub.count(bad) == 1 && DripStub.count(good) == 1 && DripStub.count(off) == 1 && l.state("/m?u=" + off).phase == .off)
    }
}
