import SwiftUI
import AppKit
import ChatCore

/// 表情面板里有哪些表情。都是系统自带的表情字符，发出去就是普通文字
enum EmojiCatalog {
    struct Group: Identifiable { let id: String, name: String, icon: String, items: [String] }
    /// 还没用过表情时，「常用」里先放这几个
    static let starter = ["👍", "❤️", "😂", "🔥", "🙏", "🎉", "👀", "💪"]
    static let groups: [Group] = [
        Group(id: "face", name: "表情", icon: "face.smiling", items: split("😀 😃 😄 😁 😆 🥹 😅 😂 🤣 🥲 😊 😇 🙂 🙃 😉 😌 😍 🥰 😘 😗 😋 😛 😜 🤪 😝 🤑 🤗 🤭 🤫 🤔 🫡 🤐 🤨 😐 😑 😶 😏 😒 🙄 😬 😮‍💨 🤥 😔 😪 😴 😷 🤒 🤕 🤢 🤮 🥵 🥶 🥴 😵 🤯 🤠 🥳 😎 🤓 🧐 😕 😟 🙁 😮 😯 😲 😳 🥺 😦 😧 😨 😰 😥 😢 😭 😱 😖 😣 😞 😓 😩 😫 🥱 😤 😡 😠 🤬 😈 💀 💩 🤡 👻 👽 🤖")),
        Group(id: "hand", name: "手势和人", icon: "hand.thumbsup", items: split("👍 👎 👌 🤌 🤏 ✌️ 🤞 🫰 🤟 🤘 🤙 👈 👉 👆 👇 ☝️ ✋ 🤚 🖐️ 🖖 👋 🤝 🙏 👏 🙌 🫶 👐 🤲 ✍️ 💪 🫵 🫱 🫲 👀 🧠 🫂 🙋 🙆 🙅 🤷 🤦 🙇 💁 🧑‍💻 🧑‍🚀 🦸")),
        Group(id: "heart", name: "心和符号", icon: "heart", items: split("❤️ 🧡 💛 💚 💙 💜 🖤 🤍 🤎 💔 ❤️‍🔥 💕 💞 💓 💗 💖 💘 💝 💯 💢 💥 💫 💦 💤 ✨ ⭐ 🌟 ⚡ 🔥 🎯 ✅ ❌ ❓ ❗ ⚠️ 🚫 🔔 🔕 ➕ ➖ ♻️ 🆗 🆕 🔝")),
        Group(id: "nature", name: "动物和自然", icon: "leaf", items: split("🐶 🐱 🐭 🐹 🐰 🦊 🐻 🐼 🐨 🐯 🦁 🐮 🐷 🐸 🐵 🙈 🙉 🙊 🐔 🐧 🐦 🦆 🦅 🦉 🐺 🐴 🦄 🐝 🦋 🐢 🐍 🐙 🐬 🐳 🦈 🐂 🐻‍❄️ 🌵 🌲 🌴 🍀 🌸 🌹 🌻 🌙 ☀️ 🌈 ☁️ ❄️ 🌊")),
        Group(id: "food", name: "吃的喝的", icon: "cup.and.saucer", items: split("🍎 🍊 🍋 🍌 🍉 🍇 🍓 🍑 🍍 🥝 🍅 🥑 🌽 🥕 🍞 🧀 🍳 🍔 🍟 🍕 🌭 🌮 🍜 🍝 🍣 🍱 🍙 🍚 🥟 🍤 🍦 🍰 🎂 🍪 🍫 🍬 🍿 ☕ 🍵 🧋 🥤 🍺 🍻 🥂 🍷 🍾")),
        Group(id: "thing", name: "活动和东西", icon: "gift", items: split("🎉 🎊 🎁 🎈 🏆 🥇 🥈 🥉 🏅 🎮 🎲 🎨 🎬 🎤 🎧 🎵 ⚽ 🏀 🎾 🏓 🚀 ✈️ 🚗 🚲 ⏰ ⏳ 📱 💻 ⌨️ 📷 💡 🔑 🔒 🔨 📌 📎 ✂️ 📝 📅 📈 📉 📊 💰 💵 💎 🪙 💳 🧧 📢 📣")),
        Group(id: "flag", name: "国旗", icon: "flag", items: EmojiFlags.all),
    ]
    private static func split(_ s: String) -> [String] { s.split(separator: " ").map(String.init) }

    /// 和 LocalState.recentEmojiMax 一样多（那个只能在主线程上读，默认参数里用不了）
    static let recentMax = 35
    /// 「常用」那一排：用过的排前面，不够就拿默认的几个补上，不重复
    static func recent(_ used: [String], count: Int = recentMax) -> [String] {
        var out: [String] = []
        for e in used + starter where !e.isEmpty && !out.contains(e) { out.append(e) }
        return Array(out.prefix(count))
    }
    /// 用了一个以后「常用」怎么排：最新用的在最前，最多留 35 个
    static func remember(_ e: String, in used: [String], keep: Int = recentMax) -> [String] { Array(([e] + used.filter { $0 != e }).prefix(keep)) }
}

/// 表情面板：浮在输入框上面（在窗口里画，不另开系统窗口），点一个就插到光标那里，面板不收起，可以连着点。
/// 上面是搜索框，下面一排是分类：滚到哪一类，哪一类就亮着。右键能换肤色、从常用里拿掉
struct EmojiPicker: View {
    @Environment(AppModel.self) private var app
    let onPick: (String) -> Void
    /// 在搜索框里按 Esc：框里有字先清空，没字才收起面板
    var onClose: () -> Void = {}
    /// 点过、搜过：人在用它了，鼠标走开也不收
    var onUse: () -> Void = {}
    /// 鼠标在不在面板上（悬停打开的面板，鼠标走了要自己收）
    var onHover: (Bool) -> Void = { _ in }
    static let width: CGFloat = 350
    @State private var query = ""
    /// 现在滚到哪一类
    @State private var at = "recent"
    @State private var scroller = EmojiScroll()
    /// 「常用」那一排在面板打开时定下来：边点边重排的话，下面的表情会跟着挪位置，连着点容易点错
    @State private var recent: [String] = []
    private let columns = Array(repeating: GridItem(.fixed(40), spacing: 0), count: 8)

    var body: some View {
        VStack(spacing: 0) {
            searchBox.padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 6)
            if query.trimmingCharacters(in: .whitespaces).isEmpty { all } else { results.frame(maxHeight: .infinity) }
            Rectangle().fill(Theme.line2.opacity(0.7)).frame(height: 0.5)
            tabs
        }
        // 多高由 ComposerStage 给（见 PanelTall），这里撑满
        .frame(width: Self.width).frame(maxHeight: .infinity).clipShape(.rect(cornerRadius: 18, style: .continuous)).popPanel(18)
        // 表情按钮在输入框最右边
        .grows(from: UnitPoint(x: 1 - 21 / Self.width, y: 1.04))
        .onHover(perform: onHover).onChange(of: query) { onUse() }
        .onAppear { recent = EmojiCatalog.recent(app.local.data.recentEmoji) }
    }
    private var searchBox: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.muted)
            ChatListSearchField(text: $query, placeholder: "搜表情：开心、火箭、ok…", tabs: true, onSubmit: { if let e = EmojiWords.find(query, limit: 1).first { pick(e) } }, onEscape: { if query.isEmpty { onClose() } else { query = "" } })
            if !query.isEmpty { Button { query = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 13)).foregroundStyle(Theme.faint) }.buttonStyle(.plain).help("清空").transition(.opacity) }
        }.padding(.horizontal, 10).frame(height: 30).background(Theme.onGlassHover, in: .rect(cornerRadius: 15))
    }
    private var all: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                section("recent", "常用", recent, local: true)
                ForEach(EmojiCatalog.groups) { g in section(g.id, g.name, g.items, local: false) }
            }.padding(.horizontal, 15).padding(.bottom, 10)
            .coordinateSpace(name: "emoji").background(EmojiScrollHook(owner: scroller))
        }
        .scrollIndicators(.never)
        .onAppear { scroller.order = order; scroller.onAt = { if at != $0 { at = $0 } } }
    }
    @ViewBuilder private var results: some View {
        let found = EmojiWords.find(query)
        if found.isEmpty { EmptyNote(icon: "face.dashed", title: "没有找到", detail: "换个词试试，中文、英文都行") }
        else { ScrollView { LazyVGrid(columns: columns, alignment: .leading, spacing: 0) { ForEach(found, id: \.self) { cell($0) } }.padding(.horizontal, 15).padding(.vertical, 4) }.scrollIndicators(.never) }
    }
    private var tabs: some View {
        HStack(spacing: 2) {
            tab("recent", "clock", "常用")
            ForEach(EmojiCatalog.groups) { g in tab(g.id, g.icon, g.name) }
        }
        .background { EmojiTabMark(at: query.isEmpty ? order.firstIndex(of: at) : nil, count: order.count) }
        .padding(.horizontal, 10).frame(height: 42)
    }
    private var order: [String] { ["recent"] + EmojiCatalog.groups.map(\.id) }

    private func section(_ id: String, _ name: String, _ items: [String], local: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) { Text(name).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.muted); if local { Tag.local.onGlass } }.frame(height: 22).padding(.leading, 5)
            LazyVGrid(columns: columns, alignment: .leading, spacing: 0) { ForEach(items, id: \.self) { cell($0, recent: local) } }
        }
        // 在整份内容里从哪开始：排好以后就不变，滚的时候不会再报
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("emoji")).minY } action: { scroller.tops[id] = $0 }
    }
    private func tab(_ id: String, _ icon: String, _ name: String) -> some View {
        IconButton(icon: icon, help: name, size: 30, active: query.isEmpty && at == id) { if query.isEmpty { scroller.go(id) } else { query = ""; at = id; scroller.first = id } }.frame(maxWidth: .infinity)
    }
    private func cell(_ e: String, recent: Bool = false) -> some View {
        EmojiCell(emoji: recent ? e : EmojiTone.dressed(e, app.settings)) { pick(recent ? e : EmojiTone.dressed(e, app.settings)) }
            .contextMenu {
                if EmojiTone.can(e) {
                    ForEach(0..<6, id: \.self) { t in Button("\(EmojiTone.apply(t, to: e))  \(EmojiTone.names[t])肤色") { EmojiTone.save(t, for: e, app.settings); pick(EmojiTone.apply(t, to: e)) } }
                }
                if recent {
                    if EmojiTone.can(e) { Divider() }
                    Button("从常用移除") { forget(e) }.disabled(!app.local.data.recentEmoji.contains(e))
                }
            }
    }
    private func pick(_ e: String) { onUse(); onPick(e); Self.used(e, app) }
    /// 点了一个：记进「常用」。面板和打冒号联想共用
    static func used(_ e: String, _ app: AppModel) { app.local.data.recentEmoji = EmojiCatalog.remember(e, in: app.local.data.recentEmoji) }
    private func forget(_ e: String) {
        app.local.data.recentEmoji.removeAll { $0 == e }
        withAnimation(Motion.row) { recent = EmojiCatalog.recent(app.local.data.recentEmoji).filter { recent.contains($0) && $0 != e } }
    }
}

/// 表情面板里的滚动：点分类滚过去、滚到哪亮哪。直接用系统的滚动区，不用 SwiftUI 的 scrollTo：
/// 那个滚的时候要一帧帧回来重算界面，窗口不在屏幕上时也不动，测不了
@MainActor final class EmojiScroll {
    fileprivate(set) weak var hook: NSView?
    var order: [String] = [], tops: [String: CGFloat] = [:]
    var onAt: (String) -> Void = { _ in }
    /// 滚动区刚搭出来时先到哪一类（从搜索结果点分类回来）
    var first: String?
    /// 点了分类以后直接亮那一类，滚过去的路上经过的不跟着亮
    private var going = 0
    /// 还没有人滚过、点过分类：就该停在最上面
    private var resting = false
    var clip: NSClipView? { hook?.enclosingScrollView?.contentView }
    /// 现在滚到哪一类：标题已经到顶边附近的最后一类。滚到底了就是最后一类
    static func current(_ y: CGFloat, _ order: [String], _ tops: [String: CGFloat]) -> String? { order.last { tops[$0].map { $0 <= y + 40 } ?? false } ?? order.first }
    func go(_ id: String) {
        guard let clip, let top = tops[id] else { return }
        resting = false; onAt(id)
        let to = clip.constrainBoundsRect(NSRect(origin: NSPoint(x: 0, y: top), size: clip.bounds.size)).origin
        if Motion.reduced { settle(to); return }
        going += 1
        NSAnimationContext.runAnimationGroup { c in
            c.duration = Motion.Time.row; c.timingFunction = CAMediaTimingFunction(name: .easeOut)
            clip.animator().setBoundsOrigin(to)
        }
        // 不用动画自己的「做完了」：窗口被挡住、锁着屏时系统不走动画，也不一定来报
        DispatchQueue.main.asyncAfter(deadline: .now() + Motion.Time.row + 0.05) { [weak self] in MainActor.assumeIsolated {
            guard let self else { return }
            self.going -= 1
            if self.going == 0, let clip = self.clip, abs(clip.bounds.minY - to.y) > 0.5 { self.settle(to) } else { self.reflect() }
        } }
    }
    private func settle(_ p: NSPoint) { going += 1; clip?.scroll(to: p); reflect(); going -= 1 }
    private func reflect() { if let clip { clip.enclosingScrollView?.reflectScrolledClipView(clip) } }
    @objc fileprivate func moved() {
        // 面板是放大着出来的，这期间系统每一帧都给滚动区对齐一次像素，一次次加起来会自己滚掉几个点，第一行标题的上沿就看不见了：拉回去
        if resting, going == 0, let y = clip?.bounds.minY, y != 0 {
            if abs(y) < 12, NSApp?.currentEvent?.type != .scrollWheel { settle(.zero); return }
            resting = false
        }
        if going == 0, let clip, let id = Self.current(clip.bounds.minY, order, tops) { onAt(id) }
    }
    fileprivate func attach(_ v: NSView) {
        hook = v
        guard let clip else { return }
        clip.postsBoundsChangedNotifications = true
        NotificationCenter.default.removeObserver(self); NotificationCenter.default.addObserver(self, selector: #selector(moved), name: NSView.boundsDidChangeNotification, object: clip)
        if let id = first { first = nil; DispatchQueue.main.async { [weak self] in if let self, let y = self.tops[id] { self.settle(NSPoint(x: 0, y: y)) } } }
        else { resting = true }
    }
}
struct EmojiScrollHook: NSViewRepresentable {
    let owner: EmojiScroll
    func makeNSView(context: Context) -> Hook { let h = Hook(); h.owner = owner; return h }
    func updateNSView(_ v: Hook, context: Context) {}
    final class Hook: NSView {
        weak var owner: EmojiScroll?
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { owner?.attach(self) } }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
    }
}

/// 分类下面那块选中的底，换分类时滑过去
private struct EmojiTabMark: View {
    let at: Int?, count: Int
    var body: some View {
        GeometryReader { g in
            let w = (g.size.width - CGFloat(count - 1) * 2) / CGFloat(max(1, count))
            Circle().fill(Theme.onGlassChosen).frame(width: 30, height: 30).position(x: CGFloat(at ?? 0) * (w + 2) + w / 2, y: g.size.height / 2).opacity(at == nil ? 0 : 1)
        }.animation(Motion.reduced ? nil : Motion.row, value: at)
    }
}

private struct EmojiCell: View {
    let emoji: String
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) { Text(emoji).font(.system(size: 26)).frame(width: 40, height: 40).background(hover ? Theme.onGlassHover : .clear, in: .rect(cornerRadius: 9)).contentShape(.rect) }
            .buttonStyle(.press(0.85)).onHover { hover = $0 }.accessibilityLabel(emoji)
    }
}
