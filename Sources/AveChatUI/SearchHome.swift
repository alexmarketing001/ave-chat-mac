import SwiftUI
import ChatCore

/// 最近搜过的词。存在 settings.extra 里，只在这台电脑上；演示数据和正式站各记各的
@MainActor enum SearchHistory {
    static let most = 20
    private static func key(_ app: AppModel) -> String { app.demo ? "list.searches.demo" : "list.searches" }
    static func all(_ app: AppModel) -> [String] { app.settings.extra[key(app)].flatMap { try? JSONDecoder().decode([String].self, from: Data($0.utf8)) } ?? [] }
    private static func save(_ l: [String], _ app: AppModel) {
        app.settings.extra[key(app)] = l.isEmpty ? nil : (try? JSONEncoder().encode(l)).map { String(decoding: $0, as: UTF8.self) }
    }
    static func add(_ q: String, _ app: AppModel) {
        let l = all(app), next = adding(q, to: l); if next != l { save(next, app) }
    }
    static func remove(_ q: String, _ app: AppModel) { save(all(app).filter { $0 != q }, app) }
    static func clear(_ app: AppModel) { save([], app) }
    /// 新的在最前；同一个词（不分大小写）只留一条
    nonisolated static func adding(_ q: String, to l: [String]) -> [String] {
        let q = ChatListLogic.normalized(q); guard !q.isEmpty else { return l }
        return Array(([q] + l.filter { $0.caseInsensitiveCompare(q) != .orderedSame }).prefix(20))
    }
}

/// 点了搜索框、还没打字时的一页：上面最近打开的会话，下面最近搜过的词
struct ChatListSearchHome: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let chats = RecentChats.shared.chats(app), words = SearchHistory.all(app)
        if chats.isEmpty, words.isEmpty { EmptyNote(icon: "magnifyingglass", title: "搜会话、群友、消息", detail: "消息只搜这台电脑已经取到的部分").padding(.bottom, 60) } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if !chats.isEmpty {
                        head("最近打开") { EmptyView() }
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(66), spacing: 6), count: 4), spacing: 4) {
                            ForEach(chats) { g in RecentFace(group: g) }
                        }.frame(maxWidth: .infinity)
                    }
                    if !words.isEmpty {
                        head("最近搜索") {
                            Tag.local
                            Spacer()
                            Button { Confirm.ask("清除最近搜索？", "这台电脑上记下的 \(words.count) 个词都会去掉。", ok: "清除", danger: true) { SearchHistory.clear(app) } } label: { Text("清除").font(.system(size: 12)).foregroundStyle(Theme.accentInk).contentShape(.rect) }.buttonStyle(.press)
                        }.padding(.top, chats.isEmpty ? 0 : 8)
                        ForEach(words, id: \.self) { w in WordRow(word: w) }
                    }
                }.padding(.horizontal, 6).padding(.bottom, ChatListPane.tabBarRoom + 4)
            }.scrollIndicators(.never)
        }
    }
    private func head<V: View>(_ name: String, @ViewBuilder _ more: () -> V) -> some View {
        HStack(spacing: 6) { Text(name).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.text2); more() }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.top, 12).padding(.bottom, 6)
    }
}
private struct RecentFace: View {
    @Environment(AppModel.self) private var app
    let group: ChatGroup
    @State private var hover = false
    var body: some View {
        Button { app.activate(.chat(group.id)) } label: {
            VStack(spacing: 4) {
                Avatar(name: group.name, key: group.id, path: app.store.mediaPath(group.avatarURL), size: 45)
                    .overlay(alignment: .topTrailing) { let n = app.store.unread(group); if n > 0 { FolderBadge(count: n, muted: app.local.isMuted(group.id)).offset(x: 6, y: -3) } }
                Text(group.name).font(.system(size: 11)).foregroundStyle(Theme.text).lineLimit(1).frame(maxWidth: 62)
            }.frame(width: 66, height: 72).background(hover ? Theme.hover : .clear, in: .rect(cornerRadius: 10)).contentShape(.rect)
        }.buttonStyle(.press).onHover { hover = $0 }.help(group.name).accessibilityLabel(group.name)
    }
}
private struct WordRow: View {
    @Environment(AppModel.self) private var app
    let word: String
    @State private var hover = false
    var body: some View {
        HStack(spacing: 0) {
            Button { ChatListState.shared.query = word } label: {
                HStack(spacing: 10) {
                    Image(systemName: "clock.arrow.circlepath").font(.system(size: 13)).foregroundStyle(Theme.faint).frame(width: 20)
                    Text(word).font(.system(size: 13.5)).foregroundStyle(Theme.text).lineLimit(1)
                    Spacer(minLength: 4)
                }.padding(.leading, 10).frame(height: 36).contentShape(.rect)
            }.buttonStyle(.plain)
            // 一直占着位置：鼠标移上去时字不会跟着挤一下
            Button { SearchHistory.remove(word, app) } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.muted).frame(width: 32, height: 36).contentShape(.rect) }.buttonStyle(.press)
                .opacity(hover ? 1 : 0).help("去掉这一条").accessibilityLabel("去掉「\(word)」")
        }.background(hover ? Theme.hover : .clear, in: .rect(cornerRadius: 10)).onHover { hover = $0 }
    }
}

/// 搜索那一页的进出：从大一点、低一点的地方落到位，出去时反过来。会话列表只跟着淡
extension AnyTransition {
    @MainActor static var searchPage: AnyTransition {
        guard !Motion.reduced else { return .opacity.animation(.easeOut(duration: Motion.Time.fade)) }
        return .opacity.animation(.easeOut(duration: SearchPop.fade)).combined(with: .modifier(active: SearchPop(scale: 1.05, y: 15), identity: SearchPop(scale: 1, y: 0)).animation(.spring(duration: SearchPop.move, bounce: 0)))
    }
    @MainActor static var searchUnder: AnyTransition { .opacity.animation(.easeOut(duration: Motion.reduced ? Motion.Time.fade : SearchPop.fade)) }
}
struct SearchPop: ViewModifier {
    static let fade = 0.25, move = 0.4
    let scale: CGFloat, y: CGFloat
    func body(content: Content) -> some View { content.scaleEffect(scale).offset(y: y) }
}
