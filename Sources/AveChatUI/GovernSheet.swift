import SwiftUI
import ChatCore

/// 菜单里禁言那一两项该怎么摆。unknown：不知道现在有没有被禁言，两个都放着
enum SilenceMenu: Equatable { case unknown, off, on }

/// 群管理的入口：撤回别人的消息、禁言、解除禁言。发请求在 ChatCore/Govern.swift，这里只管问和说
@MainActor enum GovernActions {
    nonisolated static let readOnly = "现在是只读：到「设置 › 隐私与安全」打开「允许发送」后才能用"

    /// 空 = 这个人不能禁言，不放这一项
    static func menu(_ uid: String, in gid: String, role: String? = nil, _ app: AppModel) -> SilenceMenu? {
        guard app.store.canSilence(uid, in: gid, role: role) else { return nil }
        return app.store.knowsSilence(of: uid, in: gid) ? app.store.silence(of: uid, in: gid) != nil ? .on : .off : .unknown
    }
    /// 界面上写备注名；记进操作记录的是昵称，别人看得懂
    static func names(_ uid: String, _ fallback: String, _ app: AppModel) -> (shown: String, nick: String) {
        let nick = app.store.people[uid].flatMap { $0.name.isEmpty ? nil : $0.name } ?? (fallback.isEmpty ? uid : fallback)
        return (app.name(of: uid, fallback: nick), nick)
    }

    static func askRecall(_ m: ChatMessage, in chat: String, _ app: AppModel) {
        guard MenuActions.canWrite(app) else { app.toast(readOnly); return }
        let n = names(m.senderID, m.name, app), said = m.summary.replacingOccurrences(of: "\n", with: " ")
        Confirm.ask("撤回 \(n.shown) 的这条消息？", "「\(said.count > 60 ? said.prefix(60) + "…" : said)」\n撤回以后群里的人都看不到，不能恢复。会记进操作记录。", ok: "撤回", danger: true) { Task { await recall(m, n.nick, in: chat, app) } }
    }
    static func recall(_ m: ChatMessage, _ nick: String, in chat: String, _ app: AppModel) async {
        Dust.shared.expect(chat, [m.seq])
        let r = await app.store.recallOther(m, name: nick, in: chat)
        if r != .done { Dust.shared.forget(chat, [m.seq]) }
        app.toast(r.text ?? "已撤回")
    }

    static func askSilence(_ uid: String, _ fallback: String, in chat: String, _ app: AppModel) {
        guard MenuActions.canWrite(app) else { app.toast(readOnly); return }
        app.ui.sheet = .silence(chat: chat, uid: uid, name: fallback)
    }
    static func askUnsilence(_ uid: String, _ fallback: String, in chat: String, _ app: AppModel) {
        guard MenuActions.canWrite(app) else { app.toast(readOnly); return }
        let n = names(uid, fallback, app)
        Confirm.ask("解除 \(n.shown) 的禁言？", "解除以后马上能在这个群里发言。没有被禁言的，点了也没有影响。会记进操作记录。", ok: "解除禁言") {
            Task { app.toast(await app.store.unsilence(uid, name: n.nick, in: chat).text ?? "已解除 \(n.shown) 的禁言") }
        }
    }

    /// 12/28 09:30（UTC+8）；不是今年的带上年份
    nonisolated static func when(_ at: Int, _ t: Timeline = Timeline()) -> String {
        let d = Date(timeIntervalSince1970: TimeInterval(at)), p = t.calendar.dateComponents([.year, .month, .day], from: d)
        return (p.year == t.calendar.component(.year, from: t.now) ? "" : "\(p.year ?? 0)/") + "\(p.month ?? 0)/\(p.day ?? 0) \(t.clock(at))（\(zone(t.calendar.timeZone, d))）"
    }
    nonisolated private static func zone(_ z: TimeZone, _ at: Date) -> String {
        let m = z.secondsFromGMT(for: at) / 60, a = abs(m)
        return "UTC\(m < 0 ? "-" : "+")\(a / 60)" + (a % 60 == 0 ? "" : String(format: ":%02d", a % 60))
    }
    nonisolated static func tag(_ s: Silence, _ t: Timeline = Timeline()) -> String { s.until.map { "禁言到 \(when($0, t))" } ?? "永久禁言" }
}

/// 禁言：选多久、写原因。没有结果之前按钮转圈，不成就把原因写在按钮上面，面板不关
struct SilenceSheet: View {
    let chat: String, uid: String, name: String
    @Environment(AppModel.self) private var app
    @Environment(\.closeSheet) private var close
    @State private var span = SilenceSpan.day
    @State private var reason = ""
    @State private var wrong = ""
    @State private var busy = false
    @FocusState private var writing: Bool
    /// 这一次打开的面板还在不在。同一个人关了再开，SheetKind 是一样的，光比它分不出来
    @State private var life = Life()
    final class Life { var gone = false, since = ProcessInfo.processInfo.systemUptime }
    /// 不知道现在有没有被禁言时说一声：已经永久禁言的，选 1 天会变短
    static let unsure = "已经被禁言的，会按新时长重算"

    var body: some View {
        let n = GovernActions.names(uid, name, app), now = app.store.silence(of: uid, in: chat), sure = app.store.knowsSilence(of: uid, in: chat)
        VStack(spacing: 0) {
            SheetHead(title: now == nil ? "禁言" : "改禁言时长")
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    PersonAvatar(uid: uid, name: n.nick, size: 42)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(n.shown).font(.system(size: 14.5, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
                        Text(now.map { "现在：" + GovernActions.tag($0) } ?? (sure ? "只在「\(app.store.group(chat)?.name ?? "这个群")」里不能发言" : Self.unsure)).font(.system(size: 12.5)).foregroundStyle(now == nil ? Theme.muted : Theme.crit).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                GlassSegments(options: SilenceSpan.allCases.map { ($0, $0.title) }, selection: $span, height: 34, even: true).padding(.top, 18).disabled(busy)
                Text(until).font(.system(size: 12)).foregroundStyle(Theme.muted).padding(.top, 8).padding(.leading, 2)
                TextField("", text: $reason, prompt: Text(span == .forever ? "原因（永久禁言必填）" : "原因（选填）").foregroundStyle(Theme.faint)).textFieldStyle(.plain).font(.system(size: 13.5)).foregroundStyle(Theme.text)
                    .focused($writing).onSubmit(enter).disabled(busy).accessibilityLabel("原因")
                    .padding(.horizontal, 14).frame(height: 38)
                    .background(Theme.card.opacity(GlassLook.native ? 0.72 : 1), in: .rect(cornerRadius: 19, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 19, style: .continuous).strokeBorder(writing ? Theme.accent.opacity(0.75) : Theme.line2, lineWidth: writing ? 1.5 : 1).allowsHitTesting(false) }
                    .contentShape(.rect(cornerRadius: 19)).onTapGesture { writing = true }.padding(.top, 14)
                Text("原因只进操作记录，群里看不到。").font(.system(size: 12)).foregroundStyle(Theme.muted).padding(.top, 8).padding(.leading, 2)
                Text(wrong).font(.system(size: 12.5)).foregroundStyle(Theme.crit).fixedSize(horizontal: false, vertical: true).frame(minHeight: 18, alignment: .leading).padding(.top, 8).padding(.leading, 2).accessibilityAddTraits(.updatesFrequently)
                HStack(spacing: 10) {
                    PushButton(title: "取消", height: 36, wide: true) { close() }
                    PushButton(title: busy ? "正在处理…" : span == .forever ? "永久禁言" : "禁言 \(span.title)", kind: .danger, height: 36, wide: true, disabled: busy, action: go)
                }.padding(.top, 8)
            }.padding(.horizontal, 24).padding(.top, 4).padding(.bottom, 22)
        }
        .sheetWidth(400).sheetBase()
        // 不知道现在有没有被禁言的，去问一下，标题和上面那行跟着变
        .task { await app.store.askSilence(of: uid, in: chat) }
        .onDisappear { life.gone = true }
        .onChange(of: span) { _, s in wrong = ""; if s == .forever, reason.isEmpty { writing = true } }
        .onChange(of: reason) { wrong = "" }
    }
    private var until: String {
        guard let s = span.seconds else { return "一直不能发言，要手动解除。" }
        return "从现在起算，\(GovernActions.when(Int(Date().timeIntervalSince1970) + s)) 恢复。"
    }
    /// 在原因那一格里按回车。面板刚打开时跟着的那一下、按住不放的不算
    private func enter() {
        let e = NSApp.currentEvent, key = e?.type == .keyDown
        if ConfirmCenter.meant(again: key && e!.isARepeat, after: ProcessInfo.processInfo.systemUptime - life.since) { go() }
    }
    private func go() {
        guard !busy else { return }
        if span == .forever, reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { wrong = "永久禁言要写原因"; writing = true; return }
        busy = true; wrong = ""
        let n = GovernActions.names(uid, name, app), s = span, why = reason, kind = SheetKind.silence(chat: chat, uid: uid, name: name)
        Task {
            let r = await app.store.silence(uid, name: n.nick, in: chat, span: s, reason: why)
            busy = false
            let here = app.ui.sheet == kind && !life.gone
            if r == .done { if here { close() }; app.toast(s == .forever ? "已永久禁言 \(n.shown)" : "已禁言 \(n.shown) \(s.title)") }
            // 等结果的时候把面板关了：说一声，不然不知道成没成
            else if here { wrong = r.text ?? "" } else { app.toast(r.text ?? "") }
        }
    }
}
