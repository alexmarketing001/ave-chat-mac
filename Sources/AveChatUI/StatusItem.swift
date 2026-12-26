import SwiftUI
import AppKit
import ChatCore

/// 菜单栏小图标（「设置 › 通用 › 在菜单栏显示图标」，默认关）。
/// 只在应用开着时有：这里只是往系统菜单栏放一个图标，不装任何常驻程序，退出应用就没了
@MainActor final class StatusItemController: NSObject, NSMenuDelegate {
    static let shared = StatusItemController()
    private var item: NSStatusItem?
    private weak var app: AppModel?
    private(set) var model = StatusModel()

    /// 设置或未读变了就调一次
    func update(_ app: AppModel) {
        self.app = app
        guard app.settings.menuBarIcon else { remove(); return }
        let store = app.store
        model = store.phase == .ready ? SettingsLogic.statusModel(store.groups.map { StatusModel.Chat(id: $0.id, name: $0.name, unread: store.unread($0)) }) : StatusModel()
        if item == nil {
            let i = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            i.button?.image = Self.icon; i.button?.imagePosition = .imageLeading
            i.button?.setAccessibilityLabel("Ave 群聊")
            let m = NSMenu(); m.delegate = self; m.autoenablesItems = false; i.menu = m
            item = i
        }
        item?.button?.title = model.title.isEmpty ? "" : " \(model.title)"
        item?.button?.toolTip = model.title.isEmpty ? "Ave 群聊" : "Ave 群聊：\(model.title) 个会话有未读"
    }
    func remove() { if let i = item { NSStatusBar.system.removeStatusItem(i); item = nil } }

    /// Ave 标志，模板图：颜色跟着菜单栏走
    static let icon: NSImage? = {
        guard let logo = AveLogo.image, logo.size.height > 0 else { return nil }
        let h: CGFloat = 15, size = NSSize(width: h * logo.size.width / logo.size.height, height: h)
        let i = NSImage(size: size, flipped: false) { r in logo.draw(in: r); return true }
        i.isTemplate = true; return i
    }()

    /// 点开时现做菜单：打开窗口、有未读的前几个会话、设置、退出
    func menuNeedsUpdate(_ menu: NSMenu) { menu.removeAllItems(); Self.entries(model, ready: app?.store.phase == .ready, locked: app?.lock.locked ?? false).forEach { menu.addItem(make($0)) } }

    enum Entry: Equatable { case open, header(String), chat(StatusModel.Chat), note(String), settings, quit, line }
    static func entries(_ m: StatusModel, ready: Bool, locked: Bool = false) -> [Entry] {
        // 锁着：不列群名
        if locked { return [.open, .line, .note("已锁定"), .line, .quit] }
        var l: [Entry] = [.open, .line]
        if !ready { l.append(.note("还没有登录")) }
        else if m.chats.isEmpty { l.append(.note("没有未读消息")) }
        else {
            l.append(.header("有未读的会话"))
            l += m.chats.map(Entry.chat)
            if m.more > 0 { l.append(.note("另有 \(m.more) 个会话有未读")) }
        }
        return l + [.line, .settings, .line, .quit]
    }
    private func make(_ e: Entry) -> NSMenuItem {
        func item(_ title: String, _ sel: Selector?, key: String = "") -> NSMenuItem { let i = NSMenuItem(title: title, action: sel, keyEquivalent: key); i.target = self; i.isEnabled = sel != nil; return i }
        switch e {
        case .open: return item("打开 Ave 群聊", #selector(openWindow))
        case let .header(s): if #available(macOS 14.0, *) { return NSMenuItem.sectionHeader(title: s) }; return item(s, nil)
        case let .chat(c):
            let i = item(c.name.count > 22 ? String(c.name.prefix(21)) + "…" : c.name, #selector(openChat(_:)))
            i.representedObject = c.id
            if #available(macOS 14.0, *) { i.badge = NSMenuItemBadge(count: c.unread) } else { i.title += "  (\(c.unread))" }
            return i
        case let .note(s): return item(s, nil)
        case .settings: return item("设置…", #selector(openSettings))
        case .quit: return item("退出 Ave 群聊", #selector(quit))
        case .line: return .separator()
        }
    }
    @objc private func openWindow() { AppLifecycle.showMainWindow() }
    @objc private func openChat(_ sender: NSMenuItem) { AppLifecycle.showMainWindow(); if let id = sender.representedObject as? String { app?.open(id) } }
    @objc private func openSettings() { AppLifecycle.showMainWindow(); if let app { AppCommands.run("settings", app) } }
    @objc private func quit() { NSApp.terminate(nil) }

    /// 截图检查用：菜单栏上现在是什么样
    var debugText: String {
        guard let item else { return "菜单栏图标=无" }
        let m = NSMenu(); menuNeedsUpdate(m)
        return "菜单栏图标=有 图=\(item.button?.image != nil) 字=「\(item.button?.title ?? "")」 菜单=" + m.items.map { $0.isSeparatorItem ? "—" : $0.title }.joined(separator: " | ")
    }
    func debugImage() -> NSBitmapImageRep? {
        guard let b = item?.button, let r = b.bitmapImageRepForCachingDisplay(in: b.bounds) else { return nil }
        b.cacheDisplay(in: b.bounds, to: r); return r
    }
}
