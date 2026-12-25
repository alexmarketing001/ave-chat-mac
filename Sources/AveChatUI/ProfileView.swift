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
    @FocusState private var editing: Bool

    var body: some View {
        let store = app.store, local = app.local.data, p = store.people[uid]
        let me = uid == store.me, nick = me && (p?.name ?? "").isEmpty ? store.myName : (p?.name ?? ""), saved = local.remarks[uid] ?? ""
        let name = me && saved.isEmpty && !nick.isEmpty ? nick : app.name(of: uid)
        let starred = local.starredPeople.contains(uid), blocked = local.blockedPeople.contains(uid)
        let groups: [(group: ChatGroup, role: String)] = me ? Contacts.groups(store.groups, .all).map { ($0, $0.role) } : Contacts.shared(p, store.groups)
        ScrollView {
            VStack(spacing: 0) {
                PersonAvatar(uid: uid, name: nick, size: 108).padding(.top, 26)
                HStack(spacing: 6) {
                    Text(name).font(.system(size: 20, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
                    if starred { Image(systemName: "star.fill").font(.system(size: 12)).foregroundStyle(Color(red: 0.96, green: 0.68, blue: 0.10)).help("星标（仅本机）") }
                }.padding(.top, 14)
                Text(under(me: me, nick: nick, saved: saved, blocked: blocked, seen: p?.lastSeenAt ?? 0)).font(.system(size: 13)).foregroundStyle(Theme.muted).lineLimit(1).padding(.top, 4)

                HStack(spacing: 20) {
                    if me { RoundAction(icon: "doc.on.doc.fill", title: "复制账号") { PersonActions.copyID(uid, app) } } else {
                        RoundAction(icon: "bubble.left.fill", title: "发消息") { PersonActions.message(uid, app) }
                        RoundAction(icon: "at", title: "@TA") { PersonActions.mention(uid, app) }
                        RoundAction(icon: blocked ? "hand.raised.slash.fill" : "minus.circle.fill", title: blocked ? "取消屏蔽" : "屏蔽") { PersonActions.toggleBlock(uid, app) }
                        RoundAction(icon: "ellipsis", title: "更多") { more.toggle() }.moreAnchor()
                    }
                }.padding(.top, 20)

                VStack(alignment: .leading, spacing: 0) {
                    field("账号") {
                        Button { PersonActions.copyID(uid, app) } label: { Text(uid).font(.system(size: 14)).foregroundStyle(Theme.accentInk).lineLimit(1).truncationMode(.middle).contentShape(.rect) }.buttonStyle(.plain).help("点一下复制")
                    }
                    if !me {
                        CardLine(inset: 16)
                        field("备注", tag: .local) {
                            HStack(spacing: 8) {
                                TextField("", text: $remark, prompt: Text("没有备注，点这里写").foregroundStyle(Theme.faint)).textFieldStyle(.plain).font(.system(size: 14)).foregroundStyle(Theme.text).focused($editing).onSubmit(save).onExitCommand { remark = saved; editing = false }
                                if remark.trimmingCharacters(in: .whitespaces) != saved { Button("保存", action: save).buttonStyle(.plain).font(.system(size: 13.5)).foregroundStyle(Theme.accentInk) }
                            }
                        }
                    }
                }.whiteCard().padding(.top, 24)

                if !me, Contacts.direct(with: uid, store.groups) == nil {
                    Button { app.demoOnly("加好友") } label: {
                        HStack(spacing: 8) { Text("加为好友").font(.system(size: 14)).foregroundStyle(Theme.accentInk); Tag.demo; Spacer() }.padding(.horizontal, 16).frame(height: 44).contentShape(.rect)
                    }.buttonStyle(.plain).whiteCard().padding(.top, 14)
                }

                Text(me ? "我在的群" : "共同的群").font(.system(size: 13.5)).foregroundStyle(Theme.text).padding(.horizontal, 16).frame(height: 32).background(Theme.card, in: .capsule).shadow(color: .black.opacity(0.07), radius: 8, y: 2).padding(.top, 24)
                VStack(spacing: 0) {
                    if groups.isEmpty { Text("还没有见到和 TA 共同的群").font(.system(size: 13.5)).foregroundStyle(Theme.muted).frame(maxWidth: .infinity).frame(height: 52) }
                    ForEach(Array(groups.enumerated()), id: \.element.group.id) { i, it in
                        if i > 0 { CardLine(inset: 62) }
                        CardRow(height: 54, action: { app.ui.profile = nil; app.open(it.group.id) }) {
                            Avatar(name: it.group.name, key: it.group.id, path: store.mediaPath(it.group.avatarURL), size: 36)
                            Text(it.group.name).font(.system(size: 14)).foregroundStyle(Theme.text).lineLimit(1)
                            Spacer(minLength: 8)
                            if let t = Tag.role(it.role) { t }
                        }
                    }
                }.whiteCard().padding(.top, 14)
            }
            .frame(maxWidth: 620).padding(.horizontal, 24).padding(.bottom, 40).frame(maxWidth: .infinity)
        }
        .scrollIndicators(.never)
        .overlay(alignment: .topLeading) {
            if let back {
                Button(action: back) { Image(systemName: "chevron.left").font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.text).frame(width: 36, height: 36).background(Theme.card, in: .circle).shadow(color: .black.opacity(0.09), radius: 8, y: 2).contentShape(.circle) }
                    .buttonStyle(.plain).help("返回（Esc）").accessibilityLabel("返回").padding(.leading, 14).padding(.top, 12)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.page)
        .moreMenu(isPresented: $more, width: 220) {
            MoreRow(icon: starred ? "star.slash" : "star", title: starred ? "取消星标" : "星标", tag: .local) { more = false; PersonActions.toggleStar(uid, app) }
            MoreRow(icon: "doc.on.doc", title: "复制账号") { more = false; PersonActions.copyID(uid, app) }
            MoreRow(icon: "exclamationmark.bubble", title: "举报", tag: .demo) { more = false; app.demoOnly("举报") }
        }
        .onAppear { remark = saved }
        .onChange(of: saved) { _, s in if !editing { remark = s } }
    }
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

/// 白色圆按钮 + 下面一行字
private struct RoundAction: View {
    let icon: String, title: String
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 17)).foregroundStyle(Theme.text).frame(width: 50, height: 50).background(hover ? Theme.hover : Theme.card, in: .circle).shadow(color: .black.opacity(0.07), radius: 9, y: 3)
                Text(title).font(.system(size: 13)).foregroundStyle(Theme.text).lineLimit(1)
            }.frame(minWidth: 56).contentShape(.rect)
        }.buttonStyle(.plain).onHover { hover = $0 }.accessibilityLabel(title)
    }
}
private extension View { func whiteCard() -> some View { background(Theme.card).clipShape(.rect(cornerRadius: 18)) } }
