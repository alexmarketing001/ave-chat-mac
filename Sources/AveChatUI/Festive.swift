import SwiftUI
import AppKit

/// 喜庆的那几样：烟花、红包雨。「关于」页用。
/// 每一粒此刻在哪、多亮，只由「过了多久」和它自己的编号算出来；全放完就整个拆掉，页面开着不动时不占一点处理器。
/// 系统开了「减弱动态效果」、省电时一粒都不放
@MainActor @Observable final class Party {
    struct Show: Identifiable, Equatable {
        enum Kind: Equatable { case firework, rain }
        let id: Int, kind: Kind, at: CGPoint, began: TimeInterval
        var life: Double { kind == .firework ? Festive.life : Festive.pour }
    }
    private(set) var shows: [Show] = []
    /// 红包雨中间那句话
    private(set) var cheer: String?
    @ObservationIgnored private var count = 0
    @ObservationIgnored private var cheers = 0
    @ObservationIgnored private var taps = 0
    @ObservationIgnored private var tapped = -Double.infinity
    @ObservationIgnored var clock: () -> TimeInterval = { Date.timeIntervalSinceReferenceDate }
    /// 连着点几下下红包雨；两下之间最多隔多久
    static let lucky = 8, gap = 1.5
    /// 同时最多放几个：一直狂点也不卡
    static let most = 10

    func fire(at p: CGPoint) { add(.firework, p) }
    func rain(_ words: String) {
        guard cheer == nil else { return }
        cheer = words; cheers += 1; let n = cheers; add(.rain, .zero)
        // 不放动画时那句话也要收
        if Motion.reduced { Task { try? await Task.sleep(for: .seconds(2)); if n == cheers { cheer = nil } } }
    }
    /// 点了一下标志。连着点够了回 true
    @discardableResult func tap(at p: CGPoint) -> Bool {
        let t = clock(); taps = t - tapped <= Self.gap ? taps + 1 : 1; tapped = t
        if taps >= Self.lucky { taps = 0; rain("恭喜发财"); return true }
        fire(at: p); return false
    }
    func clear() { shows = []; cheer = nil; cheers += 1; taps = 0 }
    private func add(_ k: Show.Kind, _ p: CGPoint) {
        count += 1
        guard !Motion.reduced else { return }
        if shows.count >= Self.most, let i = shows.firstIndex(where: { $0.kind == .firework }) { shows.remove(at: i) }
        let n = cheers, s = Show(id: count, kind: k, at: p, began: clock()); shows.append(s)
        Task { try? await Task.sleep(for: .seconds(s.life + 0.05)); shows.removeAll { $0.id == s.id }; if k == .rain, n == cheers { cheer = nil } }
    }
}

/// 烟花、红包雨怎么飞
enum Festive {
    static let life = 1.7, pour = 5.0, sparks = 64, drops = 54
    /// 金、米白、粉、橙黄、淡紫、青：红底、夜空底上都看得清
    static let colors: [Color] = [0xffd166, 0xfff0c4, 0xff9dbd, 0xffb547, 0xc4b5fd, 0x5eead4].map { Color(hex: $0) }
    /// 0–1，同一个编号永远是同一个数
    static func roll(_ a: Int, _ b: Int, _ c: Int = 0) -> Double {
        var x = UInt64(truncatingIfNeeded: a &* 73_856_093 ^ b &* 19_349_663 ^ c &* 83_492_791) &+ 0x9e37_79b9_7f4a_7c15
        x = (x ^ (x >> 30)) &* 0xbf58_476d_1ce4_e5b9; x = (x ^ (x >> 27)) &* 0x94d0_49bb_1331_11eb; x ^= x >> 31
        return Double(x >> 11) / Double(1 << 53)
    }
    struct Spark { var at: CGPoint, tail: CGPoint, color: Int, alpha: Double, width: Double }
    /// 炸开以后往外冲、被空气拖慢、往下坠，边飞边淡
    static func spark(_ show: Int, _ i: Int, _ t: Double) -> Spark? {
        guard t >= 0, t < life else { return nil }
        let a = (Double(i) + roll(show, i)) / Double(sparks) * 2 * .pi, v = 150 + 230 * roll(show, i, 1).squareRoot(), drag = 2.6
        func place(_ t: Double) -> CGPoint { let d = v * (1 - exp(-drag * t)) / drag; return CGPoint(x: cos(a) * d, y: sin(a) * d + 62 * t * t) }
        let left = 1 - t / (life * (0.7 + 0.3 * roll(show, i, 2))); guard left > 0 else { return nil }
        // 每一发两种颜色
        let c = (show + (roll(show, i, 3) < 0.7 ? 0 : 2)) % colors.count
        return Spark(at: place(t), tail: place(max(0, t - 0.055)), color: c, alpha: min(1, left * 1.6), width: 1.8 + 1.8 * left)
    }
    enum Piece: Equatable { case envelope, coin, ribbon }
    struct Drop { var at: CGPoint, piece: Piece, turn: Double, flip: Double, scale: Double, color: Int, alpha: Double }
    /// 从上面一阵阵落下来，左右晃、打着转。到点以前全部落出去
    static func drop(_ show: Int, _ i: Int, _ t: Double, in s: CGSize) -> Drop? {
        let wait = roll(show, i) * 1.9, took = 2.1 + 0.9 * roll(show, i, 1), k = (t - wait) / took
        guard k > 0, k < 1 else { return nil }
        let x = roll(show, i, 2) * s.width + sin(k * 7 + roll(show, i, 3) * 6) * 16, y = -50 + (s.height + 100) * (0.55 * k + 0.45 * k * k)
        let piece: Piece = i % 3 == 0 ? .envelope : i % 3 == 1 ? .coin : .ribbon
        return Drop(at: CGPoint(x: x, y: y), piece: piece, turn: (roll(show, i, 4) - 0.5) * 1.2 + sin(k * 5 + Double(i)) * 0.35, flip: cos(k * 13 + Double(i)), scale: 0.8 + 0.5 * roll(show, i, 5), color: i % colors.count, alpha: min(1, (1 - k) * 6))
    }

    static func draw(_ shows: [Party.Show], now: TimeInterval, _ g: inout GraphicsContext, _ size: CGSize) {
        for s in shows {
            let t = now - s.began
            if s.kind == .firework {
                // 炸开那一下的亮光
                if t >= 0, t < 0.22 { let r = 14 + t * 190, a = 1 - t / 0.22; g.fill(Path(ellipseIn: CGRect(x: s.at.x - r, y: s.at.y - r, width: r * 2, height: r * 2)), with: .radialGradient(Gradient(colors: [.white.opacity(0.75 * a), .clear]), center: s.at, startRadius: 0, endRadius: r)) }
                for i in 0..<sparks {
                    guard let p = spark(s.id, i, t) else { continue }
                    let to = CGPoint(x: s.at.x + p.at.x, y: s.at.y + p.at.y); var l = Path(); l.move(to: CGPoint(x: s.at.x + p.tail.x, y: s.at.y + p.tail.y)); l.addLine(to: to)
                    g.stroke(l, with: .color(colors[p.color].opacity(p.alpha)), style: StrokeStyle(lineWidth: p.width, lineCap: .round))
                }
            } else {
                for i in 0..<drops { if let d = drop(s.id, i, t, in: size) { var c = g; c.opacity = d.alpha; c.translateBy(x: d.at.x, y: d.at.y); c.rotate(by: .radians(d.turn)); c.scaleBy(x: d.scale, y: d.scale); paint(d, &c) } }
            }
        }
    }
    private static func paint(_ d: Drop, _ g: inout GraphicsContext) {
        let gold = Color(hex: 0xffd166), deep = Color(hex: 0xd99a1c)
        switch d.piece {
        case .envelope:
            let r = CGRect(x: -15, y: -20, width: 30, height: 40), box = Path(roundedRect: r, cornerRadius: 4)
            g.fill(box, with: .linearGradient(Gradient(colors: [Color(hex: 0xf0413c), Color(hex: 0xc81e25)]), startPoint: CGPoint(x: 0, y: -20), endPoint: CGPoint(x: 0, y: 20)))
            // 封口那道弧，正中一枚金扣
            var flap = Path(); flap.move(to: CGPoint(x: -15, y: -8)); flap.addQuadCurve(to: CGPoint(x: 15, y: -8), control: CGPoint(x: 0, y: 7))
            g.stroke(flap, with: .color(.black.opacity(0.16)), lineWidth: 1.2); g.fill(Path(ellipseIn: CGRect(x: -5.5, y: -5.5, width: 11, height: 11)), with: .color(gold)); g.stroke(box, with: .color(gold.opacity(0.55)), lineWidth: 0.8)
        case .coin:
            // 打着转：越侧越窄
            let w = max(2, abs(d.flip) * 22), r = CGRect(x: -w / 2, y: -11, width: w, height: 22)
            g.fill(Path(ellipseIn: r), with: .linearGradient(Gradient(colors: [Color(hex: 0xffe39a), deep]), startPoint: CGPoint(x: 0, y: -11), endPoint: CGPoint(x: 0, y: 11)))
            if w > 9 { g.stroke(Path(ellipseIn: r.insetBy(dx: w * 0.14, dy: 3)), with: .color(deep.opacity(0.8)), lineWidth: 1) }
        case .ribbon:
            let h = max(1.5, abs(d.flip) * 7); g.fill(Path(roundedRect: CGRect(x: -7, y: -h / 2, width: 14, height: h), cornerRadius: 1.5), with: .color(colors[d.color]))
        }
    }

    // ---- 节日 ----
    /// 这几天打开「关于」：换成红底、挂灯笼、自己放几发。平时回 nil
    static func holiday(_ day: Date, zone: TimeZone = .current) -> String? {
        var sun = Calendar(identifier: .gregorian), moon = Calendar(identifier: .chinese); sun.timeZone = zone; moon.timeZone = zone
        let a = sun.dateComponents([.year, .month, .day], from: day), b = moon.dateComponents([.month, .day], from: day)
        guard let m = a.month, let d = a.day, let y = a.year, let lm = b.month, let ld = b.day else { return nil }
        if m == 12, d >= 25 { return "\(y + 1) 新年快乐" }
        if m == 1, d <= 3 { return "\(y) 新年快乐" }
        if b.isLeapMonth != true {
            if lm == 12 && ld >= 23 || lm == 1 && ld <= 15 { return "恭贺新春" }
            if lm == 8, (14...16).contains(ld) { return "中秋快乐" }
        }
        return m == 10 && d <= 7 ? "国庆快乐" : nil
    }
}

/// 盖在一页上面放烟花、下红包雨的那一层。鼠标穿得过去；没在放时里面什么都没有
struct PartyLayer: View {
    let party: Party
    /// 截图检查、测试：停在第几秒
    var frozen: Double? = nil
    static let space = "party"
    var body: some View {
        ZStack {
            if !party.shows.isEmpty {
                TimelineView(.animation(paused: frozen != nil)) { l in
                    let shows = party.shows, now = l.date.timeIntervalSinceReferenceDate
                    Canvas { g, s in for x in shows { Festive.draw([x], now: frozen.map { x.began + $0 } ?? now, &g, s) } }
                }
            }
            if let c = party.cheer {
                VStack(spacing: 6) {
                    Text(c).font(.system(size: 46, weight: .bold)).foregroundStyle(LinearGradient(colors: [Color(hex: 0xfff0c2), Color(hex: 0xffc94d)], startPoint: .top, endPoint: .bottom))
                    Text("大吉大利").font(.system(size: 16, weight: .medium)).foregroundStyle(Color(hex: 0xffe3a3))
                }
                .padding(.horizontal, 40).padding(.vertical, 24)
                .background(LinearGradient(colors: [Color(hex: 0xe23a35), Color(hex: 0xb3161f)], startPoint: .top, endPoint: .bottom), in: .rect(cornerRadius: 24, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color(hex: 0xffd166).opacity(0.7), lineWidth: 1.5) }
                .shadow(color: .black.opacity(0.25), radius: 22, y: 10)
                .transition(Motion.appear(.scale(scale: 0.6)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).animation(Motion.reduced ? .easeOut(duration: Motion.Time.fade) : .spring(duration: 0.45, bounce: 0.35), value: party.cheer)
        .allowsHitTesting(false).accessibilityHidden(party.cheer == nil)
    }
}
extension Color {
    init(hex: UInt32) { self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255) }
}
/// 截图检查：给命令找到正开着的那一页
@MainActor enum PartyProbe {
    static weak var last: Party?
}
extension Party {
    func play(_ a: String) { let n = a.split(separator: ",").compactMap { Double($0) }; if n.count == 2 { fire(at: CGPoint(x: n[0], y: n[1])) } else { rain("恭喜发财") } }
}
