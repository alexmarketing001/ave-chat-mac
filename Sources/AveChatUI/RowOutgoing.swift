import SwiftUI
import AppKit
import ChatCore

/// 我发出去、还没从群里镜像回来的一条。四种状态：发送中、已发送、明确失败、不确定
struct OutgoingRow: View {
    let item: Outgoing, joined: Bool, time: String, chat: String
    var end = true
    @Environment(AppModel.self) private var app
    @Environment(\.pickMark) private var pick
    private var store: ChatStore { app.store }

    var body: some View {
        let shift = app.ui.selecting
        RowAlign(trailing: true) {
            VStack(alignment: .trailing, spacing: 5) {
                bubble(end)
                switch item.state {
                case let .failed(why):
                    note(why.hasPrefix("没有发出去") ? why : "没有发出去：\(why)", Theme.crit)
                    HStack(spacing: 6) { resend; act("不发了") { store.discard(item.id) } }
                case .unknown:
                    note("不确定是否已发出。先看看群里有没有，再决定要不要重发", Theme.warn)
                    HStack(spacing: 6) { resend; act("群里已经有了，删掉") { store.discard(item.id) } }
                default: EmptyView()
                }
            }
        }
        .padding(.top, joined ? 2 : 9)
        // 多选时和自己的别的消息一起往左让；还没进群的不能选
        .offset(x: shift ? -SelectCover.room : 0).animation(Motion.row, value: shift)
        .accessibilityElement(children: .contain).accessibilityLabel("我，\(time)，\(item.image == nil ? item.text : "[图片]")，\(stateName)")
    }

    /// 截图检查时用 setting:probe.readonly=1 摆出只读的样子（和输入区同一个开关；演示数据本身永远能写）
    private var canWrite: Bool { MenuActions.canWrite(app) }
    /// 只读时「重发」发不出去（数据层会拦下）：换成一句说明加去设置的入口，不让人白点
    @ViewBuilder private var resend: some View {
        if canWrite { act("重发", strong: true) { Task { await store.retry(item.id) } } }
        else { act("现在是只读，去设置里打开「允许发送」才能重发") { app.ui.tab = .settings; app.ui.settingsPage = "privacy" } }
    }
    private var stateName: String { switch item.state { case .sending: return "发送中"; case .sent: return "已发送"; case .failed: return "没有发出去"; case .unknown: return "不确定是否已发出" } }
    private var stamp: Stamp {
        switch item.state {
        case .sending: return Stamp(time: time, mine: true, icon: Stamp.clock)
        case .sent: return Stamp(time: time, mine: true)
        case .failed: return Stamp(time: time, mine: true, icon: "exclamationmark.circle.fill", tint: Theme.crit)
        case .unknown: return Stamp(time: time, mine: true, icon: "questionmark.circle.fill", tint: Theme.warn)
        }
    }
    private var edge: Color? { switch item.state { case .failed: return Theme.crit; case .unknown: return Theme.warn; default: return nil } }

    @ViewBuilder private func bubble(_ end: Bool) -> some View {
        let shape = BubbleShape(mine: true, joined: joined, end: end)
        if let data = item.image {
            // 多大、圆角多少都和正式消息（MediaPiece）一样：换过去时不变样
            let shot = OutgoingThumb.shot(item.id, data), px = shot?.size ?? .zero, size = RowStyle.fit(px.width, px.height, maxWidth: 300, maxHeight: 340), shape = RoundedRectangle(cornerRadius: 14)
            FitCells(size: size, frames: [CGRect(origin: .zero, size: size)]) {
                ZStack { if let shot { Image(nsImage: shot.image).resizable().aspectRatio(contentMode: .fill) } else { Theme.chip } }
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity).clipShape(shape)
                    .overlay(shape.strokeBorder(edge ?? Color.black.opacity(0.06), lineWidth: edge == nil ? 0.5 : 1.5))
                    .overlay(alignment: .bottomTrailing) { Stamp(time: time, mine: true, onMedia: true, icon: stamp.icon, tint: stamp.tint).padding(6).id(stateName).transition(.opacity) }.animation(Motion.row, value: stateName)
                    .accessibilityLabel("待发的图片")
                    .overlay { SendRing(state: item.state, up: store.upload(item.id)) { store.cancel(item.id) } }
            }
        } else {
            // 预览卡片和 MessageRow 里排得一样：回来以后换成那一行，高度不变
            let targets = PreviewPick.targets(text: item.text), card = targets.isEmpty ? nil : app.previews.card(targets)
            VStack(alignment: .leading, spacing: 5) {
                if let q = item.quote { QuoteBlock(quote: q, chat: chat) }
                let words = RichTextView(text: item.text, trailing: card == nil ? Stamp.room(time, mine: true) : nil, pickable: true)
                if let pick { words.modifier(PickSurface(mark: pick, block: 0, text: item.text, mine: true, room: card == nil ? Stamp.roomString(time, mine: true) : nil)) } else { words }
                if let card { PreviewCard(preview: card.preview, at: card.at); Stamp.text(time, mine: true).hidden().frame(height: PreviewCard.stampLine) }
            }
            .frame(maxWidth: card == nil ? nil : PreviewCard.width, alignment: .leading)
            .padding(.horizontal, 11).padding(.vertical, 8)
            // 小钟、感叹号互相换时淡过去
            .overlay(alignment: .bottomTrailing) { stamp.padding(.trailing, 10).padding(.bottom, 7).id(stateName).transition(.opacity) }
            .background { shape.fill(RowStyle.mineFill).overlay(shape.strokeBorder(edge ?? Theme.accent.opacity(0.4), lineWidth: edge == nil ? 0.5 : 1)); if !targets.isEmpty, targets.contains(where: app.previews.on) { PreviewAsk(targets: targets) } }
            .opacity(item.state == .sending ? 0.72 : 1)
            .animation(Motion.row, value: stateName)
        }
    }
    private func note(_ s: String, _ color: Color) -> some View {
        Text(s).font(.system(size: 12)).foregroundStyle(color).multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 9).padding(.vertical, 4).rowPlate(RoundedRectangle(cornerRadius: 9))
    }
    private func act(_ title: String, strong: Bool = false, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(title).font(.system(size: 12, weight: .regular)).foregroundStyle(strong ? Color.white : Theme.text2).padding(.horizontal, 10).frame(height: 24)
                .background(strong ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.regularMaterial), in: .capsule).contentShape(.capsule)
        }.buttonStyle(.plain)
    }
}

/// 发图时压在正中的环：传多少走多少，还能停的时候中间是叉，点一下就不发了；整个传完了叉收掉，只剩转着等结果。
/// 发成了走满再淡掉；没发成的直接淡掉（下面有原因和「重发」）
struct SendRing: View {
    let state: Outgoing.State, up: UploadState, stop: () -> Void
    /// 走满要一会儿，走到这时候开始淡
    static let full = 0.12, fade = 0.2
    @State private var shown: Bool
    init(state: Outgoing.State, up: UploadState, stop: @escaping () -> Void) { self.state = state; self.up = up; self.stop = stop; _shown = State(initialValue: state == .sending) }
    var body: some View {
        let going = state == .sending, stops = going && !up.gone
        ZStack {
            if going || shown {
                Button(action: stop) { LoadRing(share: state == .sent ? 1 : up.shown, glyph: stops ? .cross : .none).contentShape(.circle) }
                    .buttonStyle(.plain).allowsHitTesting(stops).help(stops ? "不发了" : "").accessibilityLabel(stops ? "正在发送，按下取消" : "正在发送").transition(.opacity)
            }
        }
        .onChange(of: going) { _, on in
            if on { shown = true; return }
            Task { if state == .sent { try? await Task.sleep(for: .seconds(Self.full)) }; withAnimation(.easeOut(duration: Self.fade)) { shown = false } }
        }
    }
}

/// 待发图片的缩略图：按发送编号记住解好的图，行重画时不重新解
@MainActor enum OutgoingThumb {
    /// size：原图的像素宽高（方向转正了）。不看 NSImage.size：那是按 dpi 折算过的，高分屏上截的图会小一半，和服务器给的对不上
    final class Shot: Sendable { let image: NSImage, size: CGSize; nonisolated init(_ i: NSImage, _ s: CGSize) { image = i; size = s } }
    /// 正式消息最高 340 点，两倍屏正好够清楚
    nonisolated static let side = 1360
    private static let cache: NSCache<NSString, Shot> = { let c = NSCache<NSString, Shot>(); c.countLimit = 40; c.totalCostLimit = 160 << 20; return c }()
    static func shot(_ id: String, _ data: Data) -> Shot? {
        if let hit = cache.object(forKey: id as NSString) { return hit }
        guard let s = decode(data) else { return nil }
        keep(id, s); return s
    }
    static func put(_ id: String, _ image: NSImage, size: CGSize) { keep(id, Shot(image, size)) }
    private static func keep(_ id: String, _ s: Shot) { cache.setObject(s, forKey: id as NSString, cost: Int(s.image.size.width * s.image.size.height * 4)) }
    nonisolated static func pixels(_ data: Data) -> CGSize? { CGImageSourceCreateWithData(data as CFData, nil).flatMap(pixels) }
    private nonisolated static func pixels(_ src: CGImageSource) -> CGSize? {
        guard let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any], let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0 else { return nil }
        // 5 以上是横着存的
        return (p[kCGImagePropertyOrientation] as? Int ?? 1) >= 5 ? CGSize(width: h, height: w) : CGSize(width: w, height: h)
    }
    nonisolated static func decode(_ data: Data) -> Shot? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil), let size = pixels(src),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary) else { return nil }
        return Shot(NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height)), size)
    }
    /// 我发的图回到群里了：手里这张按正式消息的地址交给取图的那一边，换行以后第一帧就有图，不用再下载一遍
    static func hand(_ o: Outgoing, to m: ChatMessage, _ store: ChatStore, _ loader: ImageLoader) {
        guard let data = o.image, m.pieces.count == 1, case let .image(thumb, _, _, _, _) = m.pieces[0], let path = store.mediaPath(thumb), let s = shot(o.id, data) else { return }
        loader.adopt(path, s.image)
    }
}
