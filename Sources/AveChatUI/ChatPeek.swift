import SwiftUI
import AppKit
import ChatCore

/// 会话预览：不点进去，先看一眼最近 30 条。只读：不算看过、不标已读，不改「看到哪了」，也不换正开着的会话。
/// 手里已经有的直接用；一次都没取过的单独取一页，只留在这里，不放进会话里
@MainActor @Observable final class ChatPeek {
    static let shared = ChatPeek()
    nonisolated static let most = 30
    static let size = CGSize(width: 380, height: 520), margin: CGFloat = 12
    private(set) var chat: String?
    /// 从那一行长出来：它在窗口里多高（从上往下量）
    private(set) var from: CGFloat?
    /// 单独取回来的那一页
    private(set) var page: [ChatMessage]?
    private(set) var error: String?
    /// 打开那一刻看到哪、有没有没看过的：分界线照这时的画，标成已读以后线还留着
    @ObservationIgnored private(set) var read = 0
    @ObservationIgnored private(set) var waiting = 0
    @ObservationIgnored private var job: Task<Void, Never>?

    func open(_ id: String, _ app: AppModel, from y: CGFloat? = nil) {
        let store = app.store
        guard let g = store.group(id) else { return }
        // 多选的勾画在每一行上，预览里也会带上
        guard !app.ui.selecting else { app.toast("先退出多选，再看预览"); return }
        job?.cancel(); page = nil; error = nil; from = y
        read = store.readSeq[id] ?? 0; waiting = store.unread(g); chat = id
        guard store.conversations[id]?.loaded != true else { return }
        job = Task { [weak self] in
            do {
                let p = try await store.api.messages(id, .latest(limit: Self.most))
                if !Task.isCancelled, let self, self.chat == id { self.page = p.messages }
            } catch { if !Task.isCancelled, let self, self.chat == id { self.error = (error as? ChatError)?.text ?? error.localizedDescription } }
        }
    }
    func close() { job?.cancel(); job = nil; if chat != nil { chat = nil }; page = nil; error = nil }

    /// 要画的行。nil = 还没取到
    func rows(_ app: AppModel) -> [Row]? {
        guard let id = chat else { return nil }
        let c = app.store.conversations[id]
        guard let all = c?.loaded == true ? c?.newest : page else { return nil }
        return Self.rows(all, hidden: app.local.data.hiddenMessages[id] ?? [], me: app.store.me, read: waiting > 0 ? read : nil, govern: app.store.govern)
    }
    nonisolated static func rows(_ all: [ChatMessage], hidden: Set<Int>, me: String, read: Int?, govern: Bool = false) -> [Row] {
        let l = Array(all.filter { !$0.hidden && !hidden.contains($0.seq) }.suffix(most))
        return Timeline().rows(l, me: me, unread: read.map { ($0, l.last?.seq ?? 0) }, govern: govern)
    }

    /// 摆在哪：列表右边、和那一行齐着，不出窗口。单栏时居中。anchor 是从哪一点长出来
    nonisolated static func place(window w: CGSize, aside: CGFloat, from y: CGFloat?) -> (frame: CGRect, anchor: UnitPoint) {
        let size = CGSize(width: min(380, w.width - 24), height: min(520, w.height - 24)), mid = y ?? w.height / 2
        let left = aside > 0 && aside + 8 + size.width + 12 <= w.width ? aside + 8 : (w.width - size.width) / 2
        let top = min(max(mid - size.height / 2, 12), max(12, w.height - size.height - 12))
        return (CGRect(origin: CGPoint(x: left, y: top), size: size), UnitPoint(x: aside > 0 ? 0 : 0.5, y: min(1, max(0, (mid - top) / size.height))))
    }
}

/// 盖在窗口上的那一层：点外面、按 Esc 收起
struct ChatPeekLayer: View {
    @Environment(AppModel.self) private var app
    private let peek = ChatPeek.shared
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                if let id = peek.chat, let group = app.store.group(id) {
                    let at = ChatPeek.place(window: g.size, aside: AppShell.aside(app), from: peek.from)
                    Button { peek.close() } label: { Color.black.opacity(0.0001).contentShape(.rect) }.buttonStyle(.plain).focusable(false).accessibilityLabel("收起预览").transition(.identity)
                    PeekCard(group: group).frame(width: at.frame.width, height: at.frame.height).grows(from: at.anchor)
                        .offset(x: at.frame.minX, y: at.frame.minY).id(id).transition(PanelGrow.transition)
                        .background(KeyCatcher { e in guard e.keyCode == 53, app.ui.menu == nil, app.ui.sheet == nil, ConfirmCenter.shared.current == nil else { return false }; peek.close(); return true })
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .animation(PanelGrow.come, value: peek.chat)
        .onChange(of: app.store.selected) { _, id in if id != nil { peek.close() } }.onChange(of: app.ui.tab) { peek.close() }.onChange(of: app.ui.pages) { _, p in if !p.isEmpty { peek.close() } }
        .onChange(of: ObjectIdentifier(app.store)) { peek.close() }.onDisappear { peek.close() }
    }
}

private struct PeekCard: View {
    @Environment(AppModel.self) private var app
    let group: ChatGroup
    private let peek = ChatPeek.shared
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous), unread = ListActions.isUnread(group.id, app)
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Avatar(name: group.name, key: group.id, path: app.store.mediaPath(group.avatarURL), size: 36)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) { Text(group.name).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1); if group.isDirect { Tag.demo } }
                    Text("预览，不会标成已读").font(.system(size: 11.5)).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
                IconButton(icon: "xmark", help: "收起预览（Esc）", size: 28, glyph: 11) { peek.close() }
            }.padding(.leading, 12).padding(.trailing, 8).frame(height: 54).background(Theme.card).overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
            messages.frame(maxWidth: .infinity, maxHeight: .infinity).background { ChatWallpaper(style: app.settings.wallpaper).equatable() }.clipped()
            HStack(spacing: 10) {
                PushButton(title: unread ? "标为已读" : "没有未读", icon: "checkmark.message", height: 34, wide: true, disabled: !unread) { ListActions.read(group.id, app) }
                PushButton(title: "打开", icon: "arrow.up.forward", kind: .main, height: 34, wide: true) { peek.close(); app.openFromList(group.id) }
            }.padding(10).background(Theme.card).overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
        }
        .background(Theme.card, in: shape).clipShape(shape).overlay { shape.strokeBorder(Theme.line2, lineWidth: 0.5) }
        .background { shape.fill(Theme.card).shadow(color: .black.opacity(0.28), radius: 26, y: 10) }
        .accessibilityElement(children: .contain).accessibilityLabel("预览：\(group.name)")
    }
    @ViewBuilder private var messages: some View {
        if let rows = peek.rows(app) {
            if rows.isEmpty { EmptyNote(icon: "bubble.left.and.bubble.right", title: "还没有消息") } else {
                let ends = Timeline.groupEnds(rows)
                ScrollView {
                    VStack(spacing: 0) {
                        Text("最近 \(ChatPeek.most) 条以内").font(.system(size: 11)).foregroundStyle(Theme.muted).padding(.top, 10)
                        ForEach(rows) { r in RowView(row: r, chat: group.id, end: ends.contains(r.id)) }
                    }.padding(.horizontal, 12).padding(.bottom, 12)
                        // 只看：点头像、链接、图片都不响应，照样能滚
                        .allowsHitTesting(false)
                }.defaultScrollAnchor(.bottom).scrollIndicators(.never)
            }
        } else if let why = peek.error {
            VStack(spacing: 10) { EmptyNote(icon: "wifi.exclamationmark", title: "没有取到", detail: why).frame(maxHeight: 150); PushButton(title: "再试一次") { peek.open(group.id, app, from: peek.from) } }
        } else { ProgressView().controlSize(.small) }
    }
}

/// 鼠标停在一行上时，头像右下角的小眼睛：点了看预览
struct PeekEye: View {
    @Environment(AppModel.self) private var app
    let id: String
    var body: some View {
        Button { ChatPeek.shared.open(id, app, from: RevealListener.V.middle(of: id)) } label: {
            Image(systemName: "eye.fill").font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white).frame(width: 22, height: 22).background(ChatListStyle.solid, in: .circle)
                .padding(2).background(Theme.card, in: .circle).contentShape(.circle)
        }.buttonStyle(.press(0.92)).help("预览，不标已读").accessibilityLabel("预览")
    }
}
