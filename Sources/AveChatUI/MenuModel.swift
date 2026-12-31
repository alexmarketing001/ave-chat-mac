import SwiftUI
import ChatCore

// 右键菜单里不带界面的部分：有哪些项、摆在哪、复制和转发出去的文字长什么样。
// 都是纯函数，测试在 Tests/AveChatUITests/MenuTests.swift

/// 右键菜单要对着的那条消息。point：窗口里的位置，左上角为原点
public struct MenuTarget: Equatable {
    /// 点的是什么：一条消息、消息旁边的头像、一条还没从群里回来的（发送中、没发出去）。后一种没有正式消息，message 是照着它拼的
    enum Kind: Equatable { case message, person, outgoing(Outgoing) }
    public var chat: String, message: ChatMessage, mine: Bool, point: CGPoint
    var kind = Kind.message
    /// 鼠标正在这条消息的第几段上（几张图连着发的时候要知道是哪张）
    var piece: Int? = nil
    /// 鼠标在那张图的哪里（左上角为原点）、那张图画了多大：一张图里有几个二维码时要知道是哪个
    var at: Spot? = nil
    struct Spot: Equatable { var point: CGPoint, box: CGSize }
    /// 消息列表里那一行的名字
    var row: String { if case let .outgoing(o) = kind { return "o\(o.id)" }; return "m\(message.seq)" }
    static func outgoing(_ o: Outgoing, _ chat: String, _ point: CGPoint) -> MenuTarget {
        let body: [JSONValue] = o.image == nil ? [.object(["MsgType": .string("TIMTextElem"), "MsgContent": .object(["Text": .string(o.text)])])] : []
        return MenuTarget(chat: chat, message: ChatMessage(.object(["msg_seq": .number(0), "sent_at": .number(o.at.timeIntervalSince1970.rounded()), "body": .array(body)])), mine: true, point: point, kind: .outgoing(o))
    }
}

enum MenuAction: String, Equatable, CaseIterable, Sendable {
    case reply, copyPicked, copyText, copyImage, copyLink, pin, forward, select, save, reactions, profile, recall, reedit, hideLocal, report
    case saveMedia
    // 图里有二维码的
    case openQR, copyQR
    // 群管理：别人的消息、头像上都有
    case recallOther, silence, unsilence
    // 头像上的
    case person, mention, onlyThem, copyName, copyID
    // 没发出去的
    case resend, resendAll, discard
    // 正在发、还来得及的
    case cancelSend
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
    /// 鼠标停着时说清楚的那句
    var hint = ""
    /// 现在不能用的原因；nil = 能用
    var blocked: String? = nil
    var id: String { action.rawValue }
    var shortcut: String { key.map { $0 == "delete" ? "⌘⌫" : "⌘" + $0.uppercased() } ?? "" }
    /// 撤回会真的改掉群里的消息、本机删除会让消息从眼前消失：都要再点一次才做
    var needsConfirm: Bool { action == .recall || action == .hideLocal || action == .discard }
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
    /// 这个会话里明确没发出去的有几条（「不确定」的不算）
    var failed = 0
    /// 正在发的这条还能取消（还没轮到，或者图还没传完）
    var cancels = false
    /// 能撤回别人的消息（服务端开着群管理，而且是群）
    var governs = false
    /// 对着的这个人能不能禁言、现在有没有被禁言；空 = 不能，不放
    var silence: SilenceMenu? = nil
    /// 鼠标点的那张图里认出来的二维码
    var qr: QRCode? = nil
    var now: Int
}

enum MenuBuilder {
    /// 接口只让撤回 7 天内的
    static let recallWindow = 7 * 86400

    /// 正文里的真网址。合约地址不算：它在气泡里也能点，但那是「点一下复制」用的内部写法（avechat-copy:…），不是链接
    static func links(_ m: ChatMessage) -> [String] { RichText.cached(m.plainText).compactMap { if case let .link(_, u) = $0 { return u.absoluteString }; return nil } }
    static func image(_ m: ChatMessage) -> (thumb: String, full: String)? {
        for p in m.pieces { if case let .image(thumb, full, _, _, _) = p { return (thumb, full) } }
        return nil
    }

    /// 图片、视频那几段（表情包、文件不算）。at：鼠标在哪一段上；不在图上时是第一张
    static func media(_ m: ChatMessage, at: Int? = nil) -> Piece? {
        func ok(_ p: Piece) -> Bool { switch p { case .image, .video: return true; default: return false } }
        if let at, m.pieces.indices.contains(at), ok(m.pieces[at]) { return m.pieces[at] }
        return m.pieces.first(where: ok)
    }
    static func items(_ t: MenuTarget, _ c: MenuContext) -> [MenuItem] {
        switch t.kind {
        case .message: return items(t.message, mine: t.mine, c)
        case .person: return person(t.message, c)
        case let .outgoing(o): return outgoing(o, c)
        }
    }
    /// 头像上右键：这个人能做的事。文案和群资料里成员那一行的菜单一致
    static func person(_ m: ChatMessage, _ c: MenuContext) -> [MenuItem] {
        guard !m.senderID.isEmpty else { return [] }
        var at = MenuItem(action: .mention, title: "@TA", icon: "at", group: 0)
        if !c.canWrite { at.blocked = "现在不能 @"; at.note = "不能发" }
        return [MenuItem(action: .person, title: "查看资料", icon: "person.crop.circle", group: 0), at,
                MenuItem(action: .onlyThem, title: "只看 TA 说的", icon: "text.magnifyingglass", group: 0),
                MenuItem(action: .copyName, title: "复制昵称", icon: "doc.on.doc", group: 1), MenuItem(action: .copyID, title: "复制账号", icon: "number", group: 1)] + silence(c, group: 2)
    }
    /// 禁言、解除禁言。知道没被禁言的不放「解除」；知道正被禁言的写成改时长；不知道的两个都放
    static func silence(_ c: MenuContext, group: Int) -> [MenuItem] {
        guard let s = c.silence else { return [] }
        var out = [MenuItem(action: .silence, title: s == .on ? "改禁言时长…" : "禁言…", icon: "mic.slash", group: group, danger: true)]
        if s != .off { out.append(MenuItem(action: .unsilence, title: "解除禁言", icon: "mic", group: group)) }
        if !c.canWrite { for i in out.indices { out[i].blocked = GovernActions.readOnly; out[i].note = "不能发" } }
        return out
    }
    /// 还没从群里回来的一条。正在发的不能删：请求已经出去了，删了这一行群里照样会有。还能取消的（没轮到、图没传完）换成「取消发送」
    static func outgoing(_ o: Outgoing, _ c: MenuContext) -> [MenuItem] {
        var out: [MenuItem] = [], bad = false
        switch o.state { case .failed, .unknown: bad = true; default: break }
        if bad {
            func resend(_ a: MenuAction, _ title: String, _ icon: String) -> MenuItem {
                var it = MenuItem(action: a, title: title, icon: icon, group: 0)
                if !c.canWrite { it.blocked = "现在不能重发"; it.note = "不能发" }
                return it
            }
            out.append(resend(.resend, "重发", "arrow.clockwise"))
            // 「不确定」的那种不并进来：可能已经发出去了，一起重发会在群里出现两遍
            if case .failed = o.state, c.failed > 1 { out.append(resend(.resendAll, "全部重发（\(c.failed) 条）", "arrow.clockwise.circle")) }
        }
        if o.image == nil { out.append(MenuItem(action: .copyText, title: "复制文字", icon: "doc.on.doc", group: 1, key: "c")) }
        if o.state == .sending, c.cancels { out.append(MenuItem(action: .cancelSend, title: "取消发送", icon: "xmark.circle", group: 2, key: "delete", danger: true)) }
        else if o.state != .sent {
            var del = MenuItem(action: .discard, title: "删除", icon: "trash", group: 2, key: "delete", danger: true)
            if !bad { del.blocked = "正在发送，有了结果再删"; del.note = "正在发送" }
            out.append(del)
        }
        return out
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
        if media(m) != nil { out.append(MenuItem(action: .saveMedia, title: "存到「下载」", icon: "square.and.arrow.down", group: 1, key: "s")) }
        if !links(m).isEmpty { out.append(MenuItem(action: .copyLink, title: "复制链接", icon: "link", group: 1)) }
        if let q = c.qr, media(m) != nil { out += codes(q) }

        out.append(MenuItem(action: .pin, title: c.pinned ? "取消置顶" : "置顶", icon: c.pinned ? "pin.slash" : "pin", group: 2, mark: .local))
        out.append(MenuItem(action: .forward, title: "转发", icon: "arrowshape.turn.up.right", group: 2))
        out.append(MenuItem(action: .select, title: c.selected ? "取消选中" : "多选", icon: c.selected ? "circle" : "checkmark.circle", group: 2))
        out.append(MenuItem(action: .save, title: c.saved ? "取消收藏" : "收藏", icon: c.saved ? "bookmark.slash" : "bookmark", group: 2, key: "d", mark: .local))

        if c.reactions > 0 { out.append(MenuItem(action: .reactions, title: "谁点了表情", icon: "face.smiling", group: 3, note: "\(c.reactions) 个")) }
        if !mine, !m.senderID.isEmpty, m.senderID != "administrator" { out.append(MenuItem(action: .profile, title: "查看发送人", icon: "person.crop.circle", group: 3)) }

        // 别人的消息：撤回、禁言单独一组，和下面只管这台电脑的「在本机删除」隔开
        var last = 4
        if !mine, c.governs, !m.senderID.isEmpty, m.senderID != "administrator" {
            var it = MenuItem(action: .recallOther, title: "撤回这条消息", icon: "arrow.uturn.backward", group: 4, danger: true)
            if c.now - m.sentAt > recallWindow { it.blocked = "发出去超过 7 天的消息不能撤回"; it.note = "超过 7 天" }
            else if !c.canWrite { it.blocked = GovernActions.readOnly; it.note = "不能发" }
            out.append(it); out += silence(c, group: 4); last = 5
        }
        if !mine { out.append(MenuItem(action: .report, title: "举报", icon: "exclamationmark.circle", group: last, mark: .demo)) }
        if mine {
            var it = MenuItem(action: .recall, title: "撤回", icon: "arrow.uturn.backward", group: 4, danger: true)
            if c.now - m.sentAt > recallWindow { it.blocked = "发出去超过 7 天的消息不能撤回"; it.note = "超过 7 天" }
            else if !c.canWrite { it.blocked = "现在不能撤回"; it.note = "不能发" }
            out.append(it)
            // 整条都是字的才有：图片、卡片撤回以后拿不回来
            if Reedit.fits(m) { it.action = .reedit; it.title = "撤回并重新编辑"; it.icon = "square.and.pencil"; it.danger = false; out.append(it) }
        }
        out.append(MenuItem(action: .hideLocal, title: "在本机删除", icon: "trash", group: last, key: "delete", danger: true))
        return out
    }

    /// 图里有二维码：是网址的能打开，去哪个网站写在行尾；不是网址的只给复制
    static func codes(_ q: QRCode) -> [MenuItem] {
        let copy = MenuItem(action: .copyQR, title: "复制二维码内容", icon: "doc.on.doc", group: 1, hint: String(q.text.prefix(300)))
        return (q.url == nil ? [] : [MenuItem(action: .openQR, title: "在浏览器打开二维码", icon: "qrcode", group: 1, note: q.host, hint: String(q.text.prefix(300)))]) + [copy]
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
    /// wide：有「在浏览器打开二维码」时宽一点，行尾的网站才写得下
    static let width: CGFloat = 232, wide: CGFloat = 290, row: CGFloat = 30, rule: CGFloat = 9, pad: CGFloat = 6
    static let cell: CGFloat = 38, barHeight: CGFloat = 46, more: CGFloat = 28
    static let columns = 8, gridCell: CGFloat = 36, gridHead: CGFloat = 30, gridPad: CGFloat = 10
    static func dividers(_ items: [MenuItem]) -> Int { zip(items, items.dropFirst()).filter { $0.group != $1.group }.count }
    /// 0 = 下面没有小字（头像、没发出去的那种）
    static func footer(lines: Int) -> CGFloat { lines > 1 ? 46 : lines == 1 ? 30 : 0 }
    static func panel(_ items: [MenuItem], footerLines: Int) -> CGSize {
        CGSize(width: items.contains { $0.action == .openQR } ? wide : width, height: pad * 2 + CGFloat(items.count) * row + CGFloat(dividers(items) + (footerLines > 0 ? 1 : 0)) * rule + footer(lines: footerLines))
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
    /// 表情条比面板往外多伸出多少。现在是 0：两块靠鼠标的那一侧对齐
    static let lead: CGFloat = 0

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
    /// 要发出去的一样东西：一段字，或者一张图（原图、缩略图的地址，发之前再去取）
    enum Part: Equatable { case text(String), picture(full: String, thumb: String) }
    /// 多条消息怎么发：合并 = 尽量合成一条，图片跟在后面；逐条 = 一条一条照原来的先后发
    enum Way: String, CaseIterable { case merged, each; var title: String { self == .merged ? "合并转发" : "逐条转发" } }
    static let wayKey = "forward.way"
    /// 语音、文件、卡片、表情包：现在只能转成文字说明。图片是真的转图片，视频转不了；别人的合并转发会展开成里面的字和图
    static func asWords(_ ms: [ChatMessage]) -> Bool { ms.contains { $0.pieces.contains { switch $0 { case .text, .image, .video: return false; case let .relay(c): return c.items.isEmpty; default: return true } } } }
    static func isVideo(_ p: Piece) -> Bool { if case .video = p { return true }; return false }
    static func hasVideo(_ ms: [ChatMessage]) -> Bool { ms.contains { $0.pieces.contains(where: isVideo) } }
    /// 整条只有视频：转不了
    static func onlyVideo(_ m: ChatMessage) -> Bool { !m.recalled && !m.pieces.isEmpty && m.pieces.allSatisfy(isVideo) }

    /// 真正发出去的东西，按先后。接口没有「合并转发」这种消息，只能发字和图：
    /// - 合并：附言 + 每条「谁、什么时候、说了什么」合成一条，超过 limit 个字才按消息拆开；图片在字里标「[图片 1]」，统一跟在后面发
    /// - 逐条：一条消息发一条，图和字的先后不变
    /// named：写明是谁说的；关掉就只有内容。单独一条就超过 limit 的截断
    static func plan(_ all: [ChatMessage], note: String = "", named: Bool = true, way: Way = .merged, limit: Int = limit, timeline: Timeline = Timeline(), name: (ChatMessage) -> String = { $0.name }) -> [Part] {
        let list = MenuText.ordered(all).filter { !onlyVideo($0) }
        guard !list.isEmpty else { return [] }
        let merge = way == .merged && list.count > 1
        func size(_ s: String) -> Int { s.unicodeScalars.count }
        var out: [Part] = [], tail: [Part] = []
        /// join：和前一段字装得下就合成一条
        func say(_ text: String, join: Bool) {
            guard !text.isEmpty else { return }
            let s = size(text) > limit ? String(String.UnicodeScalarView(text.unicodeScalars.prefix(limit - 1))) + "…" : text
            if join, case let .text(last)? = out.last, size(last) + 2 + size(s) <= limit { out[out.count - 1] = .text(last + "\n\n" + s) } else { out.append(.text(s)) }
        }
        say(note.trimmingCharacters(in: .whitespacesAndNewlines), join: false)
        // 只有一张图时不编号
        let numbered = list.flatMap { pictures($0.pieces) }.count > 1
        for (i, m) in list.enumerated() {
            let pics = m.recalled ? [] : pictures(m.pieces), w = m.recalled || m.pieces.isEmpty ? MenuText.body(m) : words(m.pieces)
            if merge {
                let marks = pics.indices.map { numbered ? "[图片 \(tail.count + $0 + 1)]" : "[图片]" }.joined(separator: " ")
                let head = named ? (i == 0 ? "转发 \(list.count) 条消息\n" : "") + "\(name(m)) \(MenuText.stamp(m.sentAt, timeline))" : ""
                // 不写是谁说的、又只有图：没有字可写，图自己发出去就行
                if named || !w.isEmpty { say([head, w, marks].filter { !$0.isEmpty }.joined(separator: "\n"), join: true) }
                tail += pics
            } else {
                say([named ? "转发自 \(name(m))：" : "", w].filter { !$0.isEmpty }.joined(separator: "\n"), join: list.count == 1)
                out += pics
            }
        }
        return out + tail
    }
    /// 里面的图，按先后。别人的合并转发里的也算，最多往里走 5 层（解析时就只解这么多）
    private static func pictures(_ ps: [Piece]) -> [Part] {
        ps.flatMap { p -> [Part] in
            switch p {
            case let .image(thumb, full, _, _, _): return [.picture(full: full, thumb: thumb)]
            case let .relay(c): return c.items.flatMap { pictures($0.pieces) }
            default: return []
            }
        }
    }
    /// 里面的字。图片、视频不写；别人的合并转发展开成「谁：说了什么」，那里面的图和视频留个记号
    private static func words(_ ps: [Piece]) -> String {
        ps.compactMap { p -> String? in
            switch p {
            case .image, .video: return nil
            case let .relay(c): return relay(c)
            default: return p.summary
            }
        }.joined(separator: "\n")
    }
    private static func relay(_ c: RelayCard) -> String {
        let head = c.title.isEmpty ? "[聊天记录]" : "[\(c.title)]"
        let lines = c.items.isEmpty ? c.abstracts : c.items.map { x in
            let s = x.pieces.map { p -> String in if case let .relay(c) = p { return "\n" + relay(c) }; return p.summary }.joined(separator: " ")
            return "\(x.name)：\(s.isEmpty ? "[空消息]" : s)"
        }
        return ([head] + lines).joined(separator: "\n")
    }
    /// 可以转发去的会话：本机置顶的排前面，其余照原来的先后；按名字过滤
    static func candidates(_ groups: [ChatGroup], query: String, pinned: [String] = []) -> [ChatGroup] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let hit = groups.filter { q.isEmpty || $0.name.lowercased().contains(q) }
        return pinned.compactMap { id in hit.first { $0.id == id } } + hit.filter { !pinned.contains($0.id) }
    }
    /// 发完以后的那句提示。半路停下的说清楚发到了哪，那几段没有留下记录，只能重新转发
    static func result(_ r: MenuActions.Forwarded) -> String {
        guard !r.cut.isEmpty else { return result(sent: r.sent, failed: r.failed) }
        guard r.cut.contains(where: { $0.done > 0 }) || r.sent > 0 else { return "没有转发出去：登录过期了，或者现在不能发" }
        let some = r.cut.prefix(2).map { "「\($0.name)」" + ($0.done == 0 ? "一段都没发出去" : "只发出去 \($0.done) 段（共 \(r.parts) 段）") }.joined(separator: "，")
        return (r.sent > 0 ? "\(r.sent) 个会话转发出去了；" : "") + some + (r.cut.count > 2 ? "，另有 \(r.cut.count - 2) 个会话也没发完" : "") + "。没发的要重新转发"
    }
    static func result(sent: Int, failed: Int) -> String {
        if failed == 0 { return sent == 0 ? "已取消，没有转发出去" : "已转发到 \(sent) 个会话" }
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
