import SwiftUI
import ChatCore

/// 消息列表右下角两个按钮背后的数：视口下面还有几条没看到的新消息、有几条没看过的 @。
/// 消息列表滚动时报告「现在看得见哪一段」（见 MessageTableDriver.report），数变了才通知，只有那两个按钮跟着重画。
/// 每个聊天区一份：离开会话就丢（没看过的 @ 记在 ChatStore 里，回来还在）
@MainActor @Observable final class UnreadDock {
    /// 列表摆好、报告过一次了。在这之前不画 @ 按钮：一屏就看得全的那些不该闪一下
    private(set) var ready = false
    /// 还没看到的新消息条数
    private(set) var below = 0
    /// 上面那个数是从这些数出来的：序号，从早到晚
    @ObservationIgnored private var ahead: [Int] = []
    /// 从哪条往后算新消息：有未读分界线就从它算，没有就是列表摆出来时手里的最新一条
    @ObservationIgnored private var base: Int?
    @ObservationIgnored private var seen = 0
    @ObservationIgnored private weak var store: ChatStore?
    @ObservationIgnored private var chat = ""
    /// 真的有人在看吗：应用在后台、上面盖着资料页或大图时，屏幕上有也不算看见
    @ObservationIgnored var attended: () -> Bool = { true }
    /// 让列表再报告一次（回到前台、盖着的页收起后用）
    @ObservationIgnored var recheck: () -> Void = {}
    /// 明确没发出去的那几条（列表里那一行的名字，从早到晚），和最早那条现在在不在屏幕上
    @ObservationIgnored private(set) var failed: [String] = []
    private(set) var failedAway = false
    /// 让列表滚到某一行（没有正式序号的行也行）
    @ObservationIgnored var go: (String) -> Void = { _ in }
    /// 让列表翻一屏：-1 往上，1 往下
    @ObservationIgnored var page: (Int) -> Void = { _ in }

    /// 画聊天区时把手里的消息交过来。只从最新的往回看到看过的地方为止，几千条的群也只看几条
    func sync(_ store: ChatStore, _ chat: String, messages: [ChatMessage], line: Int?, hidden: Set<Int>, failed: [String] = []) {
        self.failed = failed
        self.store = store; self.chat = chat
        let last = messages.last?.seq ?? 0
        base = min(base ?? last, line ?? .max)
        let from = max(base!, seen)
        ahead = messages.reversed().prefix { $0.seq > from }.filter { $0.senderID != store.me && !$0.hidden && !hidden.contains($0.seq) }.map(\.seq).reversed()
        store.watch(chat, unseenFrom: ahead.first)
    }
    /// 还没看到的新消息从哪条开始。离开会话时交给 ChatStore 记着
    var unseenFrom: Int? { ahead.first }
    /// 滚动时要不要算「看得见哪一段」：没有东西等着看就不算
    /// 直接看存着的值，不记成「画的时候读过」：列表是在聊天区更新的当中问的，记下来的话这几个数一变，整个聊天区都要重画
    var wants: Bool { !_ready || !ahead.isEmpty || _below != 0 || !failed.isEmpty || _failedAway || store?.hasMentions(chat) == true }
    /// 列表报告：现在看得见的是这一段（序号）；atEnd = 已经在最底下
    func look(_ r: ClosedRange<Int>?, atEnd: Bool) {
        if attended() {
            let top = atEnd ? Int.max : r?.upperBound ?? 0
            if atEnd { seen = max(seen, ahead.last ?? 0) } else { seen = max(seen, top) }
            ahead.removeAll { $0 <= top }
            if ahead.isEmpty { store?.caughtUp(chat) }
            store?.watch(chat, unseenFrom: ahead.first)
            if let r { store?.sawMentions(chat, in: r.lowerBound...max(r.lowerBound, top)) } else { store?.settleMentions(chat) }
        } else { store?.settleMentions(chat) }
        if below != ahead.count { below = ahead.count }
        if !ready { ready = true }
    }
    /// 列表报告：最早那条没发出去的看不看得见
    func lookFailed(_ seen: (String) -> Bool) { let away = failed.first.map { !seen($0) } ?? false; if away != failedAway { failedAway = away } }
    /// 标为已读了：到这一条为止的都不再提示
    func forget(upTo seq: Int) { seen = max(seen, seq); ahead.removeAll { $0 <= seq }; if below > ahead.count { below = ahead.count } }
}

extension AppModel {
    /// 没看过的 @（本机删掉的不算），从早到晚
    func unseenMentions(_ chat: String) -> [Int] { (store.mentions[chat] ?? []).filter { !local.isHidden(chat, $0) } }
    /// 去最早那条没看过的 @：点了就算看过，再点是下一条
    func jumpToMention(in chat: String) {
        guard let seq = unseenMentions(chat).first else { return }
        store.sawMentions(chat, in: seq...seq); jump(to: seq, in: chat)
    }
}

/// 右下角：「回到最新」和它上面的「@」，再上面是「有没发出去的」。照 Telegram：同样大的圆，数字骑在上沿
struct UnreadButtons: View {
    @Environment(AppModel.self) private var app
    let chat: String, dock: UnreadDock, atBottom: Bool
    let toEnd: () -> Void
    @Namespace private var space
    var body: some View {
        let at = dock.ready ? app.unseenMentions(chat).count : 0, below = atBottom ? 0 : dock.below, bad = dock.failedAway
        // 两个圆之间留出下面那个的数字骑上来的地方
        GlassGroup(spacing: 16) {
            VStack(spacing: 18) {
                if bad { round("exclamationmark", 16, "没有发出去的消息", "有 \(dock.failed.count) 条消息没有发出去，去最早的一条", tint: Theme.crit) { if let id = dock.failed.first { dock.go(id) } } }
                if at > 0 { round("at", 16, "下一条 @我 的消息", "有 \(at) 条 @你 的消息没看，去下一条") { app.jumpToMention(in: chat) } }
                if !atBottom { round("chevron.down", 15, "回到最新", below > 0 ? "回到最新，有 \(below) 条新消息" : "回到最新", toEnd) }
            }
        }.glassFollowsLook()
        // 数字叠在整组玻璃外面：放在组里面会被玻璃盖住下半截，放在圆钮里面会被圆钮的边切掉上半截
        .overlay {
            VStack(spacing: 18) {
                if bad { number(0) }
                if at > 0 { number(at) }
                if !atBottom { number(below) }
            }.allowsHitTesting(false).accessibilityHidden(true)
        }
        .onChange(of: app.store.forgotten[chat]) { _, n in if let n { dock.forget(upTo: n) } }
        .animation(Motion.flow, value: at > 0)
        .animation(Motion.flow, value: bad)
        .animation(Motion.flow, value: atBottom)
    }
    private func number(_ count: Int) -> some View {
        Color.clear.frame(width: 40, height: 40).overlay(alignment: .top) { if count > 0 { Badge(count: count).fixedSize().offset(y: -11) } }.transition(.opacity.animation(.easeOut(duration: 0.1)))
    }
    private func round(_ icon: String, _ size: CGFloat, _ help: String, _ label: String, tint: Color = Theme.text2, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: size, weight: tint == Theme.crit ? .bold : .medium)).foregroundStyle(tint).frame(width: 40, height: 40).contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glass(Circle(), press: true).glassID(icon, in: space)
        .help(help).accessibilityElement(children: .ignore).accessibilityLabel(label).accessibilityAddTraits(.isButton).accessibilityAction { action() }
        .transition(.opacity)
    }
}
