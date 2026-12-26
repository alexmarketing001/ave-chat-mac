import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ChatCore

/// 会话行右上角时间左边的那个小图标：我最近发的那条到哪一步了。
/// 接口里没有「对方看没看」，所以只有一个勾，不画两个
enum SendMark: Equatable { case clock, tick, bang }

/// 会话行里从手里的消息算出来的那几样：发送状态、还没进群的那条、预览前面的小图
struct RowTail: Equatable {
    struct Thumb: Equatable { var url: String, video = false }
    var mark: SendMark?
    /// 刚发的、群里还没有的那条：预览先写它
    var text: String?
    var at: Int?
    var thumbs: [Thumb] = []
}

extension ChatListLogic {
    /// 只看手里已经有的，不去取。outgoing：还没从群里镜像回来的（见 ChatStore）
    static func tail(_ g: ChatGroup, messages: [ChatMessage], outgoing: [Outgoing], me: String) -> RowTail {
        var t = RowTail()
        // 有没发出去的先说它：在它后面又发成了别的，也得让人知道
        let bad = outgoing.last { switch $0.state { case .failed, .unknown: true; default: false } }
        if let o = bad ?? outgoing.last {
            t.mark = bad != nil ? .bang : o.state == .sending ? .clock : .tick
            let at = Int(o.at.timeIntervalSince1970)
            // 之后群里又有人说了话：预览写最新的那句
            if at >= g.lastMessageAt { t.text = o.image != nil ? "[图片]" : o.text.replacingOccurrences(of: "\n", with: " "); t.at = at; return t }
        }
        let last = messages.suffix(8).last { $0.seq == g.lastSeq && !$0.hidden }
        if t.mark == nil {
            if let last { if last.senderID == me, !me.isEmpty, !last.recalled, !last.isTip { t.mark = .tick } }
            else if preview(g.lastText, direct: false).who == "我", !g.lastText.hasSuffix("（已撤回）") { t.mark = .tick }
        }
        if let last, !last.recalled {
            for p in last.pieces where t.thumbs.count < 3 {
                switch p {
                case let .image(thumb, _, _, _, _): if !thumb.isEmpty { t.thumbs.append(.init(url: thumb)) }
                case let .video(cover, _, _, _, _, _): if !cover.isEmpty { t.thumbs.append(.init(url: cover, video: true)) }
                default: break
                }
            }
        }
        return t
    }
    /// 小图占掉首行多宽
    static func thumbIndent(_ n: Int) -> CGFloat { n == 0 ? 0 : CGFloat(n) * 18 + 3 }
}

struct SendMarkIcon: View {
    let mark: SendMark, on: Bool
    var body: some View {
        let (icon, tone, name): (String, Color, String) = switch mark {
        case .clock: ("clock", Theme.muted, "正在发送")
        case .tick: ("checkmark", Theme.accent, "已发送")
        case .bang: ("exclamationmark.circle.fill", Theme.crit, "没有发出去")
        }
        Image(systemName: icon).font(.system(size: mark == .bang ? 12 : 10, weight: .semibold)).foregroundStyle(on ? .white.opacity(0.8) : tone).frame(width: 12, height: 12).accessibilityLabel(name)
    }
}

/// 预览那几行字，前面可以带几张 16 见方的小图。图和字排在一起，第二行照样从头写起。
/// 图没到之前先只有字，不留空
struct RowPreviewText: View {
    @Environment(AppModel.self) private var app
    let text: Text, thumbs: [RowTail.Thumb]
    @State private var art: NSImage?
    var body: some View {
        // 换了一条消息：上一条的图不能留在这一条前面
        let pic = art ?? (thumbs.isEmpty ? nil : RowThumbs.cached(thumbs))
        Group { if !thumbs.isEmpty, let pic { Text(Image(nsImage: pic)).baselineOffset(-3) + text } else { text } }
            .task(id: thumbs) { art = nil; if !thumbs.isEmpty { let i = await RowThumbs.make(thumbs, app); if !Task.isCancelled { art = i } } }
    }
}
@MainActor enum RowThumbs {
    private static let cache = NSCache<NSString, NSImage>()
    private static func key(_ l: [RowTail.Thumb]) -> NSString { l.map { ($0.video ? "v" : "i") + $0.url }.joined(separator: "|") as NSString }
    static func cached(_ l: [RowTail.Thumb]) -> NSImage? { cache.object(forKey: key(l)) }
    /// 几张拼成一条小图，按 2 倍屏每张 32 像素缩好再存，不拿原图去画。有一张没取到就不要它
    static func make(_ l: [RowTail.Thumb], _ app: AppModel) async -> NSImage? {
        if let hit = cached(l) { return hit }
        var got: [(CGImage, Bool)] = []
        for t in l {
            guard let path = app.store.mediaPath(t.url), let i = await app.loader.load(path), let cg = i.cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }
            got.append((cg, t.video))
        }
        guard !got.isEmpty, !Task.isCancelled else { return nil }
        let parts = got
        guard let strip = await Task.detached(priority: .utility, operation: { Self.strip(parts) }).value else { return nil }
        let img = NSImage(cgImage: strip, size: NSSize(width: ChatListLogic.thumbIndent(got.count), height: 16))
        if got.count == l.count { cache.setObject(img, forKey: key(l)) }
        return img
    }
    /// 一张 16×16、圆角 2、隔 2，后面留 5；视频中间盖一个播放标
    nonisolated static func strip(_ parts: [(CGImage, Bool)]) -> CGImage? {
        let w = Int(ChatListLogic.thumbIndent(parts.count)) * 2
        guard let c = CGContext(data: nil, width: w, height: 32, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.interpolationQuality = .medium
        for (i, p) in parts.enumerated() {
            let r = CGRect(x: CGFloat(i) * 36, y: 0, width: 32, height: 32), s = max(32 / CGFloat(p.0.width), 32 / CGFloat(p.0.height)), size = CGSize(width: CGFloat(p.0.width) * s, height: CGFloat(p.0.height) * s)
            c.saveGState()
            c.addPath(CGPath(roundedRect: r, cornerWidth: 4, cornerHeight: 4, transform: nil)); c.clip()
            c.draw(p.0, in: CGRect(x: r.midX - size.width / 2, y: r.midY - size.height / 2, width: size.width, height: size.height))
            if p.1 {
                c.setFillColor(CGColor(gray: 0, alpha: 0.35)); c.fill(r)
                c.setFillColor(CGColor(gray: 1, alpha: 1)); c.move(to: CGPoint(x: r.minX + 12, y: 9)); c.addLine(to: CGPoint(x: r.minX + 24, y: 16)); c.addLine(to: CGPoint(x: r.minX + 12, y: 23)); c.closePath(); c.fillPath()
            }
            c.restoreGState()
        }
        return c.makeImage()
    }
}

/// 会话行的底：选中是实色，鼠标移上去、按下去各深一点。按下不缩：一整行缩一下，分隔线和左右两边会跟着跳
struct ChatRowStyle: ButtonStyle {
    let on: Bool, hover: Bool
    /// 只剩一列头像时是头像后面的一个方块
    var slim = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label.background {
            let shape = SlimPlate(slim: slim)
            if on { shape.fill(ChatListStyle.solid) } else {
                shape.fill(Theme.hover).opacity(hover || c.isPressed ? 1 : 0).overlay { if c.isPressed { shape.fill(Theme.text.opacity(0.05)) } }.animation(.easeOut(duration: Motion.reduced ? Motion.Time.fade : 0.15), value: hover)
            }
        }
    }
}

/// 图片拖到会话行上：那一行描一圈主色；松手打开这个会话，图放进它的待发区，不直接发。只读时只说一句，不换会话。
/// 整个列表只挂一份，按行高算出在哪一行上：每行各挂一份的话，滚动时每出来一行都要多建一次
struct ChatRowDrop: ViewModifier {
    @Environment(AppModel.self) private var app
    let ids: [String], row: CGFloat
    @State private var spot = Spot()
    /// 悬在第几行上。单独放：换行时只有那一圈重画，列表不重算
    @MainActor @Observable final class Spot { var at: Int? }
    func body(content: Content) -> some View {
        content.overlay(alignment: .top) { Ring(spot: spot, count: ids.count, row: row) }
            .onDrop(of: Target.kinds, delegate: Target(spot: spot, ids: ids, row: row, app: app))
    }
    /// 这个高度上是第几行；行外面是 nil
    nonisolated static func index(_ y: CGFloat, row: CGFloat, count: Int) -> Int? {
        guard row > 0, y >= 0 else { return nil }
        let i = Int(y / row); return i < count ? i : nil
    }
    private struct Ring: View {
        let spot: Spot, count: Int, row: CGFloat
        var body: some View {
            if let i = spot.at, i < count {
                RoundedRectangle(cornerRadius: 10).fill(Theme.accent.opacity(0.12)).overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.accent, lineWidth: 2)).padding(3)
                    .frame(height: row).offset(y: CGFloat(i) * row).allowsHitTesting(false)
            }
        }
    }
    private struct Target: DropDelegate {
        static let kinds: [UTType] = [.fileURL, .image]
        let spot: Spot, ids: [String], row: CGFloat, app: AppModel
        private func at(_ i: DropInfo) -> Int? { ChatRowDrop.index(i.location.y, row: row, count: ids.count) }
        private func mark(_ i: Int?) { if spot.at != i { spot.at = i } }
        func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: Self.kinds) }
        func dropEntered(info: DropInfo) { mark(at(info)) }
        func dropUpdated(info: DropInfo) -> DropProposal? { let i = at(info); mark(i); return DropProposal(operation: i == nil ? .forbidden : .copy) }
        func dropExited(info: DropInfo) { mark(nil) }
        func performDrop(info: DropInfo) -> Bool {
            mark(nil)
            guard let i = at(info) else { return false }
            let p = info.itemProviders(for: Self.kinds), id = ids[i], app = app
            Task { await ChatRowDrop.put(p, into: id, app) }
            return true
        }
    }
    static func put(_ providers: [NSItemProvider], into id: String, _ app: AppModel) async {
        let draft = ComposerMemory.draft(id, store: app.store)
        // 只读：待发区自己会说清楚去哪打开，图不留下
        guard app.store.canWrite else { draft.add([], app: app); return }
        let found = await ConversationLayout.images(from: providers)
        if found.isEmpty { app.toast("拖进来的不是图片。发文件是演示功能，要有接口后才能真的用"); return }
        app.openFromList(id); draft.add(found, tried: providers.count, app: app)
    }
}
