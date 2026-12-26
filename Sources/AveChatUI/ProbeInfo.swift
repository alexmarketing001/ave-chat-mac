import SwiftUI
import AppKit
import ChatCore

/// 资料页、群资料、图片和播放的截图检查命令。要加就写在下面的 switch 里，并在这里写一行怎么用。
/// wallpick:3 在图片墙上多选，先选上最新的 3 张；infotab:media 资料页切到哪一栏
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
        default: return false
        }
    }
}
