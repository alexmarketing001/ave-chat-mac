import Testing
import AppKit
import SwiftUI
@testable import AveChatUI

/// 全程用假的识别：不碰麦克风，不弹权限框
@MainActor @Suite(.serialized) struct 语音输入 {
    private func until(_ ok: () -> Bool) async { for _ in 0..<600 where !ok() { try? await Task.sleep(for: .milliseconds(10)) } }
    private func made(_ e: StagedDictation) -> Dictation { let d = Dictation(); d.make = { e }; return d }

    // ---- 写到哪 ----
    @Test func 一段话改来改去_整段换_说完了接着往下写() {
        var s = DictationSpot(at: 2), f = "你好世界"
        func hear(_ t: String, _ done: Bool = false) -> Bool { guard let p = s.hear(t, done: done, in: f) else { return false }; f = (f as NSString).replacingCharacters(in: p.range, with: p.text); return true }
        #expect(hear("今") && f == "你好今世界"); #expect(hear("今天") && f == "你好今天世界"); #expect(hear("今天，", true) && f == "你好今天，世界")
        #expect(hear("开会") && f == "你好今天，开会世界", "定下来的不再动")
        // 有的系统后面报的一整段里还带着前面那句
        #expect(hear("今天，开完会") && f == "你好今天，开完会世界")
        // 重新开一轮：写好的都算数
        #expect(hear("", true) && hear("再说") && f == "你好今天，开完会再说世界")
    }
    @Test func 人自己改了那一段_就不再替他改() {
        var s = DictationSpot(at: 0); #expect(s.hear("今天", done: false, in: "") != nil)
        #expect(s.hear("今天开会", done: false, in: "明天") == nil && s.hear("今天开会", done: false, in: "") == nil)
    }

    // ---- 开和停 ----
    @Test func 点了才开始_再点就停() async {
        let app = await ComposerStand.ready(), e = StagedDictation(), d = made(e); var got: [String] = []
        #expect(d.state == .off && e.started == 0)
        await d.toggle("g", app) { s, _ in got.append(s); return true }
        #expect(d.state == .on && d.hearing("g") && !d.hearing("别的") && e.started == 1)
        e.heard("一", false); e.level(0.5); #expect(got == ["一"] && d.level == 0.5)
        await d.toggle("g", app) { _, _ in true }; #expect(d.state == .off && e.stopped == 1 && d.level == 0)
        e.heard("二", false); #expect(got == ["一"], "停了以后才到的不写")
    }
    @Test func 没有权限_不支持_写清原因_不开麦克风() async {
        let app = await ComposerStand.ready(), e = StagedDictation(), d = made(e)
        e.block = .init(why: "没有麦克风权限，语音输入用不了", settings: "com.apple.preference.security?Privacy_Microphone")
        await d.toggle("g", app) { _, _ in true }
        #expect(d.state == .off && e.started == 0 && app.ui.toast == "没有麦克风权限，语音输入用不了" && app.ui.toastButton?.title == "打开系统设置")
        e.block = nil; e.broken = Dictation.Block(why: "没有找到能用的麦克风")
        await d.toggle("g", app) { _, _ in true }; #expect(d.state == .off && app.ui.toast == "没有找到能用的麦克风" && app.ui.toastButton == nil)
    }
    @Test func 问权限时换了会话_不开始() async {
        let app = await ComposerStand.ready(), e = StagedDictation(), d = made(e); var go = false
        e.gate = { while !go { try? await Task.sleep(for: .milliseconds(5)) } }
        let job = Task { await d.toggle("g", app) { _, _ in true } }
        await until { d.state == .asking }; d.stop("别的"); #expect(d.state == .asking); d.stop("g"); go = true; await job.value
        #expect(d.state == .off && e.started == 0)
    }
    @Test func 写不进去_半路出错_太久没声音_都会停() async {
        let app = await ComposerStand.ready(), e = StagedDictation(), d = made(e)
        await d.toggle("g", app) { _, _ in false }; e.heard("一", false); #expect(d.state == .off)
        await d.toggle("g", app) { _, _ in true }; e.failed("麦克风换了"); #expect(d.state == .off && app.ui.toast?.contains("麦克风换了") == true)
        d.patience = 0.05; await d.toggle("g", app) { _, _ in true }; await until { d.state == .off }; #expect(d.state == .off)
    }
    @Test func 只读时不开始() async {
        let app = await ComposerStand.ready(), e = StagedDictation(), d = made(e); app.settings.setFlag("probe.readonly", true)
        await d.toggle("g", app) { _, _ in true }; #expect(d.state == .off && e.started == 0 && app.ui.toast?.contains("现在不能") == true)
    }
    @Test func 挑系统语言里能在本机识别的() {
        #expect(LiveDictation.pick(["fr-FR", "en-US"]) { $0 == "en-US" || $0 == "zh-CN" } == "en-US")
        #expect(LiveDictation.pick(["fr-FR"]) { $0 == "zh-CN" } == "zh-CN" && LiveDictation.pick(["fr-FR"]) { _ in false } == nil)
        // 测试程序没有权限说明：真的那个会先发现，不去问权限（问了会被系统关掉）
        #expect(!LiveDictation.explained())
    }
    /// 打包脚本里两条权限说明都在，少一条点话筒时应用会被系统直接关掉
    @Test func 安装包里写了权限说明() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let s = try String(contentsOf: root.appendingPathComponent("scripts/build-app.sh"), encoding: .utf8)
        #expect(s.contains("<key>NSMicrophoneUsageDescription</key><string>") && s.contains("<key>NSSpeechRecognitionUsageDescription</key><string>"))
    }
    @Test func 真的写进输入框_不自动发_拼字时不插() async {
        let s = ComposerStand(await ComposerStand.ready()); await s.rest(); s.write("前后"); await s.rest()
        s.text.setSelectedRange(NSRange(location: 1, length: 0))
        let e = StagedDictation(), d = made(e), v = s.text; var spot = DictationSpot(at: 1); let p = ComposerProxy(); p.view = v
        await d.toggle(s.chat, s.app) { t, done in guard !v.hasMarkedText(), let put = spot.hear(t, done: done, in: v.string) else { return false }; return p.replace(put.range, with: put.text, focus: false) }
        e.heard("说的", false); e.heard("说的话", false); #expect(v.string == "前说的话后" && s.app.store.drafts[s.chat] == "前说的话后")
        s.mark("pin"); e.heard("说的话呀", false); #expect(d.state == .off && v.hasMarkedText(), "正在拼字：停下来，不打断输入法")
        v.unmarkText()
    }
}

@MainActor @Suite(.serialized) struct 发送前的链接预览条 {
    @Test func 草稿变没变_先比长度再比字() {
        typealias D = LinkGlance.Draft
        #expect(D(text: "看这个") == D(text: "看这个") && D(text: "看这个") != D(text: "看这个 ") && D(text: "看这个") != D(text: "看那个"))
    }
    @Test func 停手才取_发出去马上收_收起过的不再出来() async throws {
        let app = await ComposerStand.ready(); var waits: [Double] = []
        let g = LinkGlance { s in await MainActor.run { waits.append(s) } }, link = "看 https://example.com/a"
        await g.typed(link, app.previews); #expect(g.targets.count == 1 && waits == [0.5])
        g.close(); #expect(g.targets.isEmpty); await g.typed(link + " 呀", app.previews); #expect(g.targets.isEmpty, "自己收起过")
        await g.typed(link + " https://example.com/b", app.previews)
        await g.typed("", app.previews); #expect(g.targets.isEmpty && waits.count == 3, "清空不用等")
        await g.typed(link, app.previews); #expect(g.targets.count == 1, "下一条消息从头算")
        await g.typed("没有链接", app.previews); #expect(g.targets.isEmpty)
    }
    @Test func 接着打字_上一次作废() async {
        let app = await ComposerStand.ready(), g = LinkGlance { _ in while !Task.isCancelled { await Task.yield() } }
        let job = Task { await g.typed("https://example.com/a", app.previews) }; job.cancel(); await job.value; #expect(g.targets.isEmpty)
    }
}
