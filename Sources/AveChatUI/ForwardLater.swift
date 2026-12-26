import SwiftUI
import AppKit
import ChatCore

/// 点了转发以后先等 3 秒，到点才真的发：这 3 秒里能撤销。右键菜单的子菜单、转发面板都走这里，同时只等一批。
/// - 又转发了一次：前一批不再等，马上发出去
/// - 退出应用：等着的也算没发完，照样先问（见 QuitAsk）；确认框开着时不发，等人选完
/// - 换了账号、换了数据源、关了「允许发送」：不发，并说一声
@MainActor @Observable final class ForwardLater {
    static let shared = ForwardLater()
    /// 等多久（秒）
    nonisolated static let stay = 3.0
    struct Item: Equatable { let tick: Int, text: String, until: Date }
    /// 正等着的那一批。只给撤销条画
    private(set) var item: Item?
    @ObservationIgnored private var ticks = 0
    @ObservationIgnored private var job: Job?
    /// 测试里各用各的，不碰正在用的那份
    @ObservationIgnored private let line: SendLine
    @ObservationIgnored private let confirm: ConfirmCenter
    init(line: SendLine? = nil, confirm: ConfirmCenter? = nil) { self.line = line ?? .shared; self.confirm = confirm ?? .shared }

    /// 等着的一批。是谁、在哪一套数据里点的都记着，到点再对一遍
    @MainActor private final class Job {
        let tick: Int, store: ChatStore, me: String, chats: [String], hold: SendLine.Hold
        /// 图片趁这 3 秒先取好，到点就能发
        let ready: Task<[MenuActions.Sending], Error>
        var timer: Task<Void, Never>?
        init(tick: Int, store: ChatStore, chats: [String], hold: SendLine.Hold, ready: Task<[MenuActions.Sending], Error>) { self.tick = tick; self.store = store; me = store.me; self.chats = chats; self.hold = hold; self.ready = ready }
    }

    /// 撤销条上那句话
    static func text(_ count: Int, to names: [String]) -> String { names.count == 1 ? "\(count) 条消息将转发到「\(names[0])」" : "\(count) 条消息将转发到 \(names.count) 个会话" }

    /// 排上一批。count：转发的是几条消息（只用来写那句话）。回 false = 现在不能发，已经提示过了
    @discardableResult func start(_ parts: [ForwardLogic.Part], count: Int, to chats: [String], _ app: AppModel, wait: Double = stay) -> Bool {
        guard !parts.isEmpty, !chats.isEmpty else { return false }
        guard MenuActions.canWrite(app) else { app.toast("现在是只读：到「设置 › 隐私与安全」打开「允许发送」后才能转发"); return false }
        if let old = job { fire(old, app) }
        let store = app.store, hold = line.hold(parts.count * chats.count)
        ticks += 1
        let j = Job(tick: ticks, store: store, chats: chats, hold: hold, ready: Task { try await MenuActions.ready(parts, store: store) })
        job = j; item = Item(tick: ticks, text: Self.text(count, to: chats.map { store.group($0)?.name ?? "—" }), until: Date().addingTimeInterval(wait))
        j.timer = Task { [weak self, weak app] in
            try? await Task.sleep(for: .seconds(wait))
            // 正在问「还有几条没发完，要不要退出」：答案出来之前不发
            while !Task.isCancelled, let self, self.confirm.current != nil { try? await Task.sleep(for: .milliseconds(150)) }
            guard !Task.isCancelled, let self, let app, self.job === j else { return }
            self.fire(j, app)
        }
        return true
    }

    /// 撤销：什么都没发出去
    func undo(_ app: AppModel) { guard job != nil else { return }; drop(); app.toast("已撤销，没有转发出去") }
    /// 换了账号、换了数据源、退出了登录：等着的那批不发，说清楚
    func left(_ app: AppModel) { guard let j = job else { return }; drop(); app.toast("\(Self.stopped(j.store, j.me, app) ?? "换了账号")，刚才的转发没有发出去") }
    private func drop() { job?.timer?.cancel(); job?.ready.cancel(); job?.hold.close(); job = nil; item = nil }

    /// 还能不能发。回 nil = 能
    static func stopped(_ store: ChatStore, _ me: String, _ app: AppModel) -> String? {
        if app.store !== store { return "换了数据源" }
        if store.me != me { return store.me.isEmpty ? "已经退出登录" : "换了账号" }
        return MenuActions.canWrite(app) ? nil : "「允许发送」关了"
    }

    private func fire(_ j: Job, _ app: AppModel) {
        j.timer?.cancel()
        if job === j { job = nil; item = nil }
        if let why = Self.stopped(j.store, j.me, app) { j.ready.cancel(); j.hold.close(); app.toast("\(why)，刚才的转发没有发出去"); return }
        app.toast("正在转发到 \(j.chats.count) 个会话…")
        Task { [line] in
            // 取图、压图的这一会儿也算没发完：这时退出一样要问
            defer { j.hold.close() }
            do {
                let got = try await j.ready.value
                if let why = Self.stopped(j.store, j.me, app) { app.toast("\(why)，刚才的转发没有发出去"); return }
                j.hold.close()
                app.toast(ForwardLogic.result(await MenuActions.forward(got, to: j.chats, store: j.store, line: line)))
            } catch { app.toast("没有转发出去：\((error as? ChatError)?.text ?? error.localizedDescription)") }
        }
    }
}

/// 聊天区底部的撤销条：还剩几秒、要转发什么、「撤销」。和提示条一个样子
struct ForwardBar: View {
    @Environment(AppModel.self) private var app
    static let height: CGFloat = 40
    var body: some View {
        let c = ForwardLater.shared, item = c.item, native = GlassLook.native
        ZStack {
            if let item {
                let line = HStack(spacing: 10) {
                    Countdown(until: item.until, total: ForwardLater.stay).id(item.tick)
                    Text(item.text).font(.system(size: 13)).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.middle)
                    Button { c.undo(app) } label: { Text("撤销").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.accentInk).fixedSize().padding(.horizontal, 8).frame(height: 28).contentShape(.rect) }
                        .buttonStyle(.press).help("不转发了").accessibilityLabel("撤销转发")
                }.padding(.leading, 10).padding(.trailing, 6).frame(height: Self.height)
                Group {
                    let shape = RoundedRectangle(cornerRadius: Self.height / 2, style: .continuous)
                    if native { line.glass(shape, tint: Theme.card.opacity(0.5)).glassFollowsLook() } else { line.background(Theme.card, in: shape).overlay(shape.strokeBorder(Theme.line2, lineWidth: 0.5)).shadow(color: .black.opacity(0.12), radius: 10, y: 3) }
                }
                .frame(maxWidth: 440).transition(Motion.appear(.offset(y: Motion.shift(12)))).accessibilityElement(children: .contain)
            }
        }.animation(.easeOut(duration: Motion.reduced ? Motion.Time.fade : 0.2), value: item?.tick)
    }
}
