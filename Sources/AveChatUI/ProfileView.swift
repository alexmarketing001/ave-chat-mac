import SwiftUI
import ChatCore

/// 一个人的资料，占满右边整个内容区：返回、大头像、名字、一排圆按钮，下面几张白卡。
/// 点消息里的头像和名字、群成员、「查看发送人」、通讯录里的好友，看到的都是这同一页
struct PersonPage: View {
    @Environment(AppModel.self) private var app
    let uid: String
    /// 从别处点进来的有返回；在通讯录里选中好友时没有
    var back: (() -> Void)? = nil
    @State private var remark = ""
    @State private var more = false
    @State private var head = PageHead()
    @State private var face = FaceDrop()
    @State private var shelf = PersonShelf()
    /// 下半截停在哪一栏：共同的群 / TA 发过的图片、文件、链接、语音
    @State private var tab = "groups"
    @FocusState private var editing: Bool

    var body: some View {
        let store = app.store, local = app.local.data, p = store.people[uid]
        let me = uid == store.me, nick = me && (p?.name ?? "").isEmpty ? store.myName : (p?.name ?? ""), saved = local.remarks[uid] ?? ""
        let name = me && saved.isEmpty && !nick.isEmpty ? nick : app.name(of: uid)
        let starred = local.starredPeople.contains(uid), blocked = local.blockedPeople.contains(uid)
        let line = under(me: me, nick: nick, saved: saved, blocked: blocked, seen: p?.lastSeenAt ?? 0)
        let groups: [(group: ChatGroup, role: String)] = me ? Contacts.groups(store.groups, .all).map { ($0, $0.role) } : Contacts.shared(p, store.groups)
        ScrollView {
            VStack(spacing: 0) {
                FaceStage(drop: face, path: store.mediaPath(p?.avatarURL ?? ""), from: ViewSource(uid: uid, name: name)) {
                    PersonAvatar(uid: uid, name: nick, size: FaceDropMath.size).peeks(person: uid, name: nick, size: FaceDropMath.size)
                }.tucksAway().padding(.top, FaceDropMath.top)
                HStack(spacing: 6) {
                    Text(name).font(.system(size: 20, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
                    if starred { Image(systemName: "star.fill").font(.system(size: 12)).foregroundStyle(Color(red: 0.96, green: 0.68, blue: 0.10)).help("星标（仅本机）") }
                }.headName(head).padding(.top, 14)
                Text(line).font(.system(size: 13)).foregroundStyle(Theme.muted).lineLimit(1).headSub(head).padding(.top, 4)

                GlassGroup(spacing: 8) { HStack(spacing: 20) {
                    if me { ActionCircle(icon: "doc.on.doc.fill", title: "复制账号") { PersonActions.copyID(uid, app) } } else {
                        ActionCircle(icon: "bubble.left.fill", title: "发消息") { PersonActions.message(uid, app) }
                        ActionCircle(icon: "at", title: "@TA") { PersonActions.mention(uid, app) }
                        ActionCircle(icon: blocked ? "hand.raised.slash.fill" : "minus.circle.fill", title: blocked ? "取消屏蔽" : "屏蔽") { PersonActions.toggleBlock(uid, app) }
                        ActionCircle(icon: "ellipsis", title: "更多") { more.toggle() }.moreAnchor()
                    }
                } }.tucksAway().padding(.top, 20)

                VStack(alignment: .leading, spacing: 0) {
                    field("账号") {
                        Button { PersonActions.copyID(uid, app) } label: { Text(uid).font(.system(size: 14)).foregroundStyle(Theme.accentInk).lineLimit(1).truncationMode(.middle).contentShape(.rect) }.buttonStyle(.plain).help("点一下复制")
                    }
                    if !me {
                        CardLine(inset: 16)
                        field("备注", tag: .local) {
                            HStack(spacing: 8) {
                                TextField("", text: $remark, prompt: Text("没有备注，点这里写").foregroundStyle(Theme.faint)).textFieldStyle(.plain).font(.system(size: 14)).foregroundStyle(Theme.text).focused($editing).onSubmit(save).onExitCommand { remark = saved; editing = false }
                                if remark.trimmingCharacters(in: .whitespaces) != saved { PushButton(title: "保存", kind: .main, height: 26, flat: true, action: save).padding(.vertical, -5) }
                            }
                        }
                    }
                }.whiteCard().padding(.top, 24)

                if !me, Contacts.direct(with: uid, store.groups) == nil {
                    Button { app.demoOnly("加好友") } label: {
                        HStack(spacing: 8) { Text("加为好友").font(.system(size: 14)).foregroundStyle(Theme.accentInk); Tag.demo; Spacer() }.padding(.horizontal, 16).frame(height: 44).contentShape(.rect)
                    }.buttonStyle(.plain).whiteCard().padding(.top, 14)
                }

                PersonShared(uid: uid, me: me, groups: groups, shelf: shelf, tab: $tab)
            }
            .frame(maxWidth: 620).padding(.horizontal, 24).padding(.bottom, 40).frame(maxWidth: .infinity).headTop().headContent(head).faceDrop(face)
        }
        .faceRoom(face)
        .scrollIndicators(.never)
        .overlay(alignment: .top) { PageHeadBar(head: head, title: name, line: line) }
        .overlay(alignment: .topLeading) {
            if let back { PageBack(action: back) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.page)
        .moreMenu(isPresented: $more, width: 220) {
            MoreRow(icon: starred ? "star.slash" : "star", title: starred ? "取消星标" : "星标", tag: .local) { more = false; PersonActions.toggleStar(uid, app) }
            MoreRow(icon: "doc.on.doc", title: "复制账号") { more = false; PersonActions.copyID(uid, app) }
            MoreRow(icon: "exclamationmark.bubble", title: "举报", tag: .demo) { more = false; app.demoOnly("举报") }
        }
        .onAppear { remark = saved }
        // 从成员的右键菜单点「改备注」来的：停稳了光标直接落进去
        .task {
            guard app.ui.remarkFor == uid else { return }
            app.ui.remarkFor = nil
            try? await Task.sleep(for: .seconds(GroupInfoPage.slide)); if !Task.isCancelled { editing = true }
        }
        // 手里的消息多了少了再找一遍。先等一等：滑进来的那一下不抢，连着来消息也只找最后一次
        .task(id: Seen(uid: uid, count: store.conversations.values.reduce(0) { $0 + $1.messages.count }, hidden: local.hiddenMessages.values.reduce(0) { $0 + $1.count })) {
            try? await Task.sleep(for: .seconds(shelf.finds == .init() ? 0.1 : 0.5)); if !Task.isCancelled { await shelf.look(uid, app) }
        }
        .onChange(of: saved) { _, s in if !editing { remark = s } }
    }
    private struct Seen: Hashable { var uid: String, count: Int, hidden: Int }
    private func under(me: Bool, nick: String, saved: String, blocked: Bool, seen: Int) -> String {
        if me { return "这是你" }
        var a: [String] = []
        if blocked { a.append("已屏蔽（仅本机）") }
        if !saved.isEmpty, !nick.isEmpty { a.append("昵称：\(nick)") }
        if seen > 0 { a.append("最后发言 \(Contacts.when(seen))") }
        return a.isEmpty ? "还没有见到 TA 发言" : a.joined(separator: " · ")
    }
    private func save() { PersonActions.saveRemark(uid, remark, app); remark = app.local.data.remarks[uid] ?? ""; editing = false }
    private func field<V: View>(_ label: String, tag: Tag? = nil, @ViewBuilder _ value: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 5) { HStack(spacing: 6) { Text(label).font(.system(size: 12.5)).foregroundStyle(Theme.muted); if let tag { tag } }; value() }
            .padding(.horizontal, 16).padding(.vertical, 11).frame(maxWidth: .infinity, alignment: .leading)
    }
}

private extension View { func whiteCard() -> some View { background(Theme.card).clipShape(.rect(cornerRadius: 18)) } }
