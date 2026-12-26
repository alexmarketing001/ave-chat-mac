import SwiftUI
import ChatCore

/// 列表里搜索时上面那排标签：会话，和各个会话里已经取到的图片、视频、链接、语音、文件。
/// 接口没有搜索：后面这几类都是从这台电脑手里的消息里找的，界面上写明
enum SearchKind: String, CaseIterable, Identifiable {
    case chats, photo, video, link, voice, file
    var id: String { rawValue }
    var name: String { switch self { case .chats: "会话"; case .photo: "图片"; case .video: "视频"; case .link: "链接"; case .voice: "语音"; case .file: "文件" } }
    var icon: String { switch self { case .chats: "bubble.left.and.bubble.right"; case .photo: "photo.on.rectangle"; case .video: "video"; case .link: "link"; case .voice: "waveform"; case .file: "doc" } }
}

/// 某一类找到了什么。新的在前
@MainActor @Observable final class SearchShelf {
    typealias Kept = PersonShelf.Kept
    struct Finds: Equatable {
        var kind = SearchKind.chats, query = ""
        var media: [Kept<Contacts.Media>] = [], files: [Kept<Contacts.FileItem>] = [], links: [Kept<Contacts.Link>] = [], voices: [Kept<Contacts.Voice>] = []
        var count: Int { media.count + files.count + links.count + voices.count }
    }
    private(set) var finds: Finds?
    /// 一次最多画这么多：再早的到那个会话的资料页里看
    nonisolated static let most = 300

    /// names：会话 → 名字。who：账号 → 备注。搜的字对着会话名、谁发的、文件名、网址找，每个词都要对得上
    nonisolated static func find(_ kind: SearchKind, _ query: String, _ all: [String: Conversation], names: [String: String], who: [String: String] = [:], hidden: [String: Set<Int>] = [:]) -> Finds {
        var f = Finds(kind: kind, query: query)
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        func fits(_ texts: [String]) -> Bool { words.allSatisfy { w in texts.contains { $0.range(of: w, options: ChatSearch.loose) != nil } } }
        for (chat, c) in all {
            guard let name = names[chat] else { continue }
            let h = hidden[chat] ?? []
            // 谁发的：只有真的在搜的时候才要
            let nicks = words.isEmpty ? [:] : Dictionary(c.held.map { ($0.senderID, $0.name) }) { $1 }
            func keep<T>(_ l: [T], _ sender: (T) -> String, _ own: (T) -> [String] = { _ in [] }) -> [Kept<T>] where T: Equatable, T: Identifiable, T.ID == String {
                l.compactMap { x in let s = sender(x); return words.isEmpty || fits([name, nicks[s] ?? "", who[s] ?? ""] + own(x)) ? Kept(chat: chat, item: x) : nil }
            }
            switch kind {
            case .chats: break
            case .photo, .video: f.media += keep(Contacts.media(c.held, hidden: h).filter { $0.video == (kind == .video) }, \.sender)
            case .file: f.files += keep(Contacts.files(c.held, hidden: h), \.sender) { [$0.name] }
            case .link: f.links += keep(Contacts.links(c.held, hidden: h), \.sender) { [$0.url.absoluteString] }
            case .voice: f.voices += keep(Contacts.voices(c.held, hidden: h), \.sender)
            }
        }
        // 同一秒的按会话、序号排：字典的顺序每次不一样，不排死会乱跳
        f.media = Array(f.media.sorted { ($0.item.at, $0.chat, $0.item.seq) > ($1.item.at, $1.chat, $1.item.seq) }.prefix(most)); f.files = Array(f.files.sorted { ($0.item.at, $0.chat, $0.item.seq) > ($1.item.at, $1.chat, $1.item.seq) }.prefix(most))
        f.links = Array(f.links.sorted { ($0.item.at, $0.chat, $0.item.seq) > ($1.item.at, $1.chat, $1.item.seq) }.prefix(most)); f.voices = Array(f.voices.sorted { ($0.item.at, $0.chat, $0.item.seq) > ($1.item.at, $1.chat, $1.item.seq) }.prefix(most))
        return f
    }
    /// 在后台找。打字时停一下再找，不跟着每个字跑
    func look(_ kind: SearchKind, _ query: String, _ app: AppModel) async {
        guard kind != .chats else { finds = nil; return }
        if finds?.kind == kind, finds?.query != query { try? await Task.sleep(for: .milliseconds(180)); if Task.isCancelled { return } }
        let all = app.store.conversations, names = Dictionary(app.store.groups.map { ($0.id, $0.name) }) { a, _ in a }, hidden = app.local.data.hiddenMessages, who = app.local.data.remarks
        let f = await Task.detached(priority: .userInitiated) { Self.find(kind, query, all, names: names, who: who, hidden: hidden) }.value
        if !Task.isCancelled, f != finds { finds = f }
    }
}

/// 那排标签：高 30，字 13，选中的下面一道线滑过去
struct SearchKindTabs: View {
    @Namespace private var line
    var body: some View {
        let state = ChatListState.shared, now = state.kind
        HStack(spacing: 0) {
            ForEach(SearchKind.allCases) { k in
                let on = k == now
                Button { state.kind = k } label: {
                    Text(k.name).font(.system(size: 13, weight: .medium)).foregroundStyle(on ? Theme.accentInk : Theme.muted).lineLimit(1).fixedSize().frame(height: 30)
                        .overlay(alignment: .bottom) { if on { UnevenRoundedRectangle(topLeadingRadius: 2, topTrailingRadius: 2).fill(Theme.accent).frame(height: 2.5).padding(.horizontal, -3).matchedGeometryEffect(id: "line", in: line) } }
                        .frame(maxWidth: .infinity).contentShape(.rect)
                }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.horizontal, 8).overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1).offset(y: 0.5).zIndex(-1) }.padding(.bottom, 4)
        .animation(Motion.row, value: now)
    }
}

/// 一类内容的结果
struct SearchKindResults: View {
    @Environment(AppModel.self) private var app
    let kind: SearchKind, query: String
    @State private var shelf = SearchShelf()
    /// 手里的消息多了、少了就重找
    private struct Turn: Hashable { var kind: SearchKind, query: String, messages: Int, newest: Int, hidden: Int }
    var body: some View {
        let store = app.store, all = store.conversations
        let turn = Turn(kind: kind, query: query, messages: all.values.reduce(0) { $0 + $1.held.count }, newest: all.values.reduce(0) { $0 &+ ($1.held.last?.seq ?? 0) }, hidden: app.local.data.hiddenMessages.values.reduce(0) { $0 + $1.count })
        ZStack {
            if let f = shelf.finds, f.kind == kind {
                if f.count == 0 { EmptyNote(icon: kind.icon, title: f.query.isEmpty ? "还没有\(kind.name)" : "没有找到「\(f.query)」", detail: "只搜这台电脑已经取到的消息，\n更早的要先在群里往上翻").padding(.bottom, 60) } else {
                    ScrollView {
                        VStack(spacing: 0) {
                            Text(verbatim: "只搜已加载的消息 · \(f.count >= SearchShelf.most ? "最近 " : "")\(f.count) \(kind == .photo ? "张" : kind == .voice ? "条" : "个")").font(.system(size: 11.5)).foregroundStyle(Theme.faint).padding(.horizontal, 16).frame(maxWidth: .infinity, alignment: .leading).frame(height: 28)
                            list(f)
                        }.padding(.bottom, ChatListPane.tabBarRoom + 4)
                    }.scrollIndicators(.never).id(kind)
                }
            } else { ProgressView().controlSize(.small) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: turn) { await shelf.look(kind, query, app) }
    }
    @ViewBuilder private func list(_ f: SearchShelf.Finds) -> some View {
        switch kind {
        case .chats: EmptyView()
        case .photo, .video:
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 2)], spacing: 2) { ForEach(f.media) { k in InfoMediaCell(item: k.item, chat: k.chat, from: app.store.group(k.chat)?.name) } }.padding(.horizontal, 2)
        case .link: LazyVStack(spacing: 0) { ForEach(f.links) { k in InfoLinkRow(item: k.item, chat: k.chat, place: true, last: k.id == f.links.last?.id) } }
        case .voice: LazyVStack(spacing: 0) { ForEach(f.voices) { k in InfoVoiceRow(item: k.item, chat: k.chat, place: true, last: k.id == f.voices.last?.id) } }
        case .file: LazyVStack(spacing: 0) { ForEach(f.files) { k in InfoFileRow(item: k.item, chat: k.chat, place: true, last: k.id == f.files.last?.id) } }
        }
    }
}

/// 群内搜索只看一个人：在搜索条里挑人、写着是谁、点叉去掉
struct SearchFromChip: View {
    @Environment(AppModel.self) private var app
    let chat: String, compact: Bool
    var body: some View {
        if let uid = app.ui.chatSearchFrom {
            let name = uid == app.store.me ? "我" : app.name(of: uid)
            HStack(spacing: 5) {
                PersonAvatar(uid: uid, name: name, size: 20)
                if !compact { Text(name).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.accentInk).lineLimit(1).frame(maxWidth: 110, alignment: .leading).fixedSize() }
                Button { app.ui.chatSearchFrom = nil } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.accentInk).frame(width: 18, height: 22).contentShape(.rect) }.buttonStyle(.press).help("不只看 TA").accessibilityLabel("不只看 \(name)")
            }.padding(.leading, 3).padding(.trailing, 3).frame(height: 26).background(Theme.accentSoft, in: .capsule).help("只看 \(name) 说的")
        } else {
            Menu {
                let l = ChatSearch.speakers(app.store.conversations[chat]?.messages ?? [])
                if l.isEmpty { Text("还没有取到消息") }
                ForEach(l.prefix(40), id: \.self) { uid in Button(uid == app.store.me ? "我" : app.name(of: uid)) { app.ui.chatSearchFrom = uid } }
                Divider(); Text("只列已加载的消息里说过话的人")
            } label: { Image(systemName: "person.crop.circle").font(.system(size: 15)).foregroundStyle(Theme.muted).frame(width: 26, height: 28).contentShape(.rect) }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("只看一个人说的").accessibilityLabel("只看一个人说的")
        }
    }
}

extension ChatSearch {
    /// 这些消息里说过话的人，最近说话的在前
    static func speakers(_ messages: [ChatMessage]) -> [String] {
        var seen = Set<String>()
        return messages.reversed().compactMap { m in !m.recalled && !m.hidden && !m.isTip && !m.senderID.isEmpty && m.senderID != "administrator" && seen.insert(m.senderID).inserted ? m.senderID : nil }
    }
}
