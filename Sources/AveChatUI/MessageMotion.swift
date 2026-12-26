import AppKit
import ChatCore

/// 消息列表末尾多了几条时的动画：旧消息一起平滑上移让出位置，新气泡从下面升上来、同时淡入。
/// 做法：表格先照常重画并直接滚到底（位置一步到位，行高缓存、滚动位置都不受影响），再给图层加一段「从原来的样子走到现在」的位移。
/// 动画在图层上由系统自己走，主线程忙的时候也不卡；走完图层自己复原，不留状态
enum RowMotion {
    /// 只多这么几条才动；一下来很多条时逐条升上来反而看不清
    static let most = 3
    /// 自己一次发的例外：九张图加一段话是一起点出来的，一起升
    static let batch = PendingImage.maxCount + 1
    /// 自己发的：从输入框那里升上来。别人发的：短一点、幅度小一点
    static let mine = 0.36, others = 0.25
    /// 新气泡比「正好让出的那段」再低多少起步
    static let extraMine: CGFloat = 44, extraOthers: CGFloat = 14
    /// 插在旧消息中间的那条等到走过几成时间再露出来：曲线先快后慢，这时位置已经让出九成多
    static let wait = 0.6

    /// 前后两次的行对比出来的结果
    struct Change: Equatable {
        /// 新冒出来的行
        var fresh: [String] = []
        /// 发出去的那条被服务器回来的正式消息换掉：旧 id → 新 id。是同一条，不能再动一次
        var renamed: [String: String] = [:]
    }
    /// 回 nil：不是「只在末尾多了几条」（往上翻历史、换了一页、撤回、折叠……），不做动画
    static func change(from old: [Row], to new: [Row]) -> Change? {
        let a = core(old), b = core(new)
        guard !a.isEmpty else { return nil }
        // 发送中的几条总是排在最末尾，别人新说的会插在它们上面，所以分两段比
        let base = a.count - a.reversed().prefix(while: isOutgoing).count
        // 只比开头一行和末尾几十行：行是按序号排的，这两头对得上中间就没变。几千条的群每次都整个比一遍太费
        let from = max(0, base - 40)
        guard b.count >= base, b.count - a.count <= most + batch, base == 0 || a.first?.id == b.first?.id,
              (from..<base).allSatisfy({ a[a.startIndex + $0].id == b[b.startIndex + $0].id }) else { return nil }
        var rest = Array(b[(b.startIndex + base)...]), c = Change()
        for o in a[(a.startIndex + base)...] {
            guard case let .outgoing(it, _, _) = o else { return nil }
            if let i = rest.firstIndex(where: { $0.id == o.id }) { rest.remove(at: i); continue }
            // 换成了正式消息：知道序号的按序号认，还不知道的认第一条我发的
            guard let i = rest.firstIndex(where: { if case let .message(m, mine, _, _) = $0 { return it.seq.map { $0 == m.seq } ?? mine }; return false }) else { return nil }
            c.renamed[o.id] = rest[i].id; rest.remove(at: i)
        }
        let mine = rest.count(where: isOutgoing)
        guard rest.count - mine <= most, mine <= batch else { return nil }
        c.fresh = rest.map(\.id)
        return c
    }
    private static func isOutgoing(_ r: Row) -> Bool { if case .outgoing = r { return true }; return false }
    /// 去掉头尾垫的空白行
    private static func core(_ r: [Row]) -> ArraySlice<Row> {
        var s = r[...]
        if let f = s.first, ConversationLayout.gapHeight(f) != nil { s = s.dropFirst() }
        if let l = s.last, ConversationLayout.gapHeight(l) != nil { s = s.dropLast() }
        return s
    }
    static func isMine(_ r: Row) -> Bool { switch r { case .outgoing: return true; case let .message(_, mine, _, _): return mine; default: return false } }

    /// 先快后慢，没有回弹
    static let curve: Curve = (0.22, 0.72, 0.22, 1)
    /// 行让位、变高（和输入框变高用同一档，见 MotionKit 的 Motion.row）；列表滚过去
    static let settling: Curve = (0, 0, 0.58, 1), gliding: Curve = (0.2, 0.8, 0.2, 1)
    typealias Curve = (x1: Double, y1: Double, x2: Double, y2: Double)
    static func timing(_ curve: Curve) -> CAMediaTimingFunction { CAMediaTimingFunction(controlPoints: Float(curve.x1), Float(curve.y1), Float(curve.x2), Float(curve.y2)) }
    /// 这条曲线在 t（0…1）走到了几成。中途又来一条时要从屏幕上此刻的位置接着走，得自己算得出来
    static func eased(_ t: Double) -> Double { eased(t, curve) }
    static func eased(_ t: Double, _ curve: Curve) -> Double {
        guard t > 0 else { return 0 }; guard t < 1 else { return 1 }
        func at(_ s: Double, _ a: Double, _ b: Double) -> Double { let r = 1 - s; return 3 * r * r * s * a + 3 * r * s * s * b + s * s * s }
        var lo = 0.0, hi = 1.0
        for _ in 0..<30 { let m = (lo + hi) / 2; if at(m, curve.x1, curve.x2) < t { lo = m } else { hi = m } }
        return at((lo + hi) / 2, curve.y1, curve.y2)
    }

    /// 一段正在走的动画：从 dy（往下偏多少点）、alpha 走到原位、不透明
    struct Flight {
        var dy: CGFloat, alpha: Double = 1
        var start: CFTimeInterval, duration: Double
        var curve = RowMotion.curve
        func left(_ now: CFTimeInterval) -> Double { 1 - eased((now - start) / duration, curve) }
        func shift(_ now: CFTimeInterval) -> CGFloat { dy * left(now) }
        func opacity(_ now: CFTimeInterval) -> Double { 1 - (1 - alpha) * left(now) }
        func over(_ now: CFTimeInterval) -> Bool { now >= start + duration }
    }

    static let shiftKey = "ave.rise", fadeKey = "ave.fade", growKey = "ave.grow"
    @MainActor static func clear(_ l: CALayer?) {
        l?.removeAnimation(forKey: shiftKey); l?.removeAnimation(forKey: fadeKey)
        if l?.mask?.name == growKey { l?.mask = nil }
    }
    @MainActor static func attach(_ f: Flight, to v: NSView) {
        // 刚建出来、还没画过的行没有图层：先要一个
        v.wantsLayer = true
        guard let l = v.layer else { return }
        l.removeAnimation(forKey: shiftKey); l.removeAnimation(forKey: fadeKey)
        // 图层的 y 往哪边是下，跟着外面那个视图走（表格、滚动区都是从上往下排的）
        let down: CGFloat = v.superview?.isFlipped ?? true ? 1 : -1
        func add(_ key: String, _ path: String, _ from: Double, _ to: Double, additive: Bool) {
            let a = CABasicAnimation(keyPath: path)
            a.fromValue = from; a.toValue = to; a.isAdditive = additive; a.timingFunction = timing(f.curve); a.duration = f.duration
            // 用算好的开始时间：行视图中途被重建时重新挂上，还是接着原来的进度走。开始前那一点点时间停在起点
            a.beginTime = l.convertTime(f.start, from: nil); a.fillMode = .backwards
            l.add(a, forKey: key)
        }
        if abs(f.dy) >= 0.5 { add(shiftKey, "transform.translation.y", Double(f.dy * down), 0, additive: true) }
        if f.alpha < 1 { add(fadeKey, "opacity", f.alpha, 1, additive: false) }
    }
}
