import SwiftUI
import AppKit
import ChatCore

/// 对一个人能做的事。资料页、群资料里的成员都走这里，行为才一致
@MainActor enum PersonActions {
    /// 发消息：真接口现在只有群；演示数据里有这个人的私聊就打开，没有就说明是演示
    static func message(_ uid: String, _ app: AppModel) {
        app.ui.profile = nil
        if let g = Contacts.direct(with: uid, app.store.groups) { app.open(g.id) } else { app.demoOnly("私聊") }
    }
    /// @TA：跳到一个共同的群，在输入框里填「@昵称 」（填的是昵称不是备注：群里别人看到的是昵称）
    static func mention(_ uid: String, _ app: AppModel) {
        let store = app.store, p = store.people[uid]
        guard let gid = Contacts.mentionChat(p, store.groups, current: store.selected) else { app.toast("还没有见到和 TA 共同的群，没法 @"); return }
        app.ui.profile = nil
        guard store.canWrite else { app.open(gid); app.toast("现在是只读：到「设置 › 隐私与安全」打开「允许发送」后才能 @"); return }
        fillMention(uid, nick: p.flatMap { $0.name.isEmpty ? nil : $0.name } ?? uid, in: gid, store: store)
        app.open(gid)
        // 切回聊天页后输入框才出现，等它出来再给焦点
        Task { try? await Task.sleep(for: .milliseconds(250)); app.ui.focusTick += 1 }
    }
    /// 往这个群的草稿后面接「@昵称 」，并在输入区的 @ 名单里登记一笔：光填文字发出去只是普通的字，登记了发送时才带上 TA 的账号。
    /// 两处用的必须是同一个名字，发送时才对得上；用户把这段字删了就不算 @
    static func fillMention(_ uid: String, nick: String, in gid: String, store: ChatStore) {
        store.drafts[gid] = Contacts.mentionDraft(store.drafts[gid] ?? "", nick: nick)
        ComposerMemory.draft(gid, store: store).mentions.add(name: nick, id: uid)
    }
    /// 在这个群的成员里 @TA：就填进这个群，不去别的群。正看着这个群就只收资料页；从通讯录看的别的群才换过去
    static func mention(_ m: Member, in gid: String, _ app: AppModel) {
        let store = app.store, here = store.selected == gid && app.ui.tab == .chats
        guard store.canWrite else { app.toast("现在是只读：到「设置 › 隐私与安全」打开「允许发送」后才能 @"); return }
        fillMention(m.id, nick: m.name, in: gid, store: store)
        if here { app.ui.closePages(); app.ui.focusTick += 1; return }
        app.open(gid)
        Task { try? await Task.sleep(for: .milliseconds(250)); app.ui.focusTick += 1 }
    }
    static func copyName(_ name: String, _ app: AppModel) { app.copy(name); app.toast("昵称已复制") }
    /// 改备注：打开 TA 的资料，停稳以后光标直接落在备注那一格里
    static func editRemark(_ uid: String, _ app: AppModel) { app.ui.remarkFor = uid; app.ui.profile = uid }
    static func copyID(_ uid: String, _ app: AppModel) { app.copy(uid); app.toast("账号已复制") }
    static func toggleStar(_ uid: String, _ app: AppModel) {
        app.local.data.starredPeople.formSymmetricDifference([uid])
        if app.local.data.starredPeople.contains(uid) { app.localOnly("星标") } else { app.toast("已取消星标") }
    }
    static func toggleBlock(_ uid: String, _ app: AppModel) {
        app.local.data.blockedPeople.formSymmetricDifference([uid])
        if app.local.data.blockedPeople.contains(uid) { app.localOnly("屏蔽") } else { app.toast("已取消屏蔽") }
    }
    /// 备注名：空的 = 去掉备注
    static func saveRemark(_ uid: String, _ text: String, _ app: AppModel) {
        let t = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(30))
        guard t != (app.local.data.remarks[uid] ?? "") else { return }
        app.local.data.remarks[uid] = t.isEmpty ? nil : t
        if t.isEmpty { app.toast("已去掉备注名") } else { app.localOnly("备注名") }
    }
}

/// 群成员右键菜单里的一项。移出还没有接口，不放
enum MemberAction: CaseIterable, Equatable {
    case profile, mention, copyName, copyID, remark, star, block, silence, unsilence
    /// 自己：只有查看和复制
    static func items(me: Bool, silence: SilenceMenu? = nil) -> [MemberAction] {
        me ? [.profile, .copyName, .copyID] : allCases.filter { $0 == .silence ? silence != nil : $0 == .unsilence ? silence == .on || silence == .unknown : true }
    }
    /// 分隔线按组画
    var group: Int { switch self { case .profile, .mention: 0; case .copyName, .copyID: 1; case .silence, .unsilence: 3; default: 2 } }
    /// remark、star、block 现在有没有
    func title(remark: Bool, starred: Bool, blocked: Bool, silenced: Bool = false) -> String {
        switch self {
        case .profile: "查看资料"
        case .mention: "@TA"
        case .copyName: "复制昵称"
        case .copyID: "复制账号"
        case .remark: (remark ? "改备注" : "写备注") + "（仅本机）"
        case .star: starred ? "取消星标" : "星标（仅本机）"
        case .block: blocked ? "取消屏蔽" : "屏蔽（仅本机）"
        case .silence: silenced ? "改禁言时长…" : "禁言…"
        case .unsilence: "解除禁言"
        }
    }
    func icon(starred: Bool, blocked: Bool) -> String {
        switch self {
        case .profile: "person.crop.circle"
        case .mention: "at"
        case .copyName: "textformat"
        case .copyID: "doc.on.doc"
        case .remark: "pencil"
        case .star: starred ? "star.slash" : "star"
        case .block: blocked ? "hand.raised.slash" : "minus.circle"
        case .silence: "mic.slash"
        case .unsilence: "mic"
        }
    }
    @MainActor func run(_ m: Member, in gid: String, _ app: AppModel) {
        switch self {
        case .profile: app.ui.profile = m.id
        case .mention: PersonActions.mention(m, in: gid, app)
        case .copyName: PersonActions.copyName(m.name, app)
        case .copyID: PersonActions.copyID(m.id, app)
        case .remark: PersonActions.editRemark(m.id, app)
        case .star: PersonActions.toggleStar(m.id, app)
        case .block: PersonActions.toggleBlock(m.id, app)
        case .silence: GovernActions.askSilence(m.id, m.name, in: gid, app)
        case .unsilence: GovernActions.askUnsilence(m.id, m.name, in: gid, app)
        }
    }
    /// 系统菜单里拿不到环境里的 app，所以是函数不是 View
    @MainActor @ViewBuilder static func menu(_ m: Member, in gid: String, _ app: AppModel) -> some View {
        let d = app.local.data, gov = GovernActions.menu(m.id, in: gid, role: m.role, app), l = items(me: m.id == app.store.me, silence: gov), write = MenuActions.canWrite(app), starred = d.starredPeople.contains(m.id), blocked = d.blockedPeople.contains(m.id)
        ForEach(Array(l.enumerated()), id: \.offset) { i, a in
            if i > 0, l[i - 1].group != a.group { Divider() }
            Button { a.run(m, in: gid, app) } label: { Label(a.title(remark: !(d.remarks[m.id] ?? "").isEmpty, starred: starred, blocked: blocked, silenced: gov == .on) + (a.group == 3 && !write ? "（现在只读）" : ""), systemImage: a.icon(starred: starred, blocked: blocked)) }
                .disabled(a.group == 3 && !write)
        }
    }
}

/// 浮着的玻璃圆钮 + 下面一行字：资料页、群资料里的那一排操作。几个外面套一个 GlassGroup
struct ActionCircle: View {
    let icon: String, title: String
    /// 开着的（已免打扰、已置顶）：图标和字用主色
    var active = false
    /// 鼠标停上去的提示；不给就是下面那行字
    var tip = ""
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 17, weight: .medium)).foregroundStyle(active ? Theme.accentInk : Theme.text).frame(width: 50, height: 50)
                    // 老系统的毛玻璃不会自己跟着鼠标变，垫一块淡色
                    .background(hover ? Theme.text.opacity(0.07) : .clear, in: .circle).glass(Circle(), press: true)
                Text(title).font(.system(size: 13)).foregroundStyle(active ? Theme.accentInk : Theme.text).lineLimit(1)
            }.frame(minWidth: 56).contentShape(.rect)
        }.buttonStyle(.plain).help(tip.isEmpty ? title : tip).accessibilityLabel(title).onHover { hover = $0 && !GlassLook.native }
    }
}

/// 一组内容上面的小标题，右边可以跟「仅本机」「演示」
struct GroupTitle<Trailing: View>: View {
    let text: String
    @ViewBuilder var trailing: () -> Trailing
    var body: some View {
        HStack(spacing: 6) { Text(text).font(.system(size: 12, weight: .regular)).foregroundStyle(Theme.muted); trailing(); Spacer(minLength: 0) }.padding(.horizontal, 14)
    }
}
extension GroupTitle where Trailing == EmptyView { init(_ text: String) { self.init(text: text) { EmptyView() } } }

/// 白卡里的一行：鼠标移上去变色、能点
struct CardRow<Content: View>: View {
    var height: CGFloat = 52
    let action: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var hover = false
    var body: some View {
        // 行里要再放小按钮（取消星标之类）时，不要放进 content：按钮套按钮点不到，用 .overlay 叠在这一行上面
        Button(action: action) { HStack(spacing: 11) { content() }.padding(.horizontal, 14).frame(minHeight: height).frame(maxWidth: .infinity, alignment: .leading).background(hover ? Theme.hover : .clear).contentShape(.rect) }
            .buttonStyle(.plain).onHover { hover = $0 }
    }
}
/// 白卡里行与行之间的细线，让开头像那一段
struct CardLine: View {
    var inset: CGFloat = 14
    var body: some View { Rectangle().fill(Theme.line).frame(height: 0.5).padding(.leading, inset) }
}

/// 账号：等宽字 + 复制
struct IDLine: View {
    @Environment(AppModel.self) private var app
    let id: String
    var size: CGFloat = 12
    var body: some View {
        Button { app.copy(id); app.toast("已复制") } label: {
            HStack(spacing: 5) { Text(id).font(.system(size: size).monospaced()).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle); Image(systemName: "doc.on.doc").font(.system(size: size - 1.5)).foregroundStyle(Theme.faint) }.contentShape(.rect)
        }.buttonStyle(.plain).help("点一下复制")
    }
}

/// 「更多」里弹出来的一行
struct MoreRow: View {
    let icon: String, title: String
    var tag: Tag? = nil
    var danger = false, disabled = false
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 13.5)).frame(width: 18)
                Text(title).font(.system(size: 13.5))
                Spacer(minLength: 12)
                if let tag { tag }
            }.foregroundStyle(danger ? Theme.crit : Theme.text).opacity(disabled ? 0.5 : 1).padding(.horizontal, 10).frame(height: 32).background(hover && !disabled ? Theme.onGlassHover : .clear, in: .rect(cornerRadius: 10)).contentShape(.rect)
        }.buttonStyle(.plain).onHover { hover = $0 }
    }
}

/// 弹层开着的时候接 Esc。直接在窗口收到按键时拦：焦点常常停在聊天输入框上，它自己会把 Esc 用掉，
/// 靠 onExitCommand 或者「取消」快捷键都轮不到弹层
struct EscCatcher: ViewModifier {
    /// 这一下先让给别人（比如焦点在旁边的搜索框里）
    var pass: (NSEvent) -> Bool = { _ in false }
    let action: () -> Void
    @State private var monitor: Any?
    func body(content: Content) -> some View {
        content.onAppear {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
                guard e.keyCode == 53, e.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return e }
                if Self.elsewhere(e.window) || pass(e) { return e }
                // 输入法正在拼字：这一下 Esc 是取消拼字，不是关弹层
                if (NSApp.keyWindow?.firstResponder as? NSTextInputClient)?.hasMarkedText() == true { return e }
                // 确认框盖在最上面：这一下是取消确认框，不是关这一层
                if ConfirmCenter.shared.current != nil { return e }
                // 这次 Esc 已经被别的层（右键菜单、另一个弹层）用掉了：吞掉，不再多收一层；自己用掉的也记上
                if e.timestamp == MenuCenter.shared.handledKey { return nil }
                MenuCenter.shared.handledKey = e.timestamp
                action(); return nil
            }
        }
        .onDisappear { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil }
    }
    /// 上面还开着面板（新建、快捷键一览……）、正在看大图：这一下是关面板、关大图，不是关它后面的这一层
    static func elsewhere(_ w: NSWindow?) -> Bool { w is ViewerWindow || w?.attachedSheet != nil || w?.sheetParent != nil || (w != nil && w === SheetStage.covering) }
}

/// 「更多」按钮在哪：小菜单要画在整块区域的最上层（不另开系统窗口），得先知道按钮的位置
struct MoreAnchorKey: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = nextValue() ?? value }
}
extension View {
    /// 标在「更多」按钮上
    func moreAnchor() -> some View { anchorPreference(key: MoreAnchorKey.self, value: .bounds) { $0 } }
    /// 加在整页上：小菜单贴着「更多」按钮下面画，不出这块区域；点别处或按 Esc 收起
    func moreMenu<M: View>(isPresented: Binding<Bool>, width: CGFloat = 240, @ViewBuilder content: @escaping () -> M) -> some View {
        overlayPreferenceValue(MoreAnchorKey.self) { anchor in
            GeometryReader { g in
                ZStack(alignment: .topLeading) {
                    if isPresented.wrappedValue, let anchor {
                        let r = g[anchor], x = min(max(r.midX - width / 2, 8), g.size.width - width - 8)
                        Button { isPresented.wrappedValue = false } label: { Color.black.opacity(0.001).contentShape(.rect) }.buttonStyle(.plain).accessibilityLabel("收起菜单")
                        // 玻璃上再垫一层卡片色：字压在列表上面时也看得清
                        VStack(alignment: .leading, spacing: 2, content: content).padding(6).frame(width: width).background(Theme.card.opacity(GlassLook.native ? 0.6 : 0.82), in: .rect(cornerRadius: 16)).glassPanel(16).glassFollowsLook()
                            .offset(x: x, y: r.maxY + 6)
                            .modifier(EscCatcher { isPresented.wrappedValue = false })
                            // 先撑成整块区域那么大再放大：放大的起点才能正好定在按钮下沿
                            .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
                            .transition(Motion.reduced ? .opacity : .scale(scale: 0.6, anchor: UnitPoint(x: r.midX / max(1, g.size.width), y: r.maxY / max(1, g.size.height))).combined(with: .opacity))
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).animation(Motion.pop, value: isPresented.wrappedValue)
            }
        }
    }
}

/// 截图检查时摆一点「仅本机」的样子（星标、备注、收藏），好看到有内容的画面。
/// 只在截图检查（设置和本机状态都只放内存）并且脚本写了 `setting:contactsSeed=1` 时才做，平时不会走到
@MainActor enum ContactsSeed {
    static func run(_ app: AppModel) {
        guard app.probing, app.settings.extra["contactsSeed"] == "1", app.local.data.starredPeople.isEmpty else { return }
        let store = app.store, ids = store.people.keys.filter { $0 != store.me }.sorted()
        guard ids.count >= 3 else { return }
        app.local.data.starredPeople = Set(ids.prefix(3))
        app.local.data.remarks[ids[2]] = "备注示例"
        guard let gid = store.selected, let ms = store.conversations[gid]?.messages.filter({ !$0.recalled && !$0.isTip && !$0.plainText.isEmpty }) else { return }
        app.local.data.saved = ms.suffix(4).reversed().map { LocalData.Saved(chat: gid, seq: $0.seq, name: $0.name, text: $0.plainText, at: $0.sentAt) }
    }
}
