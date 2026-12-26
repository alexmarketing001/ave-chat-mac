import SwiftUI
import AppKit
import ChatCore

/// 会话列表里刚做的一件事，几秒内能反悔：归档、移出分组、删分组。同时只留最近的一条。
/// 和「在本机删除消息」的撤销是两回事（那个在聊天区的置顶条下面，见 MenuCenter.undo），互不顶掉
@MainActor @Observable final class UndoCenter {
    static let shared = UndoCenter()
    struct Item {
        let tick: Int, text: String, until: Date
        /// 是哪一套本机数据里的事：换了数据源以后不能拿去改另一套
        weak var local: LocalState?
        let restore: @MainActor () -> Void
    }
    /// 留多久（秒）
    static let stay = 5.0
    private(set) var item: Item?
    @ObservationIgnored private var ticks = 0
    /// text：已经做了什么。都只存在这台电脑上，条上会写「仅本机」
    func offer(_ text: String, _ local: LocalState, restore: @escaping @MainActor () -> Void) {
        ticks += 1; item = Item(tick: ticks, text: text, until: Date().addingTimeInterval(Self.stay), local: local, restore: restore)
    }
    func undo() { let i = item; item = nil; i?.restore() }
    func drop(_ tick: Int? = nil) { if item != nil, tick == nil || item?.tick == tick { item = nil } }
}

/// 列表里会改仅本机状态、并且能撤销的几件事。右键菜单、分组页都走这里
@MainActor enum ListActions {
    static func archive(_ id: String, _ app: AppModel) {
        let local = app.local
        if local.isArchived(id) { local.toggleArchive(id); app.localOnly("取消归档"); return }
        local.toggleArchive(id)
        UndoCenter.shared.offer("已归档", local) { [weak local] in local?.data.archivedChats.remove(id) }
    }
    /// 把会话从一个手选的分组里拿掉
    static func takeOut(_ id: String, from folder: String, _ app: AppModel) {
        let local = app.local
        guard let f = local.data.folders.first(where: { $0.id == folder }), let at = f.chats.firstIndex(of: id) else { return }
        ChatListLogic.toggle(id, in: folder, &local.data.folders)
        UndoCenter.shared.offer("已移出「\(ChatListLogic.tidyName(f.name))」", local) { [weak local] in
            // 这几秒里分组可能又被改过：还在、还没有它，才放回原来的位置
            guard let local, let i = local.data.folders.firstIndex(where: { $0.id == folder }), !local.data.folders[i].chats.contains(id) else { return }
            local.data.folders[i].chats.insert(id, at: min(at, local.data.folders[i].chats.count))
        }
    }
    /// 删掉一个分组以后：能放回原来的位置；删之前列表正停在它上面的，也回到它
    static func removed(_ f: LocalData.Folder, at: Int, wasOn: Bool, _ app: AppModel) {
        let local = app.local
        UndoCenter.shared.offer("已删除「\(ChatListLogic.tidyName(f.name))」", local) { [weak local, weak app] in
            guard let local, !local.data.folders.contains(where: { $0.id == f.id }) else { return }
            withAnimation(Motion.reduced ? nil : .snappy(duration: 0.28)) { local.data.folders.insert(f, at: min(at, local.data.folders.count)) }
            if wasOn, let app, app.ui.folder == "all" { app.ui.folder = f.id }
        }
    }
}

/// 标签栏上方的撤销条：倒计时的圆环、做了什么、「撤销」
struct UndoBar: View {
    @Environment(AppModel.self) private var app
    static let height: CGFloat = 44
    var body: some View {
        let c = UndoCenter.shared, item = c.item.flatMap { $0.local === app.local ? $0 : nil }
        ZStack {
            if let item {
                HStack(spacing: 10) {
                    Countdown(until: item.until).id(item.tick)
                    Text(item.text).font(.system(size: 13)).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.middle)
                    Tag.local.fixedSize()
                    Spacer(minLength: 4)
                    Button { c.undo() } label: { Text("撤销").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.accentInk).padding(.horizontal, 8).frame(height: 28).contentShape(.rect) }.buttonStyle(.press)
                }
                .padding(.leading, 12).padding(.trailing, 6).frame(height: Self.height).frame(maxWidth: .infinity).contentShape(.rect)
                .floorPlate(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .transition(Motion.appear(.offset(y: Motion.shift(12))))
                .accessibilityElement(children: .contain)
            }
        }
        .animation(.easeInOut(duration: Motion.reduced ? Motion.Time.fade : 0.2), value: item?.tick)
        // 到点自己收。列表栏整个被拆过（换主色）再出来时，按原来那个时刻算，不重新数
        .task(id: item?.tick) {
            guard let item else { return }
            try? await Task.sleep(for: .seconds(max(0, item.until.timeIntervalSinceNow))); if !Task.isCancelled { c.drop(item.tick) }
        }
    }
}

/// 还剩几秒：外面一圈匀速走完，中间的数换的时候从上面落下来
struct Countdown: View {
    let until: Date
    /// 一共数几秒：圆环从哪里开始走
    var total = UndoCenter.stay
    @State private var left = 0
    var body: some View {
        ZStack {
            CountRing(until: until, total: total)
            Text("\(max(1, left))").font(.system(size: 11, weight: .medium).monospacedDigit()).foregroundStyle(Theme.text2).id(left)
                .transition(.asymmetric(insertion: Motion.appear(.offset(y: Motion.shift(-10))), removal: Motion.appear(.offset(y: Motion.shift(10)))))
        }
        .frame(width: 22, height: 22).animation(.easeOut(duration: 0.12), value: left).accessibilityHidden(true)
        .onAppear { left = now }
        // 一秒醒一次，条收了就没了
        .task { while !Task.isCancelled, now > 0 { left = now; let s = until.timeIntervalSinceNow; try? await Task.sleep(for: .seconds(max(0.02, s - s.rounded(.down)) + 0.005)) } }
    }
    private var now: Int { Int(until.timeIntervalSinceNow.rounded(.up)) }
}
/// 圆环走的是图层动画，不用一帧帧重画
private struct CountRing: NSViewRepresentable {
    let until: Date, total: Double
    final class V: NSView {
        private let ring = CAShapeLayer(), base = CAShapeLayer()
        var until = Date(), total = UndoCenter.stay
        override init(frame: NSRect) {
            super.init(frame: frame); wantsLayer = true
            for l in [base, ring] { l.fillColor = nil; l.lineWidth = 2; l.lineCap = .round; layer?.addSublayer(l) }
        }
        required init?(coder: NSCoder) { fatalError() }
        override func layout() {
            super.layout()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            // 从正上方开始，顺时针收短
            let p = CGMutablePath(), c = CGPoint(x: bounds.midX, y: bounds.midY)
            p.addArc(center: c, radius: bounds.width / 2 - 1, startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi, clockwise: true)
            for l in [base, ring] { l.frame = bounds; l.path = p }
            CATransaction.commit()
        }
        override var wantsUpdateLayer: Bool { true }
        override func updateLayer() { effectiveAppearance.performAsCurrentDrawingAppearance { ring.strokeColor = NSColor(Theme.accent).cgColor; base.strokeColor = NSColor(Theme.line2).cgColor } }
        override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); needsDisplay = true }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            let left = max(0, until.timeIntervalSinceNow)
            CATransaction.begin(); CATransaction.setDisableActions(true); ring.strokeStart = 1; CATransaction.commit()
            let a = CABasicAnimation(keyPath: "strokeStart")
            a.fromValue = 1 - left / total; a.toValue = 1; a.duration = left; a.timingFunction = CAMediaTimingFunction(name: .linear)
            ring.add(a, forKey: "count")
        }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> V { let v = V(); v.until = until; v.total = total; return v }
    func updateNSView(_ v: V, context: Context) {}
}
