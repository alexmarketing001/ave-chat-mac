import SwiftUI
import AppKit
import ChatCore

/// 输入区里的几块小东西：装输入框的外壳、引用条、框里的发送键、框外的语音键、会缩进缩出的小按钮。
/// 每敲一个字整个输入区都要重算，这几块大多数时候没变：都做成能比较的，值没变就整块跳过。
/// 动作不参加比较：里面用到的都是引用（app、draft、store），会话在同一个输入区里也不换，跳过更新拿不到旧东西

/// 框变高变矮、变宽变窄时怎么动。排版一次到位（往外报的高度也只有最终值），画面上的外框再慢慢跟过去：
/// 用的是 SwiftUI 自己的「位置和大小补间」，连着换行时从画面上此刻的样子接着走。开了「减弱动态效果」就直接到位
@MainActor enum ComposerMotion {
    static let wideTime = 0.22
    /// 多一行少一行、引用条和待发图出现消失
    static var height: Animation? { Motion.reduced ? nil : Motion.row }
    /// 发送键并进来、框变宽；发出去再变回来
    static var width: Animation? { Motion.reduced ? nil : .easeOut(duration: wideTime) }
    /// 框外那块玻璃并进来、再分出去
    static var merge: Animation? { Motion.reduced ? .easeOut(duration: Motion.Time.fade) : .timingCurve(0.35, 1.35, 0.5, 1, duration: 0.5) }
    /// 引用条、待发图自己的淡入淡出：不靠外面的动画，「减弱动态效果」时框直接到位，它们也还是淡的
    static var fade: AnyTransition { .opacity.animation(Motion.row) }
}

/// 装输入框的外壳。外框变高变宽时系统会一帧一帧改它的大小，里面的滚动区不跟着：一开始就是最终的大小，顶边对齐。
/// 这样字只排一次，几行字跟着上沿一起平滑地往上走；滚动区要是也一帧一帧变，每一帧都要去找光标，字会跳
final class ComposerBox: NSView {
    let scroll = ComposerScrollView()
    /// 排版算出来的最终大小（见 ComposerField.sizeThatFits）
    var final: NSSize? { didSet { if final != oldValue { place() } } }
    override var isFlipped: Bool { true }
    init() { super.init(frame: .zero); addSubview(scroll) }
    required init?(coder: NSCoder) { fatalError() }
    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); if final == nil { place() } }
    private func place() {
        let r = NSRect(origin: .zero, size: final ?? bounds.size)
        if scroll.frame != r { scroll.frame = r }
    }
    /// 滚动区可能比外壳大（外壳还没长到）：多出来的那一截先点不到，不用管；外壳比滚动区大时，点空白处也算点输入框
    override func hitTest(_ p: NSPoint) -> NSView? { super.hitTest(p).map { $0 === self ? scroll.documentView ?? self : $0 } }
}

/// 输入框上面的引用条。换一条引用时只有两行字交叉淡化
struct QuoteBar: View, Equatable {
    let quote: Quote, chat: String
    let onCancel: () -> Void
    @Environment(AppModel.self) private var app
    nonisolated static func == (a: Self, b: Self) -> Bool { a.quote == b.quote && a.chat == b.chat }

    /// 引用的是图片或视频时，右边那张小图的地址。手里没有这条、已经撤回的回 nil
    static func picture(_ q: Quote, in messages: [ChatMessage]) -> String? {
        guard !q.recalled, let m = messages.last(where: { $0.seq == q.seq }), !m.recalled else { return nil }
        for p in m.pieces {
            switch p {
            case let .image(thumb, full, _, _, _): return thumb.isEmpty ? full : thumb
            case let .video(cover, _, _, _, _, _): if !cover.isEmpty { return cover }
            default: continue
            }
        }
        return nil
    }
    var body: some View {
        let picture = Self.picture(quote, in: app.store.conversations[chat]?.messages ?? []).flatMap { app.store.mediaPath($0) }
        HStack(spacing: 9) {
            Image(systemName: "arrowshape.turn.up.left.fill").font(.system(size: 13)).foregroundStyle(Theme.accent)
            RoundedRectangle(cornerRadius: 1).fill(Theme.accent).frame(width: 2, height: 30)
            if let picture {
                RemoteImage(path: picture) { Theme.chip }.frame(width: 30, height: 30).clipShape(.rect(cornerRadius: 4)).transition(.opacity).accessibilityHidden(true)
            }
            Button { app.jump(to: quote.seq, in: chat) } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text("回复 \(quote.name)").font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.accentInk).lineLimit(1)
                    Text(quote.recalled ? "[消息已撤回]" : quote.summary.replacingOccurrences(of: "\n", with: " ")).font(.system(size: 12.5)).foregroundStyle(Theme.text2).lineLimit(1)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect).id(quote.seq).transition(.opacity)
            }.buttonStyle(.plain).help("跳到这条消息")
            IconButton(icon: "xmark", help: "不引用了（Esc）", size: 26, action: onCancel)
        }.padding(.leading, 14).padding(.trailing, 8).padding(.top, 8).padding(.bottom, 1)
            .animation(Motion.row, value: quote.seq)
    }
}

struct AttachKey: View, Equatable {
    let on: Bool, act: () -> Void
    nonisolated static func == (a: Self, b: Self) -> Bool { a.on == b.on }
    var body: some View {
        let help = "附件：图片、文件、常用话术…"
        Button(action: act) { Image(systemName: "paperclip").font(.system(size: 17, weight: .medium)).foregroundStyle(on ? Theme.accentInk : Theme.text2).frame(width: ComposerBar.side, height: ComposerBar.side).contentShape(.circle) }
            .buttonStyle(.plain).glass(Circle(), press: true).help(help).accessibilityLabel(help)
    }
}

/// 什么都没写时框外右边的语音键。写了字它并进框里（框变宽，正好盖到它原来的位置），发送键在框里长出来
struct MicKey: View, Equatable {
    /// 正在听
    var on = false
    let act: () -> Void
    nonisolated static func == (a: Self, b: Self) -> Bool { a.on == b.on }
    var body: some View {
        let tip = on ? "不听了" : "语音输入：说的话写进输入框，只在这台电脑上识别"
        Button(action: act) { Image(systemName: "mic.fill").font(.system(size: 17, weight: .medium)).foregroundStyle(on ? PushButton.red : Theme.text2).frame(width: ComposerBar.side, height: ComposerBar.side).contentShape(.circle) }
            .buttonStyle(.plain).glass(Circle(), press: true).help(tip).accessibilityLabel(tip)
    }
}

/// 框里右端的发送键：主色的胶囊，离框边 4 点。一直在那里，没字时是透明的、点不到：出现和消失的几样（放大、滑入、变清楚、淡入）各有各的时长，做成过渡写不下
struct SendKey: View, Equatable {
    /// on：有东西可发；ready：能发（字数没超）
    let on: Bool, ready: Bool, tip: String, act: () -> Void
    nonisolated static func == (a: Self, b: Self) -> Bool { a.on == b.on && a.ready == b.ready && a.tip == b.tip && a.over == b.over }
    /// 字数超了：看着是灰的，但还能点，点了说一句为什么发不了
    var over = false
    static let size = CGSize(width: 40, height: 32), inset: CGFloat = 4
    /// 有字时框比没字时宽多少：框外那个键加上它和框之间的缝
    static let gain = ComposerBar.side + ComposerBar.gap
    var body: some View {
        let still = Motion.reduced
        Button(action: act) {
            Image(systemName: "arrow.up").font(.system(size: 15, weight: .bold)).foregroundStyle(ready ? .white : Theme.faint)
                .frame(width: Self.size.width, height: Self.size.height).background(ready ? Theme.accentSolid : Theme.onGlassChosen, in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(.press(0.92)).disabled(!ready && !over)
        .animation(Motion.row, value: ready)
        .animation(on ? Motion.press : .easeOut(duration: 0.2)) { $0.scaleEffect(on ? 1 : Motion.scale(0.1)) }
        .animation(.easeOut(duration: 0.15)) { $0.blur(radius: on || still ? 0 : 6) }
        .animation(Motion.press) { $0.offset(x: on ? 0 : Motion.shift(-8)) }
        .animation(.easeOut(duration: on ? 0.08 : 0.2)) { $0.opacity(on ? 1 : 0) }
        .allowsHitTesting(on).help(on ? tip : "").accessibilityLabel("发送").accessibilityHidden(!on)
    }
}

/// 鼠标停在表情按钮上一会儿，面板自己打开；这样打开的，鼠标离开按钮和面板一会儿就自己收。点过按钮、挑过表情以后就和点开的一样
@MainActor final class EmojiHover {
    static let openAfter = 0.3, closeAfter = 0.35
    /// 现在开着的是悬停打开的
    private(set) var loose = false
    private var onKey = false, onPanel = false
    private var wait: Task<Void, Never>?
    private func after(_ s: Double, _ act: @escaping @MainActor () -> Void) { wait?.cancel(); wait = Task { try? await Task.sleep(for: .seconds(s)); if !Task.isCancelled { act() } } }
    func key(_ on: Bool, _ draft: ComposerDraft) {
        onKey = on
        if !on { leave(draft) } else if draft.panel == nil { after(Self.openAfter) { [weak self, weak draft] in if let self, let draft, self.onKey, draft.panel == nil { self.loose = true; draft.panel = .emoji } } } else { wait?.cancel() }
    }
    func panel(_ on: Bool, _ draft: ComposerDraft) { onPanel = on; if on { wait?.cancel() } else { leave(draft) } }
    private func leave(_ draft: ComposerDraft) {
        wait?.cancel()
        guard loose, !onKey, !onPanel else { return }
        after(Self.closeAfter) { [weak self, weak draft] in if let self, let draft, self.loose, !self.onKey, !self.onPanel, draft.panel == .emoji { draft.panel = nil } }
    }
    /// 点按钮、挑表情：不再跟着鼠标收。回 true = 原来是悬停打开的（这一下点按钮只是「留住」，不是关掉）
    @discardableResult func pin() -> Bool { wait?.cancel(); defer { loose = false }; return loose }
    /// 面板收了
    func closed() { wait?.cancel(); loose = false; onPanel = false }
}

/// 框里会让位的小按钮：不要它时缩小、变透明、宽度收成 0，点不到
struct TuckKey: View, Equatable {
    let icon: String, help: String, shown: Bool, active: Bool, act: () -> Void
    nonisolated static func == (a: Self, b: Self) -> Bool { a.icon == b.icon && a.shown == b.shown && a.active == b.active }
    static let size: CGFloat = 30
    var body: some View {
        IconButton(icon: icon, help: help, size: Self.size, active: active, action: act)
            .animation(Motion.small) { $0.scaleEffect(shown ? 1 : Motion.scale(0.2)) }
            .animation(.easeOut(duration: 0.2)) { $0.opacity(shown ? 1 : 0) }
            .frame(width: shown ? Self.size + 2 : 0, alignment: .trailing)
            .allowsHitTesting(shown).accessibilityHidden(!shown)
    }
}
