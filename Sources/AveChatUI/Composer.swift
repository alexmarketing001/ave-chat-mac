import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ChatCore

/// 输入框里要先问一下外面的几个键（@ 选人面板、表情联想开着时归它们用）
enum ComposerKey { case up, down, left, right, confirm, tab, escape }

/// 一次按键在输入框里算什么。单独拿出来是为了能测：回车发送 / ⌘回车发送两种设置、Shift 换行
enum ComposerKeys {
    enum Action: Equatable { case send, newline, key(ComposerKey), pass }
    /// 系统给「这个键没有对应动作」用的名字（⌘回车就是这样送过来的）
    static let noop = NSSelectorFromString("noop:")
    /// commandReturn：这次按的是 ⌘ + 回车（系统把它当成「没有对应动作」的键送过来）
    static func action(for sel: Selector, shift: Bool = false, option: Bool = false, commandReturn: Bool = false, sendWithEnter: Bool = true) -> Action {
        switch sel {
        case #selector(NSResponder.insertNewline(_:)):
            if commandReturn { return .send }
            if sendWithEnter { return shift || option ? .newline : .send }
            return .newline
        case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)), #selector(NSResponder.insertLineBreak(_:)): return commandReturn ? .send : .newline
        // ⌘回车两种设置下都发送：设成「回车换行」的人只有这一个发送键，设成「回车发送」的人按了也不该没反应
        case noop: return commandReturn ? .send : .pass
        case #selector(NSResponder.moveUp(_:)): return .key(.up)
        case #selector(NSResponder.moveDown(_:)): return .key(.down)
        case #selector(NSResponder.moveLeft(_:)): return .key(.left)
        case #selector(NSResponder.moveRight(_:)): return .key(.right)
        case #selector(NSResponder.insertTab(_:)): return .key(.tab)
        case #selector(NSResponder.cancelOperation(_:)): return .key(.escape)
        default: return .pass
        }
    }
}

/// 外面要往输入框的光标处插字（表情、@某人、常用话术）时用：直接对着 NSTextView 改，光标和撤销都是对的
@MainActor final class ComposerProxy {
    weak var view: ComposerTextView?
    func focus() { view?.takeFocus() }
    /// 插到光标处（有选中的就替换掉）。回 false：输入框还没建好或正在拼字，调用的人自己看着办
    @discardableResult func insert(_ s: String) -> Bool { guard let v = view else { return false }; return replace(v.selectedRange(), with: s) }
    /// focus：改完把光标还给输入框。听写时不要：人可能正在别的框里打字
    @discardableResult func replace(_ r: NSRange, with s: String, focus takes: Bool = true) -> Bool {
        guard let v = view, !v.hasMarkedText(), NSMaxRange(r) <= (v.string as NSString).length else { return false }
        v.insertText(s, replacementRange: r); if takes { focus() }; return true
    }
}

/// 输入框用 AppKit 的 NSTextView：中文输入法拼到一半时按回车是选字，不能当成发送。
/// 拼字期间系统自己处理回车，根本不会走到 insertNewline，所以这里不用判断键码
struct ComposerField: NSViewRepresentable {
    @Binding var text: String
    /// 字高变了就加一。拼字期间草稿不变，外面没有别的理由重新排版，靠它长高
    @Binding var grown: Int
    var focusTick: Int
    var onSend: () -> Void
    var onEscape: () -> Void
    /// true：回车发送、Shift+回车换行；false：回车换行、⌘回车发送
    var sendWithEnter = true
    var proxy: ComposerProxy? = nil
    /// 光标挪了（没有选中一段时才报）
    var onCaret: (Int) -> Void = { _ in }
    /// 上下、回车、Tab、Esc 先问这里；回 true = 已经用掉了
    var onKey: (ComposerKey) -> Bool = { _ in false }
    /// 粘贴、拖进来的图片
    var onImages: ([PendingImage]) -> Void = { _ in }
    /// 输入法正在拼字（这时草稿还是空的，但「发消息…」的占位字要先让开）
    var onComposing: (Bool) -> Void = { _ in }
    /// 拼写检查、打 :) 换表情。都默认关
    var spell = false, swaps = false
    static let minHeight: CGFloat = 24

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> ComposerBox {
        let box = ComposerBox(), scroll = box.scroll; let tv = ComposerTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        tv.isRichText = false; tv.allowsUndo = true; tv.drawsBackground = false
        tv.font = .systemFont(ofSize: 14); tv.textColor = NSColor(Theme.text); tv.insertionPointColor = NSColor(Theme.accent)
        tv.isAutomaticQuoteSubstitutionEnabled = false; tv.isAutomaticDashSubstitutionEnabled = false
        tv.textContainerInset = NSSize(width: 0, height: 3); tv.textContainer?.lineFragmentPadding = 0
        tv.isVerticallyResizable = true; tv.autoresizingMask = [.width]; tv.textContainer?.widthTracksTextView = true
        // 不写的话文字框最高只到刚建出来时那么高：字比框多时框里滚不动，后面的行看不到
        tv.minSize = .zero; tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isContinuousSpellCheckingEnabled = spell; tv.swaps = swaps
        tv.setAccessibilityLabel("回复内容")
        tv.onImages = { [weak c = context.coordinator] in c?.parent.onImages($0) }
        tv.onMarked = { [weak c = context.coordinator, weak tv] in if let tv { c?.changed(tv) } }
        proxy?.view = tv
        scroll.documentView = tv; scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true; scroll.borderType = .noBorder
        // 滚动条盖在字上、不占地方（和消息列表一样）：接着鼠标时系统默认单独留 15 点，写到好几行时字会突然变窄。插拔鼠标时系统会改回去，听着通知再设一次
        scroll.scrollerStyle = .overlay; context.coordinator.scroll = scroll
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.overlayScroller), name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
        tv.delegate = context.coordinator
        return box
    }
    func updateNSView(_ box: ComposerBox, context: Context) {
        let scroll = box.scroll
        guard let tv = scroll.documentView as? ComposerTextView else { return }
        context.coordinator.parent = self
        proxy?.view = tv
        if tv.isContinuousSpellCheckingEnabled != spell { tv.isContinuousSpellCheckingEnabled = spell }
        tv.swaps = swaps
        // 拼字期间不从外面改字，否则会打断输入法
        if tv.string != text, !tv.hasMarkedText() { tv.string = text; tv.setSelectedRange(NSRange(location: (text as NSString).length, length: 0)); scroll.showCaret() }
        if context.coordinator.focusTick != focusTick { context.coordinator.focusTick = focusTick; tv.takeFocus() }
    }
    /// 排版问「给你这么大的地方，你要多高」：当场量字回答。换群、粘贴、窗口变宽变矮都在同一次排版里到位，不会先画一个错的高度再改
    func sizeThatFits(_ p: ProposedViewSize, nsView box: ComposerBox, context: Context) -> CGSize? {
        guard let tv = box.scroll.documentView as? ComposerTextView else { return nil }
        // 横排分宽度时会先拿 0 和无穷大来试探：不真的按那个宽度折行（几千字折两遍白费），字高用上次的
        guard let w = p.width, w.isFinite, w > 1 else { return CGSize(width: p.width ?? 200, height: ComposerGrow.field(content: context.coordinator.content, given: p.height)) }
        let size = CGSize(width: w, height: ComposerGrow.field(content: context.coordinator.measure(tv, width: w), given: p.height))
        // 外框慢慢长，里面的字先按这个最终大小摆好（见 ComposerBox）
        box.final = size
        return size
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ComposerField; var focusTick = -1
        weak var scroll: ComposerScrollView?
        private var composing = false
        init(_ p: ComposerField) { parent = p }
        @objc func overlayScroller() { DispatchQueue.main.async { [weak self] in self?.scroll?.scrollerStyle = .overlay } }
        func textDidChange(_ n: Notification) {
            if let tv = n.object as? NSTextView { changed(tv) }
        }
        /// 字变了（拼字拼到一半的也算）：记进草稿、占位字让不让开、要不要长高
        func changed(_ tv: NSTextView) {
            let marked = tv.hasMarkedText()
            // 拼字取消时系统不一定发「文字变了」的通知。要在报「不拼了」之前记：那一报界面会刷新，草稿还是旧的话，刚被拼音顶掉的字会整段写回来
            if !marked { parent.text = tv.string; parent.onCaret(tv.selectedRange().location) }
            if marked != composing { composing = marked; parent.onComposing(marked) }
            let was = content
            if abs(measure(tv) - was) > 0.5 { parent.grown += 1 }
        }
        func textViewDidChangeSelection(_ n: Notification) {
            guard let tv = n.object as? NSTextView, !tv.hasMarkedText(), tv.selectedRange().length == 0 else { return }
            parent.onCaret(tv.selectedRange().location)
        }
        /// 全部的字排出来有多高（含上下各 3 点），不管框画多高
        private(set) var content = ComposerField.minHeight
        /// width：按这个宽度折行；不给就按现在的宽度
        @discardableResult func measure(_ tv: NSTextView, width: CGFloat? = nil) -> CGFloat {
            guard let lm = tv.layoutManager, let tc = tv.textContainer else { return content }
            if let width, abs(tv.frame.width - width) > 0.01 { tv.setFrameSize(NSSize(width: width, height: tv.frame.height)) }
            // 只排变过的那几行，几千字的草稿敲一下也很快
            lm.ensureLayout(for: tc)
            let h = max(ComposerField.minHeight, lm.usedRect(for: tc).height + 6)
            if abs(h - content) > 0.5 { scroll?.resized = true }
            content = h
            return h
        }
        func textView(_ tv: NSTextView, doCommandBy sel: Selector) -> Bool {
            let e = NSApp?.currentEvent, flags = e?.modifierFlags ?? []
            let commandReturn = e?.type == .keyDown && flags.contains(.command) && (e?.keyCode == 36 || e?.keyCode == 76)
            switch ComposerKeys.action(for: sel, shift: flags.contains(.shift), option: flags.contains(.option), commandReturn: commandReturn, sendWithEnter: parent.sendWithEnter) {
            case .send:
                // 按住不放的不发：在确认框、菜单里按的回车手没松，框一关就轮到这里，会把没写完的草稿发出去
                if e?.type == .keyDown, e!.isARepeat { return true }
                // 选人面板开着时回车是「选这个人」
                if !commandReturn, parent.onKey(.confirm) { return true }
                parent.text = tv.string; parent.onSend(); return true
            case .newline:
                if parent.onKey(.confirm) { return true }
                tv.insertNewlineIgnoringFieldEditor(nil); return true
            case .key(.escape): if !parent.onKey(.escape) { parent.onEscape() }; return true
            case let .key(k): return parent.onKey(k)
            case .pass: return false
            }
        }
    }
}

final class ComposerTextView: NSTextView {
    /// 一创建就固定用 TextKit 1。量高度要用 layoutManager，第一次碰它时系统会从 TextKit 2 切过来，
    /// 要是那一刻正在拼字，拼字状态会丢，拼音直接变成正文（ComposerTests 抓到的）
    override init(frame: NSRect, textContainer: NSTextContainer?) { super.init(frame: frame, textContainer: textContainer); _ = layoutManager }
    convenience override init(frame: NSRect) {
        let storage = NSTextStorage(), lm = NSLayoutManager(), tc = NSTextContainer(size: NSSize(width: frame.width, height: .greatestFiniteMagnitude))
        storage.addLayoutManager(lm); lm.addTextContainer(tc)
        self.init(frame: frame, textContainer: tc)
        keep = storage
    }
    required init?(coder: NSCoder) { super.init(coder: coder) }
    /// NSTextView 不持有外面建的 storage，这里留一份
    private var keep: NSTextStorage?

    /// 打字符脸换表情
    var swaps = false
    /// 只在人真的打了一个空格、换行时看一眼。撤销、粘贴、程序插进来的都不看：换完按 ⌘Z 不会又被换回去
    override func insertText(_ s: Any, replacementRange: NSRange) {
        super.insertText(s, replacementRange: replacementRange)
        guard swaps, let c = s as? String, c == " " || c == "\n", !hasMarkedText(), selectedRange().length == 0 else { return }
        guard let f = Emoticon.find(in: string, before: selectedRange().location - 1) else { return }
        // 晚一拍、单独算一步：和刚打的那个空格挤在同一下里，⌘Z 会把空格也一起撤掉
        breakUndoCoalescing()
        DispatchQueue.main.async { [weak self] in self?.swap(f) }
    }
    private func swap(_ f: (range: NSRange, emoji: String)) {
        let caret = selectedRange()
        guard !hasMarkedText(), caret.length == 0, caret.location > NSMaxRange(f.range), let now = Emoticon.find(in: string, before: NSMaxRange(f.range)), now.range == f.range else { return }
        super.insertText(f.emoji, replacementRange: f.range); breakUndoCoalescing()
        setSelectedRange(NSRange(location: caret.location + (f.emoji as NSString).length - f.range.length, length: 0))
    }

    /// 露着的就是滚动区那一整块。系统还会减掉外框没长到的部分：外框长高的那 0.2 秒里每一帧都算「又露出来一条」，每一帧都补画一遍字
    override var visibleRect: NSRect {
        guard let clip = enclosingScrollView?.contentView else { return super.visibleRect }
        return convert(clip.bounds, from: clip).intersection(bounds)
    }
    /// 文字框永远贴着滚动区的原点。外框在动、停在半个点上时，系统会替它对齐像素，把它挪开一个点，之后就一直偏着
    override func setFrameOrigin(_ p: NSPoint) { super.setFrameOrigin(.zero) }
    /// 让光标看得见时只跟滚动区自己的框比。系统是跟「画面上真的露着的那一块」比：外框还在慢慢长高时露着的比滚动区小，
    /// 它就会在一个明明写得下的框里往下滚，第一行被顶出去
    override func scrollRangeToVisible(_ range: NSRange) {
        guard let lm = layoutManager, let tc = textContainer, enclosingScrollView != nil else { super.scrollRangeToVisible(range); return }
        let end = (string as NSString).length, r: NSRect
        if range.length == 0, range.location >= end, lm.extraLineFragmentRect.height > 0 { r = lm.extraLineFragmentRect }
        else if end == 0 { r = .zero }
        else if range.length == 0 { r = lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: min(range.location, end - 1)), effectiveRange: nil) }
        else { r = lm.boundingRect(forGlyphRange: lm.glyphRange(forCharacterRange: range, actualCharacterRange: nil), in: tc) }
        _ = scrollToVisible(r.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y))
    }
    @discardableResult override func scrollToVisible(_ r: NSRect) -> Bool {
        guard let scroll = enclosingScrollView else { return super.scrollToVisible(r) }
        let clip = scroll.contentView, now = clip.bounds
        var y = now.minY
        if r.maxY > y + now.height { y = r.maxY - now.height }
        if r.minY < y { y = r.minY }
        // 上下各留的 3 点也一起露出来：停在头一行、最后一行时不切掉字的边
        if r.minY <= textContainerInset.height { y = 0 } else if r.maxY >= frame.height - textContainerInset.height - 0.5 { y = max(y, frame.height - now.height) }
        y = clip.constrainBoundsRect(NSRect(x: now.minX, y: y, width: now.width, height: now.height)).minY
        guard abs(y - now.minY) > 0.01 else { return false }
        clip.scroll(to: NSPoint(x: now.minX, y: y)); scroll.reflectScrolledClipView(clip)
        return true
    }

    /// 粘贴、拖进输入框的图片交给外面（放进待发的那一排），不当成文字
    var onImages: (([PendingImage]) -> Void)?

    /// 拼字拼到一半的字变了。系统不保证这时会发「文字变了」的通知（直接调 setMarkedText 就不发），长高不能只靠它
    var onMarked: (() -> Void)?
    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        onMarked?()
    }
    /// 拼到一半点了别处：拼音直接留在框里，也不一定有通知
    override func unmarkText() { let was = hasMarkedText(); super.unmarkText(); if was { onMarked?() } }

    /// 要焦点。刚换群时输入框可能还没放进窗口（实测偶尔会这样，那一次就白要了）：先记着，进了窗口再拿
    private var wantsFocus = false
    func takeFocus() { wantsFocus = true; DispatchQueue.main.async { [weak self] in self?.focusNow() } }
    private func focusNow() { guard wantsFocus, let w = window else { return }; wantsFocus = false; w.makeFirstResponder(self) }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); focusNow() }

    override func paste(_ sender: Any?) {
        if let onImages { let found = ImagePasteboard.images(.general); if !found.isEmpty { onImages(found); return } }
        super.paste(sender)
    }
    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        // 剪贴板里只有图片时，系统会把「粘贴」变灰（纯文字输入框不收图），这里放开
        if item.action == #selector(paste(_:)), onImages != nil, ImagePasteboard.hasImage(.general) { return true }
        return super.validateUserInterfaceItem(item)
    }
    override var acceptableDragTypes: [NSPasteboard.PasteboardType] { super.acceptableDragTypes + (onImages == nil ? [] : ImagePasteboard.dragTypes) }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        // 图片文件拖到输入框上：系统默认会把文件路径当文字插进来
        if let onImages, ImagePasteboard.hasImage(sender.draggingPasteboard) { onImages(ImagePasteboard.images(sender.draggingPasteboard)); return true }
        return super.performDragOperation(sender)
    }
}

// MARK: - 输入区

enum ComposerPanel: Equatable { case attach, emoji, quick }

/// 一个会话里「还没发出去」的东西：待发的图、@ 过谁、开着哪个面板。
/// 文字草稿和引用在 ChatStore 里（drafts / quotes）；这几样数据层没有位置，先放在界面这边
@MainActor @Observable final class ComposerDraft {
    var images: [PendingImage] = []
    var mentions = MentionBook() { didSet { if mentions != oldValue { onMentions?(mentions) } } }
    /// @ 的名单变了：跟着草稿一起记到本机（见 DraftBox）
    @ObservationIgnored fileprivate var onMentions: ((MentionBook) -> Void)?
    var panel: ComposerPanel?

    /// tried：本来想加几张（有的不是图片、有的太大，没变成 PendingImage）
    func add(_ new: [PendingImage], tried: Int? = nil, app: AppModel) {
        guard app.store.canWrite else { app.toast("现在是只读：到「设置 › 隐私与安全」打开「允许发送」后才能发图片"); return }
        let merged = PendingImage.merge(images, new)
        images = merged.list
        let bad = max(0, (tried ?? new.count) - new.count)
        if merged.dropped > 0 { app.toast("一次最多发 \(PendingImage.maxCount) 张，多出来的 \(merged.dropped) 张没有加") }
        else if bad > 0 { app.toast("有 \(bad) 个不是图片或者太大，没有加上") }
        app.ui.focusTick += 1
    }
}

/// 换到别的群再回来，待发的图和 @ 的人还在（ConversationPane 每换一个群都是新建的，放在它里面会丢）
@MainActor enum ComposerMemory {
    private final class Box { let me: String; var items: [String: ComposerDraft] = [:]; init(_ me: String) { self.me = me } }
    /// 每个数据层各一份：演示 / 正式切换后数据层是新的，以前的草稿不能带过去；数据层没了，它的草稿也跟着没
    private static let boxes = NSMapTable<ChatStore, Box>.weakToStrongObjects()
    static func draft(_ chat: String, store: ChatStore) -> ComposerDraft {
        // 换了账号也从头来：上一个人待发的图、@ 的人不能留给下一个人
        let b = boxes.object(forKey: store).flatMap { $0.me == store.me ? $0 : nil } ?? { let b = Box(store.me); boxes.setObject(b, forKey: store); return b }()
        if let d = b.items[chat] { return d }
        let d = ComposerDraft()
        if let old = store.draftMentions[chat] { d.mentions = MentionBook(old) }
        d.onMentions = { [weak store] in store?.draftMentions[chat] = $0.saved }
        b.items[chat] = d; return d
    }
    /// 正看着的这个会话里，输入框边上开着面板的话，是它的草稿
    static func opened(_ app: AppModel) -> ComposerDraft? {
        guard app.ui.tab == .chats, let id = app.store.selected else { return nil }
        let d = draft(id, store: app.store); return d.panel == nil ? nil : d
    }
}

/// 聊天区最下面的输入区：左边附件、中间输入框（上面可以带引用条、待发的图，里面右侧是表情，有字时还有发送）、右边语音
struct ComposerBar: View, Equatable {
    /// 聊天区重画时（列表滚到底、量出高度……）这里用到的没变就整块跳过
    nonisolated static func == (a: Self, b: Self) -> Bool { a.group.id == b.group.id && a.group.isDirect == b.group.isDirect && a.group.memberCount == b.group.memberCount && a.group.role == b.group.role && a.draft === b.draft }
    @Environment(AppModel.self) private var app
    let group: ChatGroup
    let draft: ComposerDraft
    @State private var grown = 0
    @State private var proxy = ComposerProxy()
    @State private var caret = 0
    @State private var composing = false
    @Environment(\.colorScheme) private var scheme
    /// 输入框是高高的一块时切换深浅色，系统的玻璃不会跟着换（见 glassFollowsLook）：只重建垫在后面的那组玻璃。
    /// 输入框自己不动：重建的话撤销记录会清掉，⌘Z 退不回去
    @State private var renewed = 0
    @State private var hotkeys = ComposerHotkeys()
    @State private var hovering = EmojiHover()
    /// 指着发送键说的那一句（字数超了）
    @State private var note: String?
    /// 发送前的链接预览
    @State private var glance = LinkGlance()
    private var hears: Bool { Dictation.shared.hearing(gid) }
    private var linkLine: LinkGlance.Line? { glance.targets.isEmpty ? nil : app.previews.card(glance.targets).map { LinkGlance.line($0.preview) } }
    /// 表情联想里选着第几个；按 Esc 收掉的那一次从第几个字开始
    @State private var emojiPick = 0
    @State private var emojiClosedAt: Int?
    // @ 选人
    @State private var pick = 0
    @State private var dismissedAt: Int?
    @State private var confirmingAll = false
    @State private var found: [Member] = []
    @State private var foundFor = ""
    private var store: ChatStore { app.store }
    private var gid: String { group.id }
    private var text: String { store.drafts[gid] ?? "" }
    static let side: CGFloat = 40
    /// 框和两边的键之间
    static let gap: CGFloat = 8
    @Namespace private var space

    /// 截图检查时用 setting:probe.readonly=1 摆出只读的样子（演示数据本身永远能写）
    // 真实账号出截图时把正常的输入区摆出来（不显示只读条）；数据层仍然锁着，按了发送也发不出去
    private var canWrite: Bool { (store.canWrite && !(app.probing && app.settings.flag("probe.readonly"))) || app.realShots }

    var body: some View {
        Group { if canWrite { writable } else { readOnly } }
            .padding(.horizontal, 12).padding(.top, ComposerGrow.top).padding(.bottom, ComposerGrow.bottom)
            .onAppear { hotkeys.attach(app, chat: gid) }
            .onDisappear { draft.panel = nil; hotkeys.detach(); Dictation.shared.stop(gid) }
            // 菜单里的「发送图片…」（⌘O）
            .onReceive(NotificationCenter.default.publisher(for: .chatAttach)) { _ in
                guard store.selected == gid else { return }
                if store.canWrite { pickImages() } else { app.toast("现在是只读：到「设置 › 隐私与安全」打开「允许发送」后才能发图片") }
            }
    }

    // ---- 只读 ----
    /// 只读条上那句话。「允许发送」和「同步已读」是两个开关：发送关着、已读开着时，看过的消息照样会在服务器上标成已读，不能再说「不会改未读数」
    static func readOnlyNote(markRead: Bool) -> String { markRead ? "现在是只读：只看消息，不会发消息（已读会同步到服务器）" : "现在是只读：只看消息，不会发消息，也不会改未读数" }
    /// 演示数据本身两样都能做，只读的样子是截图检查摆出来的：那时按两个开关都关着算，要看另一句用 setting:probe.markread=1
    private var marksRead: Bool { store.canWrite ? app.settings.flag("probe.markread") : store.canMarkRead }
    private var readOnly: some View {
        HStack(spacing: 10) {
            Image(systemName: "lock.fill").font(.system(size: 12)).foregroundStyle(Theme.muted)
            Text(Self.readOnlyNote(markRead: marksRead)).font(.system(size: 13)).foregroundStyle(Theme.text2).lineLimit(1)
            Spacer(minLength: 8)
            Button { app.ui.tab = .settings; app.ui.settingsPage = "privacy" } label: { Text("去设置里打开").font(.system(size: 13, weight: .regular)).foregroundStyle(.white).lineLimit(1).fixedSize().padding(.horizontal, 13).frame(height: 28).background(Theme.accentSolid, in: .capsule).contentShape(.capsule) }.buttonStyle(.plain)
        }.padding(.leading, 16).padding(.trailing, 6).frame(height: Self.side).glass(Capsule())
    }

    // ---- 能写 ----
    private var writable: some View {
        let left = ChatStore.maxText - text.unicodeScalars.count
        let blank = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let nothing = blank && draft.images.isEmpty, ready = !nothing && left >= 0, link = linkLine, hears = hears
        // 整块最高到聊天区的一半，面板浮在上面、不占地方（都在 ComposerStage 里算）
        return ComposerStage {
          // 玻璃整组垫在内容后面：放进同一个 GlassGroup 的话，系统把几块玻璃画在最上面，没包在玻璃里的字和按钮会被盖成一团影子（离屏画的图看不出来）
          HStack(alignment: .bottom, spacing: Self.gap) {
              keyHole
              inputBox(left, on: !nothing, ready: ready, link: link, hears: hears).tip($note, tail: SendKey.inset + SendKey.size.width / 2, stale: left >= 0)
              if nothing { keyHole }
          }
          .background {
            GlassGroup(spacing: 6) {
              HStack(alignment: .bottom, spacing: Self.gap) {
                AttachKey(on: draft.panel == .attach) { toggle(.attach) }.equatable()
                // 不把内容包进去：系统的玻璃变大变小时，会按半路上的大小一帧帧重排包在里面的东西，几千字的草稿就要跟着折二十几遍
                Color.clear.glass(RoundedRectangle(cornerRadius: Self.side / 2, style: .continuous)).glassID("box", in: space)
                if nothing { MicKey(on: hears) { dictate() }.equatable().glassID("mic", in: space).transition(.scale(scale: Motion.scale(0.5)).combined(with: .opacity).animation(ComposerMotion.merge)) }
              }
            }.id(renewed)
          }
          // 值没变的那些次（绝大多数敲键）不带动画。拼字期间草稿不变，框不会半路变宽
          .animation(ComposerMotion.width, value: nothing)
          .animation(ComposerMotion.height, value: BoxShape(lines: grown, quoted: store.quotes[gid] != nil, pictures: !draft.images.isEmpty, linked: link != nil, hearing: hears))
          panels
        }
        .onChange(of: scheme) {
            guard GlassLook.native else { return }
            draft.panel = nil
            if app.ui.composerHeight > Self.side + ComposerGrow.top + ComposerGrow.bottom + 8 { renewed += 1 }
        }
        .task(id: LinkGlance.Draft(text: text)) { await glance.typed(text, app.previews) }
        // 前一个候选确定没有：接着问下一个
        .onChange(of: app.previews.current(glance.targets)) { app.previews.look(glance.targets) }
        .task(id: query?.keyword) { await lookUp(query?.keyword) }
        .onChange(of: query?.keyword) { pick = 0 }
        .onChange(of: MentionQuery.find(in: text, caret: caret)?.range.location) { _, at in if at != dismissedAt { dismissedAt = nil } }
        .onChange(of: emojiQuery?.keyword) { emojiPick = 0 }
        .onChange(of: EmojiQuery.find(in: text, caret: caret)?.range.location) { _, at in if at != emojiClosedAt { emojiClosedAt = nil } }
        .onChange(of: draft.panel) { _, p in if p != .emoji { hovering.closed() } }
        .onChange(of: app.settings.extra["probe.images"]) { _, n in probeImages(n) }
    }

    /// 让框变高变矮的几样。换了一条引用、多放一张图都不会变高，不在里面
    private struct BoxShape: Equatable { var lines: Int, quoted: Bool, pictures: Bool, linked: Bool, hearing: Bool }

    private func inputBox(_ left: Int, on: Bool, ready: Bool, link: LinkGlance.Line?, hears: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !draft.images.isEmpty { PendingStrip(draft: draft, images: draft.images, limit: store.imageMax, open: { PhotoDesk.show(app) }).transition(ComposerMotion.fade) }
            if let q = store.quotes[gid] { QuoteBar(quote: q, chat: gid) { store.quotes[gid] = nil }.equatable().transition(ComposerMotion.fade) }
            if let link { LinkStrip(line: link) { glance.close() }.transition(ComposerMotion.fade) }
            if hears { DictationStrip(asking: Dictation.shared.state == .asking) { Dictation.shared.stop(gid) }.transition(ComposerMotion.fade) }
            HStack(alignment: .bottom, spacing: 0) {
                ZStack(alignment: .topLeading) {
                    if text.isEmpty, !composing { Text("发消息…").font(.system(size: 14)).foregroundStyle(scheme == .dark ? Theme.muted : Theme.faint).lineLimit(1).padding(.top, 3).allowsHitTesting(false) }
                    ComposerField(text: Binding(get: { store.drafts[gid] ?? "" }, set: { store.drafts[gid] = $0 }), grown: $grown, focusTick: app.ui.focusTick,
                                  onSend: send, onEscape: { store.quotes[gid] = nil }, sendWithEnter: app.settings.sendWithEnter, proxy: proxy,
                                  onCaret: { if caret != $0 { caret = $0 } }, onKey: key, onImages: { draft.add($0, app: app); PhotoDesk.show(app) }, onComposing: { composing = $0 }, spell: app.settings.flag(ComposerSend.spell), swaps: app.settings.flag(Emoticon.key))
                }.padding(.vertical, (Self.side - ComposerField.minHeight) / 2)
                if left < 100 { LeftNote(left: left).equatable().transition(.opacity.animation(Motion.row)) }
                TuckKey(icon: "text.bubble", help: "常用话术（仅本机）", shown: text.isEmpty, active: draft.panel == .quick) { toggle(.quick) }.equatable().padding(.bottom, 5)
                TuckKey(icon: "face.smiling", help: "表情", shown: true, active: draft.panel == .emoji) { if !hovering.pin() || draft.panel != .emoji { toggle(.emoji) } }.equatable().onHover { hovering.key($0, draft) }.padding(.bottom, 5)
            }
            // 有字时框变宽了，右边让给发送键：表情按钮留在原处，正要点它时不会跑开
            .padding(.leading, 16).padding(.trailing, on ? 6 + SendKey.gain : 6)
        }
        .frame(minHeight: Self.side)
        .overlay(alignment: .bottomTrailing) {
            SendKey(on: on, ready: ready, tip: app.settings.sendWithEnter ? "发送（回车；Shift + 回车换行）" : "发送（⌘ 回车；回车换行）", act: send, over: left < 0).equatable().padding(SendKey.inset)
        }
        // 一行字时正好是胶囊；带引用条或写了好几行时是同样圆角的圆角框。外框还没长到的地方先不露出来：新的一行、引用条都是跟着外框一点点露出来的
        .clipShape(RoundedRectangle(cornerRadius: Self.side / 2, style: .continuous))
    }
    /// 两边圆键的位置：键本身是玻璃，画在后面那一组里，点击也落到那里
    private var keyHole: some View { Color.clear.frame(width: Self.side, height: Self.side).allowsHitTesting(false).accessibilityHidden(true) }

    // ---- 浮在输入区上面的面板 ----
    @ViewBuilder private var panels: some View {
        let q = query
        if q != nil || confirmingAll {
            MentionPicker(options: q == nil ? [] : options, selected: min(pick, max(0, options.count - 1)), loading: mentionLoading, memberCount: group.memberCount, confirmingAll: confirmingAll, onPick: choose, onConfirmAll: confirmAll)
                .padding(.leading, Self.side + 8).frame(maxWidth: .infinity, alignment: .leading).transition(.opacity)
        } else if let e = emojiQuery, case let list = EmojiQuery.options(e.keyword), !list.isEmpty {
            EmojiSuggestBar(items: list.map { EmojiTone.dressed($0, app.settings) }, selected: min(emojiPick, list.count - 1)) { chooseEmoji($0) }
                .padding(.leading, Self.side + 8).frame(maxWidth: .infinity, alignment: .leading).transition(EmojiSuggestBar.transition).zIndex(-1)
        } else if let p = draft.panel {
            switch p {
            case .attach: AttachMenu(onImages: pickImages, onQuick: { draft.panel = .quick }, onVoice: { draft.panel = nil; dictate() }, onDemo: { draft.panel = nil; app.demoOnly($0) }).frame(maxWidth: .infinity, alignment: .leading).transition(PanelGrow.transition)
            case .emoji: EmojiPicker(onPick: insert, onClose: { draft.panel = nil; proxy.focus() }, onUse: { hovering.pin() }, onHover: { hovering.panel($0, draft) }).padding(.trailing, Self.side + 8).frame(maxWidth: .infinity, alignment: .trailing).transition(PanelGrow.transition).layoutValue(key: PanelTall.self, value: true)
            case .quick: QuickReplyPanel(current: text) { fill($0) }.padding(.trailing, Self.side + 8).frame(maxWidth: .infinity, alignment: .trailing).transition(PanelGrow.transition)
            }
        }
    }
    private func toggle(_ p: ComposerPanel) { draft.panel = draft.panel == p ? nil : p }
    /// 插到光标处；输入框一时用不了就接在草稿后面
    private func insert(_ s: String) { if !proxy.insert(s) { store.drafts[gid] = text + s; app.ui.focusTick += 1 } }
    private func fill(_ s: String) { draft.panel = nil; insert(s) }

    // ---- 打冒号联想表情 ----
    private var emojiQuery: EmojiQuery? {
        guard !composing, let q = EmojiQuery.find(in: text, caret: caret), q.range.location != emojiClosedAt else { return nil }
        return q
    }
    private func chooseEmoji(_ e: String) {
        guard let q = emojiQuery, proxy.replace(q.range, with: e) else { return }
        EmojiPicker.used(e, app)
    }

    // ---- @ 选人 ----
    private var query: MentionQuery? {
        guard !group.isDirect, let q = MentionQuery.find(in: text, caret: caret), q.range.location != dismissedAt else { return nil }
        return q
    }
    private var options: [MentionOption] {
        guard let q = query else { return [] }
        return MentionOption.list(loaded: store.members[gid]?.items ?? [], found: foundFor == q.keyword ? found : [], keyword: q.keyword, me: store.me, canAtAll: group.role == "Owner" || group.role == "Admin")
    }
    private var mentionLoading: Bool {
        guard let q = query else { return false }
        return store.members[gid]?.loading == true || (!q.keyword.isEmpty && foundFor != q.keyword)
    }
    /// 刚打出 @：先把成员取一页；接着打字：停手 0.26 秒再去按昵称搜（每个字都搜太费请求）
    private func lookUp(_ keyword: String?) async {
        guard let keyword else { return }
        if store.members[gid]?.loaded != true { await store.loadMembers(gid) }
        guard !keyword.isEmpty, foundFor != keyword else { return }
        try? await Task.sleep(for: .milliseconds(260))
        if Task.isCancelled { return }
        let r = await store.searchMembers(gid, keyword: keyword)
        if !Task.isCancelled { found = r; foundFor = keyword }
    }
    private func choose(_ o: MentionOption) {
        guard let q = query else { return }
        switch o {
        case .all: confirmingAll = true
        case let .member(m): if proxy.replace(q.range, with: MentionQuery.insertion(m.name)) { draft.mentions.add(name: m.name, id: m.id) }
        }
    }
    private func confirmAll(_ yes: Bool) {
        confirmingAll = false
        defer { proxy.focus() }
        guard let q = MentionQuery.find(in: text, caret: caret) else { return }
        if yes { if proxy.replace(q.range, with: MentionQuery.insertion(MentionBook.allName)) { draft.mentions.addAll() } } else { dismissedAt = q.range.location }
    }
    /// 输入框转过来的键。回 true = 这里用掉了
    private func key(_ k: ComposerKey) -> Bool {
        if confirmingAll {
            if k == .confirm { confirmAll(true) } else if k == .escape { confirmAll(false) }
            return true
        }
        if let q = query {
            let opts = options, at = min(pick, max(0, opts.count - 1))
            switch k {
            case .escape: dismissedAt = q.range.location; return true
            case .up: guard !opts.isEmpty else { return false }; pick = max(0, at - 1); return true
            case .down: guard !opts.isEmpty else { return false }; pick = min(opts.count - 1, at + 1); return true
            case .confirm, .tab: guard opts.indices.contains(at) else { return false }; choose(opts[at]); return true
            case .left, .right: return false
            }
        }
        if let q = emojiQuery, case let list = EmojiQuery.options(q.keyword), !list.isEmpty {
            let at = min(emojiPick, list.count - 1)
            switch k {
            case .escape: emojiClosedAt = q.range.location; return true
            case .left: emojiPick = EmojiQuery.step(at, -1, count: list.count); return true
            case .right: emojiPick = EmojiQuery.step(at, 1, count: list.count); return true
            case .confirm, .tab: chooseEmoji(EmojiTone.dressed(list[at], app.settings)); return true
            case .up, .down: break
            }
        }
        if k == .escape, hears { Dictation.shared.stop(gid); return true }
        if k == .escape, draft.panel != nil { draft.panel = nil; return true }
        return false
    }

    // ---- 语音输入 ----
    /// 点话筒：听到的写在光标那里。截图检查时不碰麦克风
    private func dictate() {
        if app.probing, !Dictation.shared.staged, !Dictation.shared.hearing(gid) { app.toast("语音输入（截图检查中，不真的打开麦克风）"); return }
        // 正在拼字、选着一段：从选中的那段后面写起，不替换它
        let field = proxy, r = field.view?.selectedRange() ?? NSRange(location: (text as NSString).length, length: 0)
        var spot = DictationSpot(at: NSMaxRange(r))
        Task {
            await Dictation.shared.toggle(gid, app) { s, done in
                guard let v = field.view, !v.hasMarkedText(), let put = spot.hear(s, done: done, in: v.string) else { return false }
                return put.range.length == 0 && put.text.isEmpty || field.replace(put.range, with: put.text, focus: false)
            }
        }
        proxy.focus()
    }

    // ---- 图片 ----
    private func pickImages() { draft.panel = nil; ImagePick.open(draft, app) { PhotoDesk.show(app) } }
    /// 截图检查用（setting:probe.images=3）：放几张现画的图进待发区。不碰剪贴板，也不开文件面板
    private func probeImages(_ n: String?) {
        guard app.probing, let n = n.flatMap(Int.init), n > 0 else { return }
        draft.add((1...n).compactMap { i in PendingImage.make(ProbeArt.png(seed: i), name: "示例图 \(i)") }, app: app)
    }

    // ---- 发送 ----
    private func send() {
        let left = ChatStore.maxText - text.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count
        if left < 0 { note = ComposerSend.tooLong(-left); return }
        note = nil; Dictation.shared.stop(gid); if ComposerSend.go(gid, draft, app, from: proxy.view) { dismissedAt = nil }
    }
}

/// 「还能写几个字」：快写满时才出现，超了变红
private struct LeftNote: View, Equatable {
    let left: Int
    var body: some View {
        Text(left < 0 ? "超了 \(-left) 个字" : "还能写 \(left) 个字").font(.system(size: 11.5).monospacedDigit()).fixedSize()
            .foregroundStyle(left < 0 ? Theme.crit : Theme.muted).animation(Motion.row, value: left < 0)
            .padding(.bottom, 13).padding(.horizontal, 4)
    }
}

/// 截图检查时现画的示例图（不同的 seed 颜色不一样）
enum ProbeArt {
    static func png(seed: Int, width: Int = 640, height: Int = 440) -> Data {
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return Data() }
        func col(_ k: Int) -> CGColor { NSColor(hue: CGFloat((seed * 67 + k * 41) % 360) / 360, saturation: 0.42, brightness: 0.88, alpha: 1).cgColor }
        if let g = CGGradient(colorsSpace: nil, colors: [col(0), col(3)] as CFArray, locations: nil) { ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: width, y: height), options: []) }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.3)); ctx.fillEllipse(in: CGRect(x: width / 2 - 70, y: height / 2 - 70, width: 140, height: 140))
        let out = NSMutableData()
        guard let img = ctx.makeImage(), let dest = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return Data() }
        CGImageDestinationAddImage(dest, img, nil); CGImageDestinationFinalize(dest)
        return out as Data
    }
}
