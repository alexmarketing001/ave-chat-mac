import SwiftUI
import ChatCore

/// 群资料：和「聊天分组」一样从右边滑进来盖满内容区（见 PageSlide.swift）。大头像、群名、人数和群号居中，一排圆钮，
/// 下面分栏看成员 / 图片和视频 / 文件 / 链接，每一栏是一张整宽的白卡。私聊时显示对方，没有成员这一栏。
/// 往下滚时头部收掉，名字缩进顶栏（见 PageHead.swift），分栏的胶囊吸在顶栏下面
struct GroupInfoPage: View {
    @Environment(AppModel.self) private var app
    let chat: String
    let back: () -> Void
    /// 停着的那一栏手里还没有数据：等这一页停稳再去取。滑到一半时到的话，要当场排十几行，盖在下面的聊天区也得跟着重算一遍名字，会顿一下
    @State private var sliding: Bool
    /// 滑到位了
    @State private var settled = false
    @State private var more = false
    @State private var head = PageHead()
    @State private var face = FaceDrop()
    @State private var shelf = InfoShelf()
    @State private var feed = InfoFeed()
    @State private var sweep = InfoSweep()
    // 搜成员的结果放在这一层：下面的列表是懒加载的，滚远了里面的状态会丢
    @State private var found: [Member]?

    static let tabs: [(id: String, name: String)] = [("members", "成员"), ("media", "图片和视频"), ("files", "文件"), ("links", "链接")]
    /// 白卡离两边多远
    static let side: CGFloat = 20
    /// voice：手里有语音才多出「语音」这一栏
    static func tabs(direct: Bool, voice: Bool = false) -> [(id: String, name: String)] { (direct ? Array(tabs.dropFirst()) : tabs) + (voice ? [("voice", "语音")] : []) }
    /// 记着的那一栏这个会话没有（私聊没有成员，或者没有语音）：停在第一栏
    static func tab(_ id: String, direct: Bool, voice: Bool = false) -> String { let l = tabs(direct: direct, voice: voice); return l.contains { $0.id == id } ? id : l[0].id }

    init(chat: String, fresh: Bool = false, back: @escaping () -> Void) { self.chat = chat; self.back = back; _sliding = State(initialValue: fresh) }
    /// 滑到位要多久（见 PageSlide.swift 的弹簧）
    static let slide = 0.55
    /// 打开时停着的那一栏手里还没有数据
    static func fresh(_ app: AppModel, _ chat: String) -> Bool {
        guard let g = app.store.group(chat) else { return false }
        return tab(app.ui.infoTab, direct: g.isDirect) == "members" ? app.store.members[chat]?.loaded != true : app.store.conversations[chat]?.loaded != true
    }

    var body: some View {
        Group {
            if let group = app.store.group(chat) { page(group) } else { EmptyNote(icon: "person.2", title: "这个会话已经不在你的列表里了") }
        }
        .overlay(alignment: .topLeading) { PageBack(action: back) }
        .background(Theme.page)
        .onDisappear { feed.set(on: false); if app.ui.info != chat { app.ui.stopPicking() } }
    }
    /// 顶栏让出来的地方：分栏吸顶时停在它下面。这一截垫在分栏自己的上面，平时是透明的，盖在圆钮那一排的下半截上（不挡点击）
    private static let lid = PageHeadMath.bar - 8

    private func page(_ group: ChatGroup) -> some View {
        let ui = app.ui, voice = shelf.hasVoice, tab = Self.tab(ui.infoTab, direct: group.isDirect, voice: voice), query = ui.infoQuery.trimmingCharacters(in: .whitespaces)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                    VStack(spacing: 0) { if group.isDirect { directHeader(group) } else { groupHeader(group) }; actions(group) }.padding(.top, FaceDropMath.top).padding(.bottom, 10 - Self.lid).frame(maxWidth: .infinity).headTop().id("top")
                    Color.clear.frame(height: 0).id("list")
                    Section {
                        switch tab {
                        case "members": GroupInfoMembers(group: group, found: found)
                        // hold：还在滑进来，数据到了也先不排，画骨架
                        case "media": GroupInfoMedia(group: group, shelf: shelf, feed: feed, sweep: sweep, hold: sliding)
                        case "files": GroupInfoFiles(group: group, shelf: shelf, feed: feed, hold: sliding)
                        case "voice": GroupInfoVoices(group: group, shelf: shelf, feed: feed, hold: sliding)
                        default: GroupInfoLinks(group: group, shelf: shelf, feed: feed, hold: sliding)
                        }
                    } header: {
                        InfoTabs(options: Self.tabs(direct: group.isDirect, voice: voice), now: tab) { id in
                            // 再点一下正停着的这一栏：回到最上面
                            guard id != tab else { withAnimation(Motion.reduced ? nil : .easeOut(duration: 0.25)) { proxy.scrollTo("top", anchor: .top) }; return }
                            ui.stopPicking(); ui.infoTab = id
                            // 滚到一半换栏：从新一栏的头上看起，不停在上一栏滚到的地方
                            if head.stuck { DispatchQueue.main.async { proxy.scrollTo("list", anchor: .top) } }
                        }
                        .padding(.vertical, 12).padding(.top, Self.lid).frame(maxWidth: .infinity)
                        .background { InfoTabsVeil(head: head).padding(.horizontal, -Self.side) }
                        .headTabs(head)
                    }
                }
                .padding(.horizontal, Self.side).padding(.bottom, ui.mediaPicking ? 36 + InfoPickBar.height + InfoPickBar.bottom : 36)
                .headContent(head).faceDrop(face)
                .onGeometryChange(for: Bool.self) { InfoFeed.near(bottom: $0.frame(in: .scrollView).maxY, height: $0.bounds(of: .scrollView)?.height ?? 0) } action: { feed.set(near: $0) }
            }
            // 系统设成「始终显示滚动条」时滚动条会占掉一条宽度，居中的头像就偏了
            .scrollIndicators(.never)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).faceRoom(face)
        .overlay(alignment: .top) { PageHeadBar(head: head, title: group.isDirect ? app.name(of: group.peerID, fallback: group.name) : group.name, line: Self.line(group, app), counted: shelf.counted(tab, members: group.isDirect ? 0 : group.memberCount)) }
        .overlay(alignment: .bottom) { if ui.mediaPicking, tab == "media" { InfoPickBar(chat: chat, shelf: shelf) } }
        .animation(Motion.row, value: ui.mediaPicking)
        .moreMenu(isPresented: $more) { moreItems(group) }
        .task(id: tab) {
            // 关和开写在同一处：分开写在 onChange 里的话，谁先谁后不一定，会刚开就被关掉
            feed.set(on: false)
            if sliding { try? await Task.sleep(for: .seconds(Self.slide)); if Task.isCancelled { return }; sliding = false }
            if tab == "members" { await app.store.loadMembers(chat) }
            // 从通讯录直接进来、还没打开过的群：手里没有消息，后三栏先取一页
            else if app.store.conversations[chat]?.loaded != true { await app.store.loadLatest(chat) }
            if Task.isCancelled { return }
            // 滑进来的那一下里不去取：取回来要把盖在下面的聊天区也重排一遍，会顿
            if tab != "members", !settled { try? await Task.sleep(for: .seconds(Self.slide)); if Task.isCancelled { return } }
            settled = true
            let store = app.store
            feed.older = { [weak store] in if let store { await InfoFeed.page(chat, store) } else { false } }
            feed.set(on: tab != "members")
        }
        .background { InfoShelfFill(chat: chat, tab: tab, shelf: shelf) }
        // 防抖：停下 0.3 秒再去搜，打字过程中不发请求
        .task(id: query) {
            found = nil
            guard !query.isEmpty else { return }
            try? await Task.sleep(for: .milliseconds(300)); if Task.isCancelled { return }
            let r = await app.store.searchMembers(chat, keyword: query)
            if !Task.isCancelled { found = Contacts.ordered(r) }
        }
    }

    // MARK: 头部

    private func groupHeader(_ group: ChatGroup) -> some View {
        VStack(spacing: 0) {
            FaceStage(drop: face, path: app.store.mediaPath(group.avatarURL), from: ViewSource(group: group.id, name: group.name)) {
                Avatar(name: group.name, key: group.id, path: app.store.mediaPath(group.avatarURL), size: FaceDropMath.size).peeks(group: group, size: FaceDropMath.size)
            }.tucksAway()
            Text(group.name).font(.system(size: 20, weight: .medium)).foregroundStyle(Theme.text).multilineTextAlignment(.center).lineLimit(2).headName(head).padding(.top, 14)
            Text(Self.line(group, app)).font(.system(size: 13)).foregroundStyle(Theme.muted).headSub(head).padding(.top, 5)
            HStack(spacing: 5) { Text("群号").font(.system(size: 12)).foregroundStyle(Theme.muted); IDLine(id: group.id) }.padding(.top, 4).tucksAway()
        }.frame(maxWidth: 480).padding(.horizontal, 44)
    }

    private func directHeader(_ group: ChatGroup) -> some View {
        let uid = group.peerID
        return VStack(spacing: 0) {
            FaceStage(drop: face, path: app.store.mediaPath(group.avatarURL.isEmpty ? (app.store.people[uid]?.avatarURL ?? "") : group.avatarURL), from: ViewSource(uid: uid, name: app.name(of: uid, fallback: group.name))) {
                PersonAvatar(uid: uid, name: group.name, url: group.avatarURL, size: FaceDropMath.size).peeks(person: uid, name: group.name, url: group.avatarURL, size: FaceDropMath.size)
            }.tucksAway()
            HStack(spacing: 6) { Text(app.name(of: uid, fallback: group.name)).font(.system(size: 20, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1); Tag(text: "私聊 · 演示", tone: Theme.warn, fill: Theme.warnSoft) }.headName(head).padding(.top, 14)
            Text(Self.line(group, app)).font(.system(size: 13)).foregroundStyle(Theme.muted).lineLimit(1).headSub(head).padding(.top, 5)
            if !uid.isEmpty {
                HStack(spacing: 12) {
                    IDLine(id: uid)
                    Button { app.ui.profile = uid } label: { HStack(spacing: 3) { Text("查看资料"); Image(systemName: "chevron.right").font(.system(size: 9.5, weight: .semibold)) }.font(.system(size: 12.5)).foregroundStyle(Theme.accentInk).contentShape(.rect) }.buttonStyle(.plain)
                }.padding(.top, 5).tucksAway()
            }
        }.frame(maxWidth: 480).padding(.horizontal, 44)
    }

    /// 名字下面那行：头部和顶栏写的是同一句
    private static func line(_ group: ChatGroup, _ app: AppModel) -> String {
        guard group.isDirect else { return "\(Contacts.memberCount(group.memberCount)) · 我是\(Contacts.roleName(group.role))" }
        let uid = group.peerID, p = app.store.people[uid], nick = p?.name ?? "", remark = app.local.data.remarks[uid] ?? ""
        return (remark.isEmpty || nick.isEmpty ? "" : "昵称：\(nick) · ") + "共同的群 \(Contacts.shared(p, app.store.groups).count) 个 · 最后发言 \(Contacts.when(p?.lastSeenAt ?? 0))"
    }

    private func actions(_ group: ChatGroup) -> some View {
        let local = app.local, muted = local.isMuted(chat), pinned = local.isPinned(chat)
        return GlassGroup(spacing: 8) { HStack(spacing: 20) {
            ActionCircle(icon: "bell.slash.fill", title: muted ? "已免打扰" : "免打扰", active: muted, tip: "免打扰：只保存在这台电脑上") { local.toggleMute(chat); if muted { app.toast("已取消免打扰") } else { app.localOnly("免打扰") } }
            ActionCircle(icon: "pin.fill", title: pinned ? "已置顶" : "置顶", active: pinned, tip: "置顶：只保存在这台电脑上") { local.togglePin(chat); if pinned { app.toast("已取消置顶") } else { app.localOnly("置顶") } }
            ActionCircle(icon: "magnifyingglass", title: "搜索", tip: "在这个会话里搜索") { app.find(in: chat) }
            ActionCircle(icon: "ellipsis", title: "更多", active: more) { more.toggle() }.moreAnchor()
        } }.padding(.top, 20).tucksAway()
    }

    /// 「更多」里的几项：标为未读、归档只存在这台电脑上；退出、解散没有接口，只说明
    @ViewBuilder private func moreItems(_ group: ChatGroup) -> some View {
        let local = app.local, archived = local.isArchived(group.id), marked = local.data.unreadMarks.contains(group.id)
        MoreRow(icon: marked ? "envelope.open" : "envelope.badge", title: marked ? "取消「标为未读」" : "标为未读", tag: .local) { more = false; local.data.unreadMarks.formSymmetricDifference([group.id]); if !marked { app.localOnly("标为未读") } }
        MoreRow(icon: archived ? "tray.and.arrow.up" : "archivebox", title: archived ? "取消归档" : "归档", tag: .local) { more = false; local.toggleArchive(group.id); if !archived { app.localOnly("归档") } }
        Rectangle().fill(Theme.line2).frame(height: 0.5).padding(.vertical, 4).padding(.horizontal, 6)
        MoreRow(icon: "rectangle.portrait.and.arrow.right", title: group.isDirect ? "删除这个私聊" : "退出群", tag: .demo, danger: true, disabled: true) { more = false; app.demoOnly(group.isDirect ? "删除私聊" : "退出群") }
        if !group.isDirect { MoreRow(icon: "trash", title: "解散群", tag: .demo, danger: true, disabled: true) { more = false; app.demoOnly("解散群") } }
        Text(group.isDirect ? "删除私聊还没有接口，点了不会有任何变化。" : "退出群、解散群还没有接口，点了不会有任何变化；解散群本来也只有群主能做。").font(.system(size: 11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 4)
    }
}

// MARK: - 版面零件

/// 把手里的消息分到各栏里去。单独一个看不见的小视图：整页自己去读消息的话，来一条新的、成员取回来，整页都要重算重排一遍
private struct InfoShelfFill: View {
    let chat: String, tab: String, shelf: InfoShelf
    @Environment(AppModel.self) private var app
    var body: some View {
        let messages = app.store.conversations[chat]?.held ?? [], hidden = app.local.data.hiddenMessages[chat] ?? []
        Color.clear.allowsHitTesting(false).accessibilityHidden(true)
            .onChange(of: messages, initial: true) { shelf.fill(tab, messages, hidden: hidden) }
            .onChange(of: hidden) { shelf.fill(tab, messages, hidden: hidden) }
            .onChange(of: tab) { shelf.fill(tab, messages, hidden: hidden) }
    }
}

/// 分栏：一条玻璃胶囊，选中的那一块是淡灰的，换的时候流过去
struct InfoTabs: View {
    let options: [(id: String, name: String)], now: String
    let pick: (String) -> Void
    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.id) { o in
                let on = o.id == now
                Button { pick(o.id) } label: {
                    Text(o.name).font(.system(size: 13, weight: .medium)).foregroundStyle(on ? Theme.text : Theme.text2).lineLimit(1).fixedSize().padding(.horizontal, 16).frame(height: 30).contentShape(.capsule)
                }.buttonStyle(.plain).flowItem(o.id).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        // 老系统的毛玻璃在这一页的灰底上发灰，选中块也分不出来：底下垫实的卡片色
        .flowPill(now, Capsule(), .fill(.primary.opacity(0.10))).padding(3).background(GlassLook.native ? .clear : Theme.card, in: .capsule).glass(Capsule())
    }
}
/// 胶囊吸顶以后垫在它后面的一层：白卡和字从底下滚过去时先虚掉再淡进底色，不和胶囊、返回钮叠在一起。没吸顶时什么都没有
struct InfoTabsVeil: View {
    let head: PageHead
    var body: some View {
        let on = head.stuck
        // 空白处也接住鼠标：不然点胶囊旁边，会点中从底下滚过去的那一行
        ZStack { if on { Color.clear.contentShape(.rect); ScrollFade(color: Theme.page, reach: 22).padding(.bottom, -10).transition(.opacity) } }.animation(.easeOut(duration: 0.16), value: on)
    }
}

/// 白卡里的一段。卡片按行拼：整张卡做成一个视图的话，几千个成员就得一次全排出来
struct CardSlice: ViewModifier {
    var first = false, last = false
    @ViewBuilder func body(content: Content) -> some View {
        let row = content.frame(maxWidth: .infinity).background(Theme.card)
        // 中间的行不裁：一屏十几行，每行省一点，打开就快一点
        if !first, !last { row } else { row.clipShape(UnevenRoundedRectangle(topLeadingRadius: first ? 18 : 0, bottomLeadingRadius: last ? 18 : 0, bottomTrailingRadius: last ? 18 : 0, topTrailingRadius: first ? 18 : 0, style: .continuous)) }
    }
}
extension View { func slice(first: Bool = false, last: Bool = false) -> some View { modifier(CardSlice(first: first, last: last)) } }

/// 白卡下面的一行小字
struct InfoFoot: View {
    let text: String
    var body: some View { Text(verbatim: text).font(.system(size: 12)).foregroundStyle(Theme.muted).frame(maxWidth: .infinity).padding(.top, 14) }
}

// MARK: - 成员

struct GroupInfoMembers: View {
    @Environment(AppModel.self) private var app
    let group: ChatGroup
    /// 搜到的；nil = 还在搜，或者没在搜
    let found: [Member]?
    var body: some View {
        let store = app.store, list = store.members[group.id] ?? MemberList(), query = app.ui.infoQuery.trimmingCharacters(in: .whitespaces)
        InfoMemberSearch().slice(first: true)
        if !query.isEmpty {
            if let found, !found.isEmpty {
                rows(found, open: false)
                InfoFoot(text: "找到 \(found.count) 位")
            } else if found != nil {
                note { Text(verbatim: "没有找到昵称里带「\(query)」的成员").font(.system(size: 13)).foregroundStyle(Theme.muted) }
            } else { note { Spinner() } }
        } else {
            let all = Contacts.ordered(list.items), waiting = list.loading || !list.loaded
            rows(all, open: list.error != nil || waiting || list.hasMore)
            if let e = list.error {
                note {
                    VStack(spacing: 6) {
                        Text(list.items.isEmpty ? "成员没有取到" : "后面的成员没有取到").font(.system(size: 13)).foregroundStyle(Theme.text2)
                        Text("原因：\(e)").font(.system(size: 12)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                        PushButton(title: "再试一次", height: 28, disabled: list.loading) { Task { await store.loadMembers(group.id, more: list.loaded) } }.environment(\.flatButtons, true)
                    }.padding(.horizontal, 20)
                }
            } else if waiting, all.isEmpty {
                // 第一页还没到：六行和真的一样高的骨架，到了只换里面。后面几页还是底下转圈
                Skeleton(.members(6)).overlay(alignment: .top) { VStack(spacing: 0) { ForEach(0..<5, id: \.self) { _ in Color.clear.frame(height: 52).overlay(alignment: .bottom) { CardLine(inset: 62) } } } }.slice(last: true)
            } else if waiting || list.hasMore {
                // 滚到这一行才取下一页；每取完一次换一个 id，它才会再出现一次
                note { HStack(spacing: 8) { Spinner(size: .line); Text("正在取成员…").font(.system(size: 12)).foregroundStyle(Theme.muted) } }
                    .id("more-\(list.turn)").onAppear { if !waiting { Task { await store.loadMembers(group.id, more: true) } } }
            } else if all.isEmpty {
                note { Text("这个群没有取到成员").font(.system(size: 13)).foregroundStyle(Theme.muted) }
            } else {
                // verbatim：人数上千时不加千分位，和头部的「1862 位成员」一个写法
                InfoFoot(text: "一共 \(list.items.count) 位，已经全部显示")
            }
        }
    }
    /// open：下面还接着一段，最后一行先不收圆角
    private func rows(_ l: [Member], open: Bool) -> some View {
        let end = open ? nil : l.last?.id
        return ForEach(l) { m in GroupInfoMemberRow(chat: group.id, member: m, last: m.id == end) }
    }
    private func note<V: View>(@ViewBuilder _ v: () -> V) -> some View { v().frame(maxWidth: .infinity, minHeight: 52).padding(.vertical, 6).slice(last: true) }
}

/// 成员那张卡的第一行：按昵称搜。搜索词在 ui.infoQuery：Esc 先清掉它，再按才返回
private struct InfoMemberSearch: View {
    @Environment(AppModel.self) private var app
    @FocusState private var typing: Bool
    /// 系统的输入框搭起来很慢，算在打开这一页的头一帧里会顿一下：滑的时候先画成一样的字，停稳了、点到了再换成真的
    @State private var live = false
    var body: some View {
        @Bindable var ui = app.ui
        let hint = Text("按昵称搜索成员").foregroundStyle(Theme.muted)
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.muted).frame(width: 36)
            if live || !ui.infoQuery.isEmpty { TextField("", text: $ui.infoQuery, prompt: hint).textFieldStyle(.plain).font(.system(size: 13.5)).focused($typing) }
            else { hint.font(.system(size: 13.5)).frame(maxWidth: .infinity, alignment: .leading) }
            if !ui.infoQuery.isEmpty { Button { ui.infoQuery = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 13)).foregroundStyle(Theme.faint).contentShape(.circle) }.buttonStyle(.plain).help("清空") }
        }.padding(.horizontal, 14).frame(height: 46).contentShape(.rect)
            .onTapGesture { if live { typing = true } else { live = true; DispatchQueue.main.async { typing = true } } }
            .task { try? await Task.sleep(for: .seconds(GroupInfoPage.slide)); live = true }
            .overlay(alignment: .bottom) { CardLine(inset: 62) }
    }
}

/// 成员的一行：点了开资料页，右键是对这个人能做的事
struct GroupInfoMemberRow: View {
    @Environment(AppModel.self) private var app
    let chat: String, member: Member, last: Bool
    @State private var hover = false
    var body: some View {
        let me = member.id == app.store.me, remark = app.local.data.remarks[member.id] ?? "", gag = app.store.silence(of: member.id, in: chat)
        Button { app.ui.profile = member.id } label: {
            HStack(spacing: 12) {
                PersonAvatar(uid: member.id, name: member.name, url: member.avatarURL, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.name(of: member.id, fallback: member.name)).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
                    // 正被禁言的写到什么时候；昵称让一让，免得挤成三行
                    if let gag { Text(GovernActions.tag(gag)).font(.system(size: 12)).foregroundStyle(Theme.crit).lineLimit(1) }
                    else if !remark.isEmpty, !member.nickname.isEmpty { Text("昵称：\(member.nickname)").font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1) }
                }
                Spacer(minLength: 6)
                if me { Tag(text: "我", tone: Theme.accentInk, fill: Theme.accentSoft) }
                if let t = Tag.role(member.role) { t }
            }.padding(.horizontal, 14).frame(height: 52).background(hover ? Theme.hover : .clear).contentShape(.rect)
                .overlay(alignment: .bottom) { if !last { CardLine(inset: 62) } }
        }.buttonStyle(.plain).onHover { hover = $0 }.contextMenu { MemberAction.menu(member, in: chat, app) }.slice(last: last)
    }
}
