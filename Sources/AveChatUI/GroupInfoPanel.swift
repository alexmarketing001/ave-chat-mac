import SwiftUI
import ChatCore

/// 聊天区右边滑出来的群资料：头像、名字、群号、一排操作，下面分栏看成员 / 图片和视频 / 文件 / 链接。
/// 私聊时显示对方的资料，没有成员这一栏
struct GroupInfoPanel: View {
    @Environment(AppModel.self) private var app
    let group: ChatGroup
    @State private var more = false
    // 成员搜索的状态放在这一层：下面的列表是懒加载的，滚远了里面的状态会丢
    @State private var query = ""
    @State private var found: [Member]?

    private static let tabs: [(id: String, title: String)] = [("members", "成员"), ("media", "图片和视频"), ("files", "文件"), ("links", "链接")]

    var body: some View {
        @Bindable var ui = app.ui
        let tabs = group.isDirect ? Array(Self.tabs.dropFirst()) : Self.tabs
        let tab = tabs.contains { $0.id == ui.inspectorTab } ? ui.inspectorTab : tabs[0].id
        VStack(spacing: 0) {
            ZStack {
                Text(group.isDirect ? "对方的资料" : "群资料").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                HStack { Spacer(); IconButton(icon: "xmark", help: "关闭", size: 30) { ui.inspector = false } }.padding(.trailing, 12)
            }.frame(height: 52)
            ScrollView {
                LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                    if group.isDirect { directHeader } else { groupHeader }
                    actions
                    Section {
                        switch tab {
                        case "media": GroupInfoMedia(group: group)
                        case "files": GroupInfoFiles(group: group)
                        case "links": GroupInfoLinks(group: group)
                        default: members
                        }
                    } header: {
                        PillTabs(items: tabs, selection: Binding(get: { tab }, set: { ui.inspectorTab = $0 })).frame(maxWidth: .infinity).padding(.vertical, 9).background(Theme.card)
                            .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 0.5) }
                    }
                }.padding(.bottom, 20)
            }
            // 系统设成「始终显示滚动条」时滚动条会占掉一条宽度，上面的头像就和标题对不齐了
            .scrollIndicators(.never)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.card)
        .moreMenu(isPresented: $more) { moreItems }
        // 侧栏开着换群时这个视图不重建：上一个群搜的字、结果、「更多」小菜单不能带到新群
        .onChange(of: group.id) { query = ""; found = nil; more = false }
        .task(id: "\(group.id)|\(tab)") { if tab == "members", !group.isDirect { await app.store.loadMembers(group.id) } }
        // 防抖：停下 0.3 秒再去搜，打字过程中不发请求
        .task(id: "\(group.id)|\(query)") {
            let q = query.trimmingCharacters(in: .whitespaces)
            guard !q.isEmpty else { found = nil; return }
            found = nil
            try? await Task.sleep(for: .milliseconds(300)); if Task.isCancelled { return }
            let r = await app.store.searchMembers(group.id, keyword: q)
            if !Task.isCancelled { found = Contacts.ordered(r) }
        }
    }

    // MARK: 头部

    private var groupHeader: some View {
        VStack(spacing: 6) {
            Avatar(name: group.name, key: group.id, path: app.store.mediaPath(group.avatarURL), size: 80).padding(.top, 6)
            Text(group.name).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.text).multilineTextAlignment(.center).lineLimit(3).padding(.top, 6)
            HStack(spacing: 5) { Text("群号").font(.system(size: 12)).foregroundStyle(Theme.muted); IDLine(id: group.id) }
            Text("\(Contacts.memberCount(group.memberCount)) · 我是\(Contacts.roleName(group.role))").font(.system(size: 12.5)).foregroundStyle(Theme.text2)
        }.padding(.horizontal, 20).frame(maxWidth: .infinity)
    }

    private var directHeader: some View {
        let uid = group.peerID, p = app.store.people[uid], remark = app.local.data.remarks[uid] ?? ""
        return VStack(spacing: 6) {
            PersonAvatar(uid: uid, name: group.name, url: group.avatarURL, size: 80).padding(.top, 6)
            HStack(spacing: 6) { Text(app.name(of: uid, fallback: group.name)).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1); Tag(text: "私聊 · 演示", tone: Theme.warn, fill: Theme.warnSoft) }.padding(.top, 6)
            if !remark.isEmpty, let nick = p?.name, !nick.isEmpty { Text("昵称：\(nick)").font(.system(size: 12.5)).foregroundStyle(Theme.text2) }
            if uid.isEmpty { Text("账号 —").font(.system(size: 12)).foregroundStyle(Theme.muted) } else { IDLine(id: uid) }
            Text("共同的群 \(Contacts.shared(p, app.store.groups).count) 个 · 最后发言 \(Contacts.when(p?.lastSeenAt ?? 0))").font(.system(size: 12)).foregroundStyle(Theme.muted)
            if !uid.isEmpty {
                Button { PersonActions.showFull(uid, app) } label: { HStack(spacing: 4) { Text("查看完整资料"); Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)) }.font(.system(size: 12.5)).foregroundStyle(Theme.accentInk).contentShape(.rect) }.buttonStyle(.plain).padding(.top, 2)
            }
        }.padding(.horizontal, 20).frame(maxWidth: .infinity)
    }

    private var actions: some View {
        let local = app.local, muted = local.isMuted(group.id), pinned = local.isPinned(group.id)
        return VStack(spacing: 9) {
            HStack(spacing: 10) {
                ActionCircle(icon: muted ? "bell.slash.fill" : "bell.slash", title: muted ? "已免打扰" : "免打扰", active: muted) { local.toggleMute(group.id); if !muted { app.localOnly("免打扰") } }
                ActionCircle(icon: pinned ? "pin.fill" : "pin", title: pinned ? "已置顶" : "置顶", active: pinned) { local.togglePin(group.id); if !pinned { app.localOnly("置顶") } }
                ActionCircle(icon: "magnifyingglass", title: "搜索") { app.ui.chatSearch = "" }
                ActionCircle(icon: "ellipsis", title: "更多", active: more) { more.toggle() }.moreAnchor()
            }
            HStack(spacing: 5) { Tag.local; Text("免打扰、置顶只保存在这台电脑上").font(.system(size: 11)).foregroundStyle(Theme.muted) }
        }.padding(.top, 16).padding(.bottom, 12).frame(maxWidth: .infinity)
    }

    /// 「更多」里的几项：标为未读、归档只存在这台电脑上；退出、解散没有接口，只说明
    @ViewBuilder private var moreItems: some View {
        let local = app.local, archived = local.isArchived(group.id), marked = local.data.unreadMarks.contains(group.id)
        MoreRow(icon: marked ? "envelope.open" : "envelope.badge", title: marked ? "取消「标为未读」" : "标为未读", tag: .local) { more = false; local.data.unreadMarks.formSymmetricDifference([group.id]); if !marked { app.localOnly("标为未读") } }
        MoreRow(icon: archived ? "tray.and.arrow.up" : "archivebox", title: archived ? "取消归档" : "归档", tag: .local) { more = false; local.toggleArchive(group.id); if !archived { app.localOnly("归档") } }
        Rectangle().fill(Theme.line2).frame(height: 0.5).padding(.vertical, 4).padding(.horizontal, 6)
        MoreRow(icon: "rectangle.portrait.and.arrow.right", title: group.isDirect ? "删除这个私聊" : "退出群", tag: .demo, danger: true, disabled: true) { more = false; app.demoOnly(group.isDirect ? "删除私聊" : "退出群") }
        if !group.isDirect { MoreRow(icon: "trash", title: "解散群", tag: .demo, danger: true, disabled: true) { more = false; app.demoOnly("解散群") } }
        Text(group.isDirect ? "删除私聊还没有接口，点了不会有任何变化。" : "退出群、解散群还没有接口，点了不会有任何变化；解散群本来也只有群主能做。").font(.system(size: 11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 4)
    }

    // MARK: 成员

    @ViewBuilder private var members: some View {
        let store = app.store, list = store.members[group.id] ?? MemberList(), searching = !query.trimmingCharacters(in: .whitespaces).isEmpty
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Theme.muted)
            TextField("", text: $query, prompt: Text("按昵称搜索成员").foregroundStyle(Theme.faint)).textFieldStyle(.plain).font(.system(size: 13)).onExitCommand { query = "" }
            if !query.isEmpty { Button { query = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(Theme.faint) }.buttonStyle(.plain).help("清空") }
        }.padding(.horizontal, 12).frame(height: 30).background(Theme.chip, in: .capsule).padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 6)

        if searching {
            if let found {
                ForEach(found) { m in GroupInfoMemberRow(member: m, group: group) }
                Text(verbatim: found.isEmpty ? "没有找到昵称里带「\(query.trimmingCharacters(in: .whitespaces))」的成员" : "找到 \(found.count) 位").font(.system(size: 12)).foregroundStyle(Theme.muted).frame(maxWidth: .infinity).padding(.vertical, 14)
            } else { ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.vertical, 18) }
        } else {
            ForEach(Contacts.ordered(list.items)) { m in GroupInfoMemberRow(member: m, group: group) }
            if let e = list.error {
                VStack(spacing: 6) {
                    Text(list.items.isEmpty ? "成员没有取到" : "后面的成员没有取到").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text2)
                    Text("原因：\(e)").font(.system(size: 12)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                    Button("再试一次") { Task { await store.loadMembers(group.id, more: list.loaded) } }.controlSize(.small).disabled(list.loading)
                }.frame(maxWidth: .infinity).padding(.horizontal, 20).padding(.vertical, 18)
            } else if list.loading || !list.loaded {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("正在取成员…").font(.system(size: 12)).foregroundStyle(Theme.muted) }.frame(maxWidth: .infinity).padding(.vertical, 16)
            } else if list.hasMore {
                // 滚到这一行才取下一页；每一页换一个 id，下一页取完后它才会再出现一次
                Color.clear.frame(height: 28).id("more-\(list.page)").onAppear { Task { await store.loadMembers(group.id, more: true) } }
            } else {
                // verbatim：人数上千时不加千分位，和头部的「1862 位成员」一个写法
                Text(verbatim: list.items.isEmpty ? "这个群没有取到成员" : "一共 \(list.items.count) 位，已经全部显示").font(.system(size: 12)).foregroundStyle(Theme.muted).frame(maxWidth: .infinity).padding(.vertical, 14)
            }
        }
    }
}

/// 成员的一行：点了开资料卡
struct GroupInfoMemberRow: View {
    @Environment(AppModel.self) private var app
    let member: Member, group: ChatGroup
    @State private var hover = false
    var body: some View {
        let me = member.id == app.store.me, remark = app.local.data.remarks[member.id] ?? ""
        Button { app.ui.profile = member.id } label: {
            HStack(spacing: 10) {
                PersonAvatar(uid: member.id, name: member.name, url: member.avatarURL, size: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text(app.name(of: member.id, fallback: member.name)).font(.system(size: 13.5, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
                    if !remark.isEmpty, !member.nickname.isEmpty { Text("昵称：\(member.nickname)").font(.system(size: 11.5)).foregroundStyle(Theme.muted).lineLimit(1) }
                }
                Spacer(minLength: 6)
                if me { Tag(text: "我", tone: Theme.accentInk, fill: Theme.accentSoft) }
                if let t = Tag.role(member.role) { t }
            }.padding(.horizontal, 10).frame(height: 48).background(hover ? Theme.hover : .clear, in: .rect(cornerRadius: 10)).contentShape(.rect)
        }.buttonStyle(.plain).onHover { hover = $0 }.padding(.horizontal, 6).help("看 TA 的资料")
    }
}
