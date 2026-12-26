import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ChatCore

/// 正往聊天区拖东西：拖的是什么、鼠标在哪一块上
struct DropSight: Equatable {
    enum Kind: Equatable { case images, other, readOnly }
    enum Zone: Equatable { case pending, send }
    var kind: Kind
    var zone: Zone?
    /// 上半块放进待发区，下半块直接发。鼠标在两块中间的缝里时算上半块：宁可多点一次发送。
    /// height 只到提示盖住的地方为止，再往下是输入区（待发条、引用条、两边的键、多选条）：那里没写着「直接发送」，一律只进待发区
    static func zone(y: CGFloat, height: CGFloat) -> Zone { y > (height + ConversationDropLayer.gap) / 2 && y <= height ? .send : .pending }
    static func kind(canWrite: Bool, image: Bool) -> Kind { !canWrite ? .readOnly : image ? .images : .other }
}

/// 拖着东西进来时盖在聊天区上的提示：两块，「放进待发区」「直接发送」，鼠标在哪块哪块变主色。
/// 不是图片、或者现在只读时只有一个灰框说清楚
struct ConversationDropLayer: View {
    let sight: DropSight
    static let edge: CGFloat = 8, gap: CGFloat = 8, radius: CGFloat = 18, border: CGFloat = 2
    @State private var shown = false
    var body: some View {
        VStack(spacing: Self.gap) {
            switch sight.kind {
            case .images:
                card("photo.on.rectangle.angled", "放进待发区", "一次最多 \(PendingImage.maxCount) 张，点发送才会发出去", on: sight.zone == .pending)
                card("paperplane", "直接发送", "松手就发到这个会话里，框里写着的字不动", on: sight.zone == .send)
            case .other: card("nosign", "现在只能发图片", "发文件要有接口后才能用", on: false, dead: true)
            case .readOnly: card("lock", "现在是只读，不能发图片", "到「设置 › 隐私与安全」打开「允许发送」", on: false, dead: true)
            }
        }
        .padding(Self.edge).scaleEffect(shown ? 1 : Motion.scale(0.96)).onAppear { withAnimation(.easeOut(duration: 0.25)) { shown = true } }
        .allowsHitTesting(false)
    }
    private func card(_ icon: String, _ title: String, _ note: String, on: Bool, dead: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        return VStack(spacing: 7) {
            Image(systemName: icon).font(.system(size: 30, weight: .light))
            Text(title).font(.system(size: 15, weight: .medium))
            Text(note).font(.system(size: 12)).opacity(0.8)
        }
        .foregroundStyle(on ? Theme.accentInk : dead ? Theme.muted : Theme.text2).multilineTextAlignment(.center).padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // 底是实的一层：聊天内容透上来的话，字看不清
        .background { shape.fill(Theme.card.opacity(0.94)); shape.fill(Theme.accent.opacity(on ? 0.14 : 0)) }
        .overlay { shape.strokeBorder(on ? Theme.accent : Theme.line2, style: StrokeStyle(lineWidth: Self.border, dash: on ? [] : [7, 5])) }
        .animation(.easeOut(duration: 0.2), value: on).accessibilityElement(children: .combine)
    }
}

/// 接拖进来的东西。先看清是不是图片再决定画哪种提示；鼠标动的时候只有换了一块才改状态，不会每动一下重画一次
struct ConversationDrop: DropDelegate {
    @Binding var sight: DropSight?
    let height: CGFloat, canWrite: Bool
    let onDrop: ([NSItemProvider], DropSight.Zone) -> Void
    static let types: [UTType] = [.fileURL, .image]
    private func look(_ info: DropInfo) {
        let kind = sight?.kind ?? DropSight.kind(canWrite: canWrite, image: info.hasItemsConforming(to: [.image]) || ImagePasteboard.hasImage(NSPasteboard(name: .drag)))
        let new = DropSight(kind: kind, zone: kind == .images ? DropSight.zone(y: info.location.y, height: height) : nil)
        if sight != new { sight = new }
    }
    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: Self.types) }
    func dropEntered(info: DropInfo) { sight = nil; look(info) }
    func dropUpdated(info: DropInfo) -> DropProposal? { look(info); return DropProposal(operation: sight?.kind == .images ? .copy : .forbidden) }
    func dropExited(info: DropInfo) { sight = nil }
    func performDrop(info: DropInfo) -> Bool {
        look(info); let now = sight; sight = nil
        guard let now, now.kind == .images, let zone = now.zone else { return false }
        onDrop(info.itemProviders(for: Self.types), zone); return true
    }
}

/// 把一批图发出去：点了发送就全部（连同跟着的正文）摆进会话，再一张张压好、一张张发，前一张有了结果再发下一张，群里的先后才跟选的顺序一样。
/// 输入框的发送、拖进来的「直接发送」共用；都要过只读这道检查，真正发的时候数据层还会再查一次
@MainActor enum ImageSend {
    /// 跟在图后面的正文
    struct Tail { var text: String, quote: Quote?, at: [String], atAll: Bool, mentions: DraftBox.Mentions }
    /// 前一张有了结果才发下一张。没轮到的可以直接取消，后面的照发。半路发不了了（关了「允许发送」、登录过期、群不在了）就停下，
    /// 没发的从会话里收回来：图放回待发区、正文放回输入框，并说一声还剩多少
    static func run(_ images: [PendingImage], to chat: String, _ app: AppModel, tail: Tail? = nil) async {
        let data = app.store
        guard data.canWrite else { app.toast("现在是只读：到「设置 › 隐私与安全」打开「允许发送」后才能发图片"); return }
        // 草稿和账号先拿住：登录过期以后再问，就不是原来那个人的了
        let limit = data.imageMax, who = data.me, draft = ComposerMemory.draft(chat, store: data)
        // 摆进去的都算「没发完」（见 ChatStore.sending），退出时会问，不用再记进 SendLine
        let ids = data.lineUp(images.map { .image($0.data) } + (tail.map { [.text($0.text, quote: $0.quote, at: $0.at, atAll: $0.atAll)] } ?? []), to: chat)
        // 原图可能很大：压好之前先画待发区那张小图，占的地方按原图的宽高算
        for (id, img) in zip(ids, images) { OutgoingThumb.put(id, img.thumb, size: OutgoingThumb.pixels(img.data) ?? img.thumb.size) }
        var failed = 0, rest = ids.isEmpty ? images : [], stopped = ids.isEmpty
        for (i, img) in images.enumerated() where !stopped {
            let id = ids[i], raw = img.data
            if data.calledOff(id) { continue }
            let small = await Task.detached(priority: .userInitiated) { ImageSqueeze.fit(raw, limit: limit).map { ($0, OutgoingThumb.decode($0)) } }.value
            guard let (bytes, shot) = small else { if !data.calledOff(id) { failed += 1; data.withdraw([id]) }; continue }
            if let shot { OutgoingThumb.put(id, shot.image, size: shot.size) }
            if await data.takeTurn(id, image: bytes, wait: false) == .none { stopped = true; rest = zip(ids, images).dropFirst(i).filter { !data.calledOff($0.0) }.map(\.1) }
        }
        var words = tail
        if tail != nil, let id = ids.last {
            if !stopped { stopped = await data.takeTurn(id, wait: false) == .none }
            if data.calledOff(id) { words = nil }
        }
        guard stopped else { if failed > 0 { app.toast("有 \(failed) 张图片压不到 \(limit / 1024) KB 以内，没有发出去") }; return }
        data.withdraw(ids)
        if let words {
            draft.mentions.add(words.mentions)
            data.putBack(words.text, quote: words.quote, mentions: words.mentions, to: chat, of: who)
        }
        draft.images = rest + draft.images
        // 已经退出来了：@ 的名单跟着草稿存好了，手里的不能留给下一个登录的人
        if data.me != who { data.draftMentions[chat] = nil }
        if !rest.isEmpty || words != nil { app.toast(left(rest.count, text: words != nil, why: data.me != who ? "登录过期了" : data.canWrite ? "这个群发不了了" : "「允许发送」关了")) }
    }
    static func left(_ images: Int, text: Bool, why: String) -> String {
        let what = [images > 0 ? "\(images) 张图片" : nil, text ? "后面的文字" : nil].compactMap { $0 }.joined(separator: "和")
        return "\(why)，\(what)没有发出去，已放回输入框"
    }
}
