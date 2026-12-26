import SwiftUI
import AppKit
import ChatCore

/// 群内搜索：只在手里已经取到的消息里找（接口没有搜索）
enum ChatSearch {
    /// 命中的消息序号，新的在前。不分大小写、全角半角；撤回的、系统提示、skip 说不要的（本机删掉的）不算
    static func hits(_ messages: [ChatMessage], keyword: String, from: String? = nil, skip: (Int) -> Bool = { _ in false }) -> [Int] {
        let k = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        // 只看一个人时不写字也行：TA 说的全算
        guard !k.isEmpty || from != nil else { return [] }
        return messages.reversed().compactMap { m in
            guard from == nil || m.senderID == from, !m.recalled, !m.hidden, !m.isTip, !skip(m.seq) else { return nil }
            // 文字消息找正文；图片、文件、卡片这些找它的摘要（文件名、卡片标题在里面）
            if k.isEmpty { return m.seq }
            let body = m.plainText.isEmpty ? m.summary : m.plainText
            return body.range(of: k, options: loose) != nil ? m.seq : nil
        }
    }
    static let loose: String.CompareOptions = [.caseInsensitive, .widthInsensitive, .diacriticInsensitive]
    /// 这段字里命中的都在哪（和上面找消息用同一套规矩）。一条里命中太多次的只标前面这些
    static func ranges(_ text: String, keyword: String, most: Int = 100) -> [NSRange] {
        let s = text as NSString, k = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return [] }
        var out: [NSRange] = [], from = 0
        while from < s.length, out.count < most {
            let r = s.range(of: k, options: NSString.CompareOptions(rawValue: loose.rawValue), range: NSRange(location: from, length: s.length - from))
            guard r.location != NSNotFound, r.length > 0 else { break }
            out.append(r); from = NSMaxRange(r)
        }
        return out
    }
    /// 上一条（更早，step = +1）/ 下一条（更新，step = -1）。到头了就停在那里。current 不在结果里时从最新一条开始
    static func move(_ hits: [Int], current: Int?, step: Int) -> Int? {
        guard !hits.isEmpty else { return nil }
        guard let c = current, let i = hits.firstIndex(of: c) else { return hits[0] }
        return hits[min(max(0, i + step), hits.count - 1)]
    }
}

/// 顶栏下面的搜索条：回车上一条、Shift+回车下一条、Esc 关
struct ConversationSearchBar: View {
    @Environment(AppModel.self) private var app
    let chat: String
    /// 聊天区窄（窗口小）时用短写法
    var compact = false
    /// 现在停在哪一条
    @State private var current: Int?
    @FocusState private var typing: Bool

    var body: some View {
        let key = app.ui.chatSearch ?? "", from = app.ui.chatSearchFrom
        let conv = app.store.conversations[chat]
        let hits = ChatSearch.hits(conv?.messages ?? [], keyword: key, from: from) { app.local.isHidden(chat, $0) }
        let at = current.flatMap { hits.firstIndex(of: $0) }
        let blank = key.trimmingCharacters(in: .whitespaces).isEmpty && from == nil, loading = conv?.loadingOlder == true
        // 这一次画的时候右键菜单开没开着。Esc 到这里时菜单可能刚被别处收掉（同一次按键），现查已经查不出来，所以用画的时候记下的
        let menuOpen = app.ui.menu != nil
        HStack(spacing: compact ? 4 : 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.muted)
            SearchFromChip(chat: chat, compact: compact)
            // 「只搜已加载的消息」必须写在条上：宽的时候写在右边，窄的时候写进输入框的占位字里。
            // 关掉以后输入框收尾时还会往回写一次字，那一次不能把搜索条又打开，所以关着的时候不收
            TextField(compact ? "只搜已加载的消息…" : "在这个会话里找…", text: Binding(get: { app.ui.chatSearch ?? "" }, set: { if app.ui.chatSearch != nil { app.ui.chatSearch = $0 } }))
                .textFieldStyle(.plain).font(.system(size: 14)).focused($typing).frame(minWidth: 60)
                .onSubmit { go(hits, NSApp.currentEvent?.modifierFlags.contains(.shift) == true ? -1 : 1) }
                // 输入框自己收到 Esc 只会把字清掉，这里接过来直接关掉搜索条
                .onKeyPress(.escape) { escape(menuOpen); return .handled }
            Text(Self.status(blank: blank, at: at, count: hits.count, compact: compact))
                .font(.system(size: 12).monospacedDigit()).foregroundStyle(Theme.onGlassMuted).lineLimit(1).fixedSize()
            if conv?.hasOlder == true {
                if compact {
                    IconButton(icon: "arrow.up.to.line", help: "再往前取一些：把更早的消息取下来一页，再接着找", size: 28) { Task { await app.store.loadOlder(chat) } }.disabled(loading).opacity(loading ? 0.4 : 1)
                } else {
                    Button { Task { await app.store.loadOlder(chat) } } label: {
                        HStack(spacing: 4) { if loading { ProgressView().controlSize(.mini) }; Text("再往前取一些") }.font(.system(size: 12)).foregroundStyle(Theme.accentInk).padding(.horizontal, 9).frame(height: 24).background(Theme.accentSoft, in: .capsule)
                    }.buttonStyle(.plain).disabled(loading).help("把更早的消息取下来一页，再接着找")
                }
            }
            IconButton(icon: "chevron.up", help: "上一条（回车）", size: 28) { go(hits, 1) }.disabled(hits.isEmpty || at == hits.count - 1).opacity(hits.isEmpty || at == hits.count - 1 ? 0.4 : 1)
            IconButton(icon: "chevron.down", help: "下一条（Shift + 回车）", size: 28) { go(hits, -1) }.disabled(hits.isEmpty || (at ?? 0) == 0).opacity(hits.isEmpty || (at ?? 0) == 0 ? 0.4 : 1)
            IconButton(icon: "xmark", help: "关闭（Esc）", size: 28) { close() }
        }
        .padding(.leading, 14).padding(.trailing, 6).frame(height: 40).glass(Capsule())
        .onExitCommand { escape(menuOpen) }
        .onAppear { typing = true }
        // 正文里标出命中的字：找什么、停在哪条都告诉消息列表（见 FoundSurface）
        .onChange(of: Finding(chat: chat, key: key, seq: current), initial: true) { _, f in MenuCenter.shared.find(f) }
        .onDisappear { MenuCenter.shared.find(nil) }
        // 盖着的整页收起来、露出这一条：接着在这里打字
        .onChange(of: app.ui.pages.isEmpty) { _, clear in if clear { typing = true } }
        // 停手 0.3 秒再跳到最新的一条命中：每打一个字都跳，画面会乱晃
        .task(id: key + "\n" + (from ?? "")) {
            current = nil
            guard !key.trimmingCharacters(in: .whitespaces).isEmpty || from != nil else { return }
            try? await Task.sleep(for: .milliseconds(300))
            if Task.isCancelled { return }
            let now = ChatSearch.hits(app.store.conversations[chat]?.messages ?? [], keyword: key, from: from) { app.local.isHidden(chat, $0) }
            if let first = now.first { current = first; app.jump(to: first, in: chat) }
        }
    }
    /// 条上那句状态。at：停在第几条（从 0 数，最新的是 0）
    static func status(blank: Bool, at: Int?, count: Int, compact: Bool) -> String {
        if blank { return compact ? "" : "只搜已加载的消息" }
        if count == 0 { return compact ? "没找到 · 仅已加载" : "没有找到 · 只搜已加载的消息" }
        return compact ? "\((at ?? 0) + 1)/\(count) · 仅已加载" : "第 \((at ?? 0) + 1) / 共 \(count) 条 · 只搜已加载的消息"
    }
    private func go(_ hits: [Int], _ step: Int) {
        guard let next = ChatSearch.move(hits, current: current, step: step) else { return }
        current = next; app.jump(to: next, in: chat)
    }
    private func close() { app.ui.chatSearch = nil; app.ui.focusTick += 1 }
    /// Esc 一次只收一层：右键菜单开着、或者这一次按键刚把菜单收了，搜索条不跟着关
    private func escape(_ menuOpen: Bool) {
        if menuOpen || app.ui.menu != nil || NSApp.currentEvent?.timestamp == MenuCenter.shared.handledKey { return }
        close()
    }
}

/// 群内搜索正在找什么、停在哪一条
struct Finding: Equatable {
    var chat: String, key: String, seq: Int?
    /// false：搜索条关了，标记正在淡掉
    var on = true
}

/// 命中的字垫一块黄底，停在的那条深一些。只有开着搜索、而且这段字里真有命中时才挂；不改字的大小和位置，行高不变
struct FoundSurface: ViewModifier {
    static let plain = 0.35, current = 0.7, corner: CGFloat = 3, fade = 0.2
    let text: String, hits: [NSRange], now: Bool, on: Bool
    var atAll = false
    var room: String? = nil
    @Environment(AppModel.self) private var app
    private static let ink = RowStyle.dyn(0xffcc00, 0xc08a00)

    func body(content: Content) -> some View {
        let t = PickText(text, RichText.cut(text, atAll: atAll, app))
        if #available(macOS 15, *) {
            content.backgroundPreferenceValue(Text.LayoutKey.self) { found in
                GeometryReader { g in paint(PickBlock(block: 0, text: t, frame: .zero, lines: PickBlock.lines(found.map { (g[$0.origin], $0.layout) }, t))) }
            }
        } else {
            content.background { GeometryReader { g in paint(PickBlock(block: 0, text: t, frame: .zero, lines: PickBlock.oldLines(t, room: room, size: g.size, font: Theme.textSize))) } }
        }
    }
    private func paint(_ b: PickBlock) -> some View {
        let boxes = PickLayout([b]).map { l in hits.flatMap { l.boxes($0)[0] ?? [] } } ?? []
        return Path { p in for r in boxes { p.addRoundedRect(in: r.insetBy(dx: -1, dy: 0), cornerSize: CGSize(width: Self.corner, height: Self.corner)) } }
            .fill(Self.ink).opacity(!on ? 0 : now ? Self.current : Self.plain)
            .animation(.easeOut(duration: Motion.reduced ? Motion.Time.fade : Self.fade), value: now).animation(.easeOut(duration: Motion.reduced ? Motion.Time.fade : Self.fade), value: on)
            .accessibilityHidden(true)
    }
}
