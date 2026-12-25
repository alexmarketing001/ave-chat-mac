import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ChatCore

/// 输入框里要先问一下外面的几个键（@ 选人面板开着时归它用）
enum ComposerKey { case up, down, confirm, tab, escape }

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
    @discardableResult func replace(_ r: NSRange, with s: String) -> Bool {
        guard let v = view, !v.hasMarkedText(), NSMaxRange(r) <= (v.string as NSString).length else { return false }
        v.insertText(s, replacementRange: r); focus(); return true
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
    static let minHeight: CGFloat = 24

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> ComposerScrollView {
        let scroll = ComposerScrollView(); let tv = ComposerTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        tv.delegate = context.coordinator
        tv.isRichText = false; tv.allowsUndo = true; tv.drawsBackground = false
        tv.font = .systemFont(ofSize: 14); tv.textColor = NSColor(Theme.text); tv.insertionPointColor = NSColor(Theme.accent)
        tv.isAutomaticQuoteSubstitutionEnabled = false; tv.isAutomaticDashSubstitutionEnabled = false
        tv.textContainerInset = NSSize(width: 0, height: 3); tv.textContainer?.lineFragmentPadding = 0
        tv.isVerticallyResizable = true; tv.autoresizingMask = [.width]; tv.textContainer?.widthTracksTextView = true
        // 不写的话文字框最高只到刚建出来时那么高：字比框多时框里滚不动，后面的行看不到
        tv.minSize = .zero; tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.setAccessibilityLabel("回复内容")
        tv.onImages = { [weak c = context.coordinator] in c?.parent.onImages($0) }
        tv.onMarked = { [weak c = context.coordinator, weak tv] in if let tv { c?.changed(tv) } }
        proxy?.view = tv
        scroll.documentView = tv; scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true; scroll.borderType = .noBorder
        // 滚动条盖在字上、不占地方（和消息列表一样）：接着鼠标时系统默认单独留 15 点，写到好几行时字会突然变窄。插拔鼠标时系统会改回去，听着通知再设一次
        scroll.scrollerStyle = .overlay; context.coordinator.scroll = scroll
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.overlayScroller), name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
        return scroll
    }
    func updateNSView(_ scroll: ComposerScrollView, context: Context) {
        guard let tv = scroll.documentView as? ComposerTextView else { return }
        context.coordinator.parent = self
        proxy?.view = tv
        // 拼字期间不从外面改字，否则会打断输入法
        if tv.string != text, !tv.hasMarkedText() { tv.string = text; tv.setSelectedRange(NSRange(location: (text as NSString).length, length: 0)); scroll.showCaret() }
        if context.coordinator.focusTick != focusTick { context.coordinator.focusTick = focusTick; tv.takeFocus() }
    }
    /// 排版问「给你这么大的地方，你要多高」：当场量字回答。换群、粘贴、窗口变宽变矮都在同一次排版里到位，不会先画一个错的高度再改
    func sizeThatFits(_ p: ProposedViewSize, nsView scroll: ComposerScrollView, context: Context) -> CGSize? {
        guard let tv = scroll.documentView as? ComposerTextView else { return nil }
        // 横排分宽度时会先拿 0 和无穷大来试探：不真的按那个宽度折行（几千字折两遍白费），字高用上次的
        guard let w = p.width, w.isFinite, w > 1 else { return CGSize(width: p.width ?? 200, height: ComposerGrow.field(content: context.coordinator.content, given: p.height)) }
        return CGSize(width: w, height: ComposerGrow.field(content: context.coordinator.measure(tv, width: w), given: p.height))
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
    var mentions = MentionBook()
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
    private final class Box { var items: [String: ComposerDraft] = [:] }
    /// 每个数据层各一份：演示 / 正式切换后数据层是新的，以前的草稿不能带过去；数据层没了，它的草稿也跟着没
    private static let boxes = NSMapTable<ChatStore, Box>.weakToStrongObjects()
    static func draft(_ chat: String, store: ChatStore) -> ComposerDraft {
        let b = boxes.object(forKey: store) ?? { let b = Box(); boxes.setObject(b, forKey: store); return b }()
        if let d = b.items[chat] { return d }
        let d = ComposerDraft(); b.items[chat] = d; return d
    }
}

/// 聊天区最下面的输入区：左边附件、中间输入框（上面可以带引用条，里面右侧是表情）、右边发送 / 语音
struct ComposerBar: View {
    @Environment(AppModel.self) private var app
    let group: ChatGroup
    let draft: ComposerDraft
    @State private var grown = 0
    @State private var proxy = ComposerProxy()
    @State private var caret = 0
    @State private var composing = false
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

    /// 截图检查时用 setting:probe.readonly=1 摆出只读的样子（演示数据本身永远能写）
    // 真实账号出截图时把正常的输入区摆出来（不显示只读条）；数据层仍然锁着，按了发送也发不出去
    private var canWrite: Bool { (store.canWrite && !(app.probing && app.settings.flag("probe.readonly"))) || app.realShots }

    var body: some View {
        Group { if canWrite { writable } else { readOnly } }
            .padding(.horizontal, 12).padding(.top, ComposerGrow.top).padding(.bottom, ComposerGrow.bottom)
            .onDisappear { draft.panel = nil }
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
            Button { app.ui.tab = .settings; app.ui.settingsPage = "privacy" } label: { Text("去设置里打开").font(.system(size: 13, weight: .regular)).foregroundStyle(.white).lineLimit(1).fixedSize().padding(.horizontal, 13).frame(height: 28).background(Theme.accent, in: .capsule).contentShape(.capsule) }.buttonStyle(.plain)
        }.padding(.leading, 16).padding(.trailing, 6).frame(height: Self.side).glass(Capsule())
    }

    // ---- 能写 ----
    private var writable: some View {
        let left = ChatStore.maxText - text.unicodeScalars.count
        let blank = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let ready = (!blank || !draft.images.isEmpty) && left >= 0
        // 整块最高到聊天区的一半，面板浮在上面、不占地方（都在 ComposerStage 里算）
        return ComposerStage {
          VStack(alignment: .leading, spacing: 8) {
            if !draft.images.isEmpty { PendingStrip(draft: draft, limit: store.imageMax) }
            HStack(alignment: .bottom, spacing: 8) {
                round("paperclip", "附件：图片、文件、常用话术…", on: draft.panel == .attach) { toggle(.attach) }
                inputBox(left)
                sendButton(ready: ready, blank: blank && draft.images.isEmpty)
            }
          }
          // 点话术是收起面板、插字在同一下里：面板淡出的那段动画别带到框上，不然列表一下就让开了，框还在慢慢长，字也跟着滚
          .transaction(value: text) { $0.animation = nil }
          panels
        }
        .task(id: query?.keyword) { await lookUp(query?.keyword) }
        .onChange(of: query?.keyword) { pick = 0 }
        .onChange(of: MentionQuery.find(in: text, caret: caret)?.range.location) { _, at in if at != dismissedAt { dismissedAt = nil } }
        .onChange(of: app.settings.extra["probe.images"]) { _, n in probeImages(n) }
    }

    private func inputBox(_ left: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let q = store.quotes[gid] { quoteBar(q) }
            HStack(alignment: .bottom, spacing: 2) {
                ZStack(alignment: .topLeading) {
                    if text.isEmpty, !composing { Text("发消息…").font(.system(size: 14)).foregroundStyle(Theme.faint).lineLimit(1).padding(.top, 3).allowsHitTesting(false) }
                    ComposerField(text: Binding(get: { store.drafts[gid] ?? "" }, set: { store.drafts[gid] = $0 }), grown: $grown, focusTick: app.ui.focusTick,
                                  onSend: send, onEscape: { store.quotes[gid] = nil }, sendWithEnter: app.settings.sendWithEnter, proxy: proxy,
                                  onCaret: { if caret != $0 { caret = $0 } }, onKey: key, onImages: { draft.add($0, app: app) }, onComposing: { composing = $0 })
                }.padding(.vertical, (Self.side - ComposerField.minHeight) / 2)
                if left < 100 { Text(left < 0 ? "超了 \(-left) 个字" : "还能写 \(left) 个字").font(.system(size: 11.5).monospacedDigit()).foregroundStyle(left < 0 ? Theme.crit : Theme.muted).fixedSize().padding(.bottom, 13).padding(.horizontal, 4) }
                if text.isEmpty { IconButton(icon: "text.bubble", help: "常用话术（仅本机）", size: 30, active: draft.panel == .quick) { toggle(.quick) }.padding(.bottom, 5) }
                IconButton(icon: "face.smiling", help: "表情", size: 30, active: draft.panel == .emoji) { toggle(.emoji) }.padding(.bottom, 5)
            }.padding(.leading, 16).padding(.trailing, 6)
        }
        .frame(minHeight: Self.side)
        // 一行字时正好是胶囊；带引用条或写了好几行时是同样圆角的圆角框
        .inputGlass(RoundedRectangle(cornerRadius: Self.side / 2, style: .continuous))
    }

    private func quoteBar(_ q: Quote) -> some View {
        HStack(spacing: 9) {
            Image(systemName: "arrowshape.turn.up.left.fill").font(.system(size: 13)).foregroundStyle(Theme.accent)
            RoundedRectangle(cornerRadius: 1).fill(Theme.accent).frame(width: 2, height: 30)
            Button { app.jump(to: q.seq, in: gid) } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text("回复 \(q.name)").font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.accentInk).lineLimit(1)
                    Text(q.recalled ? "[消息已撤回]" : q.summary.replacingOccurrences(of: "\n", with: " ")).font(.system(size: 12.5)).foregroundStyle(Theme.text2).lineLimit(1)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
            }.buttonStyle(.plain).help("跳到这条消息")
            IconButton(icon: "xmark", help: "不引用了（Esc）", size: 26) { store.quotes[gid] = nil }
        }.padding(.leading, 14).padding(.trailing, 8).padding(.top, 8).padding(.bottom, 1)
    }

    private func round(_ icon: String, _ help: String, on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: icon).font(.system(size: 17, weight: .medium)).foregroundStyle(on ? Theme.accent : Theme.text2).frame(width: Self.side, height: Self.side).contentShape(.circle) }
            .buttonStyle(.plain).glass(Circle()).help(help).accessibilityLabel(help)
    }
    @ViewBuilder private func sendButton(ready: Bool, blank: Bool) -> some View {
        if blank {
            round("mic.fill", "语音输入（演示）", on: false) { app.demoOnly("语音输入") }
        } else {
            let tip = app.settings.sendWithEnter ? "发送（回车；Shift + 回车换行）" : "发送（⌘ 回车；回车换行）"
            Button(action: send) {
                Image(systemName: "arrow.up").font(.system(size: 16, weight: .bold)).foregroundStyle(ready ? .white : Theme.faint).frame(width: Self.side, height: Self.side)
                    .background(ready ? Theme.accentSolid : Theme.chip, in: .circle).contentShape(.circle).shadow(color: Theme.accent.opacity(ready ? 0.28 : 0), radius: 7, y: 3)
            }.buttonStyle(.plain).disabled(!ready).help(tip).accessibilityLabel("发送")
        }
    }

    // ---- 浮在输入区上面的面板 ----
    @ViewBuilder private var panels: some View {
        let q = query
        if q != nil || confirmingAll {
            MentionPicker(options: q == nil ? [] : options, selected: min(pick, max(0, options.count - 1)), loading: mentionLoading, memberCount: group.memberCount, confirmingAll: confirmingAll, onPick: choose, onConfirmAll: confirmAll)
                .padding(.leading, Self.side + 8).frame(maxWidth: .infinity, alignment: .leading)
        } else if let p = draft.panel {
            switch p {
            case .attach: AttachMenu(onImages: pickImages, onQuick: { draft.panel = .quick }, onDemo: { draft.panel = nil; app.demoOnly($0) }).frame(maxWidth: .infinity, alignment: .leading)
            case .emoji: EmojiPicker { insert($0) }.padding(.trailing, Self.side + 8).frame(maxWidth: .infinity, alignment: .trailing)
            case .quick: QuickReplyPanel(current: text) { fill($0) }.padding(.trailing, Self.side + 8).frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }
    private func toggle(_ p: ComposerPanel) { draft.panel = draft.panel == p ? nil : p }
    /// 插到光标处；输入框一时用不了就接在草稿后面
    private func insert(_ s: String) { if !proxy.insert(s) { store.drafts[gid] = text + s; app.ui.focusTick += 1 } }
    private func fill(_ s: String) { draft.panel = nil; insert(s) }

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
            }
        }
        if k == .escape, draft.panel != nil { draft.panel = nil; return true }
        return false
    }

    // ---- 图片 ----
    private func pickImages() {
        draft.panel = nil
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]; p.allowsMultipleSelection = true; p.canChooseDirectories = false
        p.message = "选要发的图片（一次最多 \(PendingImage.maxCount) 张）"; p.prompt = "选好了"
        let done: (NSApplication.ModalResponse) -> Void = { [draft, app] r in
            guard r == .OK else { return }
            let urls = Array(p.urls.prefix(PendingImage.maxCount * 2))
            draft.add(urls.compactMap(PendingImage.make(file:)), tried: p.urls.count, app: app)
        }
        if let w = NSApp.keyWindow ?? NSApp.mainWindow { p.beginSheetModal(for: w, completionHandler: done) } else { done(p.runModal()) }
    }
    /// 截图检查用（setting:probe.images=3）：放几张现画的图进待发区。不碰剪贴板，也不开文件面板
    private func probeImages(_ n: String?) {
        guard app.probing, let n = n.flatMap(Int.init), n > 0 else { return }
        draft.add((1...n).compactMap { i in PendingImage.make(ProbeArt.png(seed: i), name: "示例图 \(i)") }, app: app)
    }

    // ---- 发送 ----
    private func send() {
        guard store.canWrite, store.selected == gid else { return }
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines), images = draft.images
        guard !body.isEmpty || !images.isEmpty else { return }
        let over = body.unicodeScalars.count - ChatStore.maxText
        guard over <= 0 else { app.toast("一条最多 \(ChatStore.maxText) 个字，现在超了 \(over) 个"); return }
        // 只算还留在正文里的 @
        let at = draft.mentions.resolve(body)
        draft.mentions = MentionBook(); draft.panel = nil; dismissedAt = nil
        if images.isEmpty { Task { await store.send(at: at.ids, atAll: at.atAll) }; return }
        // 有图：正文和引用先收下来（不等压图，免得这期间换了群发错地方），图片一张张压好发出去，正文跟在最后
        let quote = store.quotes[gid]
        store.drafts[gid] = ""; store.quotes[gid] = nil; draft.images = []
        let limit = store.imageMax, chat = gid, data = store, model = app
        Task {
            var failed = 0
            for img in images {
                let raw = img.data
                guard let small = await Task.detached(priority: .userInitiated, operation: { ImageSqueeze.fit(raw, limit: limit) }).value else { failed += 1; continue }
                // sendImage 发完以后还要等几秒补取消息，所以不整个等它；只等到这一张有了结果再发下一张，群里的先后才跟选的顺序一样
                Task { await data.sendImage(small, to: chat) }
                await Self.settled(small, in: chat, data)
            }
            if failed > 0 { model.toast("有 \(failed) 张图片压不到 \(limit / 1024) KB 以内，没有发出去") }
            if !body.isEmpty { await data.post(body, to: chat, quote: quote, at: at.ids, atAll: at.atAll) }
        }
    }
    /// 等刚发的这张图有结果：发出去了、失败了、不确定，或者已经对上群里的消息被收起。最多等 15 秒
    private static func settled(_ image: Data, in chat: String, _ store: ChatStore) async {
        for _ in 0..<150 {
            try? await Task.sleep(for: .milliseconds(100))
            guard let o = store.conversations[chat]?.outgoing.last(where: { $0.image == image }), o.state == .sending else { return }
        }
    }
}

extension View {
    /// 和公共的 .glass() 一个样子，只是描边不接点击。
    /// 输入框不能直接用 .glass()：它的描边盖在内容上面，圆角等于半高时描边的形状在正中间多出一条看不见的横线，
    /// 正好点在那一行的点击全被吃掉（实测：表情按钮点正中间没反应，上下偏一点就好）
    func inputGlass<S: InsettableShape>(_ shape: S) -> some View {
        background(.regularMaterial, in: shape).overlay(shape.strokeBorder(Theme.line2.opacity(0.7), lineWidth: 0.5).allowsHitTesting(false)).shadow(color: .black.opacity(0.10), radius: 10, y: 3)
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
