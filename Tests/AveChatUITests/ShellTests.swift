import AppKit
import SwiftUI
import Testing
@testable import ChatCore
@testable import AveChatUI

// 要把整个主界面挂起来的几条。列表的位置、搜索词是公用的一份（ChatListState.shared），两个主界面同时挂着会互相改，
// 所以都并进「会话列表回到原处」那个排着队跑的套件，别另开套件。千万别挂 RootView：它会按 AVE_CHAT_DO 跑完就退出进程

@MainActor private func ready() async -> AppModel { setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1); let app = AppModel(); await app.store.start(); return app }
/// 界面上读得到的字
@MainActor private func words(_ v: NSView) -> String {
    var out: [String] = []
    func walk(_ e: Any?, _ depth: Int) {
        guard depth < 60, let e = e as? NSAccessibilityProtocol else { return }
        out += [e.accessibilityLabel(), e.accessibilityValue() as? String, e.accessibilityTitle()].compactMap { $0 }
        e.accessibilityChildren()?.forEach { walk($0, depth + 1) }
    }
    walk(v, 0); return out.joined(separator: "\n")
}

extension 会话列表回到原处 {
    private func locked() async -> AppModel {
        let app = await ready(); #expect(await app.lock.put("1234abcd")); return app
    }
    @Test func 真的按住竖线拖() async throws {
        let app = await ready(); let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 700), styleMask: [.borderless], backing: .buffered, defer: true); w.isReleasedWhenClosed = false
        let h = NSHostingView(rootView: AppShell().environment(app).environment(\.imageLoader, app.loader)); h.frame = NSRect(x: 0, y: 0, width: 1100, height: 700); w.contentView = h; defer { w.contentView = nil }
        func settle() async { for _ in 0..<25 { h.layoutSubtreeIfNeeded(); try? await Task.sleep(for: .milliseconds(30)) } }
        func find(_ v: NSView) -> ListHandle.V? { v as? ListHandle.V ?? v.subviews.lazy.compactMap { find($0) }.first }
        func at() throws -> NSPoint { let v = try #require(find(h)); let r = v.convert(v.bounds, to: nil), p = NSPoint(x: r.midX, y: 400); #expect(h.hitTest(p) is ListHandle.V, "竖线上不能被别的盖住"); return p }
        func send(_ t: NSEvent.EventType, _ p: NSPoint, _ n: Int = 1) {
            guard let v = find(h), let e = NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, eventNumber: 0, clickCount: n, pressure: 1) else { return }
            switch t { case .leftMouseDown: v.mouseDown(with: e); case .leftMouseUp: v.mouseUp(with: e); default: v.mouseDragged(with: e) }
        }
        func drag(_ d: CGFloat) async throws { let p = try at(); send(.leftMouseDown, p); send(.leftMouseDragged, NSPoint(x: p.x + d / 2, y: p.y)); send(.leftMouseDragged, NSPoint(x: p.x + d, y: p.y)); send(.leftMouseUp, NSPoint(x: p.x + d, y: p.y)); await settle() }
        await settle(); let f = app.ui.frame; #expect(f.box == .init(mode: .full, list: 316))
        try await drag(60); #expect(f.box.list == 376 && !f.dragging)
        try await drag(-250); #expect(f.slim, "拖过界吸成头像列"); try await drag(250); #expect(f.box == .init(mode: .full, list: 340), "头像列也能拖回来")
        try await drag(-250); let p = try at(); send(.leftMouseDown, p); send(.leftMouseUp, p); send(.leftMouseDown, p, 2); send(.leftMouseUp, p, 2); await settle(); #expect(f.box == .init(mode: .full, list: 316), "双击复位")
    }
    @Test func 有归档行时整页重建也回到原处() async throws {
        let app = await ready(), state = ChatListState.shared; app.ui.folder = "all"; app.local.data.archivedChats = Set(app.store.groups.suffix(2).map(\.id)); state.offset = 0; state.offsetFolder = "all"; defer { state.offset = 0 }
        struct Shell: View { let app: AppModel, turn: Int; var body: some View { AppShell().id(turn).environment(app).environment(\.imageLoader, app.loader).frame(width: 920, height: 460) } }
        let h = NSHostingView(rootView: Shell(app: app, turn: 0)), w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 920, height: 460), styleMask: [.borderless], backing: .buffered, defer: true); w.isReleasedWhenClosed = false; w.contentView = h; defer { w.contentView = nil }
        func settle() async { for _ in 0..<20 { h.layoutSubtreeIfNeeded(); try? await Task.sleep(for: .milliseconds(25)) } }
        func at() -> CGFloat { ListScroll.shared.view?.contentView.bounds.minY ?? -999 }
        await settle(); let top = at(), last = try #require(ChatListLogic.arrange(app.store.groups, folder: "all", app.chatListInput).last)
        await app.store.open(last.id); await settle(); let here = at(); #expect(here > top + 100)
        h.rootView = Shell(app: app, turn: 1); await settle(); #expect(abs(at() - here) < 1, "\(at()) \(here)")
    }
    @Test func 窗口里读不到群名和消息() async throws {
        let app = await locked(), name = try #require(app.store.groups.first?.name)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 780), styleMask: [.borderless], backing: .buffered, defer: true); w.isReleasedWhenClosed = false
        let h = NSHostingView(rootView: LockGate(lock: app.lock) { AppShell() }.environment(app).environment(\.imageLoader, app.loader)); h.frame = NSRect(x: 0, y: 0, width: 1180, height: 780); w.contentView = h; defer { w.contentView = nil }
        func settle() async { for _ in 0..<12 { h.layoutSubtreeIfNeeded(); try? await Task.sleep(for: .milliseconds(30)) } }
        await settle(); let tables = count(h); #expect(tables > 0, "平时主界面在")
        app.lock.lock(); await settle()
        #expect(count(h) == 0, "列表、消息表都拆掉了"); #expect(!words(h).contains(name))
        await app.lock.unlock("1234abcd"); await settle(); #expect(count(h) == tables, "打开以后原样回来")
    }
    /// 列表和消息表一共几个滚动区
    private func count(_ v: NSView) -> Int { (v is NSScrollView ? 1 : 0) + v.subviews.reduce(0) { $0 + count($1) } }
    /// 两种先后都要对：界面先出来、会话后恢复；会话先恢复、界面后出来（真启动是这样，那时窗口已经量过了）
    @Test(arguments: [false, true]) func 窄窗口启动时恢复的会话不会被放下(ready: Bool) async throws {
        setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1)
        let app = AppModel(); if ready { app.ui.frame.measured(460, rail: AppShell.rail(app)); await app.store.start() }
        let h = NSHostingView(rootView: AppShell().environment(app).environment(\.imageLoader, app.loader)), w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 560), styleMask: [.borderless], backing: .buffered, defer: true)
        h.frame = NSRect(x: 0, y: 0, width: 460, height: 560); w.isReleasedWhenClosed = false; w.contentView = h; defer { w.contentView = nil; app.store.stop() }
        func settle(_ n: Int) async { for _ in 0..<n { h.layoutSubtreeIfNeeded(); try? await Task.sleep(for: .milliseconds(30)) } }
        await settle(5); #expect(app.ui.frame.single)
        if !ready { #expect(app.store.selected == nil); await app.store.start() }
        let id = try #require(app.store.selected); await settle(60)
        #expect(app.store.selected == id && app.ui.frame.detail, "看得到，也没被放下")
        // 自己点返回才放下
        app.ui.toList(); await settle(60); #expect(app.store.selected == nil && !app.ui.frame.detail)
    }
}
