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
    func check(_ app: AppModel) {
        let store = app.store, now = snaps(store)
        defer { seen = Dictionary(now.map { ($0.id, $0.lastSeq) }) { a, b in max(a, b) } }
        guard watching == ObjectIdentifier(store) else { watching = ObjectIdentifier(store); current = nil; return }
        guard app.settings.inAppBanner, store.phase == .ready else { return }
        let fresh = SettingsLogic.freshChats(seen: seen, now: now, selected: store.selected, muted: app.local.data.mutedChats)
        guard let g = fresh.first else { return }
        let parts = SettingsLogic.split(g.lastText)
        show(BannerItem(id: 0, chat: g.id, name: g.name, who: parts.who, text: parts.what, avatar: store.group(g.id).flatMap { store.mediaPath($0.avatarURL) }, more: fresh.count - 1))
    }
    /// 设置页里「看一下提示条的样子」
    func preview(_ app: AppModel) {
        show(BannerItem(id: 0, chat: nil, name: "示例群", who: "示例用户", text: "有新消息时，提示条就是这个样子", sample: true))
    }
    private func show(_ item: BannerItem) { tick += 1; var i = item; i.id = tick; hovering = false; current = i }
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
        .animation(.easeOut(duration: 0.18), value: center.current)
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
                            Text(item.name).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                            if item.sample { Tag(text: "示例", tone: Theme.accentInk, fill: Theme.accentSoft) }
                        }
                        (Text(item.who.isEmpty ? "" : "\(item.who)：").foregroundStyle(Theme.text2) + Text(item.text).foregroundStyle(Theme.muted)).font(.system(size: 12.5)).lineLimit(2).multilineTextAlignment(.leading)
                        if item.more > 0 { Text("另有 \(item.more) 个会话也有新消息").font(.system(size: 11.5)).foregroundStyle(Theme.accentInk).padding(.top, 1) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.contentShape(.rect)
            }.buttonStyle(.plain).help(item.sample ? "这是示例" : "打开这个会话")
            Button { center.dismiss() } label: { Image(systemName: "xmark").font(.system(size: 9.5, weight: .bold)).foregroundStyle(Theme.muted).frame(width: 20, height: 20).background(Theme.chip, in: .circle).contentShape(.circle) }
                .buttonStyle(.plain).help("收起").accessibilityLabel("收起提示")
        }
        .padding(.leading, 12).padding(.trailing, 10).padding(.vertical, 11).frame(width: 316)
        .glass(RoundedRectangle(cornerRadius: 14))
        .onHover { center.hovering = $0 }
        .accessibilityElement(children: .contain).accessibilityLabel("新消息：\(item.name)")
    }
    private func open() {
        center.dismiss()
        if let chat = item.chat { app.open(chat) } else { app.toast("这是提示条的示例：真的来了新消息，点一下会打开那个群") }
    }
}
