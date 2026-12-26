import SwiftUI
import AppKit

/// 骨架：内容还没到时先画出大概的样子，尺寸照真的来，到了只换里面、行不跳。
/// 整块只有一个图层在扫光，按骨头的形状裁出来：每块骨头各扫各的话，图层多，光也对不齐
struct Skeleton: View {
    enum Kind: Equatable {
        /// 聊天区的气泡，从输入框上沿往上铺；top、bottom 是上下浮层盖住多高
        case bubbles(top: CGFloat, bottom: CGFloat)
        /// 会话列表，有多高铺多高。slim：只剩一列头像
        case chats(compact: Bool, slim: Bool)
        /// 群成员几行、文件和链接几行、图片几排
        case members(Int), files(Int), grid(Int)
    }
    enum Tone { case wall, card }
    let kind: Kind
    var tone = Tone.card, wait = Waiting.wait
    init(_ kind: Kind, tone: Tone = .card, wait: Double = Waiting.wait) { self.kind = kind; self.tone = tone; self.wait = wait }
    /// 光扫一趟多久、多宽
    static let sweep = 1.6, band: CGFloat = 280
    var body: some View {
        Host(kind: kind, tone: tone, wait: wait).allowsHitTesting(false).accessibilityElement().accessibilityLabel("正在取").transition(Waiting.leave)
    }

    private struct Host: NSViewRepresentable {
        let kind: Kind, tone: Tone, wait: Double
        func makeNSView(context: Context) -> V { V(kind, tone, wait: wait) }
        func updateNSView(_ v: V, context: Context) { if v.kind != kind { v.kind = kind; v.needsLayout = true } }
        func sizeThatFits(_ p: ProposedViewSize, nsView: V, context: Context) -> CGSize? {
            let s = p.replacingUnspecifiedDimensions(by: CGSize(width: 300, height: 300))
            return CGSize(width: s.width, height: Bones.height(kind, width: s.width) ?? s.height)
        }
    }

    final class V: RollingView {
        static let run = "ave.sweep"
        var kind: Kind
        private let tone: Tone, wait: Double
        /// body 按 cut 裁；edge 是气泡外面那一圈细线
        let body = CALayer(), light = CAGradientLayer(), cut = CAShapeLayer(), edge = CAShapeLayer()
        init(_ kind: Kind, _ tone: Tone, wait: Double) {
            self.kind = kind; self.tone = tone; self.wait = wait; super.init(frame: .zero)
            light.startPoint = CGPoint(x: 0, y: 0.5); light.endPoint = CGPoint(x: 1, y: 0.5); light.isHidden = true
            edge.fillColor = nil; edge.lineWidth = tone == .wall ? 1 : 0
            body.mask = cut; body.addSublayer(light); body.addSublayer(edge); layer?.addSublayer(body)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func layout() {
            super.layout()
            guard body.frame != bounds || cut.path == nil || drawn != kind else { return }
            let wide = body.frame.width != bounds.width; drawn = kind
            let p = CGMutablePath()
            for b in Bones.make(kind, bounds.size) where b.rect.width > 0 { let r = min(b.radius, b.rect.width / 2, b.rect.height / 2); p.addRoundedRect(in: b.rect, cornerWidth: r, cornerHeight: r) }
            CATransaction.begin(); CATransaction.setDisableActions(true)
            for l in [body, cut, edge] { l.frame = bounds }
            cut.path = p; edge.path = p; light.frame = CGRect(x: -Skeleton.band, y: 0, width: Skeleton.band, height: bounds.height)
            CATransaction.commit()
            if wide, rolling { roll(true) }
        }
        private var drawn: Kind?
        override func updateLayer() {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                CATransaction.begin(); CATransaction.setDisableActions(true)
                let (base, shine) = Self.colors(tone), l = NSColor(shine)
                body.backgroundColor = NSColor(base).cgColor; edge.strokeColor = NSColor(Theme.line2.opacity(0.7)).cgColor
                light.colors = [l.withAlphaComponent(0).cgColor, l.cgColor, l.withAlphaComponent(0).cgColor]
                CATransaction.commit()
            }
        }
        /// 压在壁纸上的照气泡和日期胶囊的底来，透一点，花背景、自选照片上都不突兀；白卡上的用灰蓝
        static func colors(_ t: Tone) -> (base: Color, shine: Color) { t == .wall ? (wall, wallShine) : (card, cardShine) }
        private static let wall = RowStyle.dyn(0xffffff, 0x26272f, 0.62, 0.74), wallShine = RowStyle.dyn(0xffffff, 0xffffff, 0.75, 0.09)
        private static let card = RowStyle.dyn(0x748391, 0x748391, 0.16, 0.2), cardShine = RowStyle.dyn(0xffffff, 0xffffff, 0.6, 0.08)
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); come(body, wait: wait) }
        override func roll(_ on: Bool) {
            light.removeAnimation(forKey: Self.run)
            CATransaction.begin(); CATransaction.setDisableActions(true); light.isHidden = !on; CATransaction.commit()
            guard on, bounds.width > 0 else { return }
            let a = CABasicAnimation(keyPath: "position.x"); a.fromValue = -Skeleton.band / 2; a.toValue = bounds.width + Skeleton.band / 2; a.duration = Skeleton.sweep; a.repeatCount = .infinity
            light.add(a, forKey: Self.run)
        }
    }
}

/// 骨头摆在哪。全是纯函数，好测
enum Bones {
    struct Bone: Equatable { var rect: CGRect, radius: CGFloat }
    private static func bar(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> Bone { Bone(rect: CGRect(x: x, y: y, width: w, height: h), radius: min(4, h / 2)) }
    private static func disc(_ x: CGFloat, _ y: CGFloat, _ d: CGFloat) -> Bone { Bone(rect: CGRect(x: x, y: y, width: d, height: d), radius: d / 2) }

    static func make(_ k: Skeleton.Kind, _ s: CGSize) -> [Bone] {
        switch k {
        case let .bubbles(top, bottom): bubbles(s, top: top, bottom: bottom)
        case let .chats(compact, slim): chats(s, compact: compact, slim: slim)
        case let .members(n): (0..<n).flatMap { i in [disc(14, CGFloat(i) * 52 + 8, 36), bar(62, CGFloat(i) * 52 + 20, [90, 130, 110][i % 3], 12)] }
        case let .files(n): (0..<n).flatMap { i -> [Bone] in let y = CGFloat(i) * 58; return [Bone(rect: CGRect(x: 14, y: y + 9, width: 40, height: 40), radius: 10), bar(66, y + 15, [160, 210][i % 2], 12), bar(66, y + 33, [96, 120][i % 2], 10)] }
        case let .grid(n): grid(s.width, n)
        }
    }
    /// 自己定得了高的有多高；nil = 给多高铺多高
    static func height(_ k: Skeleton.Kind, width: CGFloat) -> CGFloat? {
        switch k {
        case .bubbles, .chats: nil
        case let .members(n): CGFloat(n) * 52
        case let .files(n): CGFloat(n) * 58
        case let .grid(n): InfoGrid.head + CGFloat(n) * (cell(width) + InfoGrid.gap) - InfoGrid.gap
        }
    }

    /// 气泡：头像、左边、间隔都和真的消息行一样，宽按四档、高按三档轮着来，看不出是重复的。最多 8 个，放不下的不放
    static let widths: [CGFloat] = [0.58, 0.36, 0.69, 0.47], heights: [CGFloat] = [44, 84, 62]
    static func bubbles(_ s: CGSize, top: CGFloat, bottom: CGFloat) -> [Bone] {
        let x = MessageTableDriver.side + RowStyle.avatar + RowStyle.gap
        // 窗口很宽时，最宽的那一档也不超过真的气泡
        let room = min(s.width - x - MessageTableDriver.side, RowStyle.widthLimit / 0.69)
        guard room > 0 else { return [] }
        var out: [Bone] = [], y = s.height - bottom - 6
        for i in 0..<8 {
            let h = heights[i % 3]
            guard y - h >= top + 4 else { break }
            y -= h
            out.append(disc(MessageTableDriver.side, y + h - RowStyle.avatar, RowStyle.avatar))
            out.append(Bone(rect: CGRect(x: x, y: y, width: (room * widths[i % 4]).rounded(), height: h), radius: RowStyle.radius))
            y -= 10
        }
        return out
    }
    /// 会话行：行高、头像和真的一样，字的位置画成 8 高的横条
    static func chats(_ s: CGSize, compact: Bool, slim: Bool) -> [Bone] {
        let row = ChatListRow.height(compact), n = max(0, Int((s.height / row).rounded(.up)))
        return (0..<n).flatMap { i -> [Bone] in
            let y = CGFloat(i) * row, d: CGFloat = slim ? (compact ? 44 : 50) : (compact ? 42 : 48)
            if slim { return [disc((s.width - d) / 2, y + (row - d) / 2, d)] }
            // 列表两边各留 6，行里再留 10
            let x: CGFloat = 16 + d + 11, right = s.width - 16, k: CGFloat = [1, 1.3, 0.85, 1.15][i % 4]
            func fit(_ x: CGFloat, _ w: CGFloat, _ y: CGFloat) -> Bone { bar(x, y, max(0, min(w, right - x)), 8) }
            var out = [disc(16, y + (row - d) / 2, d), fit(x, (60 * k).rounded(), y + (compact ? 17 : 16)), bar(right - 30, y + (compact ? 17 : 16), 30, 8)]
            out += [fit(x, (120 * k).rounded(), y + (compact ? 36 : 36))]
            if !compact { out += [fit(x + (120 * k).rounded() + 10, 60, y + 36), fit(x, (60 * k).rounded() + 20, y + 53)] }
            return out
        }
    }
    /// 图片格：列数、间隔和真的一样，上面留出月份那一行
    static func cell(_ width: CGFloat) -> CGFloat { let n = CGFloat(InfoGrid.columns(width)); return max(0, (width - (n - 1) * InfoGrid.gap) / n) }
    static func grid(_ width: CGFloat, _ rows: Int) -> [Bone] {
        let c = cell(width), step = c + InfoGrid.gap
        return [bar(12, 10, 64, 10)] + (0..<rows).flatMap { r in (0..<InfoGrid.columns(width)).map { Bone(rect: CGRect(x: CGFloat($0) * step, y: InfoGrid.head + CGFloat(r) * step, width: c, height: c), radius: 0) } }
    }
}

/// 启动时、刚登录时，群列表还没回来：先画出三栏的架子。盖在主界面上面，列表一到就淡掉，底下已经是真的了。
/// 只在手里有登录信息时画（见 ChatStore.known）
struct ShellGate: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let on = app.store.phase == .checking && app.store.known
        ZStack { if on { ShellSkeleton().transition(.asymmetric(insertion: .identity, removal: .opacity)) } }
            .animation(.easeOut(duration: Waiting.come), value: on).allowsHitTesting(on)
    }
}
struct ShellSkeleton: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let f = app.ui.frame, rail = AppShell.rail(app), slim = f.slim
        HStack(spacing: 0) {
            if rail > 0 { FolderRail().frame(width: rail) }
            VStack(spacing: 0) {
                if slim { SlimHead {} } else {
                    ChatListHeader(); search
                    if app.settings.foldersOnTop { FolderTabs() }
                }
                Skeleton(.chats(compact: app.settings.compactList, slim: slim), wait: 0).frame(maxHeight: .infinity).clipped()
            }
            .environment(\.listSlim, slim).overlay(alignment: .bottom) { if !slim { floor } }
            .frame(width: f.box.list).background(Theme.card)
            if !f.single {
                Rectangle().fill(Theme.line).frame(width: 1)
                ChatWallpaper(style: app.settings.wallpaper).equatable().frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
            }
        }
        // 只是画出来看的：按钮都点不动，读屏也不念
        .allowsHitTesting(false).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).background(Theme.canvas).contentShape(.rect)
        .accessibilityElement(children: .ignore).accessibilityLabel("正在取会话列表")
    }
    private var search: some View {
        HStack(spacing: 7) { Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)); Text("搜索（⌘K）").font(.system(size: 13.5)); Spacer(minLength: 0) }
            .foregroundStyle(Theme.muted).padding(.horizontal, 12).frame(height: 32).background(Theme.chip, in: .capsule).padding(.horizontal, 12).padding(.bottom, 8)
    }
    /// 标签栏。不用真的那个：还不知道自己是谁，头像那格会画出一个问号
    private var floor: some View {
        ZStack(alignment: .bottom) {
            LinearGradient(gradient: .eased(Theme.card, most: 0.86), startPoint: .top, endPoint: .bottom).frame(height: ChatListPane.tabBarRoom + 18)
            HStack(spacing: 4) {
                Image(systemName: "person.crop.circle.fill").font(.system(size: 19)).foregroundStyle(Theme.text).frame(width: 64, height: 40)
                Image(systemName: "bubble.left.and.bubble.right.fill").font(.system(size: 19)).foregroundStyle(Theme.accentInk).frame(width: 64, height: 40).background(Theme.onGlassChosen, in: .capsule)
                Circle().fill(Theme.chip).frame(width: 28, height: 28).frame(width: 64, height: 40)
            }.padding(5).glass(Capsule(), rim: true).padding(.bottom, 12)
        }
    }
}
