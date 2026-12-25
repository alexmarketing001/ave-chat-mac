import SwiftUI
import ChatCore

/// 弹出的个人资料卡：点头像、点名字、点 @ 的人时出来。盖在窗口中间偏上，点外面或按 Esc 关掉
struct ProfileCardLayer: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var shown = false
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .top) {
                Button(action: close) { Color.black.opacity(shown ? 0.22 : 0).contentShape(.rect) }.buttonStyle(.plain).accessibilityLabel("关闭资料卡")
                if let uid = app.ui.profile {
                    ProfileCard(uid: uid, close: close).id(uid)
                        .padding(.top, max(56, g.size.height * 0.13)).opacity(shown ? 1 : 0).scaleEffect(shown || still ? 1 : 0.97, anchor: .top)
                }
            }.frame(width: g.size.width, height: g.size.height)
        }
        .modifier(EscCatcher(action: close))
        .onAppear { withAnimation(.easeOut(duration: still ? 0 : 0.14)) { shown = true } }
    }
    private func close() { app.ui.profile = nil }
}

private struct ProfileCard: View {
    @Environment(AppModel.self) private var app
    let uid: String
    let close: () -> Void
    @State private var remark = ""
    @FocusState private var editing: Bool

    var body: some View {
        let store = app.store, local = app.local.data, p = store.people[uid]
        let me = uid == store.me, nick = me && (p?.name ?? "").isEmpty ? store.myName : (p?.name ?? ""), saved = local.remarks[uid] ?? ""
        let name = me && saved.isEmpty && !nick.isEmpty ? nick : app.name(of: uid)
        // 「当前群」只在聊天页、看着一个群的时候才有
        let here = app.ui.tab == .chats ? store.group(store.selected).flatMap { $0.isDirect ? nil : $0 } : nil
        let role: String? = here.flatMap { g -> String? in
            if me { return g.role }
            return p?.roles[g.id] ?? store.members[g.id]?.items.first(where: { $0.id == uid })?.role
        }
        let shared = Contacts.shared(p, store.groups).count
        VStack(spacing: 0) {
            HStack {
                if !me { IconButton(icon: local.starredPeople.contains(uid) ? "star.fill" : "star", help: local.starredPeople.contains(uid) ? "取消星标（仅本机）" : "星标（仅本机）", size: 30, active: local.starredPeople.contains(uid)) { PersonActions.toggleStar(uid, app) } }
                Spacer()
                IconButton(icon: "xmark", help: "关闭", size: 30, action: close)
            }.padding(.horizontal, 10).padding(.top, 10)

            PersonAvatar(uid: uid, name: nick, size: 76).padding(.top, -14)
            Text(name).font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1).padding(.horizontal, 20).padding(.top, 10)
            HStack(spacing: 5) {
                if me { Tag(text: "这是你", tone: Theme.accentInk, fill: Theme.accentSoft) }
                if let role, let here { Tag.role(role) ?? Tag(text: "成员"); Text("在「\(here.name)」").font(.system(size: 11.5)).foregroundStyle(Theme.muted).lineLimit(1) }
                if local.blockedPeople.contains(uid) { Tag(text: "已屏蔽", tone: Theme.crit, fill: Theme.crit.opacity(0.12)) }
            }.padding(.horizontal, 20).padding(.top, 6)
            if !saved.isEmpty, !nick.isEmpty { Text("昵称：\(nick)").font(.system(size: 12.5)).foregroundStyle(Theme.text2).lineLimit(1).padding(.top, 6) }
            IDLine(id: uid).padding(.horizontal, 24).padding(.top, 6)

            VStack(spacing: 0) {
                if !me {
                    HStack(spacing: 8) {
                        Text("备注").font(.system(size: 13)).foregroundStyle(Theme.text)
                        Tag.local
                        TextField("", text: $remark, prompt: Text("没有备注，点这里写").foregroundStyle(Theme.faint)).textFieldStyle(.plain).font(.system(size: 13)).multilineTextAlignment(.trailing).focused($editing).onSubmit(save)
                        if remark.trimmingCharacters(in: .whitespaces) != saved { Button("保存", action: save).buttonStyle(.plain).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.accentInk) }
                    }.padding(.horizontal, 12).frame(height: 38)
                    Rectangle().fill(Theme.line).frame(height: 0.5).padding(.leading, 12)
                }
                HStack {
                    Text(me ? "你在的群" : "共同的群").font(.system(size: 13)).foregroundStyle(Theme.text)
                    Spacer()
                    Text(me ? "\(Contacts.groups(store.groups, .all).count) 个" : shared > 0 ? "\(shared) 个" : "—").font(.system(size: 13)).foregroundStyle(Theme.muted)
                }.padding(.horizontal, 12).frame(height: 38)
                Rectangle().fill(Theme.line).frame(height: 0.5).padding(.leading, 12)
                HStack {
                    Text("最后发言").font(.system(size: 13)).foregroundStyle(Theme.text)
                    Spacer()
                    Text(Contacts.when(p?.lastSeenAt ?? 0)).font(.system(size: 13).monospacedDigit()).foregroundStyle(Theme.muted)
                }.padding(.horizontal, 12).frame(height: 38)
            }.background(Theme.canvas, in: .rect(cornerRadius: 12)).padding(.horizontal, 16).padding(.top, 14)

            VStack(spacing: 8) {
                if !me {
                    HStack(spacing: 8) {
                        wide("发消息", "bubble.left.fill", primary: true) { PersonActions.message(uid, app) }
                        wide("@TA", "at", primary: false) { PersonActions.mention(uid, app) }
                    }
                } else {
                    wide("复制账号", "doc.on.doc", primary: false) { PersonActions.copyID(uid, app) }
                }
                Button { PersonActions.showFull(uid, app) } label: {
                    HStack(spacing: 4) { Text("查看完整资料"); Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)) }.font(.system(size: 13)).foregroundStyle(Theme.accentInk).frame(maxWidth: .infinity).frame(height: 30).contentShape(.rect)
                }.buttonStyle(.plain)
            }.padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 12)
        }
        .frame(width: 340)
        // 阴影只给底板：直接加在整张卡上，里面的头像、灰底块也会各自带一圈影子
        .background { RoundedRectangle(cornerRadius: 14).fill(Theme.card).shadow(color: .black.opacity(0.22), radius: 26, y: 10) }
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.line, lineWidth: 0.5))
        // 点卡片本身不算「点外面」
        .contentShape(.rect).onTapGesture { editing = false }
        .onAppear { remark = saved }
    }
    private func save() { PersonActions.saveRemark(uid, remark, app); remark = app.local.data.remarks[uid] ?? ""; editing = false }
    private func wide(_ title: String, _ icon: String, primary: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            HStack(spacing: 6) { Image(systemName: icon).font(.system(size: 12.5, weight: .medium)); Text(title).font(.system(size: 13.5, weight: .semibold)) }
                .foregroundStyle(primary ? .white : Theme.accentInk).frame(maxWidth: .infinity).frame(height: 36).background(primary ? Theme.accentSolid : Theme.accentSoft, in: .rect(cornerRadius: 10)).contentShape(.rect)
        }.buttonStyle(.plain)
    }
}
