import SwiftUI
import ChatCore

/// 资料页几栏要列的东西。消息变了才重新找一遍，滚动、换主色、点选的时候不找；只找停着的那一栏
@MainActor @Observable final class InfoShelf {
    private(set) var media: [Contacts.Media] = []
    private(set) var months: [Contacts.Month] = []
    private(set) var files: [Contacts.FileItem] = []
    private(set) var links: [Contacts.Link] = []
    private(set) var voices: [Contacts.Voice] = []
    private(set) var hasVoice = false
    func fill(_ tab: String, _ ms: [ChatMessage], hidden: Set<Int>) {
        let v = Contacts.hasVoice(ms, hidden: hidden); if v != hasVoice { hasVoice = v }
        switch tab {
        case "media": let l = Contacts.media(ms, hidden: hidden); if l != media { media = l; months = Contacts.months(l) }
        case "files": let l = Contacts.files(ms, hidden: hidden); if l != files { files = l }
        case "links": let l = Contacts.links(ms, hidden: hidden); if l != links { links = l }
        case "voice": let l = Contacts.voices(ms, hidden: hidden); if l != voices { voices = l }
        default: break
        }
    }
    /// 顶栏上那句：停着的这一栏现在有多少。只数得到手里的，写明「已加载」；成员数是服务器给的，不用写
    func counted(_ tab: String, members: Int) -> String {
        switch tab {
        case "members": members > 0 ? Contacts.memberCount(members) : ""
        case "media": "\(media.count) 张图片和视频（已加载）"
        case "files": "\(files.count) 个文件（已加载）"
        case "voice": "\(voices.count) 条语音（已加载）"
        default: "\(links.count) 个链接（已加载）"
        }
    }
}

/// 往下滚到离底一屏时自动再往前取。取一次可能一张图都没有，所以接着取，但一口气最多取 most 页：
/// 群里一直没人发图时不能把整个群翻个底朝天，到了就停下，等用户再滚或者点「再往前取一些」
@MainActor @Observable final class InfoFeed {
    static let most = 5
    /// 一口气取着
    private(set) var busy = false
    /// 停在这一栏以后，往前找过一口气了
    private(set) var tried = false
    /// 离底不到一屏
    @ObservationIgnored private(set) var near = false
    /// 停稳了、停着的是要翻消息的那几栏，才许取
    @ObservationIgnored private(set) var on = false
    /// 这一口气取了几页（测试看）
    @ObservationIgnored private(set) var pages = 0
    /// 取一页。回 false = 没有更早的了，或者没取到：都停下
    @ObservationIgnored var older: () async -> Bool = { false }

    nonisolated static func near(bottom: CGFloat, height: CGFloat) -> Bool { bottom < height * 2 }
    func set(near n: Bool) { guard near != n else { return }; near = n; if n { pull() } }
    func set(on o: Bool) { on = o; if !o, tried { tried = false }; if o, near { pull() } }
    /// 开始一口气
    func pull() {
        guard on, !busy else { return }
        busy = true; pages = 0
        // 不挂在页面的任务上：页面收了会把取到一半的请求掐断，聊天里正等着的也是它
        Task {
            repeat {
                guard await older() else { break }
                pages += 1
                // 等新来的排好，才知道离底还有多远
                try? await Task.sleep(for: .milliseconds(80))
            } while near && on && pages < Self.most
            busy = false; tried = true
        }
    }
    /// 往前取一页消息。序号没变就是没取到
    static func page(_ chat: String, _ store: ChatStore) async -> Bool {
        guard let c = store.conversations[chat], c.loaded, c.hasOlder else { return false }
        let first = c.messages.first?.seq
        // 聊天那边正好也在往前取：等它取完，取到的就算这一页。不等的话这一口气就断在这里，不再滚动就不会接着取
        if c.loadingOlder { for _ in 0..<200 where store.conversations[chat]?.loadingOlder == true { try? await Task.sleep(for: .milliseconds(50)) } }
        else { await store.loadOlder(chat) }
        return store.conversations[chat]?.messages.first?.seq != first && store.conversations[chat]?.hasOlder == true
    }
}
