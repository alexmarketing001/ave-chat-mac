import AppKit
import SwiftUI
import Testing
@testable import ChatCore
@testable import AveChatUI

// 资料页：往下滚时的顶栏、图片墙（按月、多选、自动往前取）、语音、一个人发过的内容、成员右键菜单。数据全是编的

private let host = "https://\(DemoMsg.mediaHost)"
private func message(_ seq: Int, _ body: [[String: Any]], from: String = "u1", at: Int = 1_000_000, recalled: Bool = false) -> ChatMessage {
    ChatMessage(try! JSONValue(data: JSONSerialization.data(withJSONObject: ["msg_seq": seq, "sender_user_id": from, "sender_nickname": "示例 \(from)", "sent_at": at, "recalled": recalled, "body": body])))
}
private func text(_ s: String) -> [String: Any] { ["MsgType": "TIMTextElem", "MsgContent": ["Text": s]] }
private func image(_ name: String) -> [String: Any] { ["MsgType": "TIMImageElem", "MsgContent": ["ImageInfoArray": [["URL": "\(host)/\(name)_80x60.png", "Type": 1, "Width": 80, "Height": 60]]]] }
private func voice(_ name: String, _ s: Int) -> [String: Any] { ["MsgType": "TIMSoundElem", "MsgContent": ["Url": "\(host)/\(name)_\(s)s.wav", "Second": s]] }
private let file: [String: Any] = ["MsgType": "TIMFileElem", "MsgContent": ["Url": "\(host)/files/a.pdf", "FileSize": 2048, "FileName": "示例说明.pdf"]]
private var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
private func at(_ y: Int, _ m: Int, _ d: Int) -> Int { Int(utc.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!.timeIntervalSince1970) }
private func line(_ y: Int, _ m: Int, _ d: Int) -> Timeline { Timeline(calendar: utc, now: Date(timeIntervalSince1970: TimeInterval(at(y, m, d)))) }

@MainActor private func ready() async -> AppModel { setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1); let app = AppModel(); await app.store.start(); return app }
@MainActor private func until(_ done: () -> Bool) async throws { for _ in 0..<200 where !done() { try await Task.sleep(for: .milliseconds(20)) }; #expect(done()) }
@MainActor private func stage(_ root: some View, _ app: AppModel, _ size: CGSize = CGSize(width: 800, height: 600)) -> NSWindow {
    let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false); w.isReleasedWhenClosed = false
    let h = NSHostingView(rootView: root.environment(app).environment(\.imageLoader, app.loader).frame(width: size.width, height: size.height)); h.sizingOptions = []; w.contentView = h
    w.alphaValue = 0; w.ignoresMouseEvents = true; w.orderFrontRegardless(); return w
}
@MainActor private func scroll(_ v: NSView) -> NSScrollView? { (v as? NSScrollView) ?? v.subviews.lazy.compactMap { scroll($0) }.first }

@MainActor @Suite struct 资料页顶栏 {
    typealias M = PageHeadMath
    @Test func 名字在三十六点里缩小停在正中() {
        let name: CGFloat = 160, sub: CGFloat = 184, dock = name - M.nameAt
        // 还早：顶栏里什么都没有
        #expect(M.pose(0, name: name, sub: sub).opacity == 0 && M.pose(0, name: name, sub: sub).veil == 0)
        #expect(M.pose(dock - M.run - 1, name: name, sub: sub).opacity == 0)
        // 刚换手：和内容里的那份一样大、在同一个地方，看不出换了
        let start = M.pose(dock - M.run + 0.001, name: name, sub: sub)
        #expect(start.opacity == 1 && abs(start.nameScale - 1) < 0.001 && abs(start.nameY - (M.nameAt + M.run)) < 0.01 && abs(start.subY - start.nameY - (sub - name)) < 0.01)
        let half = M.pose(dock - M.run / 2, name: name, sub: sub)
        #expect(abs(half.nameScale - 0.875) < 0.001 && abs(half.nameY - (M.nameAt + 18)) < 0.01, "跟着手指走，一半就是 17.5 号")
        // 到了就停住，再滚也不动
        for more in [0, 10, 5000] as [CGFloat] {
            let p = M.pose(dock + more, name: name, sub: sub)
            #expect(p.nameY == M.nameAt && p.subY == M.subAt && abs(p.nameScale * M.big - 15) < 0.001 && abs(p.subScale * M.subBig - 12) < 0.001)
        }
    }
    @Test func 顶栏的底在七十二点里显出来() {
        let from: CGFloat = 160 - M.nameAt - M.run
        #expect(M.pose(from, name: 160, sub: 184).veil == 0 && abs(M.pose(from + 36, name: 160, sub: 184).veil - 0.5) < 0.001 && M.pose(from + 72, name: 160, sub: 184).veil == 1 && M.pose(from + 900, name: 160, sub: 184).veil == 1)
        // 要重画的只有这一段：两头以外停住，滚长名单时顶栏不跟着算
        let s = M.span(name: 160); #expect(s.lowerBound < from && s.upperBound > from + 72 && s.upperBound - s.lowerBound < 90)
        #expect(M.pose(s.upperBound, name: 160, sub: 184) == M.pose(99999, name: 160, sub: 184) && M.pose(s.lowerBound, name: 160, sub: 184) == M.pose(0, name: 160, sub: 184))
    }
    @Test func 名字两行时原地淡过去() {
        #expect(!M.folded(24) && M.folded(48))
        let p = M.pose(160 - M.nameAt - 18, name: 160, sub: 190, folded: true); #expect(p.nameY == M.nameAt && abs(p.opacity - 0.5) < 0.001)
    }
    @Test func 吸顶松开错开几点() {
        #expect(!M.stuck(1, was: false) && M.stuck(0.4, was: false))
        #expect(M.stuck(3.9, was: true) && !M.stuck(4, was: true), "吸住以后往回退不到 4 点不松开")
    }
    @Test func 头像圆钮滚到顶栏底下之前收完() {
        #expect(M.tuck(bottom: 134, height: 108) == 1 && M.tuck(bottom: M.bar + 10, height: 108) == 0)
        // 一行小字（群号）：不和顶栏里的字叠着
        #expect(M.tuck(bottom: M.bar + 2, height: 15) == 0 && M.tuck(bottom: 90, height: 15) == 1)
    }
    @Test func 真的滚一遍() async throws {
        let app = await ready(), id = try #require(app.store.groups.first { $0.memberCount > 1000 }?.id); await app.store.open(id); await app.store.loadMembers(id)
        let head = PageHead()
        let w = stage(ScrollView { VStack(spacing: 0) {
            Color.clear.frame(height: 100); Text("示例群").font(.system(size: 20)).headName(head); Text("386 位成员").font(.system(size: 13)).headSub(head)
            Color.clear.frame(height: 60); Text("分段").frame(height: 30).headTabs(head); Color.clear.frame(height: 3000) }.headTop().headContent(head) }, app); defer { w.orderOut(nil) }
        try await until { head.name.midY > 100 && head.sub.midY > head.name.midY }
        #expect(head.pose.opacity == 0 && !head.stuck)
        let sv = try #require(scroll(w.contentView!)), clip = sv.contentView, dock = head.name.midY - M.nameAt
        clip.setBoundsOrigin(NSPoint(x: 0, y: dock - 18)); sv.reflectScrolledClipView(clip)
        try await until { head.pose.opacity == 1 }; #expect(abs(head.pose.nameScale - 0.875) < 0.02)
        let at = head.name; clip.setBoundsOrigin(NSPoint(x: 0, y: 1500)); sv.reflectScrolledClipView(clip)
        try await until { head.stuck && head.pose.nameY == M.nameAt }; #expect(head.name == at, "滚动时名字在内容里的位置不变")
        clip.setBoundsOrigin(.zero); sv.reflectScrolledClipView(clip); try await until { !head.stuck && head.pose.opacity == 0 }
    }
    @Test func 副标题按栏写() {
        let s = InfoShelf(), ms = [message(1, [image("a")]), message(2, [image("b"), image("c")]), message(3, [text("看 https://example.com/x")])]
        for t in ["media", "files", "links"] { s.fill(t, ms, hidden: []) }
        #expect(s.counted("members", members: 1862) == "1862 位成员" && s.counted("members", members: 0) == "")
        #expect(s.counted("media", members: 0) == "3 张图片和视频（已加载）" && s.counted("files", members: 0) == "0 个文件（已加载）" && s.counted("links", members: 0) == "1 个链接（已加载）")
    }
}

@MainActor @Suite struct 资料页图片墙 {
    @Test func 按月分开_最新的一个月不写标题() {
        let ms = [message(1, [image("a")], at: at(2025, 12, 30)), message(2, [image("b")], at: at(2026, 9, 1)), message(3, [image("c")], at: at(2026, 11, 2)), message(4, [image("d"), image("e")], at: at(2026, 11, 20))]
        let m = Contacts.months(Contacts.media(ms), line(2026, 12, 5))
        #expect(m.map(\.title) == ["", "9月", "2025年12月"] && m.map { $0.items.map(\.id) } == [["4-0", "4-1", "3-0"], ["2-0"], ["1-0"]])
        #expect(Contacts.months([]).isEmpty)
        #expect(Contacts.day(at(2026, 11, 3), line(2026, 12, 5)) == "11月3日" && Contacts.day(at(2025, 1, 9), line(2026, 12, 5)) == "2025年1月9日")
        var c = Conversation(); #expect(GroupInfoLoadedNote.text(c, found: "没有文件") == "只包含已加载的消息：0 条里没有文件")
        c.messages = ms; #expect(GroupInfoLoadedNote.text(c, found: "找到 5 个", line(2026, 12, 5)) == "只包含已加载的消息：4 条里找到 5 个，已查到 2025年12月30日")
    }
    @Test func 几列按宽度算() {
        #expect(InfoGrid.columns(200) == 3 && InfoGrid.columns(332) == 3 && InfoGrid.columns(442) == 3 && InfoGrid.columns(443) == 4 && InfoGrid.columns(745) == 6)
        // 系统的网格排出来也是这么多列：拖着选时按这个数找格子
        for width in [443, 600, 745] as [CGFloat] {
            let side = (width + 1) / CGFloat(InfoGrid.columns(width)) - 1
            let v = LazyVGrid(columns: [GridItem(.adaptive(minimum: InfoGrid.least), spacing: InfoGrid.gap)], spacing: InfoGrid.gap) { ForEach(0..<InfoGrid.columns(width), id: \.self) { _ in Color.red.aspectRatio(1, contentMode: .fit) } }
            let h = NSHostingController(rootView: v.frame(width: width)).sizeThatFits(in: CGSize(width: width, height: 5000)).height
            #expect(abs(h - side) < 1, "\(width)：正好一行，高 \(h)")
        }
    }
    @Test func 拖着连选_往回拖恢复() {
        let ids = (0..<8).map { "\($0)" }
        #expect(InfoGrid.sweep([], ids, from: 2, to: 5) == ["2", "3", "4", "5"] && InfoGrid.sweep([], ids, from: 5, to: 2) == ["2", "3", "4", "5"])
        #expect(InfoGrid.sweep(["0"], ids, from: 2, to: 3) == ["0", "2", "3"], "往回拖：先前多选上的去掉，原来选着的还在")
        #expect(InfoGrid.sweep(["1", "2", "3", "7"], ids, from: 1, to: 2) == ["3", "7"], "从选着的开始拖是去掉")
        #expect(InfoGrid.sweep(["1"], ids, from: 9, to: 2) == ["1"])
        #expect(InfoGrid.index(CGPoint(x: 5, y: 5), width: 600, count: 9) == 0 && InfoGrid.index(CGPoint(x: 599, y: 5), width: 600, count: 9) == 4 && InfoGrid.index(CGPoint(x: 599, y: 130), width: 600, count: 7) == 6 && InfoGrid.index(.zero, width: 600, count: 0) == nil)
    }
    @Test func 跨月份连选() {
        let l = Contacts.months(Contacts.media((1...8).map { message($0, [image("p\($0)")], at: $0 <= 3 ? at(2026, 10, $0) : at(2026, 11, $0)) }), line(2026, 12, 1))
        let s = InfoSweep(), ui = UIState(); ui.mediaPicking = true
        s.frames = [l[0].id: CGRect(x: 20, y: 300, width: 600, height: 119), l[1].id: CGRect(x: 20, y: 450, width: 600, height: 119)]
        // 从上个月第 4 张（序号 5）拖到下个月第 1 张（序号 3）
        s.drag(CGPoint(x: 20 + 3 * 120 + 5, y: 310), CGPoint(x: 30, y: 460), l, ui); #expect(ui.mediaPicked == ["5-0", "4-0", "3-0"])
        s.drag(CGPoint(x: 385, y: 310), CGPoint(x: 385, y: 435), l, ui); #expect(ui.mediaPicked == ["5-0", "4-0"], "停在两个月之间：算到上一段的末尾")
        s.end(); s.drag(CGPoint(x: 30, y: 460), CGPoint(x: 30, y: 460), l, ui); #expect(ui.mediaPicked == ["5-0", "4-0", "3-0"], "再拖一次接着原来选的")
    }
    @Test func Esc先退出多选再返回() {
        let ui = UIState()
        ui.openInfo("a", "media"); ui.mediaPicking = true; ui.mediaPicked = ["1-0"]; ui.infoQuery = "老"
        ui.escape(); #expect(!ui.mediaPicking && ui.mediaPicked.isEmpty && ui.pages == [.info("a")] && ui.infoQuery == "老")
        ui.escape(); ui.escape(); #expect(ui.pages.isEmpty)
        ui.openInfo("a", "media"); ui.mediaPicking = true; ui.openInfo("b", "media"); #expect(!ui.mediaPicking, "换了群")
        ui.mediaPicking = true; ui.reset(); #expect(!ui.mediaPicking)
    }
    @Test func 转发复制链接删除能撤销() async throws {
        let app = await ready(), id = app.store.groups[0].id; await app.store.open(id)
        let a = Contacts.media([message(9, [image("a"), image("b")]), message(4, [image("c")])]); #expect(a.count == 3)
        InfoMediaActions.forward(a, in: id, app); #expect(app.ui.sheet == .forward(chat: id, seqs: [4, 9]), "一条消息选了两张也只转发一次"); app.ui.sheet = nil
        InfoMediaActions.forward([], in: id, app); #expect(app.ui.sheet == nil)
        InfoMediaActions.copyLink(a[0], app); #expect(app.ui.toast == "链接已复制")
        app.ui.openInfo(id, "media"); app.ui.mediaPicking = true
        InfoMediaActions.hide(a, in: id, app)
        #expect(app.local.isHidden(id, 4) && app.local.isHidden(id, 9) && !app.ui.mediaPicking && app.ui.pages == [.info(id)], "删完还在这一页")
        #expect(app.ui.toastButton?.title == "撤销"); app.ui.toastButton?.run()
        #expect(!app.local.isHidden(id, 4) && !app.local.isHidden(id, 9) && app.ui.toast == "已恢复 2 条消息" && app.ui.toastButton == nil && MenuCenter.shared.undo == nil)
        // 右键「回到这条消息」：收掉资料页去跳
        app.ui.mediaPicking = true; InfoMediaActions.locate(a[0], in: id, app); #expect(app.ui.pages.isEmpty && !app.ui.mediaPicking)
    }
    @Test func 存几张_取不到的说清楚() async throws {
        #expect(InfoMediaActions.said(["a.png"], failed: 0, why: "", place: "「下载」") == "已存到「下载」：a.png")
        #expect(InfoMediaActions.said(["a", "b"], failed: 1, why: "", place: "「下载」") == "已存 2 个到「下载」，还有 1 个没有取到" && InfoMediaActions.said([], failed: 2, why: "图片取不到", place: "") == "没有存上：图片取不到")
        let app = await ready(), name = "wall\(UUID().uuidString.prefix(6))"
        InfoMediaActions.save(Contacts.media([message(1, [image(name)]), message(2, [image(name + "b")])]), app)
        try await until { !InfoMediaActions.saving }
        #expect(app.ui.toast?.hasPrefix("已存 2 个到") == true && app.ui.toastButton?.title == "在访达中显示")
        let dir = MediaSave.folder(app), made = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).filter { $0.lastPathComponent.hasPrefix(name) }
        #expect(made.count == 2 && made.allSatisfy { $0.pathExtension == "png" }); made.forEach { try? FileManager.default.removeItem(at: $0) }
        app.ui.toastButton?.run(); #expect(app.ui.toast == "文件已经不在原来的位置了")
    }

    // ---- 自动往前取 ----
    @Test func 离底一屏自动取_一口气最多五页() async throws {
        #expect(InfoFeed.near(bottom: 1199, height: 600) && !InfoFeed.near(bottom: 1200, height: 600))
        let f = InfoFeed(); var n = 0; f.older = { n += 1; return true }
        f.set(near: true); try await Task.sleep(for: .milliseconds(60)); #expect(n == 0, "还没停稳不取")
        f.set(on: true); #expect(f.busy); try await until { !f.busy }; #expect(n == 5 && f.pages == 5, "一直没填满也停下")
        f.set(near: true); #expect(!f.busy, "没再滚就不接着取")
        f.pull(); f.pull(); try await until { !f.busy }; #expect(n == 10, "自己点一下再来一口气，连点不会叠着取")
        // 滚远了又回来
        f.set(near: false); f.set(near: true); #expect(f.busy); f.set(on: false); try await until { !f.busy }; #expect(n == 11, "页面收了就不接着取下一页")
    }
    @Test func 填满一屏就停_没有更早的就停() async throws {
        let f = InfoFeed(); var n = 0
        f.older = { [weak f] in n += 1; if n == 2 { f?.set(near: false) }; return true }
        f.set(on: true); f.set(near: true); try await until { !f.busy }; #expect(n == 2)
        f.older = { n += 1; return false }; f.set(near: true); try await until { !f.busy }; #expect(n == 3)
    }
    @Test func 真的往前取一页() async throws {
        let app = await ready(), g = try #require(app.store.groups.first { $0.name.contains("压力") }); await app.store.open(g.id)
        try await until { app.store.conversations[g.id]?.loaded == true && app.store.conversations[g.id]?.loadingOlder == false }
        let was = app.store.conversations[g.id]!.messages.count
        #expect(await InfoFeed.page(g.id, app.store)); #expect(app.store.conversations[g.id]!.messages.count > was)
        #expect(await !InfoFeed.page("没有这个群", app.store))
    }
    /// 停稳以后切栏：关和开的先后错了就不会取
    @Test func 从成员切到图片也自动取() async throws {
        let app = await ready(), g = try #require(app.store.groups.first { $0.name.contains("压力") }); await app.store.open(g.id)
        let w = stage(SlideStage(), app); defer { w.orderOut(nil) }
        app.ui.openInfo(g.id, "members"); try await Task.sleep(for: .seconds(1.2)); try await until { app.store.conversations[g.id]?.loadingOlder == false }
        let was = app.store.conversations[g.id]!.messages.count
        app.ui.openInfo(g.id, "links"); try await until { app.store.conversations[g.id]!.messages.count > was }
    }
    @Test func 聊天那边正取着就等它() async throws {
        let app = await ready(), g = try #require(app.store.groups.first { $0.name.contains("压力") }); await app.store.open(g.id)
        try await until { app.store.conversations[g.id]?.loaded == true && app.store.conversations[g.id]?.loadingOlder == false }
        let n = app.store.conversations[g.id]!.messages.count
        async let chat: Void = app.store.loadOlder(g.id); async let info = InfoFeed.page(g.id, app.store)
        let got = await info; await chat; #expect(got && app.store.conversations[g.id]!.messages.count > n)
    }
}

@MainActor @Suite struct 资料页语音和这个人发过的 {
    @Test func 语音没有就不出这一栏() {
        let ms = [message(1, [voice("a", 4)]), message(2, [text("你好")]), message(3, [voice("b", 9)], recalled: true)], s = InfoShelf()
        s.fill("members", ms, hidden: []); #expect(s.hasVoice && s.voices.isEmpty, "停在别的栏：只知道有没有，不去列")
        s.fill("voice", ms, hidden: []); #expect(s.voices.map(\.seq) == [1] && s.voices[0].seconds == 4)
        s.fill("voice", ms, hidden: [1]); #expect(!s.hasVoice && s.voices.isEmpty)
        #expect(GroupInfoPage.tabs(direct: false, voice: true).map(\.id) == ["members", "media", "files", "links", "voice"] && GroupInfoPage.tabs(direct: true).map(\.id) == ["media", "files", "links"])
        #expect(GroupInfoPage.tab("voice", direct: false) == "members" && GroupInfoPage.tab("voice", direct: false, voice: true) == "voice")
        #expect(InfoVoiceRow.line(.idle, elapsed: 0, duration: 0, seconds: 64) == "1:04" && InfoVoiceRow.line(.playing, elapsed: 2, duration: 7, seconds: 7) == "0:02 / 0:07" && InfoVoiceRow.line(.failed("取不到"), elapsed: 0, duration: 0, seconds: 7) == "取不到")
    }
    @Test func 一个人在各个群发过的合在一起() {
        func c(_ ms: [ChatMessage]) -> Conversation { var c = Conversation(); c.messages = ms; return c }
        let all = ["g1": c([message(1, [image("a")], at: 100), message(2, [text("https://example.com/a")], at: 200), message(3, [image("x")], from: "u2", at: 300)]),
                   "g2": c([message(1, [image("b")], at: 150), message(2, [voice("v", 3)], at: 160), message(3, [file], at: 170), message(4, [text("又发 https://example.com/a")], at: 400), message(5, [image("c")], at: 500, recalled: true)]),
                   "退了的群": c([message(1, [image("d")], at: 900)])]
        let f = PersonShelf.find("u1", all, groups: ["g1", "g2"], hidden: [:])
        #expect(f.media.map(\.id) == ["g2|1-0", "g1|1-0"], "新的在前，写得出是哪个群")
        #expect(f.links.map(\.chat) == ["g2"] && f.files.count == 1 && f.voices.count == 1 && f.said == 6)
        #expect(f.tabs.map(\.id) == ["groups", "media", "files", "links", "voice"])
        #expect(PersonShelf.find("u1", all, groups: ["g1", "g2"], hidden: ["g2": [1, 2, 3, 4]]).tabs.map(\.id) == ["groups", "media", "links"] && PersonShelf.Finds().tabs.map(\.id) == ["groups"], "空的栏不出现")
    }
}

@MainActor @Suite struct 成员右键菜单 {
    @Test func 自己只有查看和复制() {
        #expect(MemberAction.items(me: true) == [.profile, .copyName, .copyID])
        let l = MemberAction.items(me: false); #expect(l.map { $0.title(remark: false, starred: false, blocked: false) } == ["查看资料", "@TA", "复制昵称", "复制账号", "写备注（仅本机）", "星标（仅本机）", "屏蔽（仅本机）"])
        #expect(l.map { $0.title(remark: true, starred: true, blocked: true) }.suffix(3) == ["改备注（仅本机）", "取消星标", "取消屏蔽"])
    }
    @Test func 每一项都真的做() async throws {
        let app = await ready(), ui = app.ui, g = try #require(app.store.groups.first { !$0.isDirect }), m = Member(id: "demo-u-menu", nickname: "示例成员"); await app.store.open(g.id)
        ui.openInfo(g.id); MemberAction.profile.run(m, in: g.id, app); #expect(ui.pages == [.info(g.id), .person(m.id)]); ui.back()
        MemberAction.copyName.run(m, in: g.id, app); #expect(ui.toast == "昵称已复制"); MemberAction.copyID.run(m, in: g.id, app); #expect(ui.toast == "账号已复制")
        MemberAction.star.run(m, in: g.id, app); MemberAction.block.run(m, in: g.id, app); #expect(app.local.data.starredPeople.contains(m.id) && app.local.data.blockedPeople.contains(m.id) && ui.toast?.contains("只保存在这台电脑上") == true)
        MemberAction.remark.run(m, in: g.id, app); #expect(ui.profile == m.id && ui.remarkFor == m.id); ui.back()
    }
    @Test func at只填进这个群不跳走() async throws {
        let app = await ready(), ui = app.ui, gs = app.store.groups.filter { !$0.isDirect }, m = Member(id: "demo-u-at", nickname: "示例成员"); await app.store.open(gs[0].id)
        ui.openInfo(gs[0].id); let tick = ui.focusTick
        MemberAction.mention.run(m, in: gs[0].id, app)
        #expect(ui.pages.isEmpty && app.store.selected == gs[0].id && app.store.drafts[gs[0].id] == "@示例成员 " && ui.focusTick == tick + 1)
        // 从通讯录看的是别的群：换到那个群
        ui.tab = .contacts; ui.openInfo(gs[1].id); MemberAction.mention.run(m, in: gs[1].id, app)
        try await until { app.store.selected == gs[1].id && ui.tab == .chats }; #expect(app.store.drafts[gs[1].id] == "@示例成员 ")
    }
    @Test func 改备注停稳了光标落进去() async throws {
        let app = await ready(), ui = app.ui, id = app.store.groups[0].id; await app.store.open(id)
        let w = stage(SlideStage(), app); defer { w.orderOut(nil) }
        ui.openInfo(id); PersonActions.editRemark("demo-u-remark", app)
        try await until { ui.remarkFor == nil && w.firstResponder is NSTextView }
    }
}
