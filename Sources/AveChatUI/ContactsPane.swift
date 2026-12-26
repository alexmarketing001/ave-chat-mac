import SwiftUI
import ChatCore

/// 中间一栏（通讯录页）：搜索、固定项、按拼音首字母排的好友、右侧字母索引。
/// 只列好友，群里见过的人不算。接口还没有好友关系，所以正式站上现在是空的；演示数据里有私聊的那几个人当作好友
struct ContactsPane: View {
    @Environment(AppModel.self) private var app
    @State private var query = ""
    /// 刚在这一栏里点的人：那一行就在眼前，滚过去可以带动画
    @State private var picked: String?
    @FocusState private var searching: Bool
    /// 只剩一列头像
    @Environment(\.listSlim) private var slim
    private enum Line: Identifiable {
        case letter(String), person(Contacts.Entry)
        var id: String { switch self { case let .letter(l): return "sec-\(l)"; case let .person(e): return e.id } }
    }

    var body: some View {
        let store = app.store, local = app.local.data
        let all = Contacts.entries(people: Contacts.friends(store.people, store.groups), remarks: local.remarks, me: store.me, groups: Contacts.groupIDs(store.groups))
        let sections = Contacts.sections(Contacts.filter(all, query))
        let lines = sections.flatMap { s in [Line.letter(s.letter)] + s.items.map(Line.person) }
        let plain = query.trimmingCharacters(in: .whitespaces).isEmpty
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    if plain { fixedItems.padding(.bottom, 4) }
                    ForEach(lines) { line in
                        switch line {
                        case let .letter(l): if slim { Text(l).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.faint).frame(maxWidth: .infinity).frame(height: 20) } else { Text(l).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 18).frame(height: 24) }
                        case let .person(e): PersonRow(entry: e) { picked = e.id }
                        }
                    }
                    if !plain, lines.isEmpty { Text("没有找到「\(query)」").font(.system(size: 13)).foregroundStyle(Theme.muted).padding(.top, 28).modifier(Centered()) }
                    if plain, all.isEmpty, !slim { noFriends.modifier(Centered()) }
                    if plain, !all.isEmpty, !slim { Text(verbatim: "\(all.count) 位好友").font(.system(size: 12)).foregroundStyle(Theme.muted).padding(.top, 16).modifier(Centered()) }
                }.padding(.leading, 6).padding(.trailing, slim ? 6 : 20).padding(.bottom, slim ? TabBar.slimRoom + 4 : 70).background { ListScrollGrip() }
            }
            // 右边让给字母索引：这一栏不显示系统滚动条（两条叠在同一个位置会互相挡）
            .scrollIndicators(.never)
            .overlay(alignment: .trailing) {
                if plain, sections.count > 5, !slim { LetterIndex(present: sections.map(\.letter)) { l in proxy.scrollTo("sec-\(l)", anchor: .top) }.padding(.trailing, 2).padding(.bottom, 66) }
            }
            // 从别处选好了人过来时，列表滚到那个人。那一行多半还没生成（懒加载），带动画的滚动对它不起作用，所以直接跳过去；
            // 只有在这一栏里自己点的才带动画
            .onChange(of: app.ui.contact) { _, c in
                guard let c, !Contacts.fixed.contains(c) else { return }
                if picked == c { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(c, anchor: .center) } } else { proxy.scrollTo(c, anchor: .center) }
                picked = nil
            }
            // 改了备注，这个人会换到别的字母下面：跟过去
            .onChange(of: app.local.data.remarks) { if let c = app.ui.contact, !Contacts.fixed.contains(c) { proxy.scrollTo(c, anchor: .center) } }
            // 切到通讯录页的同时就选好了人：那时这一栏还没出来，上面那句收不到
            .onAppear { if let c = app.ui.contact, !Contacts.fixed.contains(c) { proxy.scrollTo(c, anchor: .center) } }
        }
        .floatingTop(Theme.card) { if slim { slimHead } else { VStack(spacing: 0) {
            Text("通讯录").font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.text).frame(height: 52)
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Theme.muted)
                TextField("", text: $query, prompt: Text("搜索名字、备注、账号").foregroundStyle(Theme.faint)).textFieldStyle(.plain).font(.system(size: 13.5)).focused($searching).onExitCommand { query = ""; searching = false }
                if !query.isEmpty { Button { query = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(Theme.faint) }.buttonStyle(.plain).help("清空") }
            }.padding(.horizontal, 12).frame(height: 32).background(Theme.chip, in: .capsule).padding(.horizontal, 12).padding(.bottom, 6)
        } } }
        // 一列头像时点放大镜：展开来搜，搜完收回去
        .onChange(of: searching || !plain) { _, on in if !on { app.ui.frame.fold() } }
        .onChange(of: slim) { _, on in if on { query = ""; searching = false } }
        .onAppear { app.ui.frame.fold() }
        .task { ContactsSeed.run(app) }
    }

    private var slimHead: some View {
        IconButton(icon: "magnifyingglass", help: "搜索通讯录", look: GlassLook.native ? .glass : .bare, rim: true) {
            withAnimation(ListFrame.snap) { app.ui.frame.peek = true }
            DispatchQueue.main.async { searching = true }
        }.glassFollowsLook().frame(maxWidth: .infinity).padding(.top, app.settings.foldersOnTop ? 36 : 10).padding(.bottom, 8)
    }

    private var fixedItems: some View {
        let local = app.local.data
        return VStack(spacing: 0) {
            FixedRow(id: "groups", icon: "person.2.fill", tint: Color(red: 0.20, green: 0.72, blue: 0.42), title: "群聊", count: "\(Contacts.groups(app.store.groups, .all).count)")
            FixedRow(id: "starred", icon: "star.fill", tint: Color(red: 0.96, green: 0.68, blue: 0.10), title: "星标联系人", count: local.starredPeople.isEmpty ? "" : "\(local.starredPeople.count)")
            FixedRow(id: "saved", icon: "bookmark.fill", tint: Color(red: 0.23, green: 0.56, blue: 0.93), title: "收藏的消息", count: local.saved.isEmpty ? "" : "\(local.saved.count)")
            FixedRow(id: "new", icon: "person.badge.plus", tint: Color(red: 0.95, green: 0.52, blue: 0.20), title: "新的朋友", demo: true)
        }
    }

    private var noFriends: some View {
        VStack(spacing: 6) {
            Image(systemName: "person.2").font(.system(size: 24, weight: .light)).foregroundStyle(Theme.faint)
            Text("还没有好友").font(.system(size: 13.5)).foregroundStyle(Theme.text2).padding(.top, 2)
            Text("加好友还没有接口。群里的人，点头像就能看资料").font(.system(size: 12)).foregroundStyle(Theme.muted).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }.padding(.horizontal, 28).padding(.top, 34).frame(maxWidth: .infinity)
    }
}

/// 列表右边给字母索引多让了 14 点：说明文字左边补上一样多，才在整栏正中间
private struct Centered: ViewModifier { func body(content: Content) -> some View { content.padding(.leading, 14).frame(maxWidth: .infinity) } }

/// 固定项的一行：彩色圆角方块图标 + 名字 + 数量
private struct FixedRow: View {
    @Environment(AppModel.self) private var app
    let id: String, icon: String, tint: Color, title: String
    var count = "", demo = false
    @State private var hover = false
    var body: some View {
        let on = app.ui.contact == id
        if slim { SlimCell(name: title, on: on, height: 64) { app.ui.openContact(id) } face: { tile } } else { wide(on) }
    }
    @Environment(\.listSlim) private var slim
    private var tile: some View { Image(systemName: icon).font(.system(size: 15, weight: .medium)).foregroundStyle(.white).frame(width: 36, height: 36).background(tint, in: .rect(cornerRadius: 10)) }
    private func wide(_ on: Bool) -> some View {
        Button { app.ui.openContact(id) } label: {
            HStack(spacing: 11) {
                tile
                Text(title).font(.system(size: 14, weight: .regular)).foregroundStyle(on ? .white : Theme.text)
                if demo { Tag(text: "演示", tone: on ? .white : Theme.warn, fill: on ? .white.opacity(0.2) : Theme.warnSoft) }
                Spacer(minLength: 0)
                if !count.isEmpty { Text(count).font(.system(size: 12.5).monospacedDigit()).foregroundStyle(on ? .white.opacity(0.85) : Theme.muted) }
                Image(systemName: "chevron.right").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(on ? .white.opacity(0.7) : Theme.faint)
            }.padding(.leading, 10).padding(.trailing, 10).frame(height: 52).background(on ? Theme.accentSolid : hover ? Theme.hover : .clear, in: .rect(cornerRadius: 12)).contentShape(.rect)
        }.buttonStyle(.plain).onHover { hover = $0 }
    }
}

/// 好友的一行：头像 36 + 显示名 + 一行灰字
private struct PersonRow: View {
    @Environment(AppModel.self) private var app
    let entry: Contacts.Entry
    /// 点这一行时先告诉列表「是在这里点的」
    let pick: () -> Void
    @State private var hover = false
    var body: some View {
        let on = app.ui.contact == entry.id
        if slim { SlimCell(name: entry.name, on: on, height: 64) { pick(); app.ui.openContact(entry.id) } face: { Avatar(name: entry.name, key: entry.id, path: app.store.mediaPath(entry.avatarURL), size: 46) } } else { wide(on) }
    }
    @Environment(\.listSlim) private var slim
    private func wide(_ on: Bool) -> some View {
        let local = app.local.data
        return Button { pick(); app.ui.openContact(entry.id) } label: {
            HStack(spacing: 11) {
                Avatar(name: entry.name, key: entry.id, path: app.store.mediaPath(entry.avatarURL), size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(entry.name).font(.system(size: 14, weight: .medium)).foregroundStyle(on ? .white : Theme.text).lineLimit(1)
                        if local.starredPeople.contains(entry.id) { Image(systemName: "star.fill").font(.system(size: 9.5)).foregroundStyle(on ? .white : Color(red: 0.96, green: 0.68, blue: 0.10)).help("星标（仅本机）") }
                        if !on, let t = Tag.role(entry.role) { t }
                    }
                    Text(sub(local)).font(.system(size: 12)).foregroundStyle(on ? .white.opacity(0.85) : Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
            }.padding(.leading, 10).padding(.trailing, 10).frame(height: 52).background(on ? Theme.accentSolid : hover ? Theme.hover : .clear, in: .rect(cornerRadius: 12)).contentShape(.rect)
        }.buttonStyle(.plain).onHover { hover = $0 }
    }
    private func sub(_ local: LocalData) -> String {
        var parts = [entry.shared > 0 ? "\(entry.shared) 个共同的群" : "不在你现在的群里"]
        if !entry.remark.isEmpty, !entry.nick.isEmpty { parts.append("昵称：\(entry.nick)") }
        if local.blockedPeople.contains(entry.id) { parts.append("已屏蔽") }
        return parts.joined(separator: " · ")
    }
}

/// 右侧一条字母索引：点一下、或者按住上下拖，列表跳到那个字母
private struct LetterIndex: View {
    let present: [String]
    let go: (String) -> Void
    @State private var held: String?
    private static let step: CGFloat = 13.5
    /// 没有人的字母：跳到它后面最近的一个有人的，后面没有就往前找
    private func nearest(_ l: String) -> String? {
        guard let i = Contacts.letters.firstIndex(of: l) else { return nil }
        return (Array(Contacts.letters[i...]) + Contacts.letters[..<i].reversed()).first { present.contains($0) }
    }
    var body: some View {
        VStack(spacing: 0) {
            ForEach(Contacts.letters, id: \.self) { l in
                Button { if let t = nearest(l) { go(t) } } label: {
                    Text(l).font(.system(size: 9.5, weight: .medium)).foregroundStyle(held == l ? .white : present.contains(l) ? Theme.accentInk : Theme.faint.opacity(0.55))
                        .frame(width: 16, height: Self.step).background(held == l ? Theme.accent : .clear, in: .circle).contentShape(.rect)
                }.buttonStyle(.plain).accessibilityLabel(l)
            }
        }
        .padding(.vertical, 4).contentShape(.rect)
        .simultaneousGesture(DragGesture(minimumDistance: 3).onChanged { v in
            let i = min(max(Int((v.location.y - 4) / Self.step), 0), Contacts.letters.count - 1)
            guard let l = nearest(Contacts.letters[i]), l != held else { return }
            held = l; go(l)
        }.onEnded { _ in held = nil })
        .accessibilityElement(children: .contain).accessibilityLabel("字母索引")
    }
}

/// 右边（通讯录页）：选中的人或固定项的内容
struct ContactDetail: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        Group {
            switch app.ui.contact {
            case nil: EmptyNote(icon: "person.crop.circle", title: "选一位好友", detail: "左边选一位好友看资料，或者看你的群聊、星标联系人、收藏的消息")
            case "groups": ContactsGroupsPage()
            case "starred": ContactsStarredPage()
            case "saved": ContactsSavedPage()
            case "new": ContactsNewPage()
            case let uid?: PersonPage(uid: uid).id(uid)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.canvas)
    }
}
