import SwiftUI
import AppKit
import ChatCore

/// 资料页、群资料、图片和播放的截图检查命令。要加就写在下面的 switch 里，并在这里写一行怎么用。
/// wallpick:3 在图片墙上多选，先选上最新的 3 张；infotab:media 资料页切到哪一栏
/// facedrop:on / off / 8 资料页的大头像展开、收回、往下拉着 8 点不松手（要大图：演示数据里「运营小组」的群头像和林小满的头像是大的）
/// setfind:词 / setfind:词,1 在设置里搜，后面给数字就点开第几条结果；wallphoto:宽x高 拿一张现画的图当聊天背景；seen: 打印搜索落点闪过几次
extension Probe {
    /// 回 true：这条命令归这里管，已经做了
    static func info(_ cmd: String, _ arg: String, _ app: AppModel) async -> Bool {
        switch cmd {
        case "wallpick":
            guard let id = app.store.selected else { return true }
            app.ui.openInfo(id, "media"); app.ui.mediaPicking = true
            app.ui.mediaPicked = Set(Contacts.media(app.store.conversations[id]?.messages ?? [], hidden: app.local.data.hiddenMessages[id] ?? []).prefix(Int(arg) ?? 0).map(\.id))
            return true
        case "infotab": if let id = app.store.selected { app.ui.openInfo(id, arg) }; return true
        case "facedrop":
            guard let d = FaceDrop.latest else { print("PROBE 没有开着的资料页"); return true }
            if let n = Double(arg) { let was = d.dragging; d.dragging = { true }; d.moved(-n); d.dragging = was } else { d.set(arg != "off") }
            print("PROBE 头像 展开=\(d.open) 图够大=\(d.ready) 页面=\(d.room)"); fflush(stdout)
            return true
        case "setfind":
            let p = arg.split(separator: ",").map(String.init)
            func find(_ v: NSView) -> ChatListSearchField.Field? { (v as? ChatListSearchField.Field).flatMap { $0.placeholderAttributedString?.string == "搜索设置" ? $0 : nil } ?? v.subviews.lazy.compactMap(find).first }
            guard let f = window?.contentView.flatMap(find) else { print("PROBE 设置的搜索框不在屏幕上"); return true }
            f.stringValue = p.first ?? ""; (f.delegate as? ChatListSearchField.Coordinator)?.accept(f.stringValue, composing: false)
            try? await Task.sleep(for: .seconds(0.4))
            if p.count > 1, let n = Int(p[1]) {
                let hits = SettingsIndex.find(p[0], SettingsIndex.all(sendWithEnter: app.settings.sendWithEnter))
                if hits.indices.contains(n - 1) { SettingsSpot.open(hits[n - 1], app) } else { print("PROBE 没有第 \(n) 条，一共 \(hits.count) 条") }
            }
            return true
        case "wallphoto":
            let n = arg.split(separator: "x").compactMap { Int($0) }
            // 演示数据的图是按地址现画的：借一个头像的地址，换掉最后一段
            guard app.demo, let base = app.store.groups.first(where: { !$0.avatarURL.isEmpty })?.avatarURL.split(separator: "/", omittingEmptySubsequences: false).dropLast().joined(separator: "/"),
                  let path = app.store.mediaPath("\(base)/photo-wall_\(n.first ?? 1600)x\(n.count > 1 ? n[1] : 1000).png"), let d = try? await app.store.api.media(path: path) else { print("PROBE 没有取到图"); return true }
            await WallpaperPhoto.use(d, app); return true
        case "seen": print("PROBE 落点闪过第 \(SettingsSpot.shared.played) 次，目标=\(SettingsSpot.shared.target?.title ?? "无")"); fflush(stdout); return true
        default: return false
        }
    }
}
