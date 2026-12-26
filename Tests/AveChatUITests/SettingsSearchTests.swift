import AppKit
import SwiftUI
import Testing
import ChatCore
@testable import AveChatUI

@MainActor private func plain() -> AppModel { _ = NSApplication.shared; setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1); return AppModel() }

@MainActor @Suite(.serialized) struct 设置里搜索 {
    private var all: [SettingsHit] { SettingsIndex.all(sendWithEnter: true) }
    private func top(_ q: String) -> SettingsHit? { SettingsIndex.find(q, all).first }
    @Test func 中文拼音首字母别的叫法都搜得到() {
        #expect(top("角标")?.title == "程序坞角标" && top("提示音")?.title == "提示音")
        #expect(top("cxwjb")?.title == "程序坞角标" && top("chengxuwu")?.title == "程序坞角标")
        let zt = SettingsIndex.find("zt", all); #expect(zt.contains { $0.title == "消息字体" } && zt.first?.combos.isEmpty == true, "两个字母也往中间找，快捷键「粘贴图片」排在后面")
        #expect(top("zs")?.title == "主色" && top("ltbj")?.title == "聊天背景")
        #expect(SettingsIndex.find("壁纸", all).first?.title == "聊天背景" && SettingsIndex.find("夜间", all).contains { $0.title == "浅色和深色" })
        #expect(SettingsIndex.find("BANNER", all).first?.title == "新消息提示条", "不分大小写")
        #expect(SettingsIndex.find("   ", all).isEmpty && SettingsIndex.find("没有这种东西", all).isEmpty)
    }
    @Test func 整个对上的排最前() {
        #expect(top("外观")?.kind == .page && top("外观")?.page == "appearance")
        let r = SettingsIndex.find("字", all).map(\.title); #expect(r.firstIndex(of: "消息字体") != nil && r.count > 1)
        #expect(Set(all.map(\.id)).count == all.count, "编号不重")
    }
    @Test func 快捷键也在里面带着键帽() {
        let h = SettingsIndex.find("另存为", all).first; #expect(h?.page == "shortcuts" && h?.combos == [["⌘", "S"]])
    }
    /// 真的一条一条点过去：那一行要在那一页上、名字一字不差，才会闪
    @Test func 表里每一条页面上都有() async throws {
        let app = plain(); await app.store.start(); app.store.stop()
        app.settings.appearance = NightHours.mode
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 900), styleMask: .borderless, backing: .buffered, defer: false); w.isReleasedWhenClosed = false
        defer { w.contentView = nil; SettingsDepth.shared.page = nil }
        var page = "", lost: [String] = []
        for h in all where h.kind != .page {
            SettingsSpot.shared.aim(h)
            if h.page != page {
                page = h.page
                let v = NSHostingView(rootView: Group { if h.page == "folders" { FoldersPage(back: {}) } else { SettingsDetail() } }.environment(app).environment(\.imageLoader, app.loader).frame(width: 760, height: 900)); v.sizingOptions = []
                app.ui.settingsPage = page; w.contentView = v
            }
            let tick = SettingsSpot.shared.target!.tick
            for _ in 0..<60 where SettingsSpot.shared.played < tick { w.contentView?.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(10)) }
            if SettingsSpot.shared.played < tick { lost.append(h.id) }
        }
        #expect(lost.isEmpty, "这几条页面上找不到：\(lost)")
    }
    @Test func 看不见的那一行滚到眼前() async throws {
        let app = plain(); await app.store.start(); app.store.stop()
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 500), styleMask: .borderless, backing: .buffered, defer: false); w.isReleasedWhenClosed = false; defer { w.contentView = nil }
        let v = NSHostingView(rootView: SettingsDetail().environment(app).environment(\.imageLoader, app.loader).frame(width: 760, height: 500)); v.sizingOptions = []
        app.ui.settingsPage = "general"; w.contentView = v
        func scrolls(_ v: NSView) -> [NSScrollView] { (v as? NSScrollView).map { [$0] } ?? v.subviews.flatMap(scrolls) }
        for _ in 0..<10 { v.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(15)) }
        SettingsSpot.open(try #require(all.first { $0.title == "消息字体" }), app)
        var y: CGFloat = 0
        for _ in 0..<100 where y < 300 { v.layoutSubtreeIfNeeded(); y = scrolls(v).map(\.contentView.bounds.minY).max() ?? 0; try await Task.sleep(for: .milliseconds(15)) }
        #expect(y >= 300, "停在 \(y)")
    }
    @Test func 点了整页的不闪() {
        let app = plain(), h = all.first { $0.kind == .page && $0.page == "data" }!
        SettingsSpot.open(h, app); #expect(SettingsSpot.shared.target == nil && app.ui.settingsPage == "data")
    }
    @Test func 闪的时间() { #expect(abs(SettingsSpot.come + SettingsSpot.hold + SettingsSpot.go - 1.2) < 0.001 && SettingsSpot.alpha == 0.12) }
    @Test func 快捷键一览写全了() {
        let g = CommandCatalog.shortcutGroups(sendWithEnter: true)
        #expect(g.flatMap(\.lines).first { $0.title == "消息菜单" }?.note.contains("⌘S") == true)
        let v = g.first { $0.name == "看大图" }?.lines ?? []
        #expect(v.contains { $0.title == "另存为" && $0.combos == [["⌘", "S"]] } && v.contains { $0.combos == [["⌘", "R"]] })
    }
}
