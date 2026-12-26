import SwiftUI
import AppKit
import ChatCore

/// 日历里的一个月：哪几格是空的、一共几天。周一排在最前
struct DayMonth: Equatable {
    var year: Int, month: Int
    static let titles = ["一", "二", "三", "四", "五", "六", "日"]
    init(_ d: Date, _ cal: Calendar = .current) { let c = cal.dateComponents([.year, .month], from: d); year = c.year ?? 2000; month = c.month ?? 1 }
    func moved(_ n: Int) -> DayMonth { var m = self; let k = year * 12 + month - 1 + n; m.year = k / 12; m.month = k % 12 + 1; return m }
    var order: Int { year * 12 + month }
    var name: String { "\(year)年\(month)月" }
    func start(_ day: Int, _ cal: Calendar = .current) -> Date { cal.date(from: DateComponents(year: year, month: month, day: day)) ?? Date() }
    /// 头一天前面空几格
    func lead(_ cal: Calendar = .current) -> Int { (cal.component(.weekday, from: start(1, cal)) + 5) % 7 }
    func days(_ cal: Calendar = .current) -> Int { cal.range(of: .day, in: .month, for: start(1, cal))?.count ?? 30 }
    /// 那一天从几点到几点（秒）。按日历算，不按 24 小时：换夏令时的那天只有 23 小时
    func span(_ day: Int, _ cal: Calendar = .current) -> Range<Int> {
        let a = cal.startOfDay(for: start(day, cal)), b = cal.date(byAdding: .day, value: 1, to: a) ?? a.addingTimeInterval(86400)
        return Int(a.timeIntervalSince1970)..<Int(cal.startOfDay(for: b).timeIntervalSince1970)
    }
}

/// 正在找的那一次。面板收起来就不找了
@MainActor @Observable final class DayJump {
    static let shared = DayJump()
    /// 找的是哪天、已经问了几次
    private(set) var busy: (name: String, asked: Int)?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var turn = 0
    func go(_ m: DayMonth, _ day: Int, in chat: String, _ app: AppModel) {
        cancel(); turn += 1
        let mine = turn, name = "\(m.month)月\(day)日"
        busy = (name, 0)
        task = Task {
            let r = await app.store.find(day: m.span(day), in: chat) { n in if self.turn == mine { self.busy = (name, n) } }
            guard self.turn == mine else { return }
            self.busy = nil; self.task = nil
            switch r {
            case let .hit(h):
                RowPanelState.shared.close(); app.jump(to: h.seq, in: chat)
                if !h.exact { app.toast("\(name)没有消息，到了之后最近的一条（\(Timeline().dayLabel(h.at))）") }
            case .later: app.toast("\(name)以后还没有消息")
            case let .failed(why): app.toast(why)
            case .cancelled: break
            }
        }
    }
    func cancel() { turn += 1; task?.cancel(); task = nil; busy = nil }
}

/// 挑一天，跳到那天的第一条消息
struct DayPicker: View {
    nonisolated static let cell: CGFloat = 32, gap: CGFloat = 4
    /// 面板多宽：七格加上两边的留白
    nonisolated static let width: CGFloat = cell * 7 + gap * 6 + 32 + 28
    let chat: String
    @Environment(AppModel.self) private var app
    @State private var month = DayMonth(Date())
    /// 往哪边翻的：新的一月从那边滑进来
    @State private var way = 1
    var body: some View {
        let now = DayMonth(Date()), today = Calendar.current.component(.day, from: Date()), jump = DayJump.shared
        VStack(spacing: 10) {
            HStack(spacing: 2) {
                Text(month.name).font(.system(size: 14, weight: .medium).monospacedDigit()).foregroundStyle(Theme.text).contentTransition(.numericText(value: Double(month.order)))
                Spacer()
                IconButton(icon: "chevron.left", help: "上个月", size: 28) { turn(-1) }
                IconButton(icon: "chevron.right", help: "下个月", size: 28) { turn(1) }.disabled(month.order >= now.order).opacity(month.order >= now.order ? 0.3 : 1)
            }.padding(.leading, 9)
            VStack(spacing: Self.gap) {
                HStack(spacing: Self.gap) { ForEach(DayMonth.titles, id: \.self) { Text($0).font(.system(size: 11.5)).foregroundStyle(Theme.muted).frame(width: Self.cell, height: 20) } }
                ZStack(alignment: .top) {
                    grid(now, today).id(month.order).transition(Motion.appear(.offset(x: Motion.shift(CGFloat(way) * 24))))
                }
                // 六行的位置一直留着：翻月时面板不会忽高忽低
                .frame(height: Self.cell * 6 + Self.gap * 5, alignment: .top)
            }
            .allowsHitTesting(jump.busy == nil).opacity(jump.busy == nil ? 1 : 0.4)
            HStack(spacing: 8) {
                if let b = jump.busy {
                    Spinner(size: .line, tone: Theme.text2)
                    Text(b.asked > 0 ? "正在找\(b.name)，看了 \(b.asked) 处" : "正在找\(b.name)").font(.system(size: 12).monospacedDigit()).foregroundStyle(Theme.text2).lineLimit(1)
                    Spacer(minLength: 0)
                    PushButton(title: "取消", height: 26) { jump.cancel() }
                } else { Text("那天没有消息，就去之后最近的一条").font(.system(size: 12)).foregroundStyle(Theme.muted); Spacer(minLength: 0) }
            }.padding(.horizontal, 9).frame(height: 26)
        }
        .frame(maxWidth: .infinity).animation(Motion.row, value: jump.busy == nil)
        .onDisappear { jump.cancel() }
    }
    private func turn(_ n: Int) { way = n; withAnimation(Motion.row) { month = month.moved(n) } }
    private func grid(_ now: DayMonth, _ today: Int) -> some View {
        let lead = month.lead(), days = month.days()
        return VStack(spacing: Self.gap) {
            ForEach(0..<((lead + days + 6) / 7), id: \.self) { w in
                HStack(spacing: Self.gap) {
                    ForEach(0..<7, id: \.self) { k in
                        let d = w * 7 + k - lead + 1
                        if d < 1 || d > days { Color.clear.frame(width: Self.cell, height: Self.cell) }
                        else { DayCell(day: d, today: month == now && d == today, off: month.order > now.order || (month == now && d > today)) { DayJump.shared.go(month, d, in: chat, app) } }
                    }
                }
            }
        }
    }
}

private struct DayCell: View {
    let day: Int, today: Bool, off: Bool, pick: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: pick) {
            Text("\(day)").font(.system(size: 13, weight: today ? .semibold : .regular).monospacedDigit()).foregroundStyle(today ? Theme.accentInk : Theme.text)
                .frame(width: DayPicker.cell, height: DayPicker.cell)
                .background(hover && !off ? Theme.accent.opacity(0.16) : .clear, in: .circle)
                .overlay { if today { Circle().strokeBorder(Theme.accent.opacity(0.7), lineWidth: 1.5) } }
                .contentShape(.circle)
        }
        .buttonStyle(.press).disabled(off).opacity(off ? 0.3 : 1).onHover { hover = $0 }
        .accessibilityLabel(today ? "\(day)日，今天" : "\(day)日")
    }
}
