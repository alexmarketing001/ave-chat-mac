import SwiftUI
import ChatCore

/// 转发：上面是要转发的内容，中间选发到哪些会话（可以选多个），下面可以附一句话。
/// 接口没有「转发」：这里是用自己的账号把内容发成文字（开头写明转发自谁），所以图片、语音这些只能变成文字说明
struct ForwardSheet: View {
    let chat: String, seqs: [Int]
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var note = ""
    /// 选中的会话，按点的先后
    @State private var picked: [String] = []
    @FocusState private var searching: Bool

    private var messages: [ChatMessage] { MenuText.ordered((app.store.conversations[chat]?.messages ?? []).filter { seqs.contains($0.seq) && !$0.recalled && !$0.hidden }) }

    var body: some View {
        let ms = messages
        VStack(spacing: 0) {
            MenuSheetHead(title: "转发") { dismiss() }
            if !app.store.canWrite && !app.realShots { readOnly }
            else if ms.isEmpty { EmptyNote(icon: "arrowshape.turn.up.right", title: "要转发的消息不在了", detail: "可能已经被撤回，或者在本机删掉了") }
            else {
                preview(ms).padding(.horizontal, 16)
                search.padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 6)
                list
                Rectangle().fill(Theme.line).frame(height: 1)
                bottom(ms)
            }
        }
        .frame(width: 440, height: 600).background(Theme.canvas)
        .onAppear { searching = true }
    }

    /// 连正式站默认只读：不让选、不让发，说明原因并给去设置的入口
    private var readOnly: some View {
        VStack(spacing: 10) {
            Image(systemName: "lock").font(.system(size: 28, weight: .light)).foregroundStyle(Theme.faint)
            Text("现在是只读，不能转发").font(.system(size: 14.5, weight: .semibold)).foregroundStyle(Theme.text)
            Text("连正式站时默认只看不发。到「设置 › 隐私与安全」打开「允许发送」以后，转发才会真的发到群里。").font(.system(size: 12.5)).foregroundStyle(Theme.muted).multilineTextAlignment(.center).frame(maxWidth: 300)
            Button("去设置里打开") { dismiss(); app.ui.tab = .settings; app.ui.settingsPage = "privacy" }.controlSize(.regular).padding(.top, 6)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func preview(_ ms: [ChatMessage]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "arrowshape.turn.up.right.fill").font(.system(size: 11)).foregroundStyle(Theme.accent)
                Text("转发 \(ms.count) 条消息").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                Spacer()
                Text("会以你的名义发成文字").font(.system(size: 11.5)).foregroundStyle(Theme.muted)
            }
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 1.5).fill(Theme.accent).frame(width: 3)
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(ms.prefix(3)) { m in
                        (Text(m.name + "：").foregroundStyle(Theme.accentInk).fontWeight(.medium) + Text(m.summary.replacingOccurrences(of: "\n", with: " ")).foregroundStyle(Theme.text2)).font(.system(size: 12.5)).lineLimit(1)
                    }
                    if ms.count > 3 { Text("……还有 \(ms.count - 3) 条").font(.system(size: 12)).foregroundStyle(Theme.muted) }
                }
            }.fixedSize(horizontal: false, vertical: true)
            if ForwardLogic.hasNonText(ms) {
                HStack(spacing: 5) { Image(systemName: "info.circle"); Text("图片暂时只能转发成文字说明（语音、视频、文件、卡片也一样）") }.font(.system(size: 11.5)).foregroundStyle(Theme.warn)
            }
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading).card()
    }

    private var search: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Theme.muted)
            TextField("搜索会话", text: $query).textFieldStyle(.plain).font(.system(size: 13.5)).focused($searching)
            if !picked.isEmpty { Text("已选 \(picked.count) 个").font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.accentInk).monospacedDigit() }
        }.padding(.horizontal, 12).frame(height: 32).background(Theme.chip, in: .capsule)
    }

    private var list: some View {
        let all = ForwardLogic.candidates(app.store.groups, query: query, pinned: app.local.data.pinnedChats)
        return ScrollView {
            LazyVStack(spacing: 1) {
                ForEach(all) { g in ForwardRow(group: g, current: g.id == chat, on: picked.contains(g.id)) { toggle(g.id) } }
                if all.isEmpty { Text("没有叫这个名字的会话").font(.system(size: 13)).foregroundStyle(Theme.muted).padding(28) }
            }.padding(.horizontal, 8).padding(.vertical, 4)
        }.scrollIndicators(.never)
    }
    private func toggle(_ id: String) { if let i = picked.firstIndex(of: id) { picked.remove(at: i) } else { picked.append(id) } }

    private func bottom(_ ms: [ChatMessage]) -> some View {
        let ready = !picked.isEmpty
        return HStack(spacing: 10) {
            TextField("附一句话（可以不写）", text: $note).textFieldStyle(.plain).font(.system(size: 13.5)).padding(.horizontal, 14).frame(height: 36).background(Theme.field, in: .capsule).overlay(Capsule().strokeBorder(Theme.line2, lineWidth: 1))
                .onSubmit { if ready { send(ms) } }
            Button { send(ms) } label: {
                HStack(spacing: 6) { Image(systemName: "paperplane.fill").font(.system(size: 12)); Text(ready ? "发送到 \(picked.count) 个会话" : "发送").font(.system(size: 13.5, weight: .semibold)) }
                    .foregroundStyle(ready ? .white : Theme.faint).padding(.horizontal, 16).frame(height: 36).background(ready ? Theme.accentSolid : Theme.chip, in: .capsule).contentShape(.capsule)
            }.buttonStyle(.plain).disabled(!ready).keyboardShortcut(.defaultAction).help(ready ? "发送" : "先在上面选要发到哪些会话")
        }.padding(.horizontal, 16).padding(.vertical, 12).background(Theme.card)
    }

    private func send(_ ms: [ChatMessage]) {
        // 名字用对方自己的昵称，不用我在本机写的备注：备注只给自己看
        let texts = ForwardLogic.payloads(ms, note: note)
        let targets = picked, app = app, store = app.store
        guard !targets.isEmpty, !texts.isEmpty else { return }
        dismiss()
        MenuActions.forwarded(chat, seqs, app)
        app.toast("正在转发到 \(targets.count) 个会话…")
        Task {
            let r = await MenuActions.forward(texts, to: targets, store: store)
            app.toast(ForwardLogic.result(sent: r.sent, failed: r.failed))
        }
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
            .padding(.horizontal, 10).frame(height: 54).background(on ? Theme.accentSoft : hover ? Theme.hover : .clear, in: .rect(cornerRadius: 10)).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { hover = $0 }
        .accessibilityLabel(group.name + (on ? "，已选" : "")).accessibilityAddTraits(on ? .isSelected : [])
    }
}
