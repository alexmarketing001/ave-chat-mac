import SwiftUI
import ChatCore

/// 分组上的右键菜单：左边分组栏和列表上面那排标签共用。
/// 系统菜单里拿不到环境里的 app，所以由外面传进来。
/// 要包成 View：写成函数的话，每画一次分组栏都要给每个分组把会话排一遍（算「有没有未读」），包起来才等到点开时算
struct FolderMenuItems: View {
    let id: String, app: AppModel
    var body: some View { FolderMenu.items(id, app) }
}
@MainActor enum FolderMenu {
    /// 算过几次（测试看平时有没有白算）
    private(set) static var built = 0
    @ViewBuilder static func items(_ id: String, _ app: AppModel) -> some View {
        let _ = built += 1
        let f = app.local.data.folders.first { $0.id == id }, x = app.chatListInput
        let chats = ChatListLogic.arrange(app.store.groups, folder: id, x)
        let read = chats.contains { x.isUnread($0.id) || x.mentions.contains($0.id) }
        if let f {
            Button { app.ui.openFolders(id) } label: { Label("编辑分组", systemImage: "pencil") }
            // 「未读」是按规则算的，没有名单可加
            if f.kind == .chats { Button { addChats(id, app) } label: { Label("添加会话", systemImage: "plus.bubble") } }
            if read { Button { readAll(id, app) } label: { Label("全部已读", systemImage: "checkmark.message") } }
            if f.kind == .chats, !chats.isEmpty {
                let quiet = chats.allSatisfy { app.local.isMuted($0.id) }
                Button { muteAll(id, !quiet, app) } label: { Label(quiet ? "全部取消免打扰" : "全部免打扰", systemImage: quiet ? "speaker.wave.2" : "speaker.slash") }
            }
            Divider()
            Button(role: .destructive) { FolderActions.askRemove(f, app) } label: { Label("删除", systemImage: "trash") }
        } else {
            if read { Button { readAll(id, app) } label: { Label("全部已读", systemImage: "checkmark.message") } }
            Button { app.ui.openFolders() } label: { Label("编辑分组列表", systemImage: "slider.horizontal.3") }
        }
    }
    /// 直接停在编辑页的「包含的会话」上，光标在搜索框里
    static func addChats(_ id: String, _ app: AppModel) { ChatListState.shared.addTo = id; app.ui.openFolders(id) }
    static func readAll(_ id: String, _ app: AppModel) {
        let l = ChatListLogic.arrange(app.store.groups, folder: id, app.chatListInput).map(\.id), store = app.store
        app.local.data.unreadMarks.subtract(l)
        Task {
            for c in l { store.clearMentions(c); if let g = store.group(c), store.unread(g) > 0 || store.owes(g) { await store.markRead(c) } }
            app.toast(store.canMarkRead ? "「\(ChatListLogic.folderName(id, app.local.data))」里的会话都标为已读了" : "已在这台电脑上标为已读（没开「同步已读」，App 里的未读数不变）")
        }
    }
    static func muteAll(_ id: String, _ on: Bool, _ app: AppModel) {
        let l = ChatListLogic.arrange(app.store.groups, folder: id, app.chatListInput).map(\.id)
        var d = app.local.data
        // 原来定了时的也改成一直：「全部」说的是都一样
        for c in l { d.muteUntil[c] = nil; if on { d.mutedChats.insert(c) } else { d.mutedChats.remove(c) } }
        app.local.data = d
        app.localOnly(on ? "\(l.count) 个会话免打扰" : "\(l.count) 个会话取消免打扰")
    }
}

/// 定时免打扰的几档和写法
enum MuteFor: String, CaseIterable, Identifiable {
    case hour, eight, days, always
    var id: String { rawValue }
    var name: String { switch self { case .hour: "1 小时"; case .eight: "8 小时"; case .days: "3 天"; case .always: "永久" } }
    /// 到什么时候；永久是 nil
    func end(from now: Date) -> Date? { switch self { case .hour: now.addingTimeInterval(3600); case .eight: now.addingTimeInterval(8 * 3600); case .days: now.addingTimeInterval(3 * 86400); case .always: nil } }
    /// 「免打扰到 18:30」，按这台电脑的时区；不是今天的带上日子
    static func label(_ end: Date?, now: Date = Date(), calendar c: Calendar = .current) -> String {
        guard let end else { return "免打扰" }
        let p = c.dateComponents([.year, .month, .day, .hour, .minute], from: end), clock = String(format: "%02d:%02d", p.hour ?? 0, p.minute ?? 0)
        let days = c.dateComponents([.day], from: c.startOfDay(for: now), to: c.startOfDay(for: end)).day ?? 0
        return "免打扰到 " + (days <= 0 ? clock : days == 1 ? "明天 \(clock)" : "\(p.month ?? 0)月\(p.day ?? 0)日 \(clock)")
    }
}
