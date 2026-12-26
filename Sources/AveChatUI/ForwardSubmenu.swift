import SwiftUI
import ChatCore

/// 右键菜单里「转发」展开的那一列：最近转发过的、本机置顶的、别的群，最后一项「更多…」打开转发面板
@MainActor enum ForwardTargets {
    struct Section: Equatable { var title: String, chats: [String] }
    static let recentKey = "forward.recent"
    /// 最近的最多几个；一共最多列几个
    nonisolated static let recentMost = 5, most = 9

    /// 最近转发到过哪些会话，新的在前。第一行记着是谁的：换了账号不拿来用
    static func recent(_ s: AppSettings, me: String) -> [String] {
        let l = (s.extra[recentKey] ?? "").split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        return !me.isEmpty && l.first == me ? l.dropFirst().filter { !$0.isEmpty } : []
    }
    static func used(_ chats: [String], _ app: AppModel) {
        let me = app.store.me
        guard !me.isEmpty, !chats.isEmpty else { return }
        let l = chats + recent(app.settings, me: me).filter { !chats.contains($0) }
        app.settings.extra[recentKey] = ([me] + l.prefix(recentMost)).joined(separator: "\n")
    }
    /// 三段，各段不重复，正在看的这个会话不列（要发回这里去「更多…」）。空的一段不要
    static func sections(_ groups: [ChatGroup], recent: [String], pinned: [String], current: String, most: Int = most) -> [Section] {
        var left = most, seen: Set<String> = [current]
        func take(_ ids: [String], _ n: Int) -> [String] {
            let l = ids.filter { id in groups.contains { $0.id == id } && !seen.contains(id) }.prefix(max(0, min(n, left)))
            seen.formUnion(l); left -= l.count; return Array(l)
        }
        // 先取最近的、置顶的，剩下的位置给别的群
        let a = take(recent, recentMost), b = take(pinned, most), c = take(groups.filter { !$0.isDirect }.map(\.id), most)
        return [Section(title: "最近转发", chats: a), Section(title: "已置顶", chats: b), Section(title: "群", chats: c)].filter { !$0.chats.isEmpty }
    }
    static func sections(_ app: AppModel, current: String) -> [Section] { sections(app.store.groups, recent: recent(app.settings, me: app.store.me), pinned: app.local.data.pinnedChats, current: current) }

    /// 能不能展开：只读时不展开，点「转发」照旧打开面板，那里写着为什么、去哪打开；整条只有视频的转不了
    static func can(_ m: ChatMessage, _ app: AppModel) -> Bool { MenuActions.canWrite(app) && !ForwardLogic.onlyVideo(m) && !m.recalled }
    /// 点了一个会话：照上次的「显示原发送人」，等 3 秒再真的发
    static func send(_ m: ChatMessage, to id: String, _ app: AppModel) {
        let parts = ForwardLogic.plan([m], named: app.settings.flag(ForwardSheet.namedKey, true))
        if ForwardLater.shared.start(parts, count: 1, to: [id], app) { used([id], app) }
    }
}

/// 子菜单的尺寸和位置：和菜单一样，画出来之前就要知道多大
enum SubmenuMetrics {
    static let width: CGFloat = 226, row: CGFloat = 32, head: CGFloat = 23, gap: CGFloat = 5
    /// 一共几个会话、几段。最后总有一条线和「更多…」
    static func size(rows: Int, sections: Int) -> CGSize { CGSize(width: width, height: MenuMetrics.pad * 2 + CGFloat(rows) * row + CGFloat(sections) * head + (sections > 0 ? MenuMetrics.rule : 0) + MenuMetrics.row) }
    /// 菜单里第 i 项那一行在哪
    static func line(_ i: Int, _ items: [MenuItem], panel: CGRect) -> CGRect {
        let rules = zip(items, items.dropFirst()).prefix(i).filter { $0.group != $1.group }.count
        return CGRect(x: panel.minX, y: panel.minY + MenuMetrics.pad + CGFloat(i) * MenuMetrics.row + CGFloat(rules) * MenuMetrics.rule, width: panel.width, height: MenuMetrics.row)
    }
    /// 摆在那一行的右边，上沿对着它；右边放不下就到左边，下面放不下就往上挪
    static func place(_ line: CGRect, size: CGSize, in window: CGSize) -> (rect: CGRect, left: Bool) {
        let m = MenuLayout.margin, right = line.maxX + gap, left = right + size.width > window.width - m && line.minX - gap - size.width >= m
        return (MenuLayout.fit(CGRect(origin: CGPoint(x: left ? line.minX - gap - size.width : right, y: line.minY - MenuMetrics.pad), size: size), in: window), left)
    }
}

/// 子菜单开没开、停在哪一项。鼠标停在「转发」上 0.2 秒展开；斜着划向子菜单会先经过下面几项，所以离开以后也等一下才收
@MainActor @Observable final class SubmenuState {
    static let wait = 0.2, more = "更多"
    private(set) var open = false
    /// 停在子菜单的哪一项：会话的号，或者 more。有值 = 上下键归子菜单
    var hot: String?
    /// 现在有哪些项，从上到下
    @ObservationIgnored private(set) var rows: [String] = []
    /// 有没有可展开的
    @ObservationIgnored private(set) var can = false
    /// 鼠标进了子菜单：菜单里「转发」那一项重新亮起来（斜着划过来时亮的是别的项）
    @ObservationIgnored var onOver: () -> Void = {}
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let pause: @Sendable (Double) async -> Void
    init(pause: @escaping @Sendable (Double) async -> Void = { try? await Task.sleep(for: .seconds($0)) }) { self.pause = pause }

    /// 每次重画菜单时记下来。nil = 这条消息不能展开
    func sync(_ l: [ForwardTargets.Section]?) { can = l != nil; rows = (l?.flatMap(\.chats) ?? []) + [Self.more] }
    private func later(_ act: @escaping @MainActor (SubmenuState) -> Void) { task?.cancel(); task = Task { [weak self, pause] in await pause(Self.wait); if !Task.isCancelled, let self { act(self) } } }
    /// 鼠标到了菜单的某一项上。forward：是不是「转发」
    func hovered(forward: Bool) {
        if forward { if open { task?.cancel(); hot = nil } else if can { later { $0.show() } } }
        else if open { later { $0.close() } } else { task?.cancel() }
    }
    /// 鼠标离开了菜单：正要展开的不展开了
    func left() { if !open { task?.cancel() } }
    /// 鼠标到了子菜单的某一项上：不收了
    func over(_ id: String) { task?.cancel(); hot = id; onOver() }
    func show(first: Bool = false) { task?.cancel(); guard can else { return }; if !open { withAnimation(PanelGrow.come) { open = true } }; if first { hot = rows.first } }
    func close() { task?.cancel(); hot = nil; if open { withAnimation(PanelGrow.go) { open = false } } }
    func reset() { task?.cancel(); open = false; hot = nil }
    /// 上下键，到头绕回去
    func move(_ d: Int) { guard !rows.isEmpty else { return }; let i = rows.firstIndex { $0 == hot }; hot = rows[i.map { ($0 + d + rows.count) % rows.count } ?? 0] }
}

struct ForwardSubmenu: View {
    @Environment(AppModel.self) private var app
    let sections: [ForwardTargets.Section]
    let s: SubmenuState
    let pick: (String) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(sections, id: \.title) { sec in
                Text(sec.title).font(.system(size: 11)).foregroundStyle(Theme.muted).padding(.horizontal, 15).frame(height: SubmenuMetrics.head, alignment: .bottomLeading).accessibilityAddTraits(.isHeader)
                ForEach(sec.chats, id: \.self) { id in if let g = app.store.group(id) { SubmenuRow(hot: s.hot == id, height: SubmenuMetrics.row, title: g.name, act: { pick(id) }) { Avatar(name: g.name, key: g.id, path: app.store.mediaPath(g.avatarURL), size: 22) }.onHover { if $0 { s.over(id) } } } }
            }
            if !sections.isEmpty { Rectangle().fill(Theme.line2).frame(height: 1).padding(.horizontal, 12).frame(height: MenuMetrics.rule) }
            SubmenuRow(hot: s.hot == SubmenuState.more, height: MenuMetrics.row, title: "更多…", act: { pick(SubmenuState.more) }) { Image(systemName: "ellipsis.circle").font(.system(size: 14)).frame(width: 22) }.onHover { if $0 { s.over(SubmenuState.more) } }.help("选多个会话、附一句话")
        }
        .padding(.vertical, MenuMetrics.pad).popPanel(16).accessibilityElement(children: .contain).accessibilityLabel("转发到")
    }
}

private struct SubmenuRow<Icon: View>: View {
    let hot: Bool, height: CGFloat, title: String
    let act: () -> Void
    @ViewBuilder let icon: () -> Icon
    var body: some View {
        // 高亮和菜单别的项一样：玻璃上主色实底白字，老系统一层淡底
        let lit = GlassLook.native && hot
        Button(action: act) {
            HStack(spacing: 9) {
                icon().foregroundStyle(lit ? .white : Theme.text2)
                Text(title).font(.system(size: 13.5)).foregroundStyle(lit ? .white : Theme.text).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9).frame(height: height - 2).background(lit ? Theme.accentSolid : hot ? Theme.text.opacity(0.075) : .clear, in: .rect(cornerRadius: 11))
            .padding(.horizontal, 5).frame(height: height).contentShape(.rect)
        }.buttonStyle(.plain)
    }
}
