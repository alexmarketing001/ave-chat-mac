import SwiftUI
import AppKit
import AveChatUI

struct AveChatApp: App {
    /// 关了窗口不退出、点程序坞图标把窗口叫回来（见 SettingsLifecycle.swift）
    @NSApplicationDelegateAdaptor(AveAppDelegate.self) private var delegate
    @State private var app = AppModel()
    var body: some Scene {
        Window("Ave 群聊", id: "main") { RootView(app: app).modifier(AppHooks(app: app, window: "main")) }
            // 没有标题栏，内容顶到最上面；最小 460×560（RootView 里定的，窄于 720 变成单栏），默认 1180×780
            .windowStyle(.hiddenTitleBar)
            .windowResizability(.contentMinSize)
            .defaultSize(width: 1180, height: 780)
            .defaultPosition(.center)
            .commands { ChatCommands(app: app) }
    }
}
// 文字不要系统的「字体平滑」：它会把每一笔描粗一圈，高清屏上看着又粗又糊（Telegram 也是关掉的）。要赶在画第一个字之前设
UserDefaults.standard.set(0, forKey: "AppleFontSmoothing")
// 截图检查一律待在后台（平时什么都不做）
MainActor.assumeIsolated { Backstage.enter() }
// 演示数据里发图不真的上传：装成传一两秒，进度环、取消才看得到。截图检查默认不装，要看时用 AVE_CHAT_UPLOAD=秒数
DemoUpload.pace()
AveChatApp.main()
