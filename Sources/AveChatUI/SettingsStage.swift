import SwiftUI
import AppKit
import ChatCore

/// 设置里换一页：新的淡入、往上移一点，旧的更快淡掉
@MainActor enum SettingsMotion {
    static let come = 0.18, go = 0.10, rise: CGFloat = 6
    static var swap: AnyTransition {
        .asymmetric(insertion: Motion.appear(.offset(y: rise)).animation(.easeOut(duration: come)), removal: .opacity.animation(.easeOut(duration: go)))
    }
}

/// 设置里更深一级的页（现在只有免打扰名单）。开着哪一页只在这里记；换设置页、离开设置时收起来
@MainActor @Observable final class SettingsDepth {
    static let shared = SettingsDepth()
    static let muted = "muted"
    var page: String?
}

/// 右边（设置页）：选中那一页的内容，更深一级从右边滑进来盖住它。滑动用的就是群资料那一套（PageSlide）
struct SettingsDetail: View {
    @Environment(AppModel.self) private var app
    private let depth = SettingsDepth.shared
    var body: some View {
        SettingsHost(app: app, page: depth.page)
            .background { if depth.page != nil { Color.clear.modifier(EscCatcher(pass: { !app.ui.pages.isEmpty || PageFocus.typingBeside($0.window) }) { depth.page = nil }) } }
            .onChange(of: app.ui.settingsPage) { depth.page = nil }
            .onChange(of: ObjectIdentifier(app.store)) { depth.page = nil }
            .onDisappear { depth.page = nil }
    }
}
private struct SettingsHost: NSViewRepresentable {
    let app: AppModel, page: String?
    func makeNSView(context: Context) -> SlideView {
        let app = app
        func host<V: View>(_ v: V) -> NSView {
            let h = NSHostingView(rootView: AnyView(v.frame(maxWidth: .infinity, maxHeight: .infinity).environment(app).environment(\.imageLoader, app.loader).probeLook()))
            h.sizingOptions = []; h.safeAreaRegions = []
            return h
        }
        return SlideView(below: host(SettingsBody())) { _ in host(MutedPage { SettingsDepth.shared.page = nil }) }
    }
    func updateNSView(_ v: SlideView, context: Context) { v.follow(page, animated: v.window != nil) }
    func sizeThatFits(_ p: ProposedViewSize, nsView: SlideView, context: Context) -> CGSize? { p.replacingUnspecifiedDimensions(by: CGSize(width: 600, height: 600)) }
}
private struct SettingsBody: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let id = SettingsCatalog.normalized(app.ui.settingsPage)
        ZStack {
            Group {
                switch id {
                case "account": AccountPage()
                case "notifications": NotificationsPage()
                case "privacy": PrivacyPage()
                case "data": DataPage()
                case "appearance": AppearancePage()
                case "shortcuts": ShortcutsPage()
                case "about": AboutPage()
                default: GeneralPage()
                }
            }.environment(\.settingsPage, id).id(id).transition(SettingsMotion.swap)
        }
        .animation(.easeOut(duration: SettingsMotion.come), value: id).background(Theme.canvas)
    }
}
