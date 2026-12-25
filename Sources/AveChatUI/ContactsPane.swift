import SwiftUI
import ChatCore

/// 中间一栏（通讯录页）：搜索、固定项、按拼音首字母排的群友、右侧字母索引。
/// 接口里没有「好友」：这里列的是「见过的人」（消息里出现过的、成员列表里取到的），底部有一句说明
struct ContactsPane: View {
    @Environment(AppModel.self) private var app
    @State private var query = ""
    @State private var warming = false
    /// 刚在这一栏里点的人：那一行就在眼前，滚过去可以带动画
    @State private var picked: String?
    /// 这一栏出来时已经选好了人，但成员还没补完：补完后再滚一次（只滚这一次）
    @State private var scrollPending = false
    @FocusState private var searching: Bool
    /// 一次最多去几个群取成员：通讯录只是顺带补人，不为它把所有群翻一遍
    private static let batch = 8

    private enum Line: Identifiable {
        case letter(String), person(Contacts.Entry)
        var id: String { switch self { case let .letter(l): return "sec-\(l)"; case let .person(e): return e.id } }
    }

    var body: some View {
        let store = app.store, local = app.local.data
        let all = Contacts.entries(people: store.people, remarks: local.remarks, me: store.me, groups: Contacts.groupIDs(store.groups))
        let sections = Contacts.sections(Contacts.filter(all, query))
        let lines = sections.flatMap { s in [Line.letter(s.letter)] + s.items.map(Line.person) }
        let plain = query.trimmingCharacters(in: .whitespaces).isEmpty
        VStack(spacing: 0) {
            Text("通讯录").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text).frame(height: 52)
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Theme.muted)
                TextField("", text: $query, prompt: Text("搜索名字、备注、账号").foregroundStyle(Theme.faint)).textFieldStyle(.plain).font(.system(size: 13.5)).focused($searching).onExitCommand { query = ""; searching = false }
                if !query.isEmpty { Button { query = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(Theme.faint) }.buttonStyle(.plain).help("清空") }
            }.padding(.horizontal, 12).frame(height: 32).background(Theme.chip, in: .capsule).padding(.horizontal, 12).padding(.bottom, 6)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if plain { fixedItems.padding(.bottom, 4) }
                        ForEach(lines) { line in
                            switch line {
                            case let .letter(l): Text(l).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 18).frame(height: 24)
                            case let .person(e): PersonRow(entry: e) { picked = e.id }
                            }
                        }
                        if lines.isEmpty { Text(plain ? "还没有见过别的人" : "没有找到「\(query)」").font(.system(size: 13)).foregroundStyle(Theme.muted).padding(.top, 28).padding(.bottom, 6) }
                        footer(plain ? all.count : lines.count - sections.count, plain)
                    }.padding(.leading, 6).padding(.trailing, 20).padding(.bottom, 70)
                }
                // 右边让给字母索引：这一栏不显示系统滚动条（两条叠在同一个位置会互相挡）
                .scrollIndicators(.never)
                .overlay(alignment: .trailing) {
                    if plain, sections.count > 1 { LetterIndex(present: sections.map(\.letter)) { l in proxy.scrollTo("sec-\(l)", anchor: .top) }.padding(.trailing, 2).padding(.bottom, 66) }
                }
                // 从资料卡点「查看完整资料」、星标页点人过来时，列表滚到那个人。那一行多半还没生成（懒加载），带动画的滚动对它不起作用，所以直接跳过去；
                // 只有在这一栏里自己点的才带动画
                .onChange(of: app.ui.contact) { _, c in
                    guard let c, !Contacts.fixed.contains(c) else { return }
                    if picked == c { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(c, anchor: .center) } } else { proxy.scrollTo(c, anchor: .center) }
                    picked = nil
                }
                // 改了备注，这个人会换到别的字母下面：跟过去
                .onChange(of: app.local.data.remarks) { if let c = app.ui.contact, !Contacts.fixed.contains(c) { proxy.scrollTo(c, anchor: .center) } }
                // 切到通讯录页的同时就选好了人：那时这一栏还没出来，上面那句收不到
                .onAppear { if let c = app.ui.contact, !Contacts.fixed.contains(c) { scrollPending = true; proxy.scrollTo(c, anchor: .center) } }
                // 上面那次滚的时候列表里只有发过言的几十个人，成员补进来后位置就不对了：补完再滚一次。
                // 用一次性的标记：之后手动点「再从群成员里取一些」不能把列表拽回选中的人
                .onChange(of: warming) { _, w in if !w, scrollPending { scrollPending = false; if let c = app.ui.contact, !Contacts.fixed.contains(c) { proxy.scrollTo(c, anchor: .center) } } }
            }
        }
        .task { await warmUp(); ContactsSeed.run(app) }
    }

    private var fixedItems: some View {
        let local = app.local.data
        return VStack(spacing: 0) {
            FixedRow(id: "groups", icon: "person.3.fill", tint: Color(red: 0.20, green: 0.72, blue: 0.42), title: "群聊", count: "\(Contacts.groups(app.store.groups, .all).count)")
            FixedRow(id: "starred", icon: "star.fill", tint: Color(red: 0.96, green: 0.68, blue: 0.10), title: "星标联系人", count: local.starredPeople.isEmpty ? "" : "\(local.starredPeople.count)")
            FixedRow(id: "saved", icon: "bookmark.fill", tint: Color(red: 0.23, green: 0.56, blue: 0.93), title: "收藏的消息", count: local.saved.isEmpty ? "" : "\(local.saved.count)")
            FixedRow(id: "new", icon: "person.badge.plus", tint: Color(red: 0.95, green: 0.52, blue: 0.20), title: "新的朋友", demo: true)
        }
    }

    private func footer(_ n: Int, _ plain: Bool) -> some View {
        let waiting = pending()
        return VStack(spacing: 6) {
            if n > 0 { Text(verbatim: plain ? "共 \(n) 人" : "找到 \(n) 人").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.muted) }
            Text("来自你所在的群里见过的人：发过言的、成员列表里取到的。接口里没有好友关系").font(.system(size: 11.5)).foregroundStyle(Theme.faint).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            if warming { ProgressView().controlSize(.small).padding(.top, 2) }
            else if plain, !waiting.isEmpty { Button("再从群成员里取一些") { Task { await load(waiting) } }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Theme.accentInk).padding(.top, 2) }
        }.padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 8).frame(maxWidth: .infinity)
    }

    /// 还能去取成员的群：先是一页都没取过的，再是还有下一页的
    private func pending() -> [(id: String, more: Bool)] {
        let store = app.store, gs = Contacts.groups(store.groups, .all)
        let fresh = gs.filter { store.members[$0.id]?.loaded != true && store.members[$0.id]?.error == nil }.map { (id: $0.id, more: false) }
        let more = gs.filter { store.members[$0.id]?.hasMore == true }.map { (id: $0.id, more: true) }
        return Array((fresh + more).prefix(Self.batch))
    }
    /// 进通讯录时顺带取几个群的第一页成员（只读），不然列表里只有刚好发过言的人
    private func warmUp() async {
        let list = pending().filter { !$0.more }
        // 没有要补的（以前进来时已经取过）：不会再有「补完」那一下，标记不留着
        if list.isEmpty { scrollPending = false }
        await load(list)
    }
    private func load(_ list: [(id: String, more: Bool)]) async {
        guard !warming, !list.isEmpty else { return }
        warming = true; defer { warming = false }
        for g in list { if Task.isCancelled { return }; await app.store.loadMembers(g.id, more: g.more) }
    }
}

/// 固定项的一行：彩色圆角方块图标 + 名字 + 数量
private struct FixedRow: View {
    @Environment(AppModel.self) private var app
    let id: String, icon: String, tint: Color, title: String
    var count = "", demo = false
    @State private var hover = false
    var body: some View {
        let on = app.ui.contact == id
        Button { app.ui.contact = id } label: {
            HStack(spacing: 11) {
                Image(systemName: icon).font(.system(size: 15, weight: .medium)).foregroundStyle(.white).frame(width: 36, height: 36).background(tint, in: .rect(cornerRadius: 10))
                Text(title).font(.system(size: 14, weight: .medium)).foregroundStyle(on ? .white : Theme.text)
                if demo { Tag(text: "演示", tone: on ? .white : Theme.warn, fill: on ? .white.opacity(0.2) : Theme.warnSoft) }
                Spacer(minLength: 0)
                if !count.isEmpty { Text(count).font(.system(size: 12.5).monospacedDigit()).foregroundStyle(on ? .white.opacity(0.85) : Theme.muted) }
                Image(systemName: "chevron.right").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(on ? .white.opacity(0.7) : Theme.faint)
            }.padding(.leading, 10).padding(.trailing, 10).frame(height: 52).background(on ? Theme.accentSolid : hover ? Theme.hover : .clear, in: .rect(cornerRadius: 12)).contentShape(.rect)
        }.buttonStyle(.plain).onHover { hover = $0 }
    }
}

/// 群友的一行：头像 36 + 显示名 + 一行灰字
private struct PersonRow: View {
    @Environment(AppModel.self) private var app
    let entry: Contacts.Entry
    /// 点这一行时先告诉列表「是在这里点的」
    let pick: () -> Void
    @State private var hover = false
    var body: some View {
        let on = app.ui.contact == entry.id, local = app.local.data
        Button { pick(); app.ui.contact = entry.id } label: {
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
                    Text(l).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(held == l ? .white : present.contains(l) ? Theme.accentInk : Theme.faint.opacity(0.55))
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
            case nil: EmptyNote(icon: "person.crop.circle", title: "选一个联系人", detail: "左边选一个人看资料，或者看你的群聊、星标联系人、收藏的消息")
            case "groups": ContactsGroupsPage()
            case "starred": ContactsStarredPage()
            case "saved": ContactsSavedPage()
            case "new": ContactsNewPage()
            case let uid?: ContactsPersonPage(uid: uid).id(uid)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.canvas)
    }
}
