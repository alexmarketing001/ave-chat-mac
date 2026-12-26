import SwiftUI
import AppKit

/// 液态玻璃统一收在这个文件里，别的地方不直接写 glassEffect。
/// macOS 26 用苹果原生的接口（折射、高光、按下回弹、融合都是系统画的），14、15 自动退回毛玻璃，布局一样。
///
/// 怎么用：
/// - 浮着的一块（条、面板、圆按钮）：`.glass(形状)`；自己就是按钮的加 `press: true`，按下有回弹和高光
/// - 挨着的几块玻璃：外面套一个 `GlassGroup`，系统才会把它们一起算、靠近时融合；会出现、消失的再加 `.glassID`
/// - GlassGroup 里的玻璃都画在最上面：没包在玻璃里的字、按钮放进同一组会被盖成影子。要把玻璃单独垫在底下，就把整组放进 .background（见输入框）。
///   离屏画的图看不出来，只有真窗口图（WIN=1）看得到
/// - 不要玻璃叠玻璃：玻璃条里面的按钮、选中块用 `Theme.onGlass…` 这种淡淡的填色，不再套一层玻璃
/// - 主色只给最重要的那个按钮：`PushButton(kind: .main)`、`.glass(…, tint:)`
/// - 一排里选中的那一块要流过去：`.flowItem` + `.flowPill`
/// - 正文（气泡、会话行、卡片）保持实底，不用玻璃；消息行里的小块用 `.rowPlate`
@MainActor enum GlassLook {
    /// 强制退回老样子：测试、截图检查用（环境变量 AVE_CHAT_GLASS=0），在新系统上看 macOS 14、15 会是什么样。
    /// 它是全局的：测试里只能在没有 await 的同步代码里临时改；中间让出去过，别的测试的界面会半路换样子、整块重建。要整条测试都走老样子，就用环境变量另起一个进程（见 scripts/test.sh）
    static var off = ProcessInfo.processInfo.environment["AVE_CHAT_GLASS"] == "0"
    static var native: Bool {
        #if compiler(>=6.2)
        if #available(macOS 26, *) { return !off }
        #endif
        return false
    }
}

extension Theme {
    /// 玻璃条上的悬停、选中底色：半透明，底下是什么颜色都压得住。老系统上照旧用实的
    @MainActor static var onGlassHover: Color { GlassLook.native ? .primary.opacity(0.07) : hover }
    @MainActor static var onGlassChosen: Color { GlassLook.native ? .primary.opacity(0.10) : chosen }
}

extension Motion {
    /// 选中块流过去、玻璃融合分开用的弹簧：带一点回弹
    static var flow: Animation? { reduced ? nil : .spring(duration: 0.38, bounce: 0.22) }
    /// 浮层出现、收起
    static var pop: Animation? { reduced ? .easeOut(duration: 0.12) : .spring(duration: 0.26, bounce: 0.16) }
}

extension View {
    /// 浮在内容上面的玻璃。press：这一块自己就是按钮（按下有回弹、高光）；tint：主色按钮才给
    /// rim：底下是一片纯色（会话列表的白底、深底）时玻璃没东西可折射，和底分不开，补一圈淡淡的边。系统开了「增强对比度」时不用给，每块都有边
    /// lift：深色里把玻璃提亮多少，见 GlassSurface
    func glass<S: InsettableShape>(_ shape: S, press: Bool = false, tint: Color? = nil, shadow: Bool = true, rim: Bool = false, lift: Double = 0.08) -> some View {
        modifier(GlassSurface(shape: shape, press: press, tint: tint, shadow: shadow, rim: rim, lift: lift))
    }
    /// 消息行里的小块（日期、昵称、「以下是新消息」）：跟着列表滚的东西一多，每块都用玻璃会拖慢滚动，这里一律用毛玻璃，新老系统一样
    func rowPlate<S: InsettableShape>(_ shape: S) -> some View { background(.regularMaterial, in: shape).overlay(shape.strokeBorder(Theme.line2.opacity(0.7), lineWidth: 0.5).allowsHitTesting(false)) }
    /// 菜单、选人、表情这类弹出面板
    func glassPanel(_ radius: CGFloat = 16) -> some View { environment(\.flatButtons, GlassLook.native).glass(RoundedRectangle(cornerRadius: radius, style: .continuous)) }
    /// 和 .glassPanel 一样，只是玻璃单独垫在底下：切换深浅色时只重建那一块，里面的状态（转发选好的会话、滚到哪）都留着
    func glassPlate(_ radius: CGFloat = 16) -> some View {
        environment(\.flatButtons, GlassLook.native).background { Color.clear.glass(RoundedRectangle(cornerRadius: radius, style: .continuous)).glassFollowsLook() }
    }
    /// 盖在字上的透镜：透明的那种玻璃，字透过来、在边上折弯。只有分段切换按住时用（见 GlassLens.swift），老系统上什么都没有
    @ViewBuilder func lensGlass<S: InsettableShape>(_ shape: S) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *), GlassLook.native { glassEffect(.clear, in: shape) } else { self }
        #else
        self
        #endif
    }
    /// 同一个 GlassGroup 里会出现、消失、互相变成对方的玻璃，各给一个名字
    func glassID<ID: Hashable & Sendable>(_ id: ID, in space: Namespace.ID) -> some View { modifier(GlassName(id: id, space: space)) }
}

private struct FlatButtonsKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// 这里面的普通按钮只填一块淡色，不用玻璃：已经在一块玻璃里（.glassPanel 自动写上；叠上去深色里还会看不见边），或者在跟着滚的卡片、名单里
    var flatButtons: Bool { get { self[FlatButtonsKey.self] } set { self[FlatButtonsKey.self] = newValue } }
}
/// 不用玻璃的按钮：一块平的胶囊，悬停、按下各深一点。不能点时底几乎看不见，也不跟着鼠标变
private struct FlatStyle: ButtonStyle {
    /// 主色、淡主色按钮的底；不给就是一层淡灰
    var fill: Color? = nil
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration c: Configuration) -> some View {
        let deep = !enabled ? 0.04 : (c.isPressed ? 0.20 : hover ? 0.15 : 0.10) - (fill == nil ? 0 : 0.10)
        c.label.scaleEffect(c.isPressed ? Motion.scale(0.97) : 1).animation(Motion.press, value: c.isPressed).background { ZStack { if let fill, enabled { Capsule().fill(fill) }; Capsule().fill(Color.primary.opacity(deep)) } }.contentShape(.capsule).onHover { hover = $0 }
    }
}
private struct GlassSurface<S: InsettableShape>: ViewModifier {
    let shape: S, press: Bool, tint: Color?, shadow: Bool, rim: Bool, lift: Double
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme
    /// 深色里底下常常是一片纯黑，不带颜色的玻璃和它分不开：用系统的着色参数提亮一点点，看得出边在哪
    private var veil: Color? { scheme == .dark && lift > 0 ? Color.white.opacity(lift) : nil }
    // 主色先垫一层实的：窗口不在最前时系统会把玻璃的主色退成灰的，白色图标压在浅灰上看不清
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *), GlassLook.native { content.background(tint?.opacity(0.85) ?? .clear, in: shape).overlay { if rim || contrast == .increased { shape.strokeBorder(.primary.opacity(contrast == .increased ? 0.5 : scheme == .dark ? 0.13 : 0.14), lineWidth: 0.5).allowsHitTesting(false) } }.glassEffect(.regular.tint(tint ?? veil).interactive(press && !Motion.reduced), in: shape) } else { old(content) }
        #else
        old(content)
        #endif
    }
    /// 老系统：毛玻璃加一圈细边。描边不接点击：圆角等于半高时它在正中间多出一条看不见的横线，会吃掉点在那一行的点击
    @ViewBuilder private func old(_ content: Content) -> some View {
        let edge = shape.strokeBorder(Theme.line2.opacity(contrast == .increased ? 1 : 0.7), lineWidth: contrast == .increased ? 1 : 0.5).allowsHitTesting(false)
        if let tint { content.background(tint, in: shape).shadow(color: tint.opacity(0.28), radius: 7, y: 3) }
        // 阴影只给底板：加在整块上的话，里面的按钮、字也会各带一圈
        else { content.background { shape.fill(.regularMaterial).shadow(color: .black.opacity(shadow ? 0.10 : 0), radius: 10, y: 3) }.overlay(edge) }
    }
}
extension View {
    /// 大块玻璃（高过六十点左右）开着时切换深浅色，系统不会跟着换（macOS 26.5），会一直是原来的颜色：加上这个，切换时重建一次。
    /// 在 GlassGroup 里的要加在整个组外面，只重建其中一块没有用。里面的临时状态（滚到哪、写了一半的字）会清掉，要留着的状态放在外面
    func glassFollowsLook() -> some View { modifier(GlassRenew()) }
}
private struct GlassRenew: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View { content.id(GlassLook.native ? scheme : .light) }
}
private struct GlassName<ID: Hashable & Sendable>: ViewModifier {
    let id: ID, space: Namespace.ID
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *), GlassLook.native { content.glassEffectID(id, in: space).glassEffectTransition(Motion.reduced ? .identity : .matchedGeometry) } else { content }
        #else
        content
        #endif
    }
}

/// 同一块区域里的玻璃放在一起：系统只取一次背景，靠得比 spacing 近的会融合。老系统上什么都不做
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat? = nil
    @ViewBuilder let content: () -> Content
    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *), GlassLook.native { GlassEffectContainer(spacing: spacing, content: content) } else { content() }
        #else
        content()
        #endif
    }
}

extension View {
    /// 头浮在滚动区上面：内容从它底下滚过去，渐渐虚掉、淡进 color（滚动区的底色）。老系统上头照旧排在滚动区上面，各占各的。
    /// scrolls：现在里面有没有滚动区。换成一句「这里是空的」时给 false，不然那层虚化会留着上一次的样子
    /// reach：从看得清到全淡进去走多长；over：虚化往头的下沿外面多伸多少。滚到某一行会贴着头停下的列表给 0，不然那一行的上沿会被盖淡。
    /// reach 给 0 就不虚化，头是一块实底、齐边切掉：给下面还有吸顶条的，不然吸顶条上沿会透出半截字
    func floatingTop<Bar: View>(_ color: Color, scrolls: Bool = true, reach: CGFloat = 26, over: CGFloat = 8, @ViewBuilder _ bar: () -> Bar) -> some View { modifier(FloatingTop(color: color, scrolls: scrolls, reach: reach, over: over, bar: bar())) }
}
private struct FloatingTop<Bar: View>: ViewModifier {
    let color: Color, scrolls: Bool, reach: CGFloat, over: CGFloat, bar: Bar
    /// 底下有东西滚过来了才显出那层虚化：停在最上面时头是干净的一片底色
    @State private var under = false
    /// 滚过一次才把虚化搭出来：它是一层毛玻璃，页面刚打开时看不见，别让它拖慢第一下
    @State private var ready = false
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *), GlassLook.native {
            // 不用系统自带的边缘淡出（scrollEdgeEffectStyle）：在这个没有标题栏的窗口里试过，不出来。关掉它，免得哪天两层叠在一起
            content.scrollEdgeEffectHidden(true, for: .top)
                .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 1 } action: { if $1 { ready = true }; under = $1 }
                .safeAreaInset(edge: .top, spacing: 0) {
                    bar.background {
                        // 空白处也接住鼠标：不然点标题旁边，会点中从底下滚过去的那一行
                        Color.clear.contentShape(.rect).background {
                            if reach > 0 {
                                ZStack { if ready { ScrollFade(color: color, reach: reach).padding(.bottom, -over).opacity(under && scrolls ? 1 : 0).transition(.opacity) } }
                                    .animation(.easeOut(duration: 0.18), value: under && scrolls)
                            } else { color }
                        }
                    }
                }
        } else { VStack(spacing: 0) { bar; content } }
        #else
        VStack(spacing: 0) { bar; content }
        #endif
    }
}

/// 滚动区的内容钻到浮着的条底下时，先虚掉再淡进底色。reach：从看得清到全淡进去走多长
struct ScrollFade: View {
    let color: Color, reach: CGFloat
    var body: some View {
        ZStack { Rectangle().fill(.regularMaterial); color.opacity(0.74) }
            .mask { VStack(spacing: 0) { Rectangle(); LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: reach) } }.allowsHitTesting(false)
    }
}

extension Gradient {
    /// 从 0 慢慢深到 most，两头都是缓的：直线的渐变起头、收尾会看出一条边
    static func eased(_ color: Color, most: Double = 1) -> Gradient {
        Gradient(stops: (0...8).map { i in let t = Double(i) / 8; return .init(color: color.opacity(most * t * t * (3 - 2 * t)), location: t) })
    }
}
extension View {
    /// 名单底部一小截渐渐隐掉，看得出还能往下滚。名单自己底下要留出这么高的空，滚到头时最后一行才不会被盖淡
    func fadesOut(_ reach: CGFloat = 22) -> some View {
        mask { VStack(spacing: 0) { Rectangle(); LinearGradient(gradient: .eased(.black), startPoint: .bottom, endPoint: .top).frame(height: reach) } }
    }
}

/// 圆形图标按钮。
/// bare：放在玻璃条里的，悬停时垫一块淡色；glass：自己单独浮着的一块玻璃
struct IconButton: View {
    enum Look { case bare, glass }
    let icon: String, help: String
    var size: CGFloat = 32, active = false
    var look = Look.bare
    /// 底下是一片纯色时给玻璃补一圈边，见 .glass 的 rim
    var rim = false
    /// 图标多大；不给就按按钮大小算
    var glyph: CGFloat? = nil
    /// 图标平时的颜色。看大图的黑底上用纯白
    var ink = Theme.text2
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        let tone = active ? Theme.accentInk : ink
        let face = Group {
            // 笑脸这个图标系统在深色里会自己换成实心的，和旁边的空心图标不是一套：形状固定按浅色的取，颜色照旧
            if icon == "face.smiling" { tone.mask { symbol.environment(\.colorScheme, .light) } } else { symbol.foregroundStyle(tone) }
        }.frame(width: size, height: size)
        Group {
            if look == .glass {
                // 老系统的毛玻璃不会自己跟着鼠标变，垫一块淡色；新系统上不垫，也不为鼠标移动重画
                Button(action: action) { face.background(hover ? Theme.text.opacity(0.07) : .clear, in: .circle).contentShape(.circle) }.buttonStyle(.press(GlassLook.native ? 1 : 0.97)).glass(Circle(), press: true, rim: rim).onHover { hover = $0 && !GlassLook.native }
            }
            else { Button(action: action) { face.background { Circle().fill(Theme.onGlassHover).opacity(hover ? 1 : 0).animation(.easeOut(duration: Motion.reduced ? Motion.Time.fade : 0.15), value: hover) }.contentShape(.circle) }.buttonStyle(.press).onHover { hover = $0 } }
        }.help(help).accessibilityLabel(help)
    }
    private var symbol: some View { Image(systemName: icon).font(.system(size: glyph ?? size * 0.47, weight: .medium)) }
}

/// 带字的按钮：确定、取消、重试、保存这些。整个应用只用这一种
struct PushButton: View {
    /// main：这一块里最重要的那个，填主色；plain：普通；danger：删除、退出这类；
    /// remove：样子和 plain 一样、字是红的，给点了还会再问一次的删除、清空（一页里可能有好几个，填红太吵）；
    /// soft：淡主色的底、主色的字，紧挨着 main 的第二个选择
    enum Kind { case main, plain, danger, remove, soft }
    let title: String
    var icon: String? = nil
    var kind = Kind.plain
    var height: CGFloat = 30
    /// 撑满给它的宽度（确认框里并排的两个）
    var wide = false
    var disabled = false
    /// 放在白卡里的主色按钮：平的一块，不用玻璃。玻璃自带一圈阴影，在卡片里会被卡片的边切断
    var flat = false
    let action: () -> Void
    @Environment(\.controlActiveState) private var window
    @Environment(\.flatButtons) private var flatButtons
    static let red = Color(red: 0.83, green: 0.26, blue: 0.22)
    private var fill: Color? { kind == .main ? Theme.accentSolid : kind == .danger ? Self.red : nil }
    private var ink: Color { kind == .soft ? Theme.accentInk : kind == .remove ? Theme.crit : fill == nil ? Theme.text : .white }
    private var pad: CGFloat { height >= 34 ? 18 : height >= 28 ? 14 : 11 }
    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *), GlassLook.native { native } else { old }
        #else
        old
        #endif
    }
    private func label(_ ink: Color) -> some View {
        HStack(spacing: 5) {
            if let icon { Image(systemName: icon).font(.system(size: height * 0.4, weight: .medium)) }
            Text(title).font(.system(size: height >= 38 ? 14 : height >= 28 ? 13 : 12.5, weight: fill == nil ? .regular : .medium)).lineLimit(1)
        }.foregroundStyle(ink).fixedSize()
    }
    #if compiler(>=6.2)
    /// 系统的玻璃按钮：高光、回弹、不能点、键盘焦点都是它自己的
    @available(macOS 26, *) @ViewBuilder private var native: some View {
        // 系统按钮四周自带一圈边距（大号是上下 6、左右 14 左右），从要的高度里减掉
        // 窗口不在最前时系统会把主色抽成浅灰，白字跟着看不见：这时换回正文的颜色
        let face = label(disabled ? Theme.faint : fill != nil && window == .inactive ? Theme.text : ink).padding(.horizontal, max(0, pad - 14)).frame(maxWidth: wide ? .infinity : nil).frame(height: max(12, height - 12))
        Group {
            // 不能点时主色按钮退成普通的：系统把主色抽掉以后，白字压在浅底上看不见
            if let fill, !disabled, !flat { Button(action: action) { face }.buttonStyle(.glassProminent).tint(fill) }
            else if flat || flatButtons || kind == .soft { Button(action: action) { label(disabled ? Theme.faint : ink).padding(.horizontal, pad).frame(maxWidth: wide ? .infinity : nil).frame(height: height) }.buttonStyle(FlatStyle(fill: fill ?? (kind == .soft ? Theme.accentSoft : nil))) }
            else { Button(action: action) { face }.buttonStyle(.glass) }
        }.controlSize(.large).buttonBorderShape(.capsule).disabled(disabled)
    }
    #endif
    private var old: some View {
        Button(action: action) {
            label(disabled ? Theme.faint : ink).padding(.horizontal, pad).frame(maxWidth: wide ? .infinity : nil).frame(height: height)
                .background(disabled ? Theme.chip : fill ?? (kind == .soft ? Theme.accentSoft : Theme.chip), in: .capsule).contentShape(.capsule)
        }.buttonStyle(.press).disabled(disabled)
    }
}

// ---- 选中的那一块流过去 ----
struct FlowSpots: PreferenceKey {
    static var defaultValue: [AnyHashable: Anchor<CGRect>] { [:] }
    static func reduce(value: inout [AnyHashable: Anchor<CGRect>], nextValue: () -> [AnyHashable: Anchor<CGRect>]) { value.merge(nextValue()) { $1 } }
}
/// 选中块长什么样。glass：底是实的（分段切换、分组栏），选中块自己是一块玻璃；fill：底已经是玻璃了，选中块只填色
enum FlowLook { case glass(tint: Color? = nil), fill(Color) }
extension View {
    /// 一排里的一项
    func flowItem<ID: Hashable>(_ id: ID) -> some View { anchorPreference(key: FlowSpots.self, value: .bounds) { [AnyHashable(id): $0] } }
    /// 挂在整排外面：选中的那一项底下垫一块，换选中时流过去（前沿先到、后沿跟上，中间会拉长）
    func flowPill<ID: Hashable, S: InsettableShape>(_ chosen: ID?, _ shape: S, _ look: FlowLook) -> some View {
        backgroundPreferenceValue(FlowSpots.self) { spots in
            GeometryReader { geo in
                if let id = chosen.map(AnyHashable.init), let a = spots[id] { FlowPill(id: id, rect: geo[a], shape: shape, look: look) }
            }
        }
    }
}
private struct FlowPill<S: InsettableShape>: View {
    let id: AnyHashable, rect: CGRect, shape: S, look: FlowLook
    // 四条边各走各的：往哪边去，哪边那条边先走
    @State private var left: CGFloat?
    @State private var right: CGFloat = 0
    @State private var top: CGFloat = 0
    @State private var bottom: CGFloat = 0
    var body: some View {
        let l = left ?? rect.minX, r = left == nil ? rect.maxX : right, t = left == nil ? rect.minY : top, b = left == nil ? rect.maxY : bottom
        Group {
            switch look {
            case let .glass(tint):
                // 老系统上毛玻璃垫在灰底上和底分不开，用实的
                if GlassLook.native { Color.clear.glass(shape, tint: tint) } else { shape.fill(tint ?? Theme.card).shadow(color: .black.opacity(0.10), radius: 1.5, y: 0.5) }
            case let .fill(c): shape.fill(c)
            }
        }
        .frame(width: max(0, r - l), height: max(0, b - t)).offset(x: l, y: t).allowsHitTesting(false)
        .onChange(of: id) { go() }
        // 不是换了选中，只是排版变了（窗口拉宽、分组增减、滚动）：直接跟上
        .onChange(of: rect) { old, new in if left == nil || !moving(old, new) { set(new) } }
        .onAppear { set(rect) }
    }
    @State private var last: AnyHashable?
    private func moving(_ a: CGRect, _ b: CGRect) -> Bool { last != id }
    private func set(_ q: CGRect) { last = id; left = q.minX; right = q.maxX; top = q.minY; bottom = q.maxY }
    private func go() {
        last = id
        guard !Motion.reduced else { set(rect); return }
        let lead = Animation.spring(duration: 0.30, bounce: 0.18), tail = Animation.spring(duration: 0.44, bounce: 0.20)
        let toRight = rect.maxX > right, down = rect.maxY > bottom
        withAnimation(toRight ? tail : lead) { left = rect.minX }
        withAnimation(toRight ? lead : tail) { right = rect.maxX }
        withAnimation(down ? tail : lead) { top = rect.minY }
        withAnimation(down ? lead : tail) { bottom = rect.maxY }
    }
}

/// 分段切换：几个选项里选一个。选中块是一块玻璃，换的时候流过去；新系统上按住会浮起来变成透镜，能拖着走（见 GlassLens.swift）
struct GlassSegments<ID: Hashable>: View {
    let options: [(id: ID, name: String)]
    @Binding var selection: ID
    var height: CGFloat = 28
    /// 平分给它的宽度
    var even = false
    /// 选中块浮起来了：底下那一块让开
    @State private var up = false
    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.id) { o in
                let on = o.id == selection
                Button { selection = o.id } label: {
                    Text(o.name).font(.system(size: height >= 28 ? 13 : 12.5, weight: on ? .medium : .regular)).foregroundStyle(on ? Theme.text : Theme.text2).lineLimit(1)
                        .padding(.horizontal, 12).frame(maxWidth: even ? .infinity : nil).frame(height: height - 4).contentShape(.capsule)
                }.buttonStyle(.plain).flowItem(o.id).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        // 系统玻璃的阴影比轨道还大，会把外面的白底染灰：裁在轨道里
        .flowPill(up ? nil : selection, Capsule(), .glass())
        .padding(2).clipShape(.capsule).background(Theme.chip, in: .capsule)
        // 透镜比轨道高，放在裁切外面
        .glassLens(options.map(\.id), $selection, up: $up)
    }
}

/// 整个应用的开关：新系统用原生的（玻璃滑块），老系统用自己画的 AveSwitch
extension View {
    @ViewBuilder func aveSwitch() -> some View {
        if GlassLook.native { toggleStyle(.switch).tint(Theme.accent).controlSize(.small).modifier(SwitchDim()) } else { toggleStyle(AveSwitch()) }
    }
}
/// 系统的开关不能点时只有轨道暗一点，滑块还是亮的，深色里看不出不能点：整个再淡下去
private struct SwitchDim: ViewModifier {
    @Environment(\.isEnabled) private var enabled
    func body(content: Content) -> some View { content.opacity(enabled ? 1 : 0.4) }
}

extension View {
    /// 截图检查时窗口不会抢到最前，系统会把玻璃按钮的主色退成灰的：按「窗口在最前」的样子画。
    /// 环境变量 AVE_CHAT_SEE=opaque / contrast / still 摆出系统开了「降低透明度」「增强对比度」「减弱动态效果」的样子。平时什么都不做
    @ViewBuilder func probeLook() -> some View {
        if ProcessInfo.processInfo.environment["AVE_CHAT_DO"] != nil, #available(macOS 15, *) {
            let see = ProcessInfo.processInfo.environment["AVE_CHAT_SEE"] ?? ""
            environment(\.appearsActive, ProcessInfo.processInfo.environment["AVE_CHAT_INACTIVE"] == nil)
                .environment(\.controlActiveState, ProcessInfo.processInfo.environment["AVE_CHAT_INACTIVE"] == nil ? .key : .inactive)
                .transformEnvironment(\._accessibilityReduceTransparency) { if see.contains("opaque") { $0 = true } }
                .transformEnvironment(\._colorSchemeContrast) { if see.contains("contrast") { $0 = .increased } }
                .transformEnvironment(\._accessibilityReduceMotion) { if see.contains("still") { $0 = true } }
        } else { self }
    }
}
