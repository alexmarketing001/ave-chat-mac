import SwiftUI
import AppKit
import ChatCore

/// 把一个会话拖到分组上（左边分组栏、列表上面那排标签）就是加进去，拖到「归档」上就是归档。
/// 只认自己列表里的会话，不走系统的拖放：不碰剪贴板，也拖不到别的应用里去。
/// 拿着谁、停在哪个分组上都放在这里：鼠标每动一下只有跟着鼠标的那一小块重画
@MainActor @Observable final class ChatCarry {
    static let shared = ChatCarry()
    /// 走出这么远才算拖；置顶的会话上下拖是换先后，要横着走出去才算
    static let slop: CGFloat = 8, side: CGFloat = 28
    enum Drop: Equatable { case add(String), archive, unarchive, already(String) }
    /// 拿着哪个会话
    private(set) var id: String?
    /// 停在哪个分组上（放得下的才算）
    private(set) var over: String?
    /// 鼠标在窗口里的位置
    private(set) var at = CGPoint.zero
    /// 刚放进哪个分组：图标弹一下
    private(set) var landed: (id: String, tick: Int) = ("", 0)
    /// 按 Esc 反悔了：这一次拖动剩下的都不算
    @ObservationIgnored private(set) var cancelled = false
    @ObservationIgnored private var spent = -1.0
    @ObservationIgnored private var keys: Any?
    @ObservationIgnored private let zones = NSHashTable<CarryZone.V>.weakObjects()
    /// 这一次拖动归我：置顶的那一行别再跟着换先后
    var busy: Bool { id != nil || cancelled }
    /// 刚拖完又正好松在原来那一行上：那一下不当成点开会话
    var swallowsClick: Bool { id != nil || CACurrentMediaTime() - spent < 0.15 }

    /// 拖到这个分组上会怎样；放不下的（全部、@我这些按规则算的）是 nil
    nonisolated static func what(_ chat: String, on folder: String, _ d: LocalData) -> Drop? {
        let archived = d.archivedChats.contains(chat)
        if folder == "archived" { return archived ? .already("归档") : .archive }
        // 从归档里拖回「全部」：取消归档
        if folder == "all" { return archived ? .unarchive : nil }
        guard let f = d.folders.first(where: { $0.id == folder }), f.kind == .chats else { return nil }
        return f.chats.contains(chat) ? .already(ChatListLogic.tidyName(f.name)) : .add(f.id)
    }

    /// 鼠标动了。from：按下时离现在多远；pin：这一行能上下拖着换先后
    func move(_ chat: String, by d: CGSize, at p: CGPoint, pin: Bool, _ app: AppModel) {
        guard !cancelled else { return }
        if id == nil {
            guard app.ui.menu == nil, RowReveal.shared.id == nil else { return }
            if pin { guard abs(d.width) > Self.side, abs(d.width) > abs(d.height) || target(p) != nil else { return }; withAnimation(RowDrag.spring) { _ = RowDrag.pins.drop() } }
            else { guard hypot(d.width, d.height) >= Self.slop else { return } }
            id = chat; listen()
        }
        at = p
        let t = target(p).flatMap { Self.what(chat, on: $0, app.local.data) == nil ? nil : $0 }
        if t != over { over = t }
    }
    /// 松手
    func end(_ app: AppModel) {
        defer { cancelled = false }
        guard let chat = id else { return }
        let to = over, what = to.flatMap { Self.what(chat, on: $0, app.local.data) }
        clear()
        guard let to, let what else { return }
        switch what {
        case let .already(name): app.toast(to == "archived" ? "已经归档了" : "已经在「\(name)」里了")
        case .archive, .unarchive: land(to); ListActions.archive(chat, app)
        case let .add(f): land(to); ListActions.putIn(chat, to: f, app)
        }
    }
    /// 被打断：放回去，什么都不做
    func cancel(whole: Bool = false) { if id != nil { clear(); cancelled = whole } }
    func interrupted() { cancelled = false; if id != nil { clear() } }
    private func clear() { spent = CACurrentMediaTime(); withAnimation(.easeOut(duration: Motion.Time.fade)) { id = nil; over = nil }; if let keys { NSEvent.removeMonitor(keys) }; keys = nil }
    private func land(_ folder: String) { landed = (folder, landed.tick + 1) }
    private func listen() {
        guard keys == nil else { return }
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            MainActor.assumeIsolated { guard e.keyCode == 53, let self, self.id != nil else { return false }; MenuCenter.shared.handledKey = e.timestamp; self.cancel(whole: true); return true } ? nil : e
        }
    }

    fileprivate func add(_ v: CarryZone.V) { zones.add(v) }
    /// 一个分组的正中（窗口坐标）。截图检查用
    func middle(of folder: String) -> CGPoint? {
        zones.allObjects.lazy.filter { $0.id == folder }.compactMap(\.shown).first.map { CGPoint(x: $0.midX, y: $0.midY) }
    }
    /// 鼠标下面是哪个分组。只在拖的时候现量，平时分组栏滚动、换位置都不用报
    func target(_ p: CGPoint) -> String? {
        zones.allObjects.first { $0.shown?.contains(p) == true }?.id
    }
}

extension ListActions {
    /// 加到一个手选的分组里，几秒内能反悔
    static func putIn(_ id: String, to folder: String, _ app: AppModel) {
        let local = app.local
        guard let f = local.data.folders.first(where: { $0.id == folder }), f.kind == .chats, !f.chats.contains(id) else { return }
        ChatListLogic.toggle(id, in: folder, &local.data.folders)
        UndoCenter.shared.offer("已加到「\(ChatListLogic.tidyName(f.name))」", local) { [weak local] in
            guard let local, let i = local.data.folders.firstIndex(where: { $0.id == folder }) else { return }
            local.data.folders[i].chats.removeAll { $0 == id }
        }
    }
}

/// 垫在一个分组后面：告诉 ChatCarry 它在哪
struct CarryZone: NSViewRepresentable {
    let id: String
    final class V: NSView {
        var id = ""
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        /// 露在外面的那一块（窗口坐标）。visibleRect 会比自己还大（不裁剪的视图从 macOS 14 起这样算），要和自己的边取交集
        var shown: NSRect? { let r = visibleRect.intersection(bounds); return window == nil || r.isEmpty ? nil : convert(r, to: nil) }
    }
    func makeNSView(context: Context) -> V { let v = V(); v.id = id; ChatCarry.shared.add(v); return v }
    func updateNSView(_ v: V, context: Context) { v.id = id }
}

/// 刚有会话放进来：弹一下，1 → 1.12 → 1
struct CarryBump: ViewModifier {
    let id: String
    private let carry = ChatCarry.shared
    init(id: String) { self.id = id }
    func body(content: Content) -> some View {
        let mine = carry.landed.id == id, still = Motion.reduced || !mine
        content.keyframeAnimator(initialValue: CGFloat(1), trigger: mine ? carry.landed.tick : 0) { v, s in v.scaleEffect(still ? 1 : s) } keyframes: { _ in
            KeyframeTrack(\.self) { CubicKeyframe(CGFloat(1.12), duration: 0.16); CubicKeyframe(CGFloat(1), duration: 0.24) }
        }
    }
}

/// 挂在整列会话上，只有一份：每行各挂一份的话，滚动时每出来一行都要多建一次
struct CarryRows: ViewModifier {
    let ids: [String], row: CGFloat
    /// 前面几个是能上下拖的置顶
    let pins: Int
    let app: AppModel
    /// 位置都从它换算成窗口坐标：它和整列会话一样大，左上角是原点
    let grip: CarryGrip
    @GestureState private var pressing = false
    func body(content: Content) -> some View {
        content.simultaneousGesture(DragGesture(minimumDistance: 4).updating($pressing) { _, s, _ in s = true }
            .onChanged { v in
                guard let i = ChatRowDrop.index(v.startLocation.y, row: row, count: ids.count), let g = grip.view, g.window != nil else { return }
                // 列表这时候可能已经换了先后：拿起来以后就认那一个
                ChatCarry.shared.move(ChatCarry.shared.id ?? ids[i], by: v.translation, at: g.convert(v.location, to: nil), pin: pins > 1 && i < pins, app)
            }
            .onEnded { _ in ChatCarry.shared.end(app) })
            .onChange(of: pressing) { _, on in if !on { DispatchQueue.main.async { ChatCarry.shared.interrupted() } } }
    }
}
/// 整列会话后面那个看不见的视图，换算坐标用
@MainActor final class CarryGrip { weak var view: NSView? }

/// 跟着鼠标的那一小块：头像和名字，停在分组上时写着松手会怎样
struct CarryGhost: View {
    @Environment(AppModel.self) private var app
    private let carry = ChatCarry.shared
    @State private var origin = CarryGrip()
    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.background { Origin(grip: origin) }
            if let id = carry.id, let g = app.store.group(id), let base = origin.view {
                let p = base.convert(carry.at, from: nil), hint = carry.over.flatMap { said(id, $0) }
                HStack(spacing: 8) {
                    Avatar(name: g.name, key: g.id, path: app.store.mediaPath(g.avatarURL), size: 32)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(g.name).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
                        if let hint { Text(hint).font(.system(size: 11.5)).foregroundStyle(Theme.accentInk).lineLimit(1) }
                    }
                }
                .padding(.leading, 6).padding(.trailing, 12).frame(height: 44).frame(maxWidth: 220, alignment: .leading).fixedSize()
                .background { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card).shadow(color: .black.opacity(0.25), radius: 10, y: 4) }
                .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.line2, lineWidth: 0.5) }
                .offset(x: p.x + 12, y: p.y + 8).transition(Motion.appear(.scale(scale: 0.9, anchor: .topLeading)))
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
    private func said(_ id: String, _ folder: String) -> String? {
        switch ChatCarry.what(id, on: folder, app.local.data) {
        case .add: "加到「\(ChatListLogic.folderName(folder, app.local.data))」"
        case .archive: "归档"
        case .unarchive: "取消归档"
        case let .already(n): folder == "archived" ? "已经归档了" : "已经在「\(n)」里了"
        case nil: nil
        }
    }
    private struct Origin: NSViewRepresentable {
        let grip: CarryGrip
        final class V: NSView { override var isFlipped: Bool { true }; override func hitTest(_ p: NSPoint) -> NSView? { nil } }
        func makeNSView(context: Context) -> V { let v = V(); grip.view = v; return v }
        func updateNSView(_ v: V, context: Context) { grip.view = v }
    }
}

/// 「全部」里最上面那一行：归档了的会话都收在它里面。平时和一行会话一样高，也能收成矮矮的一条
struct ArchiveRow: View {
    @Environment(AppModel.self) private var app
    @Environment(\.listSlim) private var slim
    static let smallKey = "list.archive.small", small: CGFloat = 30
    /// 归档了的会话，最近有消息的在前；其中几个有没看过的
    let chats: [ChatGroup], unread: Int
    @State private var hover = false
    var body: some View {
        let short = app.settings.flag(Self.smallKey), compact = app.settings.compactList, over = ChatCarry.shared.over == "archived", high = short ? Self.small : ChatListRow.height(compact)
        let shape = RoundedRectangle(cornerRadius: short ? 10 : 12, style: .continuous)
        Button { if !ChatCarry.shared.swallowsClick { app.showFolder("archived") } } label: {
            Group { if slim { face(short ? 22 : compact ? 44 : 50, over) } else if short { line(over) } else { full(compact, over) } }
                .frame(maxWidth: .infinity).frame(height: high)
                .background { ZStack { shape.fill(short ? Theme.chip : Theme.hover).opacity(short || hover ? 1 : 0); shape.fill(Theme.accent.opacity(0.7)).opacity(over ? 1 : 0) } }
                .contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { hover = $0 }.background { CarryZone(id: "archived") }
        .animation(.easeOut(duration: Motion.reduced ? Motion.Time.fade : 0.12), value: over)
        .padding(.vertical, short ? 4 : 0)
        .contextMenu {
            Button { fold(!short) } label: { Label(short ? "展开这一行" : "收成一条", systemImage: short ? "rectangle.expand.vertical" : "rectangle.compress.vertical") }
            if unread > 0 { Button { FolderMenu.readAll("archived", app) } label: { Label("全部已读", systemImage: "checkmark.message") } }
            Divider()
            Text("归档：仅本机")
        }
        .help("归档的会话（\(chats.count) 个）").accessibilityLabel("归档，\(chats.count) 个会话\(unread > 0 ? "，\(unread) 个有未读" : "")")
    }
    private func fold(_ on: Bool) { withAnimation(.easeOut(duration: Motion.reduced ? Motion.Time.fade : 0.2)) { app.settings.setFlag(Self.smallKey, on) } }
    private func face(_ side: CGFloat, _ over: Bool) -> some View {
        Image(systemName: "archivebox.fill").font(.system(size: side * 0.42)).foregroundStyle(.white).frame(width: side, height: side).background(RevealAct.gray, in: .circle).scaleEffect(over ? Motion.scale(1.15) : 1).modifier(CarryBump(id: "archived"))
    }
    private func full(_ compact: Bool, _ over: Bool) -> some View {
        HStack(spacing: 11) {
            face(compact ? 42 : 48, over)
            VStack(alignment: .leading, spacing: compact ? 2 : 3) {
                HStack(spacing: 5) { Text("归档").font(.system(size: 14.5, weight: .medium)).foregroundStyle(over ? .white : Theme.text); Tag.local; Spacer(minLength: 4)
                    if hover, !over { knob("chevron.up", "收成一条", true) }
                }.frame(height: 20)
                HStack(alignment: .bottom, spacing: 6) {
                    Text(Self.names(chats)).font(.system(size: 13)).foregroundStyle(over ? .white.opacity(0.85) : Theme.muted).lineLimit(compact ? 1 : 2).frame(maxWidth: .infinity, minHeight: compact ? 16 : 33, alignment: .topLeading)
                    if unread > 0 { Badge(count: unread, muted: true, onAccent: over) }
                }
            }
        }.padding(.horizontal, 10)
    }
    private func line(_ over: Bool) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "archivebox.fill").font(.system(size: 12)).frame(width: 24, height: 24).scaleEffect(over ? Motion.scale(1.15) : 1).modifier(CarryBump(id: "archived"))
            Text("归档 \(chats.count) 个会话").font(.system(size: 12, weight: .medium))
            Spacer(minLength: 4)
            if hover, !over { knob("chevron.down", "展开这一行", false) } else if unread > 0 { FolderBadge(count: unread, muted: true) }
        }.foregroundStyle(over ? .white : Theme.text2).padding(.leading, 8).padding(.trailing, 10)
    }
    private func knob(_ icon: String, _ name: String, _ on: Bool) -> some View {
        Image(systemName: icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.muted).frame(width: 22, height: 20).contentShape(.rect)
            // 行本身是个按钮，按钮里不能再套按钮
            .highPriorityGesture(TapGesture().onEnded { fold(on) }).help(name)
    }
    /// 名字一个个排开，放不下的由行尾的省略号带过
    nonisolated static func names(_ l: [ChatGroup]) -> String { l.prefix(6).map(\.name).joined(separator: "、") }
    /// 归档了的会话，最近有消息的在前
    nonisolated static func chats(_ groups: [ChatGroup], _ d: LocalData) -> [ChatGroup] { groups.filter { d.archivedChats.contains($0.id) }.sorted { ($0.lastMessageAt, $0.id) > ($1.lastMessageAt, $1.id) } }
}
