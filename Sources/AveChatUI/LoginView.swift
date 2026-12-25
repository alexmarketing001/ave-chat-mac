import SwiftUI
import WebKit
import ChatCore

/// 登录页：居中一张卡片。窗口没有标题栏，卡片在正中间，左上角的红黄绿不会被挡
struct LoginView: View {
    @Environment(AppModel.self) private var app
    private var store: ChatStore { app.store }
    let reason: String?
    @State private var web = false
    /// 从演示数据点「用 Lark 登录」：先换到正式站，登录页重新出来时接着把登录网页打开
    @MainActor static var openWebNext = false
    var body: some View {
        ZStack {
            WallpaperSample(kind: "pattern").overlay(Theme.canvas.opacity(0.45)).ignoresSafeArea()
            VStack(spacing: 0) {
                LogoTile(size: 76)
                Text("Ave 群聊").font(.system(size: 24, weight: .semibold)).foregroundStyle(Theme.text).padding(.top, 16)
                Text("用自己的 App 账号，在 Mac 上看所在的群、在群里回复").font(.system(size: 13.5)).foregroundStyle(Theme.muted).multilineTextAlignment(.center).padding(.top, 7)
                if let reason {
                    HStack(spacing: 7) { Image(systemName: "exclamationmark.circle.fill").font(.system(size: 13)); Text(reason).font(.system(size: 12.5)) }
                        .foregroundStyle(Theme.warn).padding(.horizontal, 12).padding(.vertical, 8).frame(maxWidth: .infinity).background(Theme.warnSoft, in: .rect(cornerRadius: 10)).padding(.top, 18)
                }
                Button(action: login) { Text("用 Lark 登录").font(.system(size: 14.5, weight: .semibold)).foregroundStyle(.white).frame(maxWidth: .infinity).frame(height: 42).background(Theme.accentSolid, in: .rect(cornerRadius: 12)).contentShape(.rect) }
                    .buttonStyle(.plain).keyboardShortcut(.defaultAction).padding(.top, reason == nil ? 26 : 16)
                Button(action: tryDemo) { Text("不登录，先用演示数据体验").font(.system(size: 13.5, weight: .medium)).foregroundStyle(Theme.accentInk).frame(maxWidth: .infinity).frame(height: 40).background(Theme.accentSoft, in: .rect(cornerRadius: 12)).contentShape(.rect) }
                    .buttonStyle(.plain).padding(.top, 10)
                Rectangle().fill(Theme.line).frame(height: 1).padding(.top, 22)
                HStack(alignment: .top, spacing: 7) {
                    Circle().fill(app.demo ? Theme.warn : Theme.good).frame(width: 6, height: 6).padding(.top, 5)
                    Text(where_).font(.system(size: 12)).foregroundStyle(Theme.muted).lineSpacing(2.5).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                }.padding(.top, 14)
            }
            .padding(.horizontal, 34).padding(.top, 36).padding(.bottom, 24).frame(width: 404)
            .background(Theme.card, in: .rect(cornerRadius: 22)).overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(Theme.line, lineWidth: 0.5))
            .shadow(color: .black.opacity(0.10), radius: 30, y: 12)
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
        return "登录的是正式站 \(base.url.host ?? "")，和网页版同一个账号。账号密码只进 Lark 的页面；登录后默认只读，要发消息得自己到设置里打开。"
    }
    private func login() {
        // 演示数据没有真的登录：先确认换到正式站（截图检查时不换）
        if app.demo {
            guard !app.probing else { app.toast("截图检查时只用演示数据，不连正式站"); return }
            Confirm.ask("连正式站登录？", "会退出演示数据，改连正式站 mkt.ave.ai，再用 Lark 登录。登录后默认只读。", ok: "连正式站") { Self.openWebNext = true; app.switchMode(demo: false) }
        } else { web = true }
    }
    private func tryDemo() {
        // 已经在演示数据里（退出过登录）：直接进去，演示数据不验登录
        if app.demo { Task { await store.signedIn(token: "demo") } } else { app.switchMode(demo: true) }
    }
}

private struct LoginSheet: View {
    let base: ServerBase, start: URL, close: () -> Void, done: (String) -> Void
    @State private var host = ""
    var body: some View {
        VStack(spacing: 0) {
            HStack { Text(host).font(.system(size: 12)).foregroundStyle(Theme.muted).textSelection(.enabled); Spacer(); Button("取消", action: close).keyboardShortcut(.cancelAction) }.padding(10)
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
