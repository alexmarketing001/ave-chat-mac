import AppKit
import SwiftUI
import Testing
import ChatCore
@testable import AveChatUI

@MainActor @Suite(.serialized) struct 待发图和拖放 {
    private func pics(_ n: Int) -> [PendingImage] { (0..<n).map { PendingImage.make(ProbeArt.png(seed: $0, width: 60, height: 40), name: "\($0)")! } }
    @Test func 拖着换位_别的各让一格() {
        let l = pics(4)
        var m = PendingMove(id: l[0].id, from: 0, count: 4)
        #expect(m.to == 0 && m.apply(l) == l)
        m.dx = 30; #expect(m.to == 0 && (0..<4).map(m.shift) == [30, 0, 0, 0], "没过半格不让")
        m.dx = 150; #expect(m.to == 2 && (0..<4).map(m.shift) == [150, -72, -72, 0]); #expect(m.apply(l).map(\.name) == ["1", "2", "0", "3"])
        m.dx = 9000; #expect(m.to == 3); m.dx = -9000; #expect(m.to == 0)
        m = PendingMove(id: l[3].id, from: 3, count: 4, dx: -80); #expect((0..<4).map(m.shift) == [0, 0, 72, -80] && m.apply(l).map(\.name) == ["0", "1", "3", "2"])
        // 拖着的时候这张被拿掉了、又加了新的
        #expect(m.apply(Array(l.prefix(2))).map(\.name) == ["0", "1"]); #expect(m.apply(l + pics(1)).count == 5)
    }
    @Test func 拖的是什么_在哪一块() {
        #expect(DropSight.kind(canWrite: true, image: true) == .images && DropSight.kind(canWrite: true, image: false) == .other && DropSight.kind(canWrite: false, image: true) == .readOnly)
        #expect(DropSight.zone(y: 10, height: 600) == .pending && DropSight.zone(y: 300, height: 600) == .pending && DropSight.zone(y: 310, height: 600) == .send)
        // 提示只盖到 height 为止，再往下是输入区：待发条、引用条、附件键、多选条上松手都只进待发区
        #expect(DropSight.zone(y: 599, height: 600) == .send && DropSight.zone(y: 601, height: 600) == .pending && DropSight.zone(y: 675, height: 621) == .pending)
        #expect(ConversationDropLayer.edge == 8 && ConversationDropLayer.gap == 8 && ConversationDropLayer.radius == 18 && ConversationDropLayer.border == 2)
    }
    @Test func 直接发送_图按顺序发出去_草稿和待发的不动() async {
        let app = await ComposerStand.ready(), id = app.store.selected!, d = ComposerMemory.draft(id, store: app.store)
        app.store.afterSend = []
        let waiting = pics(1); d.images = waiting; app.store.drafts[id] = "写了一半"
        let two = pics(2); await ImageSend.run(two, to: id, app)
        let sent = app.store.conversations[id]!.outgoing.compactMap(\.image)
        #expect(sent == two.map(\.data) || app.store.conversations[id]!.messages.suffix(2).allSatisfy { $0.pieces.contains(where: \.isMedia) })
        #expect(d.images == waiting && app.store.drafts[id] == "写了一半")
    }
    @Test func 压不下去的说一声() async {
        let app = await ComposerStand.ready(), id = app.store.selected!
        app.ui.toast = nil
        await ImageSend.run([PendingImage(data: Data("不是图片".utf8), name: "坏的", thumb: NSImage())], to: id, app)
        #expect(app.store.conversations[id]!.outgoing.isEmpty && app.ui.toast?.contains("有 1 张图片压不到") == true)
    }
    @Test func 面板长出来的参数_减弱动态效果时只淡入() {
        #expect(PanelGrow.from == 0.3)
        let keep = Motion.forced; defer { Motion.forced = keep }
        Motion.forced = false; #expect(PanelGrow.come == .spring(duration: 0.4, bounce: 0) && Motion.scale(PanelGrow.from) == 0.3)
        Motion.forced = true; #expect(PanelGrow.come == .easeOut(duration: Motion.Time.fade) && Motion.scale(PanelGrow.from) == 1)
        #expect(PanelGrow.go == .easeOut(duration: 0.15))
    }
}
