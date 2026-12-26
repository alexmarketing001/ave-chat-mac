import SwiftUI
import ChatCore

/// 资料页下半截：共同的群，和 TA 在这些群里发过的图片、文件、链接、语音（从哪个群来的写在旁边）。
/// 只从这台电脑已经取到的消息里找，写明「已加载」；一条都没有的栏不出现
@MainActor @Observable final class PersonShelf {
    /// 一样东西和它在哪个群
    struct Kept<T: Equatable & Identifiable>: Identifiable, Equatable where T.ID == String { var chat: String, item: T; var id: String { chat + "|" + item.id } }
    struct Finds: Equatable {
        var media: [Kept<Contacts.Media>] = [], files: [Kept<Contacts.FileItem>] = [], links: [Kept<Contacts.Link>] = [], voices: [Kept<Contacts.Voice>] = []
        /// 查过的、TA 说过的一共几条
        var said = 0
        var tabs: [(id: String, name: String)] {
            [("groups", "共同的群", true), ("media", "图片和视频", !media.isEmpty), ("files", "文件", !files.isEmpty), ("links", "链接", !links.isEmpty), ("voice", "语音", !voices.isEmpty)].filter(\.2).map { ($0.0, $0.1) }
        }
    }
    private(set) var finds = Finds()
    /// 一样样各按时间新的在前。groups：现在还在的会话（退了的群不算）
    nonisolated static func find(_ uid: String, _ all: [String: Conversation], groups: Set<String>, hidden: [String: Set<Int>]) -> Finds {
        var f = Finds()
        for (chat, c) in all where groups.contains(chat) {
            let ms = c.messages.filter { $0.senderID == uid && !$0.recalled }, h = hidden[chat] ?? []
            guard !ms.isEmpty else { continue }
            f.said += ms.count
            f.media += Contacts.media(ms, hidden: h).map { Kept(chat: chat, item: $0) }; f.files += Contacts.files(ms, hidden: h).map { Kept(chat: chat, item: $0) }
            f.links += Contacts.links(ms, hidden: h).map { Kept(chat: chat, item: $0) }; f.voices += Contacts.voices(ms, hidden: h).map { Kept(chat: chat, item: $0) }
        }
        // 同一秒的按会话、序号排：字典的顺序每次不一样，不排死会乱跳
        f.media.sort { ($0.item.at, $0.chat, $0.item.seq) > ($1.item.at, $1.chat, $1.item.seq) }; f.files.sort { ($0.item.at, $0.chat, $0.item.seq) > ($1.item.at, $1.chat, $1.item.seq) }
        f.links.sort { ($0.item.at, $0.chat, $0.item.seq) > ($1.item.at, $1.chat, $1.item.seq) }; f.voices.sort { ($0.item.at, $0.chat, $0.item.seq) > ($1.item.at, $1.chat, $1.item.seq) }
        // 同一个网址在几个群都发过：只留最新的那次
        var seen = Set<URL>(); f.links = f.links.filter { seen.insert($0.item.url).inserted }
        return f
    }
    /// 在后台找，不挡滑进来的那一下
    func look(_ uid: String, _ app: AppModel) async {
        let all = app.store.conversations, groups = Set(app.store.groups.map(\.id)), hidden = app.local.data.hiddenMessages
        let f = await Task.detached(priority: .userInitiated) { Self.find(uid, all, groups: groups, hidden: hidden) }.value
        if !Task.isCancelled, f != finds { finds = f }
    }
}

struct PersonShared: View {
    @Environment(AppModel.self) private var app
    let uid: String, me: Bool
    let groups: [(group: ChatGroup, role: String)]
    let shelf: PersonShelf
    @Binding var tab: String
    var body: some View {
        let f = shelf.finds, tabs = f.tabs, now = tabs.contains { $0.id == tab } ? tab : "groups"
        VStack(spacing: 0) {
            InfoTabs(options: tabs.map { $0.id == "groups" && me ? ("groups", "我在的群") : $0 }, now: now) { tab = $0 }.padding(.top, 24).padding(.bottom, 14)
            switch now {
            case "media": media(f.media)
            case "files": note("文件", f.files.count, f.said); LazyVStack(spacing: 0) { ForEach(f.files) { k in InfoFileRow(item: k.item, chat: k.chat, place: true, last: k.id == f.files.last?.id) } }
            case "links": note("链接", f.links.count, f.said); LazyVStack(spacing: 0) { ForEach(f.links) { k in InfoLinkRow(item: k.item, chat: k.chat, place: true, last: k.id == f.links.last?.id) } }
            case "voice": note("语音", f.voices.count, f.said); LazyVStack(spacing: 0) { ForEach(f.voices) { k in InfoVoiceRow(item: k.item, chat: k.chat, place: true, last: k.id == f.voices.last?.id) } }
            default: shared
            }
        }
    }
    private func note(_ what: String, _ n: Int, _ said: Int) -> some View {
        Text(verbatim: "只包含已加载的消息：\(me ? "你" : "TA") 说过的 \(said) 条里找到 \(n) 个\(what)").font(.system(size: 12.5)).foregroundStyle(Theme.muted).lineLimit(1).padding(.horizontal, 16).frame(maxWidth: .infinity, alignment: .leading).frame(height: 42).overlay(alignment: .bottom) { CardLine(inset: 16) }.slice(first: true)
    }
    /// 一墙图片。各张来自不同的群，鼠标停上去写着是哪个
    private func media(_ l: [PersonShelf.Kept<Contacts.Media>]) -> some View {
        VStack(spacing: 0) {
            note("图片和视频", l.count, shelf.finds.said)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: InfoGrid.least), spacing: InfoGrid.gap)], spacing: InfoGrid.gap) {
                ForEach(l) { k in InfoMediaCell(item: k.item, chat: k.chat, from: app.store.group(k.chat)?.name) }
            }.slice(last: true)
        }
    }
    private var shared: some View {
        VStack(spacing: 0) {
            if groups.isEmpty { Text("还没有见到和 TA 共同的群").font(.system(size: 13.5)).foregroundStyle(Theme.muted).frame(maxWidth: .infinity).frame(height: 52) }
            ForEach(Array(groups.enumerated()), id: \.element.group.id) { i, it in
                if i > 0 { CardLine(inset: 62) }
                CardRow(height: 54, action: { app.open(it.group.id) }) {
                    Avatar(name: it.group.name, key: it.group.id, path: app.store.mediaPath(it.group.avatarURL), size: 36)
                    Text(it.group.name).font(.system(size: 14)).foregroundStyle(Theme.text).lineLimit(1)
                    Spacer(minLength: 8)
                    if let t = Tag.role(it.role) { t }
                }
            }
        }.background(Theme.card).clipShape(.rect(cornerRadius: 18))
    }
}
