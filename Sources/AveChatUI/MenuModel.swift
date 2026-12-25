import SwiftUI
import ChatCore

// 右键菜单里不带界面的部分：有哪些项、摆在哪、复制和转发出去的文字长什么样。
// 都是纯函数，测试在 Tests/AveChatUITests/MenuTests.swift

enum MenuAction: String, Equatable, CaseIterable, Sendable {
    case reply, copyPicked, copyText, copyImage, copyLink, pin, forward, select, save, reactions, profile, recall, hideLocal, report
}

/// 三类功能里的哪一类：真功能不标，另外两类在行尾挂小标签
enum MenuMark: Equatable, Sendable { case real, local, demo }

struct MenuItem: Identifiable, Equatable {
    var action: MenuAction
    var title: String
    var icon: String
    /// 分隔线按组画：组号变了就画一条
    var group: Int
    /// 快捷键的字母（小写）；"delete" = 退格。都要同时按住 ⌘
    var key: String? = nil
    var mark: MenuMark = .real
    var danger = false
    /// 行尾的灰色短注（没有快捷键、没有标签时才画）
    var note = ""
    /// 现在不能用的原因；nil = 能用
    var blocked: String? = nil
    var id: String { action.rawValue }
    var shortcut: String { key.map { $0 == "delete" ? "⌘⌫" : "⌘" + $0.uppercased() } ?? "" }
    /// 撤回会真的改掉群里的消息、本机删除会让消息从眼前消失：都要再点一次才做
    var needsConfirm: Bool { action == .recall || action == .hideLocal }
    var confirmTitle: String { action == .recall ? "再点一次，确认撤回" : "再点一次，确认删除" }
}

/// 生成菜单要看的「现在的状态」
struct MenuContext: Equatable {
    /// 能不能发消息、撤回（连正式站默认不能）
    var canWrite = true
    var pinned = false, saved = false
    /// 已经在多选里了
    var selected = false
    /// 这条消息上一共有多少个表情回应（我的 + 演示数据里别人的）
    var reactions = 0
    var mineReacted = false
    /// 这条消息里正选着一段字
    var picked = false
    var now: Int
}

enum MenuBuilder {
    /// 接口只让撤回 7 天内的
    static let recallWindow = 7 * 86400

    /// 正文里的真网址。合约地址不算：它在气泡里也能点，但那是「点一下复制」用的内部写法（avechat-copy:…），不是链接
    static func links(_ m: ChatMessage) -> [String] { RichText.cached(m.plainText).compactMap { if case let .link(_, u) = $0 { return u.absoluteString }; return nil } }
    static func image(_ m: ChatMessage) -> (thumb: String, full: String)? {
        for p in m.pieces { if case let .image(thumb, full, _, _) = p { return (thumb, full) } }
        return nil
    }

    /// 给定消息、是不是自己发的、现在的状态 → 菜单项。顺序就是画出来的顺序
    static func items(_ m: ChatMessage, mine: Bool, _ c: MenuContext) -> [MenuItem] {
        // 撤回了的、中间的小灰字提示：没有可以做的事
        guard !m.recalled, !m.isTip, !m.hidden else { return [] }
        var out: [MenuItem] = []
        out.append(MenuItem(action: .reply, title: "回复", icon: "arrowshape.turn.up.left", group: 0, key: "r"))

        let hasText = !m.plainText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        // 选着字时 ⌘C 复制的是选中的那段，整条的那一项就不标快捷键了
        if c.picked { out.append(MenuItem(action: .copyPicked, title: "复制选中的文字", icon: "character.cursor.ibeam", group: 1, key: "c")) }
        if hasText { out.append(MenuItem(action: .copyText, title: "复制文字", icon: "doc.on.doc", group: 1, key: c.picked ? nil : "c")) }
        // 一条消息里只有图没有字时，⌘C 复制的就是图
        if image(m) != nil { out.append(MenuItem(action: .copyImage, title: "复制图片", icon: "photo.on.rectangle", group: 1, key: hasText ? nil : "c")) }
        if !links(m).isEmpty { out.append(MenuItem(action: .copyLink, title: "复制链接", icon: "link", group: 1)) }

        out.append(MenuItem(action: .pin, title: c.pinned ? "取消置顶" : "置顶", icon: c.pinned ? "pin.slash" : "pin", group: 2, mark: .local))
        out.append(MenuItem(action: .forward, title: "转发", icon: "arrowshape.turn.up.right", group: 2))
        out.append(MenuItem(action: .select, title: c.selected ? "取消选中" : "多选", icon: c.selected ? "circle" : "checkmark.circle", group: 2))
        out.append(MenuItem(action: .save, title: c.saved ? "取消收藏" : "收藏", icon: c.saved ? "bookmark.slash" : "bookmark", group: 2, key: "d", mark: .local))

        if c.reactions > 0 { out.append(MenuItem(action: .reactions, title: "谁点了表情", icon: "face.smiling", group: 3, note: "\(c.reactions) 个")) }
        if !mine, !m.senderID.isEmpty, m.senderID != "administrator" { out.append(MenuItem(action: .profile, title: "查看发送人", icon: "person.crop.circle", group: 3)) }

        if !mine { out.append(MenuItem(action: .report, title: "举报", icon: "exclamationmark.circle", group: 4, mark: .demo)) }
        if mine {
            var it = MenuItem(action: .recall, title: "撤回", icon: "arrow.uturn.backward", group: 4, danger: true)
            if c.now - m.sentAt > recallWindow { it.blocked = "发出去超过 7 天的消息不能撤回"; it.note = "超过 7 天" }
            else if !c.canWrite { it.blocked = "现在是只读：到「设置 › 隐私与安全」打开「允许发送」后才能撤回"; it.note = "只读" }
            out.append(it)
        }
        out.append(MenuItem(action: .hideLocal, title: "在本机删除", icon: "trash", group: 4, key: "delete", danger: true))
        return out
    }

    /// 按下 ⌘ + 某个键时对应菜单里的哪一项
    static func item(forKey key: String, in items: [MenuItem]) -> MenuItem? { items.first { $0.key == key.lowercased() } }

    /// 菜单最下面的小字：什么时候发的；这条消息上有仅本机的标记时再说明一句
    static func footer(_ m: ChatMessage, _ c: MenuContext, timeline: Timeline = Timeline()) -> (time: String, local: String?) {
        let marks = [c.pinned ? "已置顶" : nil, c.saved ? "已收藏" : nil, c.mineReacted ? "点过表情" : nil].compactMap { $0 }
        return ("\(timeline.dayLabel(m.sentAt)) \(timeline.clock(m.sentAt)) 发送", marks.isEmpty ? nil : marks.joined(separator: "、") + "（仅本机，别人看不到）")
    }
}

enum MenuEmoji {
    static let defaults = ["👍", "❤️", "😂", "🔥", "👏", "🎉", "😮"]
    /// 展开以后的那一大格（8 个一行）
    static let all = ["👍", "❤️", "😂", "🔥", "👏", "🎉", "😮", "🙏",
                      "👌", "💯", "🤝", "💪", "🚀", "🌹", "☕", "💰",
                      "😀", "😁", "😊", "🥰", "😎", "🤔", "😅", "🤣",
                      "😭", "😢", "😡", "😱", "🥳", "😴", "🤯", "🙌",
                      "👀", "✅", "❌", "⚠️", "❓", "💡", "📈", "📉",
                      "🎁", "🧧", "🍀", "⭐", "🌙", "☀️", "👎", "🤙"]
    /// 菜单上面那一条：先放最近用过的，再用默认的补齐
    static func strip(recent: [String], count: Int = 7) -> [String] {
        var out: [String] = []
        for e in recent + defaults where !e.isEmpty && !out.contains(e) { out.append(e); if out.count == count { break } }
        return out
    }
}

/// 尺寸都写死：菜单画出来之前就要知道它多大，才能决定往哪边翻
enum MenuMetrics {
    static let width: CGFloat = 232, row: CGFloat = 30, rule: CGFloat = 9, pad: CGFloat = 6
    static let cell: CGFloat = 38, barHeight: CGFloat = 46, more: CGFloat = 28
    static let columns = 8, gridCell: CGFloat = 36, gridHead: CGFloat = 30, gridPad: CGFloat = 10
    static func dividers(_ items: [MenuItem]) -> Int { zip(items, items.dropFirst()).filter { $0.group != $1.group }.count }
    static func footer(lines: Int) -> CGFloat { lines > 1 ? 46 : 30 }
    static func panel(_ items: [MenuItem], footerLines: Int) -> CGSize {
        CGSize(width: width, height: pad * 2 + CGFloat(items.count) * row + CGFloat(dividers(items) + 1) * rule + footer(lines: footerLines))
    }
    static func bar(_ count: Int) -> CGSize { CGSize(width: CGFloat(count) * cell + more + 8 + 14, height: barHeight) }
    static var grid: CGSize {
        let rows = (MenuEmoji.all.count + columns - 1) / columns
        return CGSize(width: CGFloat(columns) * gridCell + gridPad * 2, height: gridHead + CGFloat(rows) * gridCell + gridPad * 2)
    }
}

struct MenuPlacement: Equatable {
    /// 表情条和菜单面板的位置（窗口坐标，左上角为原点）
    var bar: CGRect, panel: CGRect
    var flippedX = false, flippedY = false
}

enum MenuLayout {
    static let margin: CGFloat = 8, gap: CGFloat = 8
    /// 表情条比面板往外多伸出这么多（照 Telegram：表情条压在面板左上方）
    static let lead: CGFloat = 30

    /// 面板的一个角贴着鼠标：平时是左上角；右边放不下就翻到鼠标左边，下面放不下就翻到鼠标上面。
    /// 只有翻过去能完整放下才翻；翻完再挪一下，保证表情条和面板都完整留在窗口里（这时菜单会盖住鼠标那一点）。
    /// 窗口比菜单还小的时候贴着左上放
    static func place(point: CGPoint, in window: CGSize, bar: CGSize, panel: CGSize) -> MenuPlacement {
        func fit(_ v: CGFloat, _ size: CGFloat, _ room: CGFloat) -> CGFloat { max(margin, min(v, room - margin - size)) }
        let height = bar.height + gap + panel.height
        let flipX = point.x + panel.width > window.width - margin && point.x - panel.width >= margin
        let flipY = point.y + panel.height > window.height - margin && point.y - panel.height - gap - bar.height >= margin
        let panelX = fit(flipX ? point.x - panel.width : point.x, panel.width, window.width)
        // 没翻：表情条在左边多伸出 lead；翻了：镜像过来，在右边多伸出 lead。表情条自己放不下时单独往里挪
        let barX = fit(flipX ? panelX + panel.width + lead - bar.width : panelX - lead, bar.width, window.width)
        let y = fit((flipY ? point.y - panel.height : point.y) - gap - bar.height, height, window.height)
        return MenuPlacement(bar: CGRect(x: barX, y: y, width: bar.width, height: bar.height),
                             panel: CGRect(x: panelX, y: y + bar.height + gap, width: panel.width, height: panel.height), flippedX: flipX, flippedY: flipY)
    }
    /// 把一块挪进窗口里（展开的表情格用）
    static func fit(_ r: CGRect, in window: CGSize) -> CGRect {
        CGRect(x: max(margin, min(r.minX, window.width - margin - r.width)), y: max(margin, min(r.minY, window.height - margin - r.height)), width: r.width, height: r.height)
    }
}

enum MenuText {
    /// 复制、转发时一条消息的正文：字照原样，图片这些写成「[图片]」
    static func body(_ m: ChatMessage) -> String { m.recalled ? "（已撤回）" : m.pieces.isEmpty ? "[空消息]" : m.pieces.map(\.summary).joined(separator: "\n") }
    /// 2026-12-25 14:03
    static func stamp(_ at: Int, _ t: Timeline = Timeline()) -> String {
        let p = t.calendar.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: TimeInterval(at)))
        return String(format: "%04d-%02d-%02d ", p.year ?? 0, p.month ?? 0, p.day ?? 0) + t.clock(at)
    }
    static func ordered(_ ms: [ChatMessage]) -> [ChatMessage] { ms.sorted { ($0.sentAt, $0.seq) < ($1.sentAt, $1.seq) } }
    /// 多选复制：按时间先后，每条「名字 时间」一行、内容一行，条与条之间空一行
    static func transcript(_ ms: [ChatMessage], timeline: Timeline = Timeline(), name: (ChatMessage) -> String = { $0.name }) -> String {
        ordered(ms).map { "\(name($0)) \(stamp($0.sentAt, timeline))\n\(body($0))" }.joined(separator: "\n\n")
    }
}

enum ForwardLogic {
    /// 一条消息最多多少个字：和 ChatStore.maxText 是同一个数（测试里核对）
    static let limit = 1000
    /// 有没有不是纯文字的（图片、语音、文件、卡片）：这些现在只能转成文字说明
    static func hasNonText(_ ms: [ChatMessage]) -> Bool { ms.contains { $0.pieces.contains { if case .text = $0 { return false }; return true } } }

    /// 真正发出去的文字。接口一条最多 limit 个字：附言 + 转发内容装得下就合成一条，装不下按消息拆成几条；单独一条就超了的截断
    static func payloads(_ ms: [ChatMessage], note: String = "", limit: Int = limit, timeline: Timeline = Timeline(), name: (ChatMessage) -> String = { $0.name }) -> [String] {
        let list = MenuText.ordered(ms)
        guard !list.isEmpty else { return [] }
        var parts: [String] = []
        let say = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !say.isEmpty { parts.append(say) }
        if list.count == 1 { parts.append("转发自 \(name(list[0]))：\n\(MenuText.body(list[0]))") }
        else {
            for (i, m) in list.enumerated() { parts.append((i == 0 ? "转发 \(list.count) 条消息\n" : "") + "\(name(m)) \(MenuText.stamp(m.sentAt, timeline))\n\(MenuText.body(m))") }
        }
        func size(_ s: String) -> Int { s.unicodeScalars.count }
        var out: [String] = []
        for var p in parts {
            if size(p) > limit { p = String(String.UnicodeScalarView(p.unicodeScalars.prefix(limit - 1))) + "…" }
            if let last = out.last, size(last) + 2 + size(p) <= limit { out[out.count - 1] = last + "\n\n" + p } else { out.append(p) }
        }
        return out
    }

    /// 可以转发去的会话：本机置顶的排前面，其余照原来的先后；按名字过滤
    static func candidates(_ groups: [ChatGroup], query: String, pinned: [String] = []) -> [ChatGroup] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let hit = groups.filter { q.isEmpty || $0.name.lowercased().contains(q) }
        return pinned.compactMap { id in hit.first { $0.id == id } } + hit.filter { !pinned.contains($0.id) }
    }
    /// 发完以后的那句提示
    static func result(sent: Int, failed: Int) -> String {
        if failed == 0 { return "已转发到 \(sent) 个会话" }
        if sent == 0 { return "没有转发出去：到那个会话里可以看到原因、重发" }
        return "\(sent) 个会话转发出去了，\(failed) 个没有发成：到那个会话里可以看到原因、重发"
    }
}

enum PinLogic {
    /// 现在停在第几条置顶：没看过就停在最新的那条（最后一条）
    static func index(_ saved: Int?, count: Int) -> Int { count <= 0 ? 0 : min(max(saved ?? count - 1, 0), count - 1) }
    /// 点一次往更早的走一条，到头了回到最新的
    static func next(_ i: Int, count: Int) -> Int { count <= 0 ? 0 : (i - 1 + count) % count }
    /// 左边的小竖条：最多画 most 段，亮哪一段
    static func segments(count: Int, current: Int, most: Int = 4) -> (total: Int, lit: Int) {
        let total = min(max(count, 1), most)
        guard count > most else { return (total, min(max(current, 0), total - 1)) }
        return (total, Int((Double(current) * Double(total - 1) / Double(count - 1)).rounded()))
    }
}
