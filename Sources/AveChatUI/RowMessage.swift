import SwiftUI
import AppKit
import ChatCore

/// 画一段内容时要知道的周围情况
struct PieceContext {
    var chat: String
    var mine = false
    /// 看大图时上面写的那行字
    var title = ""
    /// 这条消息 @ 了所有人
    var atAll = false
    /// 画在合并转发的面板里：图片小一点
    var inPanel = false
    /// 外面已经是红包的红底
    var onRed = false
    /// 是哪条消息的第几段：看大图时靠它找到自己。不在消息列表里的（合并转发里的）为 0，用 sender、at 说明是谁什么时候发的
    var seq = 0, index = 0
    var sender = "", at = 0
}

/// 别人和我的一条消息：头像、气泡（或者不套气泡的图片 / 大表情）、时间、表情回应、多选的勾。
/// 几千条的群滚动时每一行都要现画，所以这里故意写得很平：最常见的「一段字」不绕任何中间层，
/// 用不上的装饰（选中的底、置顶的标记、勾）不用就不挂
struct MessageRow: View {
    let m: ChatMessage, mine: Bool, joined: Bool, time: String, atMe: Bool, chat: String
    var end = true
    @Environment(AppModel.self) private var app
    /// 这一行正选着字（或者正在问每个字画在哪）时才有，平时是空的
    @Environment(\.pickMark) private var pick

    private enum Look { case emoji(String, Int), media, packet, bubble }
    private var look: Look {
        if m.pieces.count == 1 {
            if m.quote == nil, case let .text(s) = m.pieces[0], s.utf8.count <= 64, app.settings.largeEmoji, let n = BigEmoji.count(s) { return .emoji(s.trimmingCharacters(in: .whitespacesAndNewlines), n) }
            if case .redPacket = m.pieces[0] { return .packet }
        }
        if m.quote == nil, !m.pieces.isEmpty, m.pieces.allSatisfy(\.isMedia) { return .media }
        return .bubble
    }

    var body: some View {
        let ui = app.ui
        let selecting = ui.selecting, picked = selecting && ui.selection.contains(m.seq), flash = ui.flash == m.seq
        let pinned = app.local.isPinned(chat, m.seq), saved = app.local.isSaved(chat, m.seq)
        let row = RowAlign(trailing: mine, inset: mine ? 0 : RowStyle.avatar + RowStyle.gap) {
            if pinned || saved { content(end).overlay(alignment: mine ? .bottomLeading : .bottomTrailing) { marks(pinned, saved) } } else { content(end) }
            if !mine, end { avatar }
        }
        .padding(.top, joined ? 2 : 9)
        // 进出多选时行的结构不能变，不然整行重建、动画也没有了。自己的往左让出勾选圈的地方，别人的不动；
        // 多选、跳过来闪一下时才垫一层浅底（两边的留白也盖住）；多选时整行可点，里面的链接、按钮都不响应
        row.offset(x: selecting && mine ? -SelectCover.room : 0)
            .background { if selecting { RowBack(picked: picked).transition(.opacity) } else if flash { RowFlash() } }
            .overlay { if selecting { SelectCover(on: picked) { shift in MenuActions.pick(m.seq, chat, app, shift: shift) } } }
            // 单独一层：和上面那层写在一起的话圈会跑到正中间，压着字。
            // 滚动时新露出来的行直接带着圈；只有进出多选那一下，已经在屏幕上的行才弹一下
            .overlay(alignment: .trailing) { if selecting { CheckMark(on: picked).padding(.trailing, SelectCover.edge - MessageTableDriver.side).allowsHitTesting(false).transition(Motion.appear(.scale(scale: 0.5))) } }
            .animation(Motion.row, value: selecting)
    }

    @ViewBuilder private func content(_ end: Bool) -> some View {
        switch look {
        case .bubble: bubble(end, red: false)
        case .packet: bubble(end, red: true)
        case let .emoji(s, n):
            VStack(alignment: mine ? .trailing : .leading, spacing: 3) {
                if showName { namePill }
                Text(s).font(.system(size: BigEmoji.size(n))).fixedSize()
                HStack(alignment: .bottom, spacing: 6) { let r = reactions; if !r.isEmpty { ReactionBar(items: r, chat: chat, seq: m.seq, style: .floating) }; Stamp(time: time, mine: mine, onMedia: true) }
            }
        case .media:
            VStack(alignment: mine ? .trailing : .leading, spacing: 4) {
                if showName { namePill }
                if m.pieces.count == 1 { media(0) }
                else {
                    // 连着的几张图拼成一块
                    ForEach(Array(AlbumRun.make(m.pieces).enumerated()), id: \.offset) { _, run in
                        switch run {
                        case let .one(i): media(i)
                        case let .album(r): AlbumView(pieces: m.pieces, range: r, stamp: r.upperBound == m.pieces.count ? Stamp(time: time, mine: mine, onMedia: true) : nil) { ctx($0) }
                        }
                    }
                }
                let r = reactions
                if !r.isEmpty { ReactionBar(items: r, chat: chat, seq: m.seq, style: .floating) }
            }
        }
    }

    private func media(_ i: Int) -> some View { MediaPiece(piece: m.pieces[i], ctx: ctx(i), stamp: i == m.pieces.count - 1 ? Stamp(time: time, mine: mine, onMedia: true) : nil) }
    private func ctx(_ i: Int, red: Bool = false) -> PieceContext { PieceContext(chat: chat, mine: mine, title: "\(m.name) · \(time)", atAll: m.atAll, onRed: red, seq: m.seq, index: i) }
    private var showName: Bool { !mine && !joined }
    private var reactions: [(emoji: String, count: Int, mine: Bool)] { app.local.reactions(chat, m.seq) }
    private var name: String { app.name(of: m.senderID, fallback: m.name) }

    /// 头像只画在一组的最后一条旁边；这一组跨着屏幕底边时由浮着的那个顶替（见 FloatingAvatar）
    private var avatar: some View { RowFace(m: m, seat: .of(chat, m.seq)) }
    /// 置顶、收藏的小标记：挂在气泡外面，不占气泡里的位置（加上、去掉都不会让文字重新折行）
    private func marks(_ pinned: Bool, _ saved: Bool) -> some View {
        HStack(spacing: 3) {
            if pinned { Image(systemName: "pin.fill").rotationEffect(.degrees(45)).help("置顶的消息（仅本机）") }
            if saved { Image(systemName: "star.fill").help("收藏的消息（仅本机）") }
        }
        .font(.system(size: 10)).foregroundStyle(Theme.accentInk).padding(.horizontal, 5).frame(height: 18).rowPlate(Capsule()).padding(.bottom, 3).fixedSize()
        .alignmentGuide(.trailing) { mine ? $0[.trailing] : $0[.leading] - 10 }.alignmentGuide(.leading) { mine ? $0[.trailing] + 10 : $0[.leading] }
    }
    private func nameLine(_ ink: Color) -> some View {
        HStack(spacing: 5) { Text(name).font(.system(size: 13, weight: .medium)).foregroundStyle(ink).lineLimit(1); Tag.role(m.role)?.fixedSize() }.contentShape(.rect)
    }
    /// 不套气泡的内容上面，名字放在一个小胶囊里（直接写在聊天背景上看不清）
    private var namePill: some View {
        Button { app.ui.profile = m.senderID } label: { nameLine(NameColor.of(m.senderID)).padding(.horizontal, 8).frame(height: 22).rowPlate(Capsule()) }.buttonStyle(.plain)
    }

    // ---- 气泡 ----
    private func bubble(_ end: Bool, red: Bool) -> some View {
        let shape = BubbleShape(mine: mine, joined: joined, end: end), r = reactions
        // 正文里有合约地址、链接的才有（绝大多数消息一眼就排除）；取到了才有卡片
        let targets = PreviewPick.targets(m), card = targets.isEmpty ? nil : app.previews.card(targets)
        // 最后一段是字（认不出的消息也是一行字）：时间跟在最后一行后面，放得下就同一行。下面接了预览卡片时，时间排在卡片下面
        let inline: Bool = { guard r.isEmpty, !red, card == nil else { return false }; switch m.pieces.last { case .text, .unknown: return true; default: return false } }()
        let ink = red ? Color.white.opacity(0.85) : mine ? Theme.accentInk.opacity(0.72) : Theme.faint
        return VStack(alignment: .leading, spacing: 5) {
            if showName { Button { app.ui.profile = m.senderID } label: { nameLine(red ? .white : NameColor.of(m.senderID)) }.buttonStyle(.plain) }
            if let q = m.quote { QuoteBlock(quote: q, chat: chat, onDark: red) }
            if m.pieces.count == 1 { piece(m.pieces[0], 0, inline, red) }
            else if m.pieces.isEmpty { Text("[空消息]").font(TextFace.font(Theme.textSize)).foregroundStyle(Theme.muted) }
            else {
                ForEach(Array(AlbumRun.make(m.pieces).enumerated()), id: \.offset) { _, run in
                    switch run {
                    case let .one(i): piece(m.pieces[i], i, inline && i == m.pieces.count - 1, red)
                    case let .album(r): AlbumView(pieces: m.pieces, range: r, corner: 10) { ctx($0, red: red) }
                    }
                }
            }
            if let card { PreviewCard(preview: card.preview, at: card.at) { if !app.ui.selecting { app.reply(to: m, in: chat) } } }
            // 给右下角的时间留位置：有表情回应时和它们排一行；最后一段不是文字时单占一小行
            if !r.isEmpty { HStack(alignment: .bottom, spacing: 8) { ReactionBar(items: r, chat: chat, seq: m.seq, style: mine ? .mine : .other); Stamp.text(time, mine: mine && !red).hidden() } }
            else if !inline { Stamp.text(time, mine: mine && !red).hidden().frame(height: card == nil ? 8 : PreviewCard.stampLine) }
        }
        // 有卡片时正文跟卡片一样宽
        .frame(maxWidth: card == nil ? nil : PreviewCard.width, alignment: .leading)
        // 行高只按气泡算（RowAlign 不看头像）：一条消息是不是一组的最后一条、画不画头像，都不影响行高
        .padding(EdgeInsets(top: 8, leading: 11, bottom: 8, trailing: 11))
        .overlay(alignment: .bottomTrailing) { Stamp.text(time, mine: mine && !red).foregroundStyle(ink).padding(EdgeInsets(top: 0, leading: 0, bottom: 7, trailing: 10)) }
        .background { fill(shape, red: red); if !targets.isEmpty, targets.contains(where: app.previews.on) { PreviewAsk(targets: targets) } }
    }
    @ViewBuilder private func fill(_ shape: BubbleShape, red: Bool) -> some View {
        if red { shape.fill(LinearGradient(colors: [RowStyle.packet, RowStyle.packetDeep], startPoint: .top, endPoint: .bottom)) }
        // 被 @ 到的消息：左边一道主色，外面一圈细线
        else if atMe { shape.fill(Theme.other).overlay(alignment: .leading) { Theme.accent.frame(width: 3).clipShape(shape) }.overlay(shape.strokeBorder(Theme.accent.opacity(0.55), lineWidth: 1)) }
        // 自己的：卡片底色里掺主色，换主色跟着变；和聊天背景颜色接近，所以多描一圈细边
        else if mine { shape.fill(RowStyle.mineFill).overlay(shape.strokeBorder(Theme.accent.opacity(0.4), lineWidth: 0.5)) }
        else { shape.fill(Theme.other) }
    }
    @ViewBuilder private func words(_ s: String, _ inline: Bool) -> some View {
        if let f = MenuCenter.shared.finding, f.chat == chat, case let hits = ChatSearch.ranges(s, keyword: f.key), !hits.isEmpty {
            bare(s, inline).modifier(FoundSurface(text: s, hits: hits, now: f.seq == m.seq, on: f.on, atAll: m.atAll, room: inline ? Stamp.roomString(time, mine: mine) : nil))
        } else { bare(s, inline) }
    }
    @ViewBuilder private func bare(_ s: String, _ inline: Bool) -> some View {
        // 绝大多数消息就是一段没有网址、没有 @ 的字：直接画，不绕别的
        if RichText.isPlain(s) { (inline ? Text(verbatim: s) + Stamp.room(time, mine: mine) : Text(verbatim: s)).richBody(true) }
        else { RichTextView(text: s, atAll: m.atAll, trailing: inline ? Stamp.room(time, mine: mine) : nil, pickable: true) }
    }
    @ViewBuilder private func piece(_ p: Piece, _ at: Int, _ inline: Bool, _ red: Bool) -> some View {
        switch p {
        case let .text(s):
            if let pick { words(s, inline).modifier(PickSurface(mark: pick, block: at, text: s, atAll: m.atAll, mine: mine, room: inline ? Stamp.roomString(time, mine: mine) : nil)) }
            else { words(s, inline) }
        default: PieceView(piece: p, ctx: ctx(at, red: red), trailing: inline ? Stamp.room(time, mine: mine) : nil)
        }
    }
}

/// 多选时选中的行的浅底
private struct RowBack: View {
    let picked: Bool
    var body: some View { Theme.accent.opacity(picked ? 0.14 : 0).padding(.horizontal, -MessageTableDriver.side).animation(Motion.row, value: picked) }
}

/// 跳到这条消息时整行亮一下主色浅底：半秒亮起来、半秒淡下去（不等外面什么时候把「正在闪」清掉）。开了「减弱动态效果」时一直亮着，等外面清
private struct RowFlash: View {
    static let half = 0.5
    @State private var on = false
    var body: some View {
        Theme.accent.opacity(on || Motion.reduced ? 0.30 : 0).padding(.horizontal, -MessageTableDriver.side)
            .task { if Motion.reduced { return }; withAnimation(.easeOut(duration: Self.half)) { on = true }; try? await Task.sleep(for: .seconds(Self.half)); withAnimation(.easeInOut(duration: Self.half)) { on = false } }
    }
}

/// 多选时盖在一行上面：整行都能点
struct SelectCover: View {
    /// 自己的消息往左让多少；勾离右边多远
    static let room: CGFloat = 32, edge: CGFloat = 15
    let on: Bool, tap: (_ shift: Bool) -> Void
    var body: some View {
        Button { tap(NSApp.currentEvent?.modifierFlags.contains(.shift) == true) } label: { Color.clear.contentShape(.rect) }.buttonStyle(.plain)
            .padding(.horizontal, -MessageTableDriver.side)
            .accessibilityLabel(on ? "取消选中" : "选中这条")
    }
}

/// 多选时每行右边的圆形勾选框：选上时勾从小弹到位，去掉时缩回去
struct CheckMark: View {
    static let side: CGFloat = 22
    let on: Bool
    var body: some View {
        ZStack {
            Circle().fill(on ? Theme.accent : Theme.card)
            Circle().strokeBorder(on ? Theme.accent : Theme.line2, lineWidth: 1.5)
            Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                .scaleEffect(on ? 1 : Motion.scale(0.2)).opacity(on ? 1 : 0).animation(on ? Motion.small : Motion.row, value: on)
        }.frame(width: Self.side, height: Self.side).animation(Motion.row, value: on)
    }
}

/// 表情回应的小标签：表情 + 人数，我点过的用主色底。点一下加上 / 取消（只存在这台电脑上）。
/// 新点上的弹进来，去掉的缩没，剩下的挪过去补位
struct ReactionBar: View {
    enum Style { case mine, other, floating }
    let items: [(emoji: String, count: Int, mine: Bool)]
    let chat: String, seq: Int
    var style = Style.other
    @Environment(AppModel.self) private var app
    var body: some View {
        Flow(spacing: 5) {
            ForEach(items, id: \.emoji) { r in
                ReactionPill(emoji: r.emoji, count: r.count, mine: r.mine, style: style, fresh: FreshReactions.shared.has(chat, seq, r.emoji), key: EmojiFlight.shared.expects(chat, seq, r.emoji) ? EmojiFlight.key(chat, seq, r.emoji) : nil) { MenuActions.toggleReaction(r.emoji, chat: chat, seq: seq, app) }
                    .transition(.asymmetric(insertion: .identity, removal: Motion.appear(.scale(scale: 0.1))))
            }
        }
        .animation(Motion.row, value: items.map(\.emoji))
    }
}

/// 刚刚才点上的那几个：只有这些弹进来，滚动时重新建出来的行不弹
@MainActor final class FreshReactions {
    static let shared = FreshReactions()
    static let life = 0.4
    private var at: [String: CFTimeInterval] = [:]
    var clock: () -> CFTimeInterval = CACurrentMediaTime
    func note(_ chat: String, _ seq: Int, _ emoji: String) { let t = clock(); at = at.filter { t - $0.value < Self.life }; at["\(chat)|\(seq)|\(emoji)"] = t }
    func has(_ chat: String, _ seq: Int, _ emoji: String) -> Bool { !at.isEmpty && at["\(chat)|\(seq)|\(emoji)"].map { clock() - $0 < Self.life } == true }
}

private struct ReactionPill: View {
    let emoji: String, count: Int, mine: Bool, style: ReactionBar.Style, fresh: Bool
    /// 有表情正从菜单飞过来：落下之前先空着那一格（见 EmojiFlight）
    var key: String? = nil
    let tap: () -> Void
    @State private var here = false
    /// 等着的是哪一个、落下了的是哪一个。起飞以后外面就不再给 key 了，要自己记着
    @State private var due: String?
    @State private var landed: String?
    @State private var bump = false
    var body: some View {
        let out = fresh && !here, mark = key ?? due, waiting = mark != nil && landed != mark
        Button(action: tap) {
            HStack(spacing: 3) {
                Text(emoji).font(.system(size: 13)).opacity(waiting ? 0 : 1).scaleEffect(bump ? EmojiFlight.bump : 1)
                    .background { if let mark, waiting { EmojiLanding(key: mark) { flew in landed = mark; if flew { bump = true; withAnimation(.spring(duration: 0.3, bounce: 0.4)) { bump = false } } } } }
                Text("\(count)").font(.system(size: 11.5, weight: .medium).monospacedDigit()).foregroundStyle(mine ? Color.white : style == .floating ? Theme.text2 : Theme.accentInk)
                    .contentTransition(.numericText(value: Double(count))).animation(Motion.row, value: count)
            }
            .padding(.leading, 6).padding(.trailing, 8).frame(height: 24)
            .background { ZStack { Capsule().fill(style == .floating ? AnyShapeStyle(.regularMaterial) : AnyShapeStyle(Theme.accent.opacity(0.13))); Capsule().fill(Theme.accent).opacity(mine ? 1 : 0) }.animation(Motion.small, value: mine) }
            .contentShape(.capsule)
        }
        .buttonStyle(.press).help(mine ? "取消我点的这个表情（仅本机）" : "我也点一个（仅本机）")
        .accessibilityLabel("\(emoji) \(count) 人" + (mine ? "，我点过" : ""))
        // 等表情飞过来的这个不弹：弹的时候位置在变，落点就不准了
        .scaleEffect(out && !waiting ? Motion.scale(0.1) : 1).opacity(out ? 0 : 1)
        .onChange(of: key, initial: true) { _, k in if let k { due = k; landed = nil } }
        .onAppear { if fresh { withAnimation(Motion.reduced ? .easeOut(duration: Motion.Time.fade) : .spring(duration: 0.3, bounce: 0.3)) { here = true } } else { here = true } }
    }
}
