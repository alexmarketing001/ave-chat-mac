import SwiftUI

/// 上下拖着换先后：置顶的会话（按住就拖）、左边一栏的自定义分组（按住一会儿再拖）。算法和「聊天分组」页是同一份（ChatListLogic.slot / gap）。
/// 拖到哪了放在这里，不放在列表里：鼠标每动一下只有能换位置的那几行重摆，整列不重算
@MainActor @Observable final class RowDrag {
    static let pins = RowDrag(), rail = RowDrag()
    static var spring: Animation? { Motion.reduced ? nil : .snappy(duration: 0.26) }
    struct Held: Equatable {
        var id: String, from: Int, count: Int, row: CGFloat, dy: CGFloat = 0
        var to: Int { ChatListLogic.slot(from, moved: dy, row: row, count: count) }
    }
    private(set) var held: Held?
    /// 拿着、或刚放下还在落位。分组栏这时把选中的底画在那一项自己身上，跟着它一起走
    private(set) var busy = false
    @ObservationIgnored private var turn = 0

    func move(_ id: String, _ from: Int, _ count: Int, _ row: CGFloat, dy: CGFloat) {
        if !busy { busy = true }
        held = Held(id: id, from: from, count: count, row: row, dy: dy)
    }
    /// 松手或被打断。回：该落在第几个；没拿着就是 nil
    @discardableResult func drop() -> Int? {
        guard let h = held else { return nil }
        held = nil; turn += 1; let t = turn
        Task { [weak self] in try? await Task.sleep(for: .seconds(0.3)); if let self, self.turn == t, self.held == nil { self.busy = false } }
        return h.to
    }
    /// 第 i 行现在该偏多少。手里那行跟着鼠标，最多出头 8 点，出不了能换位置的这一段；别的行让开一格
    static func shift(_ i: Int, _ h: Held) -> CGFloat {
        if i != h.from { return CGFloat(ChatListLogic.gap(i, from: h.from, to: h.to)) * h.row }
        return min(max(h.dy, -CGFloat(i) * h.row - 8), CGFloat(h.count - 1 - i) * h.row + 8)
    }
}

/// 挂在能拖的那一行上。index 不在前 count 个里（没置顶的会话）就什么都不做
struct DragSort: ViewModifier {
    let drag: RowDrag, id: String, index: Int, count: Int
    /// 一格多高（带上行距）
    let row: CGFloat
    /// 要按住 0.2 秒才拿得起来，拿起时放大一点
    var hold = false
    /// 拿起来时垫的底
    var plate = true
    /// 会话列表：这一行还能左右滑开（见 RowReveal）。两种挪动合在一层里，每行少建一层
    var slides = false
    let place: (Int) -> Void
    @GestureState private var pressing = false
    func body(content: Content) -> some View {
        let able = count > 1 && index < count
        let h = able ? drag.held : nil, mine = h?.id == id, x = slides && RowReveal.shared.id == id ? RowReveal.shared.x : 0
        content
            .background { if mine, plate { RoundedRectangle(cornerRadius: 12).fill(Theme.card).shadow(color: .black.opacity(0.22), radius: 9, y: 3) } }
            .scaleEffect(mine && hold ? Motion.scale(1.03) : 1)
            .offset(x: x, y: h.map { RowDrag.shift(index, $0) } ?? 0)
            // 手里那一行紧跟鼠标，不带动画；别的行让位时才带
            .animation(mine ? nil : RowDrag.spring, value: h?.to)
            .zIndex(mine ? 1 : 0)
            // 拖不了的行不挂手势：每滚出来一行都要建一份
            .highPriorityGesture(able ? gesture : nil)
            // 拖到一半被打断（窗口失去焦点之类）不会有「松手」：晚一拍看还没落下，就放回原处
            .onChange(of: pressing) { _, on in if !on { DispatchQueue.main.async { if drag.held?.id == id { withAnimation(RowDrag.spring) { _ = drag.drop() } } } } }
    }
    private var gesture: some Gesture {
        let pull = DragGesture(minimumDistance: hold ? 0 : 4, coordinateSpace: .global)
        // 还没拿起来时是 nan
        let way: AnyGesture<CGFloat> = hold
            ? AnyGesture(LongPressGesture(minimumDuration: 0.2, maximumDistance: 4).sequenced(before: pull).map { v in if case let .second(true, d) = v { d?.translation.height ?? 0 } else { .nan } })
            : AnyGesture(pull.map(\.translation.height))
        return way.updating($pressing) { _, s, _ in s = true }
            .onChanged { dy in
                // 已经拖到列表外面、要放进分组了：不再换先后
                guard !dy.isNaN, !ChatCarry.shared.busy else { return }
                if drag.held?.id == id { drag.move(id, index, count, row, dy: dy) } else { withAnimation(RowDrag.spring) { drag.move(id, index, count, row, dy: dy) } }
            }
            .onEnded { _ in
                guard drag.held?.id == id else { return }
                // 换顺序和「手松开」写在同一个动画里：手里那行从现在的位置落下去，别的行本来就让好了位置，不会再动
                withAnimation(RowDrag.spring) { if let to = drag.drop() { place(to) } }
            }
    }
}

extension ChatListLogic {
    /// 在当前分组里拖了一个置顶的会话：shown 是列表里看得到的几个置顶（按先后），把 id 挪到其中第 to 个。
    /// 看不到的置顶（别的分组里的、归档了的）留在原来的位置上
    static func placePin(_ id: String, at to: Int, shown: [String], _ pins: [String]) -> [String] {
        guard let from = shown.firstIndex(of: id), shown.indices.contains(to), from != to else { return pins }
        var l = shown; l.insert(l.remove(at: from), at: to)
        let has = Set(shown); var next = l.makeIterator()
        return pins.map { has.contains($0) ? next.next() ?? $0 : $0 }
    }
}
