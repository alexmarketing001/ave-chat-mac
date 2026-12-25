import AppKit
import SwiftUI
import Testing
@testable import ChatCore
@testable import AveChatUI

@MainActor @Suite struct 窗口外壳 {
    private func group(_ id: String, unread: Int = 0) -> ChatGroup {
        ChatGroup(try! JSONValue(data: JSONSerialization.data(withJSONObject: ["group_id": id, "name": id, "member_count": 3, "unread": unread])), me: "me")
    }

    @Test func 在不在看分三档() {
        // 应用在最前、主窗口也看得见，才算在看
        #expect(RootView.pace(shown: true, active: true) == .active)
        // 窗口看得见但应用不在最前：慢一点取，不标已读
        #expect(RootView.pace(shown: true, active: false) == .visible)
        // 窗口收起 / 最小化 / 全被挡住：应用还在最前也不算在看（以前这种情况会一直把新消息标成已读）
        #expect(RootView.pace(shown: false, active: true) == .hidden)
        #expect(RootView.pace(shown: false, active: false) == .hidden)
    }

    @Test func 窄窗口时群资料盖在聊天区上() {
        // 窗口最小 920：内容区 = 920 − 72 − 316 − 1 = 531，放不下并排
        #expect(!AppShell.inspectorBeside(920 - AppShell.railWidth - AppShell.listWidth - 1))
        // 默认 1180：内容区 791，照旧并排
        #expect(AppShell.inspectorBeside(1180 - AppShell.railWidth - AppShell.listWidth - 1))
        // 分界：群资料 330 + 分隔线 1 + 聊天区至少 420
        #expect(AppShell.inspectorBeside(751)); #expect(!AppShell.inspectorBeside(750.5))
    }

    @Test func 未读会话数把手动标的也算上() {
        let gs = [group("a"), group("b"), group("c")]
        let unread = ["a": 3]
        func n(_ marks: Set<String>) -> Int { AppShell.unreadChats(gs, marks: marks) { unread[$0.id] ?? 0 } }
        #expect(n([]) == 1)
        // 手动「标为未读」的会话本身没有未读数，也要算一个
        #expect(n(["b"]) == 2)
        // 本来就有未读的会话再标一次，不重复算
        #expect(n(["a", "b"]) == 2)
        // 已经不在列表里的会话留下的标记不算
        #expect(n(["不在列表里"]) == 1)
    }

    @Test func 实底色压白字够清楚() {
        // 白字在实底上的对比度：浅色、深色外观都要到 4.4 以上（靛蓝保持原来的颜色）
        func contrast(_ c: Color, _ dark: Bool) -> Double {
            var out = 0.0
            (NSAppearance(named: dark ? .darkAqua : .aqua) ?? NSAppearance.currentDrawing()).performAsCurrentDrawingAppearance {
                guard let n = NSColor(c).usingColorSpace(.sRGB) else { return }
                func lin(_ v: CGFloat) -> Double { let x = Double(v); return x <= 0.03928 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
                out = 1.05 / (0.2126 * lin(n.redComponent) + 0.7152 * lin(n.greenComponent) + 0.0722 * lin(n.blueComponent) + 0.05)
            }
            return out
        }
        let before = Theme.accentName
        defer { Theme.accentName = before }
        for name in Theme.accentNames where name != "indigo" {
            Theme.accentName = name
            for dark in [false, true] { #expect(contrast(Theme.accentSolid, dark) >= 4.4, "\(name) \(dark ? "深色" : "浅色")") }
        }
        Theme.accentName = "indigo"
        #expect(NSColor(Theme.accentSolid).usingColorSpace(.sRGB) == NSColor(Theme.accent).usingColorSpace(.sRGB))
    }
}
