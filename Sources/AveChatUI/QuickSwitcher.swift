import SwiftUI
import AppKit
import ChatCore

/// 最近打开过的会话，新的在前。搜索页上面那排头像、⌃Tab 切换器都用它。
/// 平时只放内存；应用退到后台、退出时才写进 settings.extra，换一次会话不写一次盘
@MainActor @Observable final class RecentChats {
    static let shared = RecentChats()
    static let most = 20, shown = 8
    private(set) var ids: [String] = []
    @ObservationIgnored private weak var owner: ChatStore?
    private static func key(_ app: AppModel) -> String { app.demo ? "list.recent.demo" : "list.recent" }

    /// 换了数据源：换成那一边记下的
    func adopt(_ app: AppModel) {
        guard owner !== app.store else { return }
        owner = app.store; ids = app.settings.extra[Self.key(app)].map { $0.split(separator: "\n").map(String.init) } ?? []
    }
    /// 清掉本机数据时用
    func wipe() { ids = [] }
    func note(_ id: String) { if ids.first != id { ids = Self.adding(id, to: ids) } }
    func save(_ app: AppModel) {
        guard owner === app.store else { return }
        let v = ids.joined(separator: "\n"); if !v.isEmpty, app.settings.extra[Self.key(app)] != v { app.settings.extra[Self.key(app)] = v }
    }
    nonisolated static func adding(_ id: String, to l: [String]) -> [String] { Array(([id] + l.filter { $0 != id }).prefix(20)) }
    /// 还在群里的那几个
    func chats(_ app: AppModel) -> [ChatGroup] {
        let by = Dictionary(app.store.groups.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return Array(ids.compactMap { by[$0] }.prefix(Self.shown))
    }
}

/// ⌃Tab 切换器开着时的样子：有哪几个、停在第几个
@MainActor @Observable final class QuickSwitcher {
    static let shared = QuickSwitcher()
    private(set) var items: [ChatGroup] = []
    private(set) var at = 0
    var open: Bool { !items.isEmpty }
    /// 按下 ⌃Tab：没开就打开，停在上一个会话上（反着来停在最后一个）；开着就往后（前）挪一个，到头接着从另一头来。回：现在开着没有
    @discardableResult func press(back: Bool, _ list: @autoclosure () -> [ChatGroup]) -> Bool {
        if open { move(back ? -1 : 1); return true }
        let l = list(); guard l.count > 1 else { return false }
        items = l; at = back ? l.count - 1 : 1; return true
    }
    func move(_ d: Int) { if open { at = ((at + d) % items.count + items.count) % items.count } }
    func point(_ i: Int) { if items.indices.contains(i), i != at { at = i } }
    /// 收起来；回挑中的那个
    @discardableResult func close() -> String? { defer { if open { items = [] } }; return items.indices.contains(at) ? items[at].id : nil }
}

/// 会话切换器（⌃Tab）那一层，挂在整个窗口上，在右键菜单上面、确认框下面
struct QuickSwitcherLayer: View {
    @Environment(AppModel.self) private var app
    @State private var keys = SwitcherKeys()
    var body: some View {
        let s = QuickSwitcher.shared
        ZStack { if s.open { SwitcherPanel(items: s.items, at: s.at) { pick($0) }.transition(Motion.appear(.scale(scale: Motion.scale(0.94)))) } }
            .frame(maxWidth: .infinity, maxHeight: .infinity).allowsHitTesting(s.open)
            .animation(s.open ? Motion.pop : .easeOut(duration: Motion.reduced ? Motion.Time.fade : 0.15), value: s.open)
            .onAppear { RecentChats.shared.adopt(app); if let id = app.store.selected { RecentChats.shared.note(id) }; keys.start(app) }
            .onDisappear { keys.stop(); s.close() }
            .onChange(of: app.store.selected) { _, id in RecentChats.shared.adopt(app); if let id { RecentChats.shared.note(id) } }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in s.close(); RecentChats.shared.save(app) }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in RecentChats.shared.save(app) }
    }
    private func pick(_ i: Int) { QuickSwitcher.shared.point(i); SwitcherKeys.commit(app) }
}

private struct SwitcherPanel: View {
    @Environment(AppModel.self) private var app
    let items: [ChatGroup], at: Int
    let pick: (Int) -> Void
    var body: some View {
        let across = min(4, items.count), rows = (items.count + 3) / 4
        VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<rows, id: \.self) { r in
                HStack(spacing: 0) { ForEach(Array(items.enumerated().dropFirst(r * 4).prefix(4)), id: \.element.id) { i, g in cell(i, g) } }
            }
        }
        .padding(5).frame(width: CGFloat(across) * 80 + 10, height: CGFloat(rows) * 80 + 10).glassPanel(18)
        .accessibilityElement(children: .contain).accessibilityLabel("最近的会话")
    }
    private func cell(_ i: Int, _ g: ChatGroup) -> some View {
        Button { pick(i) } label: {
            VStack(spacing: 3) {
                Avatar(name: g.name, key: g.id, path: app.store.mediaPath(g.avatarURL), size: 50)
                Text(g.name).font(.system(size: 11)).foregroundStyle(Theme.text).lineLimit(1).frame(maxWidth: 62)
            }.padding(.top, 8).frame(width: 80, height: 80, alignment: .top)
                .overlay { if i == at { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.accent, lineWidth: 2).frame(width: 72, height: 76) } }.contentShape(.rect)
        }.buttonStyle(.plain).accessibilityLabel(g.name).accessibilityAddTraits(i == at ? .isSelected : [])
    }
}

/// 听 ⌃Tab、松开 ⌃、Esc。只在主窗口上、没有面板和确认框时接手；拼字时归输入法
@MainActor final class SwitcherKeys {
    private var token: Any?
    func start(_ app: AppModel) {
        stop()
        token = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak app] e in guard let app else { return e }; return Self.take(e, app) ? nil : e }
    }
    func stop() { if let token { NSEvent.removeMonitor(token) }; token = nil }
    /// 回 true：这一下用掉了
    static func take(_ e: NSEvent, _ app: AppModel) -> Bool {
        let s = QuickSwitcher.shared
        // 松开 ⌃：打开挑中的。这一下别的地方也可能要看，照样放过去
        if e.type == .flagsChanged { if s.open, !e.modifierFlags.contains(.control) { commit(app) }; return false }
        let m = e.modifierFlags.intersection([.command, .option, .control, .shift])
        if e.keyCode == 48, m == .control || m == [.control, .shift] {
            guard s.open || ready(e, app) else { return false }
            s.press(back: m.contains(.shift), RecentChats.shared.chats(app))
            return true
        }
        guard s.open else { return false }
        switch e.keyCode {
        case 53: s.close(); MenuCenter.shared.handledKey = e.timestamp
        case 36, 76: commit(app)
        case 123: s.move(-1)
        case 124: s.move(1)
        case 125: s.move(4 % max(1, s.items.count))
        case 126: s.move(-(4 % max(1, s.items.count)))
        default: break
        }
        return true
    }
    private static func ready(_ e: NSEvent, _ app: AppModel) -> Bool {
        guard app.store.phase == .ready, app.ui.sheet == nil, app.ui.menu == nil, ConfirmCenter.shared.current == nil, let w = e.window, w === AppLifecycle.mainWindow, w.attachedSheet == nil else { return false }
        return (w.firstResponder as? NSTextView)?.hasMarkedText() != true
    }
    static func commit(_ app: AppModel) { if let id = QuickSwitcher.shared.close() { app.ui.viewer = nil; app.openFromList(id) } }
}
