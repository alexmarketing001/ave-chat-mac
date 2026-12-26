import SwiftUI
import AppKit
import ChatCore

/// 窗口里的新消息提示条：别的群来了新消息，在窗口右上角滑出一条，几秒后收起，点了打开那个群。
/// 只画在窗口里，不是 macOS 的系统通知。开关是「设置 › 通知 › 新消息提示条」（settings.inAppBanner）
struct BannerItem: Identifiable, Equatable {
    var id: Int
    /// 点了以后打开的会话；示例提示条没有
    var chat: String?
    var name: String, who: String, text: String
    var avatar: String?
    /// 同时还有几个会话也来了新消息
    var more = 0
    var sample = false
}

@MainActor @Observable final class BannerCenter {
    static let shared = BannerCenter()
    private(set) var current: BannerItem?
    /// 鼠标停在上面时不收起
    var hovering = false
    @ObservationIgnored private var seen: [String: Int] = [:]
    @ObservationIgnored private var watching: ObjectIdentifier?
    @ObservationIgnored private var tick = 0

    private func snaps(_ store: ChatStore) -> [SettingsLogic.ChatSnap] { store.groups.map { SettingsLogic.ChatSnap(id: $0.id, name: $0.name, lastSeq: $0.lastSeq, unread: store.unread($0), lastText: $0.lastText) } }

    /// 群列表变了就来看一眼。第一次（刚登录、刚换数据源）只记下各群最新到哪儿，不提示
    /// store：测试里换成自己的一份
    func check(_ app: AppModel, _ other: ChatStore? = nil) {
        guard !app.lock.locked else { return }
        let store = other ?? app.store, now = snaps(store)
        // 发送成功的那一声。换了数据源就是另一个 store，跟着重新挂
        if store.onSent == nil { store.onSent = { [weak app] in if let app, !app.lock.locked { NotifyBell.shared.sent(app) } } }
        defer { seen = Dictionary(now.map { ($0.id, $0.lastSeq) }) { a, b in max(a, b) } }
        guard watching == ObjectIdentifier(store) else { watching = ObjectIdentifier(store); current = nil; return }
        guard store.phase == .ready else { return }
        let fresh = SettingsLogic.freshChats(seen: seen, now: now, selected: store.selected, muted: app.local.data.mutedChats)
        guard let g = fresh.first else { return }
        // 声音、程序坞图标和提示条各管各的：关了提示条，声音照样响
        NotifyBell.shared.arrived(app)
        guard app.settings.inAppBanner else { return }
        let parts = words(SettingsLogic.split(g.lastText), app)
        show(BannerItem(id: 0, chat: g.id, name: g.name, who: parts.who, text: parts.what, avatar: store.group(g.id).flatMap { store.mediaPath($0.avatarURL) }, more: fresh.count - 1))
    }
    /// 设置页里「看一下提示条的样子」
    func preview(_ app: AppModel) {
        let parts = words(("示例用户", "有新消息时，提示条就是这个样子"), app)
        show(BannerItem(id: 0, chat: nil, name: "示例群", who: parts.who, text: parts.what, sample: true))
    }
    /// 关了「显示消息内容」：只说来了消息，谁说的、说了什么都不露
    private func words(_ p: (who: String, what: String), _ app: AppModel) -> (who: String, what: String) { NotifySettings.showsText(app.settings) ? p : ("", "来了新消息") }
    private func show(_ item: BannerItem) { tick += 1; var i = item; i.id = tick; hovering = false; current = i }
    /// 收起来，并从下一次看到的群列表重新记起：锁着时来的消息，打开以后不补弹
    func forget() { current = nil; hovering = false; watching = nil }
    func dismiss() { current = nil; hovering = false }
    func dismiss(ifStill id: Int) { if current?.id == id, !hovering { current = nil } }
}

/// 设置这一块盖在整个窗口上的东西：右上角的新消息提示条 + 中间的确认框。AppShell 里用一行 overlay 挂上。
/// 没东西的时候是空的，不挡下面的点击
struct SettingsOverlay: View {
    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.clear.allowsHitTesting(false)
            SettingsBannerLayer()
            ConfirmLayer()
        }
    }
}

/// 窗口右上角的提示条那一层
struct SettingsBannerLayer: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var still
    private let center = BannerCenter.shared
    var body: some View {
        ZStack(alignment: .topTrailing) {
            if let b = center.current {
                BannerCard(item: b).id(b.id)
                    .transition(still ? .opacity : .move(edge: .trailing).combined(with: .opacity))
                    // 停留几秒；鼠标停在上面就先不收，移开以后再等一会儿
                    .task(id: "\(b.id)-\(center.hovering)") { try? await Task.sleep(for: .seconds(center.hovering ? 60 : 5)); center.dismiss(ifStill: b.id) }
            }
        }
        // 顶栏的按钮在最上面一排：提示条放在它下面，不挡搜索和群资料
        .padding(.top, 66).padding(.trailing, 14)
        .animation(Motion.pop, value: center.current)
        .onChange(of: app.store.groups) { center.check(app) }
        .task(id: ObjectIdentifier(app.store)) { center.check(app) }
    }
}

private struct BannerCard: View {
    @Environment(AppModel.self) private var app
    let item: BannerItem
    private let center = BannerCenter.shared
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Button(action: open) {
                HStack(alignment: .top, spacing: 10) {
                    Avatar(name: item.name, key: item.chat ?? "banner-sample", path: item.avatar, size: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(item.name).font(.system(size: 13.5, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
                            if item.sample { Tag(text: "示例", tone: Theme.accentInk, fill: Theme.accentSoft) }
                        }
                        (Text(item.who.isEmpty ? "" : "\(item.who)：").foregroundStyle(Theme.text2) + Text(item.text).foregroundStyle(Theme.muted)).font(.system(size: 12.5)).lineLimit(2).multilineTextAlignment(.leading)
                        if item.more > 0 { Text("另有 \(item.more) 个会话也有新消息").font(.system(size: 11.5)).foregroundStyle(Theme.accentInk).padding(.top, 1) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.contentShape(.rect)
            }.buttonStyle(.plain).help(item.sample ? "这是示例" : "打开这个会话")
            IconButton(icon: "xmark", help: "收起提示", size: 22, glyph: 10) { center.dismiss() }
        }
        .padding(.leading, 12).padding(.trailing, 10).padding(.vertical, 11).frame(width: 316)
        .glassPanel(18)
        .onHover { center.hovering = $0 }
        .accessibilityElement(children: .contain).accessibilityLabel("新消息：\(item.name)")
    }
    private func open() {
        center.dismiss()
        if let chat = item.chat { app.open(chat) } else { app.toast("这是提示条的示例：真的来了新消息，点一下会打开那个群") }
    }
}
