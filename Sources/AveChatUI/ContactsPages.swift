import SwiftUI
import ChatCore

/// 通讯录右边的整页：上面一条标题，下面居中的一列内容
struct ContactsPage<Trailing: View, Content: View>: View {
    let title: String
    var subtitle = ""
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                VStack(spacing: 1) {
                    Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                    if !subtitle.isEmpty { Text(subtitle).font(.system(size: 11.5)).foregroundStyle(Theme.muted) }
                }
                HStack { Spacer(); trailing() }.padding(.trailing, 16)
            }.frame(height: 52)
            ScrollView { VStack(alignment: .leading, spacing: 8) { content() }.frame(maxWidth: 600).padding(.horizontal, 28).padding(.top, 8).padding(.bottom, 36).frame(maxWidth: .infinity) }
                // 系统设成「始终显示滚动条」时滚动条会占掉一条宽度，内容就和上面的标题对不齐了
                .scrollIndicators(.never)
        }
    }
}
extension ContactsPage where Trailing == EmptyView {
    init(title: String, subtitle: String = "", @ViewBuilder content: @escaping () -> Content) { self.init(title: title, subtitle: subtitle, trailing: { EmptyView() }, content: content) }
}

// MARK: - 一个人

struct ContactsPersonPage: View {
    @Environment(AppModel.self) private var app
    let uid: String
    @State private var remark = ""
    @State private var more = false
    @FocusState private var editing: Bool

    var body: some View {
        let store = app.store, local = app.local.data, p = store.people[uid]
        let name = app.name(of: uid), nick = p?.name ?? "", saved = local.remarks[uid] ?? ""
        let starred = local.starredPeople.contains(uid), blocked = local.blockedPeople.contains(uid), me = uid == store.me
        let shared = Contacts.shared(p, store.groups)
        ContactsPage(title: "个人资料") {
            VStack(spacing: 7) {
                PersonAvatar(uid: uid, size: 96)
                HStack(spacing: 6) {
                    Text(name).font(.system(size: 21, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                    if me { Tag(text: "这是你", tone: Theme.accentInk, fill: Theme.accentSoft) }
                    if blocked { Tag(text: "已屏蔽", tone: Theme.crit, fill: Theme.crit.opacity(0.12)) }
                }.padding(.top, 6)
                if !saved.isEmpty, !nick.isEmpty { Text("昵称：\(nick)").font(.system(size: 13)).foregroundStyle(Theme.text2) }
                IDLine(id: uid, size: 12.5)
            }.frame(maxWidth: .infinity).padding(.top, 14)

            HStack(spacing: 14) {
                if !me {
                    ActionCircle(icon: "bubble.left.fill", title: "发消息") { PersonActions.message(uid, app) }
                    ActionCircle(icon: "at", title: "@TA") { PersonActions.mention(uid, app) }
                    ActionCircle(icon: starred ? "star.fill" : "star", title: starred ? "已星标" : "星标", active: starred) { PersonActions.toggleStar(uid, app) }
                }
                ActionCircle(icon: "doc.on.doc", title: "复制账号") { PersonActions.copyID(uid, app) }
                if !me {
                    ActionCircle(icon: "ellipsis", title: "更多", active: more) { more.toggle() }.moreAnchor()
                }
            }.frame(maxWidth: .infinity).padding(.top, 14).padding(.bottom, 14)

            if !me {
                GroupTitle(text: "备注名") { Tag.local }
                HStack(spacing: 8) {
                    TextField("", text: $remark, prompt: Text(nick.isEmpty ? "给 TA 起个备注名" : "给「\(nick)」起个备注名").foregroundStyle(Theme.faint)).textFieldStyle(.plain).font(.system(size: 14)).focused($editing).onSubmit(save).onExitCommand { remark = saved; editing = false }
                    if remark.trimmingCharacters(in: .whitespaces) != saved { Button("保存", action: save).buttonStyle(.plain).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.accentInk) }
                    else if !saved.isEmpty { Button { remark = ""; save() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.faint) }.buttonStyle(.plain).help("去掉备注名") }
                }.padding(.horizontal, 14).frame(height: 44).card()
                Text("备注名只保存在这台电脑上，别人看不到；有备注时列表和聊天里都显示备注。").font(.system(size: 11.5)).foregroundStyle(Theme.muted).padding(.horizontal, 14).padding(.bottom, 12)
            }

            GroupTitle(text: me ? "你在的群（\(Contacts.groups(store.groups, .all).count)）" : "共同的群（\(shared.count)）") { EmptyView() }
            VStack(spacing: 0) {
                let list = me ? Contacts.groups(store.groups, .all).map { (group: $0, role: $0.role) } : shared
                if list.isEmpty { Text("还没有见到和 TA 共同的群").font(.system(size: 13)).foregroundStyle(Theme.muted).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).frame(height: 46) }
                ForEach(Array(list.enumerated()), id: \.element.group.id) { i, it in
                    if i > 0 { CardLine(inset: 61) }
                    CardRow(action: { app.open(it.group.id) }) {
                        Avatar(name: it.group.name, key: it.group.id, path: store.mediaPath(it.group.avatarURL), size: 36)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(it.group.name).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
                            Text(Contacts.memberCount(it.group.memberCount)).font(.system(size: 12)).foregroundStyle(Theme.muted)
                        }
                        Spacer(minLength: 8)
                        Tag.role(it.role) ?? Tag(text: "成员")
                        Image(systemName: "chevron.right").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Theme.faint)
                    }
                }
            }.card().clipShape(.rect(cornerRadius: 14))
            if !me { Text("只算已经见到过 TA 的群：TA 在群里发过言，或者出现在已经取到的成员列表里。").font(.system(size: 11.5)).foregroundStyle(Theme.muted).padding(.horizontal, 14).padding(.bottom, 12) }

            GroupTitle("其他").padding(.top, me ? 12 : 0)
            VStack(spacing: 0) {
                infoRow("最后发言", Contacts.when(p?.lastSeenAt ?? 0))
                CardLine()
                infoRow("昵称", nick.isEmpty ? "—" : nick)
                CardLine()
                infoRow("账号", uid, mono: true)
            }.card()
            Text("「最后发言」只看这台电脑已经取到的消息，更早的没有算进来。").font(.system(size: 11.5)).foregroundStyle(Theme.muted).padding(.horizontal, 14)
        }
        .moreMenu(isPresented: $more, width: 236) {
            MoreRow(icon: blocked ? "hand.raised.slash" : "hand.raised", title: blocked ? "取消屏蔽" : "屏蔽", tag: .local, danger: !blocked) { more = false; PersonActions.toggleBlock(uid, app) }
            MoreRow(icon: "exclamationmark.bubble", title: "举报", tag: .demo) { more = false; app.demoOnly("举报") }
            Text("屏蔽只是在这台电脑上做个记号，对方不知道，群里也照常能看到 TA。").font(.system(size: 11)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 4)
        }
        .onAppear { remark = saved }
        .onChange(of: saved) { _, s in if !editing { remark = s } }
    }
    private func save() { PersonActions.saveRemark(uid, remark, app); remark = app.local.data.remarks[uid] ?? ""; editing = false }
    private func infoRow(_ k: String, _ v: String, mono: Bool = false) -> some View {
        HStack { Text(k).font(.system(size: 13.5)).foregroundStyle(Theme.text); Spacer(minLength: 12); Text(v).font(mono ? .system(size: 12.5).monospaced() : .system(size: 13.5)).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle).textSelection(.enabled) }.padding(.horizontal, 14).frame(height: 42)
    }
}

// MARK: - 群聊

struct ContactsGroupsPage: View {
    @Environment(AppModel.self) private var app
    @State private var kind = Contacts.GroupKind.all.rawValue
    var body: some View {
        let store = app.store, k = Contacts.GroupKind(rawValue: kind) ?? .all
        let list = Contacts.groups(store.groups, k), total = Contacts.groups(store.groups, .all).count
        ContactsPage(title: "群聊", subtitle: "你在 \(total) 个群里") {
            PillTabs(items: Contacts.GroupKind.allCases.map { c in (id: c.rawValue, title: "\(c.title) \(Contacts.groups(store.groups, c).count)") }, selection: $kind).padding(.bottom, 8)
            if list.isEmpty { EmptyNote(icon: "person.3", title: k == .managed ? "没有你管理的群" : "这里没有群").frame(height: 220) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 10)], spacing: 10) {
                ForEach(list) { g in GroupTile(group: g) }
            }
        }
    }
}

private struct GroupTile: View {
    @Environment(AppModel.self) private var app
    let group: ChatGroup
    @State private var hover = false
    var body: some View {
        let local = app.local, n = app.store.unread(group)
        Button { app.open(group.id) } label: {
            HStack(spacing: 11) {
                Avatar(name: group.name, key: group.id, path: app.store.mediaPath(group.avatarURL), size: 46)
                VStack(alignment: .leading, spacing: 4) {
                    Text(group.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                    HStack(spacing: 6) {
                        Tag.role(group.role) ?? Tag(text: "成员")
                        Text(Contacts.memberCount(group.memberCount)).font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
                        if local.isPinned(group.id) { Image(systemName: "pin.fill").font(.system(size: 9.5)).foregroundStyle(Theme.faint).help("已置顶（仅本机）") }
                        if local.isMuted(group.id) { Image(systemName: "bell.slash.fill").font(.system(size: 9.5)).foregroundStyle(Theme.faint).help("免打扰（仅本机）") }
                    }
                }
                Spacer(minLength: 0)
                if n > 0 { Badge(count: n, muted: local.isMuted(group.id)) }
            }.padding(.horizontal, 12).frame(height: 70).background(hover ? Theme.hover : Theme.card, in: .rect(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.line, lineWidth: 0.5)).contentShape(.rect)
        }.buttonStyle(.plain).onHover { hover = $0 }.help("打开这个群")
    }
}

// MARK: - 星标联系人

struct ContactsStarredPage: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let store = app.store, local = app.local.data
        let list = Contacts.entries(people: store.people.filter { local.starredPeople.contains($0.key) }, remarks: local.remarks, me: "", groups: Contacts.groupIDs(store.groups))
        // 星标过、但这次打开还没见到的人：只有账号，也照样列出来
        let unseen = local.starredPeople.subtracting(list.map(\.id)).sorted()
        let rows: [(id: String, name: String, sub: String)] = list.map { (id: $0.id, name: $0.name, sub: "\($0.shared) 个共同的群") } + unseen.map { (id: $0, name: $0, sub: "这次还没有见到 TA") }
        ContactsPage(title: "星标联系人", subtitle: local.starredPeople.isEmpty ? "" : "\(local.starredPeople.count) 人") {
            if local.starredPeople.isEmpty {
                EmptyNote(icon: "star", title: "还没有星标联系人", detail: "在一个人的资料页点「星标」，TA 就会出现在这里").frame(height: 260)
            } else {
                GroupTitle(text: "你加了星标的人") { Tag.local }
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, it in
                        if i > 0 { CardLine(inset: 65) }
                        CardRow(height: 58, action: { app.ui.contact = it.id }) {
                            PersonAvatar(uid: it.id, size: 40)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(it.name).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
                                Text(it.sub).font(.system(size: 12)).foregroundStyle(Theme.muted)
                            }
                            Spacer(minLength: 46)
                            Image(systemName: "chevron.right").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Theme.faint)
                        }
                        .overlay(alignment: .trailing) { IconButton(icon: "star.slash", help: "取消星标", size: 30) { PersonActions.toggleStar(it.id, app) }.padding(.trailing, 34) }
                    }
                }.card().clipShape(.rect(cornerRadius: 14))
                Text("星标只保存在这台电脑上，别人看不到，换一台电脑也没有。").font(.system(size: 11.5)).foregroundStyle(Theme.muted).padding(.horizontal, 14)
            }
        }
    }
}

// MARK: - 收藏的消息

struct ContactsSavedPage: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let saved = app.local.data.saved
        ContactsPage(title: "收藏的消息", subtitle: saved.isEmpty ? "" : "\(saved.count) 条") {
            if saved.isEmpty {
                EmptyNote(icon: "bookmark", title: "还没有收藏的消息", detail: "在聊天里右键一条消息，选「收藏」").frame(height: 260)
            } else {
                GroupTitle(text: "新收藏的在前") { Tag.local }
                ForEach(saved) { s in SavedCard(item: s) }
                Text("收藏只保存在这台电脑上。点一条可以回到原来的位置；太早的消息可能取不到。").font(.system(size: 11.5)).foregroundStyle(Theme.muted).padding(.horizontal, 14).padding(.top, 4)
            }
        }
    }
}

private struct SavedCard: View {
    @Environment(AppModel.self) private var app
    let item: LocalData.Saved
    @State private var hover = false
    var body: some View {
        let g = app.store.group(item.chat)
        Button(action: open) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 7) {
                    Avatar(name: g?.name ?? "—", key: item.chat, path: app.store.mediaPath(g?.avatarURL ?? ""), size: 20)
                    Text(g?.name ?? "—").font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.text2).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(Contacts.when(item.at)).font(.system(size: 11.5).monospacedDigit()).foregroundStyle(Theme.muted).padding(.trailing, 30)
                }.frame(height: 26)
                Text(item.name.isEmpty ? "—" : item.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.accentInk).lineLimit(1)
                Text(item.text.isEmpty ? "[消息]" : item.text).font(.system(size: 13.5)).foregroundStyle(Theme.text).lineSpacing(2).lineLimit(4).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
            }.padding(.leading, 14).padding(.trailing, 8).padding(.top, 8).padding(.bottom, 12).background(hover ? Theme.hover : Theme.card, in: .rect(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.line, lineWidth: 0.5)).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { hover = $0 }.help("回到这条消息")
        // 按钮不能套按钮：「取消收藏」叠在卡片右上角
        .overlay(alignment: .topTrailing) {
            Button { app.local.toggleSaved(item); app.toast("已取消收藏") } label: { Image(systemName: "bookmark.slash").font(.system(size: 12.5)).foregroundStyle(Theme.muted).frame(width: 26, height: 26).contentShape(.rect) }.buttonStyle(.plain).help("取消收藏").padding(.top, 8).padding(.trailing, 8)
        }
    }
    /// 回到原来的位置。已经在本机删除、或者已被撤回的消息在聊天里没有那一行可跳：只说明，不切到聊天页（切过去画面不动，像点了没反应）
    private func open() {
        guard app.store.group(item.chat) != nil else { app.toast("这个群已经不在你的列表里了"); return }
        if let why = Contacts.gone(item.seq, in: app.store.conversations[item.chat]?.messages ?? [], hidden: app.local.data.hiddenMessages[item.chat] ?? []) { app.toast(why); return }
        app.ui.tab = .chats; app.jump(to: item.seq, in: item.chat)
    }
}

// MARK: - 新的朋友（演示）

struct ContactsNewPage: View {
    @Environment(AppModel.self) private var app
    /// 只为了让人看到这一页做出来大概的样子：名字是编的，按钮点了只提示「演示」
    private static let samples: [(name: String, note: String)] = [("示例申请人 一", "我是通过「示例群」找到你的"), ("示例申请人 二", "你好，想请教一个问题"), ("示例申请人 三", "已经通过")]
    var body: some View {
        ContactsPage(title: "新的朋友", trailing: { Tag.demo }) {
            VStack(spacing: 8) {
                Image(systemName: "person.badge.plus").font(.system(size: 30, weight: .light)).foregroundStyle(Theme.warn)
                Text("这一页是演示").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
                Text("现在的接口只有「群」和「群成员」，没有好友关系，所以加好友、好友申请、通过和拒绝都还做不了。要等有这些接口：好友列表、发起申请、申请列表、通过 / 拒绝。").font(.system(size: 13)).foregroundStyle(Theme.text2).lineSpacing(3).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }.padding(.horizontal, 22).padding(.vertical, 20).frame(maxWidth: .infinity).background(Theme.warnSoft, in: .rect(cornerRadius: 14)).padding(.bottom, 12)

            GroupTitle(text: "做出来大概是这样") { Tag.demo }
            VStack(spacing: 0) {
                ForEach(Array(Self.samples.enumerated()), id: \.offset) { i, s in
                    if i > 0 { CardLine(inset: 65) }
                    HStack(spacing: 11) {
                        Avatar(name: s.name, key: "sample-\(i)", path: nil, size: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.name).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.text)
                            Text(s.note).font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        if i == 2 { Text("已添加").font(.system(size: 12.5)).foregroundStyle(Theme.faint) } else {
                            Button("拒绝") { app.demoOnly("好友申请") }.buttonStyle(.plain).font(.system(size: 12.5)).foregroundStyle(Theme.text2).padding(.horizontal, 12).frame(height: 28).background(Theme.chip, in: .capsule)
                            Button("通过") { app.demoOnly("好友申请") }.buttonStyle(.plain).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white).padding(.horizontal, 12).frame(height: 28).background(Theme.accent, in: .capsule)
                        }
                    }.padding(.horizontal, 14).frame(height: 58)
                }
            }.card().opacity(0.8)
            Text("上面三行是编的样例，不是真的申请。").font(.system(size: 11.5)).foregroundStyle(Theme.muted).padding(.horizontal, 14)
        }
    }
}
