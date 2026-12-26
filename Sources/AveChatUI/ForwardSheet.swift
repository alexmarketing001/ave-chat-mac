import SwiftUI
import ChatCore

/// 转发：上面是要转发的内容，中间选发到哪些会话（可以选多个），下面可以附一句话。
/// 接口没有「转发」：这里是用自己的账号把内容重新发一遍（开头可以写明转发自谁）。图片取原图再发；语音、文件这些只能变成文字说明，视频发不了
struct ForwardSheet: View {
    let chat: String, seqs: [Int]
    @Environment(AppModel.self) private var app
    @Environment(\.closeSheet) private var close
    @State private var query = ""
    @State private var note = ""
    /// 选中的会话，按点的先后
    @State private var picked: [String] = []
    @FocusState private var searching: Bool
    /// 显示原发送人：记住上次的选择
    static let namedKey = "forward.showSender"
    private var named: Bool { app.settings.flag(Self.namedKey, true) }

    /// 合并还是逐条：也记住上次的选择
    private var way: ForwardLogic.Way { app.settings.extra[ForwardLogic.wayKey].flatMap(ForwardLogic.Way.init) ?? .merged }

    private var messages: [ChatMessage] { Self.messages(chat, seqs, app) }
    /// 从手里全部的消息里找：正看着很早以前的一段时，资料页、看大图里点的可能是收起来的最新那些
    static func messages(_ chat: String, _ seqs: [Int], _ app: AppModel) -> [ChatMessage] { MenuText.ordered((app.store.conversations[chat]?.held ?? []).filter { seqs.contains($0.seq) && !$0.recalled && !$0.hidden }) }

    var body: some View {
        let ms = messages
        VStack(spacing: 0) {
            SheetHead(title: "转发")
            if !app.store.canWrite && !app.realShots { readOnly }
            else if ms.isEmpty { EmptyNote(icon: "arrowshape.turn.up.right", title: "要转发的消息不在了", detail: "可能已经被撤回，或者在本机删掉了") }
            else {
                preview(ms).padding(.horizontal, 16)
                search.padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 6)
                list.sheetWell().padding(.horizontal, GlassLook.native ? 16 : 0).padding(.top, GlassLook.native ? 4 : 0)
                if !GlassLook.native { Rectangle().fill(Theme.line).frame(height: 1) }
                bottom(ms)
            }
        }
        .sheetWidth(440).sheetHeight(600).sheetBase()
        .onAppear { searching = true }
    }

    /// 连正式站默认只读：不让选、不让发，说明原因并给去设置的入口
    private var readOnly: some View {
        VStack(spacing: 10) {
            Image(systemName: "lock").font(.system(size: 28, weight: .light)).foregroundStyle(Theme.faint)
            Text("现在是只读，不能转发").font(.system(size: 14.5, weight: .medium)).foregroundStyle(Theme.text)
            Text("连正式站时默认只看不发。到「设置 › 隐私与安全」打开「允许发送」以后，转发才会真的发到群里。").font(.system(size: 12.5)).foregroundStyle(Theme.muted).multilineTextAlignment(.center).frame(maxWidth: 300)
            PushButton(title: "去设置里打开", kind: .main) { close(); app.ui.tab = .settings; app.ui.settingsPage = "privacy" }.padding(.top, 6)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func preview(_ ms: [ChatMessage]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "arrowshape.turn.up.right.fill").font(.system(size: 11)).foregroundStyle(Theme.accent)
                Text("转发 \(ms.count) 条消息").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text)
                Spacer()
                Text("会以你的名义发出去").font(.system(size: 11.5)).foregroundStyle(Theme.muted)
            }
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 1.5).fill(Theme.accent).frame(width: 3)
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(ms.prefix(3)) { m in
                        if ForwardLogic.onlyVideo(m) { (Text(m.name + "：").fontWeight(.medium) + Text("[视频]（视频暂不能转发）")).font(.system(size: 12.5)).foregroundStyle(Theme.faint).lineLimit(1) }
                        else { (Text(m.name + "：").foregroundStyle(Theme.accentInk).fontWeight(.medium) + Text(m.summary.replacingOccurrences(of: "\n", with: " ")).foregroundStyle(Theme.text2)).font(.system(size: 12.5)).lineLimit(1) }
                    }
                    if ms.count > 3 { Text("……还有 \(ms.count - 3) 条").font(.system(size: 12)).foregroundStyle(Theme.muted) }
                }
            }.fixedSize(horizontal: false, vertical: true)
            if ForwardLogic.hasVideo(ms) { tip("视频暂不能转发") }
            if ForwardLogic.asWords(ms) { tip("语音、文件、卡片暂时只能转发成文字说明") }
            Rectangle().fill(Theme.line).frame(height: 1).padding(.vertical, 2)
            if ms.count > 1 {
                GlassSegments(options: ForwardLogic.Way.allCases.map { ($0, $0.title) }, selection: Binding(get: { way }, set: { app.settings.extra[ForwardLogic.wayKey] = $0.rawValue }), even: true)
                Text(Self.sum(ForwardLogic.plan(ms, note: note, named: named, way: way), way)).font(.system(size: 11.5)).foregroundStyle(Theme.muted).padding(.bottom, 2)
            }
            Toggle(isOn: Binding(get: { named }, set: { app.settings.setFlag(Self.namedKey, $0) })) {
                Text("显示原发送人").font(.system(size: 13)).foregroundStyle(Theme.text).frame(maxWidth: .infinity, alignment: .leading)
            }.toggleStyle(.switch).controlSize(.mini).tint(Theme.accent).help(named ? "发出去的内容前面写着是谁说的" : "只发内容，不写是谁说的")
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading).card()
    }

    /// 选的这种会在群里发出几条：先说清楚，免得逐条发刷屏
    static func sum(_ parts: [ForwardLogic.Part], _ way: ForwardLogic.Way) -> String {
        let pics = parts.filter { if case .picture = $0 { return true }; return false }.count, texts = parts.count - pics
        let what = [texts > 0 ? "\(texts) 条文字" : "", pics > 0 ? "\(pics) 张图片" : ""].filter { !$0.isEmpty }.joined(separator: "、")
        return way == .merged ? "合在一起发，每个会话收到 \(what)" : "一条一条发，每个会话收到 \(what)"
    }
    private func tip(_ s: String) -> some View { HStack(spacing: 5) { Image(systemName: "info.circle"); Text(s) }.font(.system(size: 11.5)).foregroundStyle(Theme.warn) }

    private var search: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Theme.muted)
            TextField("搜索会话", text: $query).textFieldStyle(.plain).font(.system(size: 13.5)).focused($searching)
            if !picked.isEmpty { Text("已选 \(picked.count) 个").font(.system(size: 11.5, weight: .regular)).foregroundStyle(Theme.accentInk).monospacedDigit() }
        }.padding(.horizontal, 12).frame(height: 32).background(GlassLook.native ? Theme.onGlassHover : Theme.chip, in: .capsule)
    }

    private var list: some View {
        let all = ForwardLogic.candidates(app.store.groups, query: query, pinned: app.local.data.pinnedChats)
        return ScrollView {
            LazyVStack(spacing: 1) {
                ForEach(all) { g in ForwardRow(group: g, current: g.id == chat, on: picked.contains(g.id)) { toggle(g.id) } }
                if all.isEmpty { Text("没有叫这个名字的会话").font(.system(size: 13)).foregroundStyle(Theme.muted).padding(28) }
            }.padding(.horizontal, GlassLook.native ? 5 : 8).padding(.top, GlassLook.native ? 5 : 4).padding(.bottom, 18)
        }.scrollIndicators(.never).fadesOut()
    }
    private func toggle(_ id: String) { if let i = picked.firstIndex(of: id) { picked.remove(at: i) } else { picked.append(id) } }

    private func bottom(_ ms: [ChatMessage]) -> some View {
        let some = !ms.allSatisfy(ForwardLogic.onlyVideo), ready = !picked.isEmpty && some
        return HStack(spacing: 10) {
            TextField("附一句话（可以不写）", text: $note).textFieldStyle(.plain).font(.system(size: 13.5)).padding(.horizontal, 14).frame(height: 36).background(GlassLook.native ? Theme.onGlassHover : Theme.field, in: .capsule).overlay { if !GlassLook.native { Capsule().strokeBorder(Theme.line2, lineWidth: 1) } }
                .onSubmit { if ready { send(ms) } }
            PushButton(title: ready ? "发送到 \(picked.count) 个会话" : "发送", icon: "paperplane.fill", kind: .main, height: 36, disabled: !ready) { send(ms) }.keyboardShortcut(.defaultAction).help(ready ? "发送" : some ? "先在上面选要发到哪些会话" : "视频暂不能转发")
        }.padding(.horizontal, 16).padding(.vertical, 12).background(GlassLook.native ? .clear : Theme.card)
    }

    private func send(_ ms: [ChatMessage]) {
        // 名字用对方自己的昵称，不用我在本机写的备注：备注只给自己看
        let parts = ForwardLogic.plan(ms, note: note, named: named, way: way)
        let targets = picked, app = app
        guard !targets.isEmpty, !parts.isEmpty else { return }
        close()
        // 先等 3 秒，这期间能撤销；到点才真的发（见 ForwardLater）
        guard ForwardLater.shared.start(parts, count: ms.count, to: targets, app) else { return }
        ForwardTargets.used(targets, app)
        MenuActions.forwarded(chat, seqs, app)
    }
}

private struct ForwardRow: View {
    @Environment(AppModel.self) private var app
    let group: ChatGroup, current: Bool, on: Bool
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Avatar(name: group.name, key: group.id, path: app.store.mediaPath(group.avatarURL), size: 38)
                VStack(alignment: .leading, spacing: 2) {
                    // 私聊现在只有演示数据里有，这里也标出来（和会话列表一样跟在名字后面）
                    HStack(spacing: 6) { Text(group.name).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1); if group.isDirect { Tag.demo } }
                    Text((group.isDirect ? "私聊" : "\(group.memberCount) 位成员") + (current ? " · 当前会话" : "")).font(.system(size: 12)).foregroundStyle(Theme.muted).monospacedDigit()
                }
                Spacer(minLength: 8)
                ZStack {
                    Circle().strokeBorder(on ? Theme.accent : Theme.line2, lineWidth: 1.5)
                    if on { Circle().fill(Theme.accent); Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white) }
                }.frame(width: 20, height: 20)
            }
            .padding(.horizontal, 10).frame(height: 54).background(on ? Theme.accentSoft : hover ? Theme.onGlassHover : .clear, in: .rect(cornerRadius: 10)).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { hover = $0 }
        .accessibilityLabel(group.name + (on ? "，已选" : "")).accessibilityAddTraits(on ? .isSelected : [])
    }
}
