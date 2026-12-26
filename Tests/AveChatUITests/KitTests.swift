import AppKit
import SwiftUI
import Testing
@testable import ChatCore
@testable import AveChatUI

// 各页共用的那几样：动画的几档、按钮按下的样子、右键整行转交、拖进来的图片。数据全是编的

private func message(_ seq: Int) -> ChatMessage {
    let o: [String: Any] = ["msg_seq": seq, "sender_user_id": "demo-2001", "sender_nickname": "示例用户 甲", "sent_at": 1_000_000, "recalled": false,
                            "body": [["MsgType": "TIMTextElem", "MsgContent": ["Text": "你好"]]]]
    return ChatMessage(try! JSONValue(data: JSONSerialization.data(withJSONObject: o)))
}

@MainActor @Suite struct 公共件 {
    @Test func 四档动画各是多久() {
        let was = Motion.forced; defer { Motion.forced = was }
        Motion.forced = false
        #expect(Motion.row == .easeOut(duration: 0.2))
        #expect(Motion.jump == .spring(duration: 0.35, bounce: 0))
        #expect(Motion.small == .spring(duration: 0.3, bounce: 0))
        #expect(Motion.press == .spring(duration: 0.267, bounce: 0))
        #expect(Motion.shift(12) == 12 && Motion.scale(0.97) == 0.97)
    }
    @Test func 减弱动态效果时只剩淡入淡出() {
        let was = Motion.forced; defer { Motion.forced = was }
        Motion.forced = true
        for a in [Motion.row, Motion.jump, Motion.small, Motion.press] { #expect(a == .easeOut(duration: 0.12)) }
        #expect(Motion.shift(12) == 0 && Motion.scale(0.97) == 1, "不挪、不缩")
    }

    @Test func 右键只在普通消息上弹菜单() {
        let app = AppModel(), at = CGPoint(x: 300, y: 200), m = message(7)
        let others: [Row] = [.day(key: 1, label: "今天"), .unread, .tip(seq: 3, text: "撤回了一条消息", time: ""), .folded(seq: 4, messages: [m], time: "")]
        for r in others { MenuActions.open(r, at, "g1", app); #expect(app.ui.menu == nil, "\(r.id)") }
        MenuActions.open(.message(m, mine: true, joined: false, time: "", atMe: false), at, "g1", app)
        #expect(app.ui.menu == MenuTarget(chat: "g1", message: m, mine: true, point: at))
        // 没发成的、正在发的也能右键（重发、复制、删除）
        MenuActions.open(.outgoing(Outgoing(id: "a", text: "在发", quote: nil, state: .sending, at: Date(), after: 0), joined: false, time: ""), at, "g1", app)
        #expect(app.ui.menu?.row == "oa")
    }

    @Test func 拖进来的只留图片() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ave-drop-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: dir) }
        let pic = dir.appendingPathComponent("示例.png"), note = dir.appendingPathComponent("说明.txt")
        try ProbeArt.png(seed: 1).write(to: pic); try Data("不是图片".utf8).write(to: note)
        // 从访达拖来的带着文件地址；从网页拖来的只有图片内容
        let url = NSItemProvider(object: pic as NSURL), text = NSItemProvider(object: note as NSURL)
        let raw = NSItemProvider(item: ProbeArt.png(seed: 2) as NSData, typeIdentifier: "public.png")
        let got = await ConversationLayout.images(from: [url, text, raw])
        #expect(got.map(\.name) == ["示例.png", "拖进来的图片"], "顺序照拖进来的，不是图片的不要")
        #expect(await ConversationLayout.images(from: []).isEmpty)
    }
    @Test func 演示数据不往本机写草稿() { #expect(AppModel().store.draftBox == nil) }
}
