import SwiftUI
import WebKit
import ChatCore

/// 登录页：壁纸上浮着一张玻璃卡片。窗口没有标题栏，卡片在正中间，左上角的红黄绿不会被挡
struct LoginView: View {
    @Environment(AppModel.self) private var app
    private var store: ChatStore { app.store }
    let reason: String?
    @State private var web = false
    /// 从演示数据点「用 Lark 登录」：先换到正式站，登录页重新出来时接着把登录网页打开
    @MainActor static var openWebNext = false
    var body: some View {
        ZStack {
            LoginWall()
            VStack(spacing: 0) {
                LogoTile(size: 76)
                Text("Ave 群聊").font(.system(size: 24, weight: .medium)).foregroundStyle(Theme.text).padding(.top, 16)
                Text("用自己的 App 账号，在 Mac 上看所在的群、在群里回复").font(.system(size: 13.5)).foregroundStyle(Theme.muted).multilineTextAlignment(.center).padding(.top, 7)
                if let reason {
                    HStack(spacing: 7) { Image(systemName: "exclamationmark.circle.fill").font(.system(size: 13)); Text(reason).font(.system(size: 12.5)) }
                        .foregroundStyle(Theme.warn).padding(.horizontal, 12).padding(.vertical, 8).frame(maxWidth: .infinity).background(Theme.warnSoft, in: .rect(cornerRadius: 10)).padding(.top, 18)
                }
                PushButton(title: "用 Lark 登录", kind: .main, height: 42, wide: true, action: login).keyboardShortcut(.defaultAction).padding(.top, reason == nil ? 26 : 16)
                PushButton(title: "不登录，先用演示数据体验", kind: .soft, height: 42, wide: true, action: tryDemo).padding(.top, 10)
                Rectangle().fill(Theme.line2.opacity(0.7)).frame(height: 1).padding(.top, 22)
                HStack(alignment: .top, spacing: 7) {
                    Circle().fill(app.demo ? Theme.warn : Theme.good).frame(width: 6, height: 6).padding(.top, 5)
                    Text(where_).font(.system(size: 12)).foregroundStyle(Theme.muted).lineSpacing(2.5).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                }.padding(.top, 14)
            }
            .padding(.horizontal, 34).padding(.top, 36).padding(.bottom, 24).frame(maxWidth: 404).loginCard()
            VStack { Spacer(); Text("内部试用版 · 版本 \(SettingsLogic.version(Bundle.main.infoDictionary))").font(.system(size: 11.5)).foregroundStyle(Theme.muted).padding(.bottom, 18) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay { ConfirmLayer() }
        .onAppear { if Self.openWebNext { Self.openWebNext = false; if !app.demo { web = true } } }
        .onReceive(NotificationCenter.default.publisher(for: .chatCommand)) { if $0.object as? String == "login", !app.demo { web = true } }
        .sheet(isPresented: $web) { LoginSheet(base: store.api.base, start: store.api.larkLoginURL, close: { web = false }) { t in web = false; Task { await store.signedIn(token: t) } } }
    }
    /// 底部小字：现在连的是哪里
    private var where_: String {
        if app.demo { return "现在是演示数据：不联网，不影响正式站。\n点「用 Lark 登录」会改连正式站 mkt.ave.ai。" }
        let base = store.api.base
        if base.isLocal { return "登录的是本机假服务器 \(base.url.host ?? "")，开发调试用。" }
        return "登录的是正式站 \(base.url.host ?? "")，和网页版同一个账号。账号密码只进 Lark 的页面；登录一次就行，下次打开直接进。"
    }
    private func login() {
        // 演示数据没有真的登录：先确认换到正式站（截图检查时不换）
        if app.demo {
            guard !app.probing else { app.toast("截图检查时只用演示数据，不连正式站"); return }
            Confirm.ask("连正式站登录？", "会退出演示数据，改连正式站 mkt.ave.ai，再用 Lark 登录。", ok: "连正式站") { Self.openWebNext = true; app.switchMode(demo: false) }
        } else { web = true }
    }
    private func tryDemo() {
        // 已经在演示数据里（退出过登录）：直接进去，演示数据不验登录
        if app.demo { Task { await store.signedIn(token: "demo") } } else { app.switchMode(demo: true) }
    }
}

/// 登录页、没连上页、锁屏背后的壁纸：图案压淡一点，不和卡片抢
struct LoginWall: View { var body: some View { WallpaperSample(kind: "pattern").overlay(Theme.canvas.opacity(0.45)).ignoresSafeArea() } }
extension View {
    /// 壁纸上浮着的那张卡。玻璃里只垫薄薄一层，壁纸透得过来；老系统的毛玻璃发灰，垫成实的
    func loginCard() -> some View { background(Theme.card.opacity(GlassLook.native ? 0.25 : 1), in: .rect(cornerRadius: 32)).glassPanel(32).glassFollowsLook().padding(.horizontal, 20) }
}

/// 登录了但进不去（连不上服务器、接口没配好、账号没对应）：和登录页一个样子，说清原因，能重试、能退出
struct NoticeView: View {
    @Environment(AppModel.self) private var app
    let title: String, detail: String
    var body: some View {
        ZStack {
            LoginWall()
            VStack(spacing: 0) {
                Image(systemName: "exclamationmark.icloud").font(.system(size: 38, weight: .light)).foregroundStyle(Theme.warn)
                Text(title).font(.system(size: 17, weight: .medium)).foregroundStyle(Theme.text).multilineTextAlignment(.center).padding(.top, 14)
                if !detail.isEmpty { Text(detail).font(.system(size: 13)).foregroundStyle(Theme.muted).multilineTextAlignment(.center).padding(.top, 7) }
                // 电脑没网才写：有网而服务器不通时不会自己重来，不能这么说
                if app.store.waitsLink { Text("连上网后会自动继续").font(.system(size: 13)).foregroundStyle(Theme.muted).padding(.top, 4) }
                HStack(spacing: 10) {
                    PushButton(title: "退出登录", height: 36, wide: true) { SettingsActions.signOut(app) }
                    PushButton(title: "再试一次", kind: .main, height: 36, wide: true) { Task { await app.store.retryEnter() } }
                }.padding(.top, 22)
            }
            .padding(.horizontal, 30).padding(.top, 32).padding(.bottom, 26).frame(maxWidth: 372).loginCard()
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct LoginSheet: View {
    let base: ServerBase, start: URL, close: () -> Void, done: (String) -> Void
    @State private var host = ""
    var body: some View {
        VStack(spacing: 0) {
            HStack { Text(host).font(.system(size: 12)).foregroundStyle(Theme.muted).textSelection(.enabled); Spacer(); PushButton(title: "取消", height: 26, action: close).keyboardShortcut(.cancelAction) }.padding(10)
            Divider()
            LoginWeb(base: base, start: start, host: $host, done: done)
        }.frame(width: 520, height: 640)
    }
}

/// 在内嵌网页里走主站原来的 Lark 登录。账号密码只进 Lark 的页面，本程序只取主站发的会话 Cookie。
/// 用一次性的网页存储：关掉就没了，不留 Lark 的登录状态
struct LoginWeb: NSViewRepresentable {
    let base: ServerBase, start: URL
    @Binding var host: String
    let done: (String) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> WKWebView {
        let c = WKWebViewConfiguration(); c.websiteDataStore = .nonPersistent()
        let v = WKWebView(frame: .zero, configuration: c)
        v.navigationDelegate = context.coordinator
        c.websiteDataStore.httpCookieStore.add(context.coordinator)
        v.load(URLRequest(url: start)); return v
    }
    func updateNSView(_ v: WKWebView, context: Context) {}
    final class Coordinator: NSObject, WKNavigationDelegate, WKHTTPCookieStoreObserver {
        let parent: LoginWeb; private var finished = false
        init(_ p: LoginWeb) { parent = p }
        /// 登录页自己会用网页的加密功能，系统默认为它在钥匙串里存一把主密钥，每换一个新版本就要问一次电脑密码。
        /// 这里换成随手生成的一把，只在内存里：网页存储本来就是一次性的，关掉就没了，用不着留着
        private let master: NSData = { var g = SystemRandomNumberGenerator(); return Data((0..<16).map { _ in UInt8.random(in: 0...255, using: &g) }) as NSData }()
        @objc(_webCryptoMasterKeyForWebView:) func masterKey(_ w: WKWebView) -> NSData? { master }
        @objc(_webCryptoMasterKeyForWebView:completionHandler:) func masterKey(_ w: WKWebView, done: @escaping (NSData?) -> Void) { done(master) }
        func cookiesDidChange(in s: WKHTTPCookieStore) { check(s) }
        func webView(_ w: WKWebView, didFinish n: WKNavigation!) { parent.host = w.url?.host ?? ""; check(w.configuration.websiteDataStore.httpCookieStore) }
        private func check(_ s: WKHTTPCookieStore) {
            s.getAllCookies { [self] all in
                guard !finished, let c = all.first(where: { $0.name == ChatAPI.cookieName && !$0.value.isEmpty && $0.domain == parent.base.url.host }) else { return }
                finished = true; parent.done(c.value)
            }
        }
    }
}
