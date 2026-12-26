import SwiftUI
import ChatCore

/// 一条消息里有好几张图：拼成一整块，不再一张接一张竖着排。
/// 怎么拼：把「每行放几张」「左边一张大的、右边一摞」这几类排法都试一遍，各排成正好一样宽的一块，
/// 挑裁得最少、整块不高不扁、又没有特别小的那一种。全按消息里带的宽高算，图没到之前位置就定好了，列表不会跳
struct AlbumGrid: Equatable {
    /// 整块最宽、最高；图和图之间的缝；一张最窄多窄；一块最多放几张
    static let side: CGFloat = 320, gap: CGFloat = 4, least: CGFloat = 70, most = 10
    /// 里面的角
    static let inner: CGFloat = 2

    struct Cell: Equatable {
        var frame: CGRect
        /// 是不是贴着整块的四个角：贴着的圆角大，里面的只有一点点
        var tl = false, tr = false, bl = false, br = false
        func corners(_ outer: CGFloat) -> RectangleCornerRadii { .init(topLeading: tl ? outer : inner, bottomLeading: bl ? outer : inner, bottomTrailing: br ? outer : inner, topTrailing: tr ? outer : inner) }
    }
    var cells: [Cell]
    var size: CGSize

    /// shapes：每张的宽高比。没带宽高的给 1
    init(_ shapes: [CGFloat]) {
        // 特别长、特别扁的裁一点，不让一张把别的都挤没了
        let r = shapes.map { min(1.9, max(0.56, $0.isFinite && $0 > 0 ? $0 : 1)) }
        guard r.count > 1 else {
            let k = min(Self.side / (r.first ?? 1), Self.side), s = CGSize(width: (k * (r.first ?? 1)).rounded(), height: k.rounded())
            cells = r.isEmpty ? [] : [Cell(frame: CGRect(origin: .zero, size: s), tl: true, tr: true, bl: true, br: true)]; size = r.isEmpty ? .zero : s; return
        }
        var best: (cost: CGFloat, frames: [CGRect])?
        func weigh(_ f: [CGRect], _ bias: CGFloat = 0) {
            let c = Self.cost(f, r) + bias
            if best == nil || c < best!.cost - 0.0001 { best = (c, f) }
        }
        for rows in Self.splits(r.count) { weigh(Self.stack(r, rows)) }
        // 头一张是竖的：左边放它，右边摞着剩下的。别的情况也能用，但不优先
        if r.count == 3 || r.count == 4 { weigh(Self.beside(r), r[0] < 0.8 ? -0.35 : r[0] > 1.2 ? 0.5 : 0) }
        let f = best!.frames, w = f.map(\.maxX).max() ?? 0, h = f.map(\.maxY).max() ?? 0
        size = CGSize(width: w, height: h)
        cells = f.map { c in
            let l = c.minX < 0.5, t = c.minY < 0.5, e = c.maxX > w - 0.5, b = c.maxY > h - 0.5
            return Cell(frame: c, tl: l && t, tr: e && t, bl: l && b, br: e && b)
        }
    }

    /// n 张分成几行、每行几张。一行最多 4 张；先后不变
    static func splits(_ n: Int) -> [[Int]] {
        if n == 0 { return [[]] }
        return (1...min(4, n)).flatMap { a in splits(n - a).map { [a] + $0 } }
    }
    /// 一行一行地排：同一行一样高，每行都正好占满整块的宽
    private static func stack(_ r: [CGFloat], _ rows: [Int]) -> [CGRect] {
        var at = 0, heights: [CGFloat] = []
        for n in rows { heights.append((side - gap * CGFloat(n - 1)) / r[at..<at + n].reduce(0, +)); at += n }
        // 太高了：各行一起压矮（多裁一点），宽不变
        let room = side - gap * CGFloat(rows.count - 1), sum = heights.reduce(0, +)
        if sum > room { heights = heights.map { $0 * room / sum } }
        var out: [CGRect] = [], y: CGFloat = 0; at = 0
        for (n, tall) in zip(rows, heights) {
            let h = tall.rounded(), wide = side - gap * CGFloat(n - 1), w = share(r[at..<at + n], wide), all = w.reduce(0, +)
            var x: CGFloat = 0, used: CGFloat = 0
            for k in 0..<n {
                used += w[k]
                // 按累计的比例取整：一行加起来正好是整块的宽，右边对得齐
                let end = (wide * used / all).rounded() + gap * CGFloat(k)
                out.append(CGRect(x: x, y: y, width: end - x, height: h)); x = end + gap
            }
            y += h + gap; at += n
        }
        return out
    }
    /// 一行里各占多宽：按宽高比分，太窄的那张补到 70，差的从别的里面匀
    private static func share(_ r: ArraySlice<CGFloat>, _ wide: CGFloat) -> [CGFloat] {
        let all = r.reduce(0, +), w = r.map { wide * $0 / all }, short = w.reduce(0) { $0 + max(0, least + 1 - $1) }, spare = w.reduce(0) { $0 + max(0, $1 - least - 1) }
        guard short > 0, spare > short else { return w }
        return w.map { $0 <= least + 1 ? least + 1 : $0 - ($0 - least - 1) * short / spare }
    }
    /// 左边一张占满高，右边一摞一样宽
    private static func beside(_ r: [CGFloat]) -> [CGRect] {
        let rest = r.dropFirst(), n = CGFloat(rest.count), s = rest.reduce(0) { $0 + 1 / $1 }
        // 左宽 = r0 × 高；右边每张高 = 右宽 ÷ 比例，加上缝也等于这个高；两边加一条缝正好是整块的宽
        let ideal = (side - gap + gap * (n - 1) / s) / (r[0] + 1 / s), tall = min(side, ideal).rounded()
        let left = min(side - gap - least, max(least, r[0] * ideal)).rounded(), wide = side - gap - left, room = tall - gap * (n - 1)
        var out = [CGRect(x: 0, y: 0, width: left, height: tall)], used: CGFloat = 0, y: CGFloat = 0
        for (i, x) in rest.enumerated() {
            used += 1 / x
            let end = (room * used / s).rounded() + gap * CGFloat(i)
            out.append(CGRect(x: left + gap, y: y, width: wide, height: end - y)); y = end + gap
        }
        return out
    }
    /// 越小越好：裁掉多少、整块离得体的高差多少、大小匀不匀；窄过 70 的重罚
    private static func cost(_ f: [CGRect], _ r: [CGFloat]) -> CGFloat {
        let h = f.map(\.maxY).max() ?? 1, mean = f.reduce(0) { $0 + $1.width * $1.height } / CGFloat(f.count)
        var c = abs(h - side * 0.82) / side * 1.4
        for (x, k) in zip(f, r) {
            let now = x.width / max(1, x.height)
            c += (1 - min(now / k, k / now)) * 2.2 / CGFloat(f.count)
            c += abs(x.width * x.height - mean) / mean * 0.3 / CGFloat(f.count)
            if x.width < least - 0.5 || x.height < least * 0.8 { c += 3 }
        }
        return c
    }
}

/// 一条消息的各段里，哪几段连着是图片、视频，可以拼成一块。表情包、文字、卡片不拼
enum AlbumRun: Equatable {
    case one(Int), album(Range<Int>)
    static func fits(_ p: Piece) -> Bool { switch p { case .image, .video: return true; default: return false } }
    static func make(_ pieces: [Piece]) -> [AlbumRun] {
        var out: [AlbumRun] = [], i = 0
        while i < pieces.count {
            var j = i
            while j < pieces.count, j - i < AlbumGrid.most, fits(pieces[j]) { j += 1 }
            // 十一张时别剩一张孤零零的：这一块少放一张
            if j - i == AlbumGrid.most, j < pieces.count, fits(pieces[j]), j + 1 == pieces.count || !fits(pieces[j + 1]) { j -= 1 }
            if j - i > 1 { out.append(.album(i..<j)); i = j } else { out.append(.one(i)); i += 1 }
        }
        return out
    }
    static func shape(_ p: Piece) -> CGFloat {
        switch p { case let .image(_, _, w, h, _), let .video(_, _, w, h, _, _): return w > 0 && h > 0 ? w / h : 1; default: return 1 }
    }
}

/// 按定好的位置摆几张图。外面给的地方不够宽（窗口拉到最窄、会话预览的小窗）就整块按比例缩小，不会伸到气泡外面、被窗口边切掉
struct FitCells: Layout {
    var size: CGSize, frames: [CGRect]
    static func scale(_ size: CGSize, in width: CGFloat?) -> CGFloat { guard let w = width, w.isFinite, size.width > 0, w < size.width else { return 1 }; return max(0, w / size.width) }
    func sizeThatFits(proposal p: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let k = Self.scale(size, in: p.width); return k == 1 ? size : CGSize(width: size.width * k, height: (size.height * k).rounded())
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let k = Self.scale(size, in: b.width)
        for (v, f) in zip(subviews, frames) { v.place(at: CGPoint(x: b.minX + f.minX * k, y: b.minY + f.minY * k), anchor: .topLeading, proposal: .init(width: f.width * k, height: f.height * k)) }
    }
}

/// 拼好的一块。每一格还是原来的那张图：点开看大图、右键菜单认得出点的是哪张，都不变
struct AlbumView: View {
    let pieces: [Piece], range: Range<Int>
    /// 外面的圆角：不套气泡时大，在气泡里小一点
    var corner: CGFloat = 14
    var stamp: Stamp? = nil
    let ctx: (Int) -> PieceContext
    var body: some View {
        let g = AlbumGrid(pieces[range].map(AlbumRun.shape))
        FitCells(size: g.size, frames: g.cells.map(\.frame)) {
            ForEach(Array(range), id: \.self) { i in
                MediaPiece(piece: pieces[i], ctx: ctx(i), corner: corner, cell: .init(corners: g.cells[i - range.lowerBound].corners(corner)))
            }
        }
        .overlay(alignment: .bottomTrailing) { stamp.padding(6).allowsHitTesting(false) }
        .accessibilityElement(children: .contain).accessibilityLabel("\(range.count) 张图片")
    }
}
