import SwiftUI
import AppKit
import AveChatUI

struct AveChatApp: App {
    /// 关了窗口不退出、点程序坞图标把窗口叫回来（见 SettingsLifecycle.swift）
    @NSApplicationDelegateAdaptor(AveAppDelegate.self) private var delegate
    @State private var app = AppModel()
    var body: some Scene {
        Window("Ave 群聊", id: "main") { RootView(app: app).modifier(AppHooks(app: app, window: "main")) }
            // 没有标题栏，内容顶到最上面；最小 920×560（RootView 里定的），默认 1180×780
            .windowStyle(.hiddenTitleBar)
            .windowResizability(.contentMinSize)
            .defaultSize(width: 1180, height: 780)
            .defaultPosition(.center)
            .commands { ChatCommands(app: app) }
    }
}
AveChatApp.main()
