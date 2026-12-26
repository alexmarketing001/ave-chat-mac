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
        case .sending: return Stamp(time: time, mine: true, icon: "clock")
        case .sent: return Stamp(time: time, mine: true)
        case .failed: return Stamp(time: time, mine: true, icon: "exclamationmark.circle.fill", tint: Theme.crit)
        case .unknown: return Stamp(time: time, mine: true, icon: "questionmark.circle.fill", tint: Theme.warn)
        }
    }
    private var edge: Color? { switch item.state { case .failed: return Theme.crit; case .unknown: return Theme.warn; default: return nil } }

    @ViewBuilder private func bubble(_ end: Bool) -> some View {
        let shape = BubbleShape(mine: true, joined: joined, end: end)
        if let data = item.image {
            // 待发的图片：缩略图上压着状态
            let img = OutgoingThumb.image(item.id, data), size = img.map { RowStyle.fit($0.size.width, $0.size.height, maxWidth: 220, maxHeight: 240) } ?? CGSize(width: 180, height: 120)
            ZStack { if let img { Image(nsImage: img).resizable().aspectRatio(contentMode: .fill) } else { Theme.chip } }
                .frame(width: size.width, height: size.height).clipShape(.rect(cornerRadius: 14))
                .overlay { if item.state == .sending { ZStack { Color.black.opacity(0.25); ProgressView().controlSize(.small).colorScheme(.dark) }.clipShape(.rect(cornerRadius: 14)) } }
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(edge ?? Color.black.opacity(0.06), lineWidth: edge == nil ? 0.5 : 1.5))
                .overlay(alignment: .bottomTrailing) { Stamp(time: time, mine: true, onMedia: true, icon: stamp.icon).padding(6).id(stateName).transition(.opacity) }.animation(Motion.row, value: stateName)
                .accessibilityLabel("待发的图片")
        } else {
            // 预览卡片和 MessageRow 里排得一样：回来以后换成那一行，高度不变
            let targets = PreviewPick.targets(text: item.text), card = targets.isEmpty ? nil : app.previews.card(targets)
            VStack(alignment: .leading, spacing: 5) {
                if let q = item.quote { QuoteBlock(quote: q, chat: chat) }
                let words = RichTextView(text: item.text, atAll: item.atAll, trailing: card == nil ? Stamp.room(time, mine: true) : nil, pickable: true)
                if let pick { words.modifier(PickSurface(mark: pick, block: 0, text: item.text, atAll: item.atAll, mine: true, room: card == nil ? Stamp.roomString(time, mine: true) : nil)) } else { words }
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

/// 待发图片的缩略图：按发送编号记住解好的图，行重画时不重新解
@MainActor enum OutgoingThumb {
    private static let cache: NSCache<NSString, NSImage> = { let c = NSCache<NSString, NSImage>(); c.countLimit = 40; return c }()
    static func image(_ id: String, _ data: Data) -> NSImage? {
        if let hit = cache.object(forKey: id as NSString) { return hit }
        guard let img = NSImage(data: data), img.size.width > 0 else { return nil }
        cache.setObject(img, forKey: id as NSString); return img
    }
}
