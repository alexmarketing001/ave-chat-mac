import SwiftUI
import AppKit

/// 新建、转发、快捷键一览、表情回应、关于这几个面板怎么弹。
/// 新系统：画在窗口里的一层（压暗后面，中间一块玻璃从点的那个按钮长出来，见 SheetGrow；点外面或按 Esc 关）；老系统照旧用系统弹窗。
/// 面板里要关自己一律用 closeSheet：画在窗口里时，系统的 dismiss 关掉的会是整个窗口
struct SheetHost: ViewModifier {
    let app: AppModel
    func body(content: Content) -> some View {
        @Bindable var ui = app.ui
        if GlassLook.native {
            content
                // 盖着时后面不收鼠标，读屏也读不到
                .allowsHitTesting(ui.sheet == nil).accessibilityHidden(ui.sheet != nil)
                .overlay { SheetStageView(app: app, kind: ui.sheet).ignoresSafeArea().allowsHitTesting(ui.sheet != nil) }
                // 右键菜单开着时从菜单栏打开面板：菜单先收起，不留在面板后面
                .onChange(of: ui.sheet) { _, now in if now != nil { ui.menu = nil } }
        } else {
            content.sheet(item: $ui.sheet) { SheetContent(kind: $0).environment(\.closeSheet) { ui.sheet = nil } }
        }
    }
}

private struct CloseSheetKey: EnvironmentKey { nonisolated(unsafe) static let defaultValue: () -> Void = {} }
extension EnvironmentValues {
    /// 关掉现在这个面板
    var closeSheet: () -> Void { get { self[CloseSheetKey.self] } set { self[CloseSheetKey.self] = newValue } }
}

private struct SheetContent: View {
    let kind: SheetKind
    var body: some View {
        switch kind {
        case let .forward(chat, seqs): ForwardSheet(chat: chat, seqs: seqs)
        case .newChat: NewChatSheet()
        case .shortcuts: ShortcutsPanel()
        case let .reactions(chat, seq): ReactionsSheet(chat: chat, seq: seq)
        case .about: AboutPanel()
        case let .photos(chat): PhotoSheet(chat: chat)
        case let .silence(chat, uid, name): SilenceSheet(chat: chat, uid: uid, name: name)
        }
    }
}

// ---- 面板里用的几样 ----
extension View {
    /// 面板的底：新系统上底是外面那块玻璃，老系统照旧实底
    @ViewBuilder func sheetBase() -> some View { if GlassLook.native { self } else { background(Theme.canvas) } }
    /// 平时就这么高；窗口矮时画在窗口里的那种跟着矮，里面的列表照样能滚
    @ViewBuilder func sheetHeight(_ h: CGFloat) -> some View { if GlassLook.native { frame(idealHeight: h, maxHeight: h) } else { frame(height: h) } }
    /// 平时就这么宽；窗口窄时跟着窄（窗口最窄 460，有几个面板本来比它还宽）
    @ViewBuilder func sheetWidth(_ w: CGFloat) -> some View { if GlassLook.native { frame(idealWidth: w, maxWidth: w) } else { frame(width: w) } }
    /// 长列表、大段字底下垫的一张卡：玻璃透过来的东西不搅乱字。和面板里别的白卡同一个底
    @ViewBuilder func sheetWell(_ radius: CGFloat = 14) -> some View {
        if GlassLook.native { clipShape(.rect(cornerRadius: radius)).card(radius) } else { self }
    }
}

/// 面板最上面的那一行：居中的标题 + 右上角关闭
struct SheetHead: View {
    let title: String
    var local = false
    @Environment(\.closeSheet) private var close
    var body: some View {
        ZStack {
            HStack(spacing: 6) { Text(title).font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.text); if local { Tag.local.onGlass } }.accessibilityAddTraits(.isHeader)
            HStack { Spacer(); IconButton(icon: "xmark", help: "关闭", size: 28, action: close).keyboardShortcut(.cancelAction) }.padding(.trailing, 12)
        }.frame(height: 50)
    }
}

/// 一屏放得下就照原样，放不下才滚
private struct SheetBody<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View { ViewThatFits(in: .vertical) { content(); ScrollView { content() }.scrollIndicators(.never) } }
}

/// 快捷键一览（⌘/）：两列，左右尽量一样高
private struct ShortcutsPanel: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let groups = CommandCatalog.shortcutGroups(sendWithEnter: app.settings.sendWithEnter), one = app.ui.frame.single
        VStack(spacing: 0) {
            SheetHead(title: "快捷键")
            SheetBody {
                // 窗口窄：两列并成一列
                (one ? AnyLayout(VStackLayout(spacing: 18)) : AnyLayout(HStackLayout(alignment: .top, spacing: 18))) {
                    VStack(spacing: 18) { ForEach(groups.prefix(2)) { ShortcutCard(group: $0, compact: true) } }
                    VStack(spacing: 18) { ForEach(groups.dropFirst(2)) { ShortcutCard(group: $0, compact: true) } }
                }.padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 22)
            }
        }.sheetWidth(one ? 440 : 720).sheetBase()
    }
}

/// 关于：内容和设置里那一页一样
private struct AboutPanel: View {
    @Environment(AppModel.self) private var app
    @State private var party = Party()
    var body: some View {
        VStack(spacing: 0) {
            SheetHead(title: "关于")
            SheetBody { VStack(alignment: .leading, spacing: 18) { AboutBody(compact: true, party: party) }.padding(.horizontal, 22).padding(.bottom, 24) }
        }.partyStage(party).sheetWidth(app.ui.frame.single ? 430 : 540).sheetBase()
    }
}

// ---- 画在窗口里的那一层（新系统） ----
/// 面板照自己想要的大小摆在正中间，窗口放不下时矮一点
private struct SheetFit: Layout {
    static let margin: CGFloat = 20
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }
    func placeSubviews(in r: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for s in subviews {
            let want = s.sizeThatFits(.unspecified)
            s.place(at: CGPoint(x: r.midX.rounded(), y: r.midY.rounded()), anchor: .center, proposal: ProposedViewSize(width: min(want.width, r.width - Self.margin * 2), height: min(want.height, r.height - Self.margin * 2)))
        }
    }
}

@MainActor @Observable private final class SheetLook {
    var kind: SheetKind?; var shown = false
    /// 长出来走到第几秒、收回去走到第几秒；closing：从长到第几秒的样子开始收（见 SheetMorph）
    var t = 0.0; var out = 0.0; var closing: Double?
    @ObservationIgnored var source: CGRect?; @ObservationIgnored var window = CGSize.zero; @ObservationIgnored var began = 0.0
}

private struct SheetLayer: View {
    let look: SheetLook
    @Environment(\.closeSheet) private var close
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let on = look.shown
        ZStack {
            // 点面板外面收起。用按钮不用点击手势：按钮最稳，截图脚本也点得动
            Button(action: close) { Color.black.opacity(scheme == .dark ? 0.42 : 0.20).contentShape(.rect) }.buttonStyle(.plain).focusable(false).opacity(on ? 1 : 0).accessibilityHidden(true)
            if let kind = look.kind {
                SheetFit {
                    SheetContent(kind: kind)
                        .contentShape(.rect(cornerRadius: 24, style: .continuous))
                        // 点在面板的空白处不算点外面
                        .onTapGesture {}
                        .modifier(SheetMorph(t: look.t, out: look.out, closing: look.closing, source: look.source, window: look.window, radius: 24))
                        .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal)
                }.id(kind.id)
            }
        }
    }
}

private struct SheetStageView: NSViewRepresentable {
    let app: AppModel, kind: SheetKind?
    func makeNSView(context: Context) -> SheetStage { SheetStage(app: app) }
    func updateNSView(_ v: SheetStage, context: Context) { v.show(kind) }
    static func dismantleNSView(_ v: SheetStage, coordinator: ()) { v.stop() }
}

/// 面板住的地方。单独一块视图（不直接画在主界面里）：键盘焦点、读屏、鼠标在不在面板里都好判断
@MainActor final class SheetStage: NSView {
    private let app: AppModel, look = SheetLook()
    private var host: NSView?, keys: Any?, watch: NSKeyValueObservation?
    /// 打开之前焦点在哪，关上后还回去
    private weak var before: NSView?
    /// 那个框里光标在哪、选着哪几个字
    private var caret: NSRange?
    private(set) var open = false
    /// 现在有面板盖着的那个窗口
    static weak var covering: NSWindow?
    /// 面板里面还有一层（预览窗里正在裁剪、涂画）：Esc 先给它。回真 = 用掉了
    static var onEscape: (() -> Bool)?

    init(app: AppModel) { self.app = app; super.init(frame: .zero) }
    required init?(coder: NSCoder) { nil }

    func show(_ kind: SheetKind?) {
        guard kind != (open ? look.kind : nil) else { return }
        guard let kind else { hide(); return }
        let fresh = !open
        // 从点的那个按钮长出来：要在这里就记下，晚一拍这次点击就过去了
        if fresh { look.source = SheetSource.now(in: window); look.window = bounds.size; look.t = 0; look.out = 0; look.closing = nil }
        open = true; look.kind = kind
        if host == nil {
            let app = app
            let h = NSHostingView(rootView: SheetLayer(look: look).ignoresSafeArea().environment(app).environment(\.imageLoader, app.loader).environment(\.closeSheet) { app.ui.sheet = nil }.probeLook())
            h.sizingOptions = []; h.safeAreaRegions = []; h.frame = bounds; h.autoresizingMask = [.width, .height]
            addSubview(h); host = h
        }
        if fresh { before = window.flatMap(PageFocus.view); caret = (window?.firstResponder as? NSTextView).flatMap { $0.isFieldEditor ? $0.selectedRange() : nil }; listen() }
        // 晚一拍：先照没弹出来的样子排好，再弹；这时面板里的输入框也建好了，焦点给它
        DispatchQueue.main.async { [weak self] in
            guard let self, self.open else { return }
            if fresh, !self.inside { self.window?.makeFirstResponder(nil) }
            self.host?.layoutSubtreeIfNeeded()
            withAnimation(Motion.pop) { self.look.shown = true }
            if fresh { self.look.began = CACurrentMediaTime(); withAnimation(.linear(duration: SheetGrow.open)) { self.look.t = SheetGrow.open } }
            self.settle()
        }
    }
    private func hide() {
        open = false
        giveBack(); unlisten()
        withAnimation(.easeOut(duration: Motion.reduced ? 0.1 : 0.15)) { look.shown = false }
        look.closing = min(SheetGrow.open, CACurrentMediaTime() - look.began)
        withAnimation(.linear(duration: SheetGrow.close)) { look.out = SheetGrow.close }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self, !self.open else { return }
            self.host?.removeFromSuperview(); self.host = nil; self.look.kind = nil
        }
    }
    /// 整页重建（换主色）或窗口没了：直接收摊
    func stop() { open = false; unlisten(); host?.removeFromSuperview(); host = nil }

    // ---- 鼠标：开着时整个窗口都归这一层，关的动画还没走完就已经让开 ----
    override func hitTest(_ p: NSPoint) -> NSView? { open ? super.hitTest(p) ?? self : nil }
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with e: NSEvent) {}
    override func rightMouseDown(with e: NSEvent) {}
    override func scrollWheel(with e: NSEvent) {}
    override func isAccessibilityModal() -> Bool { open }

    // ---- 键盘 ----
    private func giveBack() {
        guard let w = window, inside || w.firstResponder === w, let v = before, v.window === w, !SlideView.covers(v) else { return }
        // 会话列表的搜索框平时不接焦点，要先放开
        if let f = v as? ChatListSearchField.Field { f.refusesFirstResponder = false }
        w.makeFirstResponder(v)
        // 单行框一拿到焦点系统就全选，接着打字会把原来的字盖掉：光标放回原处
        if let c = caret, let t = w.firstResponder as? NSTextView, t.isFieldEditor, NSMaxRange(c) <= (t.string as NSString).length { t.setSelectedRange(c) }
    }
    private var inside: Bool { window.flatMap(PageFocus.view).map { v in host.map(v.isDescendant(of:)) ?? false } ?? false }
    private var boxes: [NSView] {
        func find(_ v: NSView) -> [NSView] { v is NSTextField || v is NSTextView ? (v.canBecomeKeyView ? [v] : []) : v.subviews.flatMap(find) }
        return host.map(find) ?? []
    }
    /// 焦点不在面板里就挪进来：有输入框给第一个，没有就谁也不给
    private func settle() { guard open, !inside, let w = window else { return }; let to = boxes.first; if to != nil || w.firstResponder !== w { w.makeFirstResponder(to) } }
    private func step(_ d: Int) {
        let all = boxes
        guard !all.isEmpty, let w = window else { return }
        let i = PageFocus.view(w).flatMap { v in all.firstIndex { $0 === v } }
        w.makeFirstResponder(all[i.map { ($0 + d + all.count) % all.count } ?? (d > 0 ? 0 : all.count - 1)])
    }
    private func listen() {
        Self.covering = window
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in MainActor.assumeIsolated { self?.key(e) ?? false } ? nil : e }
        // 后面的输入框自己要焦点（发完消息、换了会话）：拿回来。这时窗口还在换焦点的半路上，晚一拍再挪
        watch = window?.observe(\.firstResponder) { [weak self] _, _ in MainActor.assumeIsolated { guard let self, self.open, !self.inside else { return }; DispatchQueue.main.async { self.settle() } } }
    }
    private func unlisten() { if Self.covering === window || window == nil { Self.covering = nil }; watch = nil; if let keys { NSEvent.removeMonitor(keys) }; keys = nil }

    /// 回 true = 到此为止，不再往下传
    func key(_ e: NSEvent) -> Bool {
        guard open, let w = window, e.window === w, ConfirmCenter.shared.current == nil else { return false }
        let flags = e.modifierFlags.intersection([.command, .option, .control, .shift]), text = w.firstResponder as? NSTextView
        // 输入法正在拼字：Esc、回车、Tab 都是它的
        if text?.hasMarkedText() == true { return false }
        switch e.keyCode {
        case 53 where flags.isEmpty:
            if e.timestamp == MenuCenter.shared.handledKey { return true }
            // 「新建」的搜索框里有字：先清空，再按一次才关
            if let f = PageFocus.view(w) as? ChatListSearchField.Field, inside, !f.stringValue.isEmpty { return false }
            MenuCenter.shared.handledKey = e.timestamp; if Self.onEscape?() != true { app.ui.sheet = nil }; return true
        // Tab 只在面板里转。系统开了「用键盘在控件之间移动」时交给系统（按钮也能走到），走出去了会被拿回来。
        // 焦点还不在面板里时这一下只把它领进来：直接交给系统，它会从后面的页面找起，走不到面板里
        case 48 where flags.isEmpty || flags == .shift:
            if NSApp.isFullKeyboardAccessEnabled { if inside { return false }; if let host { w.makeFirstResponder(host) }; return true }
            step(flags.isEmpty ? 1 : -1); return true
        default:
            // 带 ⌘ 的归菜单（做不了的菜单项自己是灰的）。焦点停在面板的按钮上时，回车也不往下传：按钮用空格按，回车会落到后面的页面
            let enter = e.keyCode == 36 || e.keyCode == 76
            if flags.contains(.command) || (inside && !(enter && text == nil)) { return false }
            // 焦点不在框里：回车给面板自己的默认按钮，别的键吃掉，都不落到后面的页面上（登录页的回车是「登录」）
            _ = host?.performKeyEquivalent(with: e); return true
        }
    }
}
