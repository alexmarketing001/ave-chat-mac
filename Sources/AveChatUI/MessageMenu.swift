import SwiftUI
import AppKit
import ChatCore

/// 菜单开着这段时间里的状态和监听。
/// 点外面、Esc、上下键、滚轮都用本机事件监听来收：消息列表不拿键盘焦点，靠焦点的写法（onExitCommand）收不到
@MainActor @Observable final class MenuSession {
    /// 高亮的那一项（鼠标移上去或上下键选中）
    var hot: String?
    /// 图里认出来的二维码
    private(set) var qr: QRCode?
    @ObservationIgnored private var looking: Task<Void, Never>?
    /// 表情条展开成大格子了
    var expanded = false
    /// 等着「再点一次」的那一项
    var confirming: MenuAction?
    var shown = false
    /// 被点的那条消息在窗口里的位置：菜单开着时给它铺一层很浅的底
    var band: CGRect?
    /// 「转发」展开的那一列
    let sub = SubmenuState()
    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private var items: [MenuItem] = []
    /// 菜单占的地方（窗口坐标，左上角为原点）：点在这外面就收起
    @ObservationIgnored private var frames: [CGRect] = []
    @ObservationIgnored private var monitors: [Any] = []
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    func attach(_ app: AppModel) {
        detach(); self.app = app
        sub.onOver = { [weak self] in self?.hot = MenuAction.forward.rawValue }
        monitors = [
            NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in MainActor.assumeIsolated { self?.key(e) ?? false } ? nil : e },
            NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] e in MainActor.assumeIsolated { self?.mouse(e) }; return e },
            NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in MainActor.assumeIsolated { self?.scrolled(e) }; return e },
        ].compactMap { $0 }
        // 窗口不在最前面了、切到别的应用了：收起
        observers = [NSWindow.didResignKeyNotification, NSApplication.didResignActiveNotification].map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] n in
                // 弹出的小面板（不是主窗口）失去焦点不算
                let other = (n.object as? NSWindow).map { !$0.canBecomeMain } ?? false
                MainActor.assumeIsolated { if !other { self?.lostFocus() } }
            }
        }
        // 列表自己动了（来了新消息、图片晚到撑开了）：菜单不收，浅色底跟着那条消息走
        observers.append(NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: nil, queue: .main) { [weak self] n in
            guard ((n.object as? NSClipView)?.documentView as? MessageTableView) != nil else { return }
            MainActor.assumeIsolated { self?.follow() }
        })
    }
    func detach() {
        monitors.forEach(NSEvent.removeMonitor); monitors = []
        observers.forEach(NotificationCenter.default.removeObserver); observers = []
        sub.reset(); looking?.cancel()
    }

    /// 打开（或换到另一条消息上）：状态归零，重新放一次出现的动画
    func open(_ t: MenuTarget, calm: Bool) {
        hot = nil; expanded = false; confirming = nil; sub.reset(); find(t)
        band = MenuAnchor.rowFrame(t.row, at: t.point, in: MenuAnchor.window)
        shown = calm
        if !calm { DispatchQueue.main.async { withAnimation(Motion.pop) { self.shown = true } } }
    }
    /// 认一下鼠标点的那张图里有没有二维码。认过的菜单一出来就有；没认过的通常十几毫秒，跟着菜单一起长出来
    private func find(_ t: MenuTarget) {
        looking?.cancel(); qr = app.flatMap { QRActions.ready(t, $0) }
        guard let app, qr == nil, !QRActions.paths(t, app.store).isEmpty else { return }
        let from = Date()
        looking = Task { [weak self] in
            guard let q = await QRActions.find(t, app) else { return }
            // 认得晚了，鼠标已经在菜单里：等鼠标离开再加，不然正要点的那一项会突然换成打开别人的网址
            while let self, !Task.isCancelled, app.ui.menu == t, Date().timeIntervalSince(from) >= 0.2, over() { try? await Task.sleep(for: .seconds(0.1)) }
            if !Task.isCancelled, app.ui.menu == t { self?.qr = q }
        }
    }
    /// 鼠标在不在菜单里面。菜单的一个角就贴着鼠标，刚好压在边上的不算
    private func over() -> Bool {
        guard let w = MenuAnchor.window, let h = w.contentView?.bounds.height else { return false }
        let p = w.mouseLocationOutsideOfEventStream
        return Self.holds(frames, CGPoint(x: p.x, y: h - p.y))
    }
    static func holds(_ l: [CGRect], _ p: CGPoint) -> Bool { l.contains { $0.insetBy(dx: 3, dy: 3).contains(p) } }
    private func follow() {
        guard let t = app?.ui.menu else { return }
        let now = MenuAnchor.rowFrame(t.row, at: t.point, in: MenuAnchor.window)
        if now != band { band = now }
    }
    /// 每次重画时记下现在有哪些项、占了哪些地方，给按键和点击用
    func sync(items: [MenuItem], frames: [CGRect]) { self.items = items; self.frames = frames }
    /// 收起比出现快：只淡掉
    func close() { withAnimation(.easeOut(duration: 0.1)) { app?.ui.menu = nil } }

    func activate(_ it: MenuItem) {
        guard let app, let t = app.ui.menu else { return }
        if let why = it.blocked { close(); app.toast(why); return }
        if it.needsConfirm, confirming != it.action { confirming = it.action; hot = it.id; return }
        let q = qr; close(); MenuActions.run(it.action, t, app, qr: q)
    }
    /// 子菜单里点了一个会话，或者「更多…」（打开转发面板）
    func forward(_ id: String) {
        guard let app, let t = app.ui.menu else { return }
        close()
        if id == SubmenuState.more { MenuActions.run(.forward, t, app) } else { ForwardTargets.send(t.message, to: id, app) }
    }
    func react(_ emoji: String) {
        guard let app, let t = app.ui.menu else { return }
        // 鼠标点的：就是点着的那个表情所在的地方
        if !app.local.myReactions(t.chat, t.message.seq).contains(emoji) { EmojiFlight.shared.aim(t.chat, t.message.seq, emoji, from: spot(t), in: MenuAnchor.window) }
        close(); MenuActions.react(emoji, chat: t.chat, seq: t.message.seq, app)
    }
    private func spot(_ t: MenuTarget) -> NSPoint {
        if let e = NSApp.currentEvent, e.type == .leftMouseUp || e.type == .leftMouseDown, e.window === MenuAnchor.window { return e.locationInWindow }
        return NSPoint(x: t.point.x, y: (MenuAnchor.window?.contentView?.bounds.height ?? 0) - t.point.y)
    }
    func hover(_ it: MenuItem, _ inside: Bool) {
        // 子菜单开着时「转发」一直亮着：看得出这一列是从哪里展开的
        if inside { hot = it.id; sub.hovered(forward: it.action == .forward) } else { sub.left(); if hot == it.id, !(sub.open && it.action == .forward) { hot = nil } }
        if confirming != nil, hot != confirming?.rawValue { confirming = nil }
    }
    /// 上下键：在能用的项之间走，到头了绕回去
    func move(_ d: Int) {
        let live = items.filter { $0.blocked == nil }
        guard !live.isEmpty else { return }
        if expanded { expanded = false }
        sub.close()
        let i = live.firstIndex { $0.id == hot }
        hot = live[i.map { ($0 + d + live.count) % live.count } ?? (d > 0 ? 0 : live.count - 1)].id
        if confirming?.rawValue != hot { confirming = nil }
    }

    /// 回 true = 这次按键菜单用掉了
    func key(_ e: NSEvent) -> Bool {
        guard let app, app.ui.menu != nil, e.window == nil || e.window === MenuAnchor.window else { return false }
        // 确认框盖在菜单上面：Esc 先归确认框
        if e.keyCode == 53, ConfirmCenter.shared.current != nil { return false }
        let center = MenuCenter.shared
        // 同一次按键已经有一层处理掉了（比如确认框刚被这次 Esc 取消）：不再把菜单也收了
        if e.timestamp == center.handledKey { return true }
        let used = use(e)
        // 用掉的记成「已处理」，别的监听不要再收一层；让开的只记「放行」，按键照常往下传
        if used { center.handledKey = e.timestamp } else { center.passedKey = e.timestamp }
        return used
    }
    private func use(_ e: NSEvent) -> Bool {
        let flags = e.modifierFlags.intersection([.command, .shift, .option, .control])
        switch e.keyCode {
        case 53: close(); return true
        // 停在子菜单里：上下在它里面走，左键退回来
        case 125 where sub.hot != nil: sub.move(1); return true
        case 126 where sub.hot != nil: sub.move(-1); return true
        case 36 where sub.hot != nil, 76 where sub.hot != nil: if let id = sub.hot { forward(id) }; return true
        case 123 where flags.isEmpty: sub.close(); return true
        case 124 where flags.isEmpty: if hot == MenuAction.forward.rawValue { sub.show(first: true) }; return true
        case 125: move(1); return true
        case 126: move(-1); return true
        // 按住不放的不算：要再点一次才做的那几项，不能一口气就做掉
        case 36, 76: if !e.isARepeat, let it = items.first(where: { $0.id == hot }) { activate(it) }; return true
        default: break
        }
        if flags == .command {
            let name = e.keyCode == 51 ? "delete" : (e.charactersIgnoringModifiers ?? "")
            if let it = MenuBuilder.item(forKey: name, in: items) { hot = it.id; activate(it); return true }
        }
        // 别的组合键（⌘K、⌘W……）照常生效，菜单让开；单个字母不往下传，免得打进输入框
        if !flags.isEmpty { close(); return false }
        return true
    }
    private func inside(_ e: NSEvent) -> Bool {
        guard let w = e.window, w === MenuAnchor.window, let h = w.contentView?.bounds.height else { return false }
        let p = CGPoint(x: e.locationInWindow.x, y: h - e.locationInWindow.y)
        return frames.contains { $0.contains(p) }
    }
    func mouse(_ e: NSEvent) {
        guard let app, app.ui.menu != nil, !inside(e) else { return }
        close()
        // 在另一条消息上再点右键：直接换成那条的菜单（这一下点击会被盖着的那层吃掉，所以替它转给列表）
        if e.type == .rightMouseDown, let w = e.window, w === MenuAnchor.window, let t = MenuAnchor.table(in: w), let clip = t.enclosingScrollView?.contentView, clip.convert(clip.bounds, to: nil).contains(e.locationInWindow) { t.rightMouseDown(with: e) }
    }
    /// 滚动消息列表时收起：消息已经不在菜单指的位置了
    func scrolled(_ e: NSEvent) { if app?.ui.menu != nil, !inside(e) { close() } }
    /// 截图检查时窗口本来就可能不在最前面，不能因此收起
    private func lostFocus() { if let app, !app.probing { close() } }
}

/// 消息的右键菜单：盖在整个窗口上的一层。上面一条表情，下面是菜单面板
struct MessageMenuLayer: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var s = MenuSession()
    var body: some View {
        GeometryReader { g in
            if let t = app.ui.menu { content(t, g.size) }
        }
        .onAppear { s.attach(app); if let t = app.ui.menu { s.open(t, calm: calm) } }
        .onDisappear { s.detach() }
        .onChange(of: app.ui.menu) { _, t in if let t { s.open(t, calm: calm) } }
    }

    @ViewBuilder private func content(_ t: MenuTarget, _ size: CGSize) -> some View {
        let ctx = MenuActions.context(t, app, qr: s.qr)
        // 菜单开着的时候那一条可能发成了、没发成：照现在的样子给
        let items = MenuBuilder.items(MenuActions.live(t, app), ctx)
        // 头像上的、没发出去的：没有表情条，下面也没有小字
        let whole = t.kind == .message, foot = whole ? MenuBuilder.footer(t.message, ctx) : nil
        let emoji = MenuEmoji.strip(recent: app.local.data.recentEmoji)
        let place = MenuLayout.place(point: t.point, in: size, bar: whole ? MenuMetrics.bar(emoji.count) : .zero, panel: MenuMetrics.panel(items, footerLines: foot.map { $0.local == nil ? 1 : 2 } ?? 0))
        let grid = MenuLayout.fit(CGRect(origin: place.bar.origin, size: MenuMetrics.grid), in: size)
        let mine = app.local.myReactions(t.chat, t.message.seq)
        let at = items.firstIndex { $0.action == .forward }.flatMap { ForwardTargets.can(t.message, app) ? $0 : nil }
        let side = at.map { i in
            let l = ForwardTargets.sections(app, current: t.chat), n = l.reduce(0) { $0 + $1.chats.count }
            return (list: l, place: SubmenuMetrics.place(SubmenuMetrics.line(i, items, panel: place.panel), size: SubmenuMetrics.size(rows: n, sections: l.count), in: size))
        }
        let _ = s.sub.sync(side?.list)
        let _ = s.sync(items: items, frames: s.expanded ? [grid] : (whole ? [place.bar, place.panel] : [place.panel]) + (s.sub.open ? side.map { [$0.place.rect] } ?? [] : []))
        ZStack(alignment: .topLeading) {
            // 挡住下面的东西：点菜单外面只是收起，不会顺手点到别的按钮
            Color.black.opacity(0.001).contentShape(.rect).onTapGesture { s.close() }
            if let b = s.band { RoundedRectangle(cornerRadius: 10).fill(Theme.accent.opacity(0.09)).frame(width: max(0, b.width - 12), height: b.height).offset(x: b.minX + 6, y: b.minY).allowsHitTesting(false) }
            GlassGroup(spacing: 4) {
                ZStack(alignment: .topLeading) {
                    // 表情条和展开的大格子是同一块玻璃：里面两份各按自己的大小排好，变的只是外面这块的大小和圆角
                    let at = s.expanded ? grid : place.bar
                    if whole { ZStack(alignment: .topLeading) {
                        if s.expanded { MenuEmojiGrid(mine: mine, pick: s.react) { fold(false) }.frame(width: grid.width, height: grid.height).transition(.opacity) }
                        else { MenuEmojiBar(emoji: emoji, mine: mine, pick: s.react) { fold(true) }.frame(width: place.bar.width, height: place.bar.height).transition(.opacity) }
                    }
                    .frame(width: at.width, height: at.height, alignment: .topLeading).clipShape(.rect(cornerRadius: s.expanded ? 20 : at.height / 2, style: .continuous))
                    .popPanel(s.expanded ? 20 : at.height / 2).offset(x: at.minX, y: at.minY) }
                    if s.sub.open, !s.expanded, let side {
                        let r = side.place.rect
                        ForwardSubmenu(sections: side.list, s: s.sub, pick: s.forward).frame(width: r.width, height: r.height)
                            // 从「转发」那一行的边上长出来
                            .grows(from: UnitPoint(x: side.place.left ? 1 : 0, y: 0.06)).offset(x: r.minX, y: r.minY).transition(PanelGrow.transition)
                    }
                    if !s.expanded { MenuPanel(items: items, foot: foot, s: s).frame(width: place.panel.width, height: place.panel.height).offset(x: place.panel.minX, y: place.panel.minY).transition(.opacity) }
                }
                .frame(width: size.width, height: size.height, alignment: .topLeading)
            }
            // 从鼠标那一点长出来
            .scaleEffect(s.shown ? 1 : 0.3, anchor: UnitPoint(x: t.point.x / max(size.width, 1), y: t.point.y / max(size.height, 1)))
            .environment(\.panelShown, s.shown)
        }
    }
    private func fold(_ open: Bool) { withAnimation(calm ? nil : Motion.flow) { s.expanded = open } }
}

private struct MenuEmojiCell: View {
    let emoji: String, on: Bool, size: CGFloat, font: CGFloat
    let action: () -> Void
    @State private var hover = false
    @Environment(\.accessibilityReduceMotion) private var calm
    var body: some View {
        Button(action: action) {
            Text(emoji).font(.system(size: font)).scaleEffect(hover && !calm ? 1.18 : 1)
                .frame(width: size, height: size).background(on ? Theme.accentSoft : hover ? Theme.text.opacity(0.07) : .clear, in: .circle).contentShape(.circle)
        }
        .buttonStyle(.plain).onHover { h in withAnimation(.easeOut(duration: 0.12)) { hover = h } }
        .help(on ? "取消这个表情" : "点这个表情（仅本机）").accessibilityLabel("表情 \(emoji)")
    }
}

/// 菜单上面的那一条：7 个常用表情 + 展开
private struct MenuEmojiBar: View {
    let emoji: [String], mine: [String]
    let pick: (String) -> Void, more: () -> Void
    var body: some View {
        HStack(spacing: 0) {
            ForEach(emoji, id: \.self) { e in MenuEmojiCell(emoji: e, on: mine.contains(e), size: MenuMetrics.cell, font: 24) { pick(e) } }
            Spacer(minLength: 0)
            Button(action: more) { Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.muted).frame(width: MenuMetrics.more, height: MenuMetrics.more).background(Theme.text.opacity(0.09), in: .circle).contentShape(.circle) }
                .buttonStyle(.plain).help("更多表情").accessibilityLabel("更多表情")
        }
        .padding(.horizontal, 7).frame(height: MenuMetrics.barHeight)
    }
}

/// 展开以后的表情格
private struct MenuEmojiGrid: View {
    let mine: [String]
    let pick: (String) -> Void, fold: () -> Void
    var body: some View {
        let n = MenuMetrics.columns, all = MenuEmoji.all
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text("表情回应").font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.text2)
                Tag.local.onGlass
                Spacer()
                Button(action: fold) { Image(systemName: "chevron.up").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.muted).frame(width: 24, height: 24).background(Theme.text.opacity(0.09), in: .circle).contentShape(.circle) }.buttonStyle(.plain).help("收起")
            }.padding(.horizontal, 6).frame(height: MenuMetrics.gridHead, alignment: .top)
            ForEach(Array(stride(from: 0, to: all.count, by: n)), id: \.self) { from in
                HStack(spacing: 0) { ForEach(all[from..<min(from + n, all.count)], id: \.self) { e in MenuEmojiCell(emoji: e, on: mine.contains(e), size: MenuMetrics.gridCell, font: 22) { pick(e) } }; Spacer(minLength: 0) }
            }
        }
        .padding(MenuMetrics.gridPad)
    }
}

private struct MenuPanel: View {
    let items: [MenuItem]
    let foot: (time: String, local: String?)?
    let s: MenuSession
    private var rule: some View { Rectangle().fill(Theme.line2).frame(height: 1).padding(.horizontal, 12).frame(height: MenuMetrics.rule) }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, it in
                if i > 0, items[i - 1].group != it.group { rule }
                MenuRow(item: it, hot: s.hot == it.id, confirming: s.confirming == it.action, opens: it.action == .forward && s.sub.can) { s.activate(it) }.onHover { s.hover(it, $0) }
            }
            // 图标那一格、和字的间距跟上面的菜单项一样，竖着看才对得齐
            if let foot { rule
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Image(systemName: "clock").font(.system(size: 11)).frame(width: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text(foot.time).monospacedDigit()
                    if let l = foot.local { Text(l).lineLimit(1).minimumScaleFactor(0.8) }
                }
            }
            .font(.system(size: 11.5)).foregroundStyle(Theme.muted).padding(.horizontal, 15)
            .frame(height: MenuMetrics.footer(lines: foot.local == nil ? 1 : 2), alignment: .leading) }
        }
        .padding(.vertical, MenuMetrics.pad).popPanel(16)
    }
}

private struct MenuRow: View {
    let item: MenuItem, hot: Bool, confirming: Bool
    /// 右边有一列能展开
    var opens = false
    let action: () -> Void
    var body: some View {
        let off = item.blocked != nil
        // 玻璃上照系统菜单：高亮的一行是主色（删除、撤回是红的）实底白字。老系统照旧一层淡底
        let lit = GlassLook.native && !off && (hot || confirming), quiet = lit ? Color.white : nil
        let tone = lit ? .white : item.danger ? Theme.crit : Theme.text
        let back: Color = lit ? (item.danger || confirming ? PushButton.red : Theme.accentSolid) : confirming ? Theme.crit.opacity(0.14) : hot && !off ? Theme.text.opacity(0.075) : .clear
        Button(action: action) {
            HStack(spacing: 9) {
                // 笑脸在深色里系统会自己换成实心的：形状固定按浅色的取（见 IconButton）
                let mark = Image(systemName: confirming ? "exclamationmark.triangle" : item.icon).font(.system(size: 14)).frame(width: 20)
                (lit ? Color.white : item.danger ? Theme.crit : Theme.text2).frame(width: 20, height: 18).mask { mark.environment(\.colorScheme, .light) }
                Text(confirming ? item.confirmTitle : item.title).font(.system(size: 13.5, weight: confirming ? .semibold : .regular)).foregroundStyle(tone).lineLimit(1).layoutPriority(1)
                Spacer(minLength: 6)
                if confirming { EmptyView() }
                else if opens { Image(systemName: "chevron.right").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(quiet ?? Theme.faint).help("停一会儿展开；直接点打开转发面板") }
                else if !item.note.isEmpty { Text(item.note).font(.system(size: 12)).foregroundStyle(quiet ?? Theme.muted).lineLimit(1).truncationMode(.head) }
                else {
                    if item.mark != .real { let t = item.mark == .local ? Tag.local : Tag.demo; if lit { Tag(text: t.text, tone: .white, fill: .black.opacity(0.2)) } else { t.onGlass } }
                    if !item.shortcut.isEmpty { Text(item.shortcut).font(.system(size: 12.5)).foregroundStyle(quiet ?? Theme.faint) }
                }
            }
            .padding(.horizontal, 10).frame(height: MenuMetrics.row - 2)
            .background(back, in: .rect(cornerRadius: 11))
            .padding(.horizontal, 5).frame(height: MenuMetrics.row).contentShape(.rect).opacity(off ? 0.45 : 1)
        }
        .buttonStyle(.plain).help(item.blocked ?? item.hint)
        .accessibilityLabel(item.title + (item.mark == .local ? "，仅本机" : item.mark == .demo ? "，演示" : "") + (off ? "，现在不能用" : ""))
    }
}

/// 谁点了什么表情。表情回应是仅本机的：自己点的记在这台电脑上；「别人」只有演示数据里有，而且只有人数
struct ReactionsSheet: View {
    let chat: String, seq: Int
    @Environment(AppModel.self) private var app
    var body: some View {
        let list = app.local.reactions(chat, seq)
        let m = app.store.conversations[chat]?.messages.first { $0.seq == seq }
        VStack(spacing: 0) {
            SheetHead(title: "表情回应", local: true)
            if let m {
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 1.5).fill(Theme.accent).frame(width: 3, height: 30)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(m.name).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.accentInk).lineLimit(1)
                        Text(m.summary.replacingOccurrences(of: "\n", with: " ")).font(.system(size: 12.5)).foregroundStyle(Theme.text2).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }.padding(.horizontal, 18).padding(.bottom, 10)
            }
            if list.isEmpty { EmptyNote(icon: "face.smiling", title: "这条消息还没有表情回应", detail: "在消息上点右键，从上面那一条里选一个") }
            else {
                ScrollView { VStack(spacing: 10) { ForEach(list, id: \.emoji) { r in block(r.emoji, r.count, r.mine) } }.padding(.horizontal, 16).padding(.bottom, 12) }.scrollIndicators(.never)
            }
            Text("表情回应只保存在这台电脑上，群里的其他人看不到。" + (app.demo ? "别人点的表情是演示数据，只有人数、没有名单。" : ""))
                .font(.system(size: 11.5)).foregroundStyle(Theme.muted).multilineTextAlignment(.center).padding(.horizontal, 20).padding(.vertical, 12)
        }
        .frame(width: 400).frame(minHeight: 300, maxHeight: 520).sheetBase()
    }

    private func block(_ emoji: String, _ count: Int, _ mine: Bool) -> some View {
        let others = count - (mine ? 1 : 0)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(emoji).font(.system(size: 24))
                Text("\(count) 人").font(.system(size: 13.5, weight: .medium)).foregroundStyle(Theme.text).monospacedDigit()
                Spacer()
                if mine { Button("取消我的") { app.local.toggleReaction(chat, seq, emoji) }.buttonStyle(.plain).font(.system(size: 12.5)).foregroundStyle(Theme.accentInk) }
            }.padding(.horizontal, 14).frame(height: 44)
            if mine {
                Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, 14)
                HStack(spacing: 10) {
                    Avatar(name: app.store.myName, key: app.store.me, path: nil, size: 28)
                    Text(app.store.myName.isEmpty ? "我" : "\(app.store.myName)（我）").font(.system(size: 13.5)).foregroundStyle(Theme.text).lineLimit(1)
                    Spacer()
                    Tag.local
                }.padding(.horizontal, 14).frame(height: 42)
            }
            if others > 0 {
                Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, 14)
                HStack(spacing: 10) {
                    Image(systemName: "person.2.fill").font(.system(size: 12)).foregroundStyle(Theme.muted).frame(width: 28, height: 28).background(Theme.chip, in: .circle)
                    Text("另有 \(others) 人").font(.system(size: 13.5)).foregroundStyle(Theme.text2).monospacedDigit()
                    Spacer()
                    Tag.demo
                }.padding(.horizontal, 14).frame(height: 42)
            }
        }.card()
    }
}
