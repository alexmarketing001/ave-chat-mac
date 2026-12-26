import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ChatCore

/// 发图前的预览窗：几张拼成一块，拖着换先后，鼠标停在一张上出现裁剪、涂画、删；下面写一句话，一起发。
/// 待发的图和那句话就是输入框里的草稿：关掉预览窗不会丢，都还在输入框里
struct PhotoSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.closeSheet) private var close
    let chat: String
    @State private var desk = PhotoDesk.shared
    static let width: CGFloat = 320, bar: CGFloat = 50, key: CGFloat = 36, pad: CGFloat = 12, wide: CGFloat = 580

    var body: some View {
        let draft = ComposerMemory.draft(chat, store: app.store)
        let editing = desk.editing.flatMap { e in draft.images.first { $0.id == e.id } }
        Group {
            if let img = editing, let e = desk.editing {
                Group { if e.tool == .crop { PhotoCrop(image: img, done: { finish($0, img, draft) }) } else { PhotoPaint(image: img, done: { finish($0, img, draft) }) } }.id(e.id).transition(.opacity)
            } else { list(draft).frame(width: Self.width).transition(.opacity) }
        }
        .sheetBase().animation(Motion.pop, value: desk.editing)
        .onAppear { desk.editing = nil; SheetStage.onEscape = { [desk] in desk.back() } }
        .onDisappear { SheetStage.onEscape = nil; desk.editing = nil }
        // 一张都不剩了，留着空窗没有意思
        .onChange(of: draft.images.isEmpty) { _, none in if none { close() } }
    }
    private func finish(_ d: Data?, _ old: PendingImage, _ draft: ComposerDraft) {
        desk.editing = nil
        guard let d else { return }
        guard let new = old.edited(d) else { app.toast("这张图没有改成，还是原来的样子"); return }
        if let i = draft.images.firstIndex(where: { $0.id == old.id }) { draft.images[i] = new }
    }

    private func list(_ draft: ComposerDraft) -> some View {
        let n = draft.images.count
        return VStack(spacing: 0) {
            ZStack {
                Text(n > 0 ? "发送 \(n) 张图片" : "发送图片").font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.text).monospacedDigit().accessibilityAddTraits(.isHeader)
                HStack {
                    IconButton(icon: "xmark", help: "先不发，留在输入框里（Esc）", size: Self.key, glyph: 14, action: close).keyboardShortcut(GlassLook.native ? nil : .cancelAction)
                    Spacer()
                    IconButton(icon: "plus", help: n >= PendingImage.maxCount ? "一次最多 \(PendingImage.maxCount) 张" : "再加几张", size: Self.key, glyph: 15) { ImagePick.open(draft, app) }.disabled(n >= PendingImage.maxCount).opacity(n >= PendingImage.maxCount ? 0.4 : 1)
                }.padding(.horizontal, 7)
            }.frame(height: Self.bar)
            PhotoGrid(draft: draft, images: draft.images, desk: desk)
            PhotoCaption(chat: chat, draft: draft) { if ComposerSend.go(chat, draft, app) { close() } }.padding(.horizontal, Self.pad).padding(.top, 10)
            Text("图片先发，写的话跟在后面单独发一条\n每张压到 \(app.store.imageMax / 1024) KB 以内").font(.system(size: 11)).foregroundStyle(Theme.muted).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 12)
        }
        .onDrop(of: ConversationDrop.types, isTargeted: nil) { p in Task { @MainActor in draft.add(await ConversationLayout.images(from: p), tried: p.count, app: app) }; return true }
    }
}

/// 预览窗现在在做什么
@MainActor @Observable final class PhotoDesk {
    static let shared = PhotoDesk()
    enum Tool { case crop, paint }
    struct Editing: Equatable { var id: UUID, tool: Tool }
    var editing: Editing?
    /// 正在改图：退回拼图。回假 = 没有在改
    func back() -> Bool { guard editing != nil else { return false }; editing = nil; return true }
    /// 截图检查时摆出鼠标停在第几张上的样子
    var probeHover: Int?
    /// 有待发的图就打开预览窗；别的面板开着、已经退出登录时不抢
    static func show(_ app: AppModel) {
        guard app.ui.sheet == nil, let id = app.store.selected, !ComposerMemory.draft(id, store: app.store).images.isEmpty else { return }
        ComposerMemory.draft(id, store: app.store).panel = nil; app.ui.menu = nil; app.ui.sheet = .photos(chat: id)
    }
}

/// 打开文件面板选图片。附件菜单、预览窗的加号共用
@MainActor enum ImagePick {
    static func open(_ draft: ComposerDraft, _ app: AppModel, then: @escaping () -> Void = {}) {
        // 截图检查全程在后台，不开文件面板
        if app.probing { app.toast("选图片（截图检查中，不真的打开）"); return }
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]; p.allowsMultipleSelection = true; p.canChooseDirectories = false
        p.message = "选要发的图片（一次最多 \(PendingImage.maxCount) 张）"; p.prompt = "选好了"
        let done: (NSApplication.ModalResponse) -> Void = { r in
            guard r == .OK else { return }
            let urls = Array(p.urls.prefix(PendingImage.maxCount * 2))
            draft.add(urls.compactMap(PendingImage.make(file:)), tried: p.urls.count, app: app); then()
        }
        if let w = NSApp.keyWindow ?? NSApp.mainWindow { p.beginSheetModal(for: w, completionHandler: done) } else { done(p.runModal()) }
    }
}

/// 把草稿发出去：输入框的发送键、预览窗的发送键共用。回 false = 没有发（空的、超字数、只读）
@MainActor enum ComposerSend {
    /// 拼写检查的开关
    static let spell = "composer.spell"
    static func tooLong(_ n: Int) -> String { "一条最多 \(ChatStore.maxText) 个字，现在超了 \(n) 个" }
    @discardableResult static func go(_ gid: String, _ draft: ComposerDraft, _ app: AppModel, from field: NSTextView? = nil) -> Bool {
        let store = app.store, typed = store.drafts[gid] ?? "", text = app.settings.flag(Emoticon.key) ? Emoticon.finish(typed) : typed
        guard store.canWrite, store.selected == gid else { return false }
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines), images = draft.images
        guard !body.isEmpty || !images.isEmpty else { return false }
        let over = body.unicodeScalars.count - ChatStore.maxText
        guard over <= 0 else { app.toast(tooLong(over)); return false }
        // 只算还留在正文里的 @
        let at = draft.mentions.resolve(body)
        let named = draft.mentions.saved
        // 清掉之前把字拍下来：等下从输入框飞进气泡（预览窗里发的没有输入框可飞，不传）
        if images.isEmpty { SendFlight.lift(field, body) }
        draft.mentions = MentionBook(); draft.panel = nil
        if images.isEmpty { if text != typed { store.drafts[gid] = text }; Task { await store.send(at: at.ids, atAll: at.atAll, mentions: named) }; return true }
        // 有图：正文和引用先收下来（不等压图，免得这期间换了群发错地方），图片一张张压好发出去，正文跟在最后
        let quote = store.quotes[gid]
        store.drafts[gid] = ""; store.quotes[gid] = nil; draft.images = []; store.draftBox?.flush()
        let tail = body.isEmpty ? nil : ImageSend.Tail(text: body, quote: quote, at: at.ids, atAll: at.atAll, mentions: named)
        Task { await ImageSend.run(images, to: gid, app, tail: tail) }
        return true
    }
}

/// 说明框：写的就是输入框里的那份草稿
private struct PhotoCaption: View {
    @Environment(AppModel.self) private var app
    let chat: String, draft: ComposerDraft
    let send: () -> Void
    @State private var grown = 0
    @State private var composing = false
    @State private var proxy = ComposerProxy()
    @State private var note: String?
    @Environment(\.closeSheet) private var close
    /// 光标在这个框里时按 Esc。新系统里面板那一层（SheetStage）已经先收过这一下；老系统用的是系统弹窗，要在这里自己关
    private func escape() { if !GlassLook.native { close() } }
    var body: some View {
        let text = app.store.drafts[chat] ?? "", left = ChatStore.maxText - text.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count
        HStack(alignment: .bottom, spacing: 6) {
            ZStack(alignment: .topLeading) {
                if text.isEmpty, !composing { Text("加一句话…").font(.system(size: 14)).foregroundStyle(Theme.faint).padding(.top, 3).allowsHitTesting(false) }
                ComposerField(text: Binding(get: { app.store.drafts[chat] ?? "" }, set: { app.store.drafts[chat] = $0 }), grown: $grown, focusTick: 0,
                              onSend: send, onEscape: escape, sendWithEnter: app.settings.sendWithEnter, proxy: proxy, onImages: { draft.add($0, app: app) }, onComposing: { composing = $0 }, spell: app.settings.flag(ComposerSend.spell), swaps: app.settings.flag(Emoticon.key))
                    .modifier(FieldCapped())
            }.padding(.vertical, 8)
            if left < 100 { Text("\(left)").font(.system(size: 11.5).monospacedDigit()).foregroundStyle(left < 0 ? Theme.crit : Theme.muted).padding(.bottom, 13) }
            SendKey(on: true, ready: left >= 0, tip: "发送", act: { if left < 0 { note = ComposerSend.tooLong(-left) } else { note = nil; send() } }, over: left < 0).equatable().padding(.bottom, SendKey.inset)
        }
        .padding(.leading, 14).padding(.trailing, SendKey.inset).frame(minHeight: 40)
        .background(GlassLook.native ? Theme.onGlassHover : Theme.field, in: .rect(cornerRadius: 20, style: .continuous))
        .overlay { if !GlassLook.native { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.line2, lineWidth: 1).allowsHitTesting(false) } }
        .animation(Motion.reduced ? nil : Motion.row, value: grown).tip($note, tail: SendKey.inset + SendKey.size.width / 2, stale: left >= 0)
    }
}

/// 说明框字多高就多高，最多露五行，再多在框里滚。写成 .frame(maxHeight:) 的话外面给多少它就占多少
private struct FieldCapped: ViewModifier { func body(content: Content) -> some View { FieldCap { content } } }
struct FieldCap: Layout {
    static let most = ComposerGrow.line * 5 + ComposerGrow.inset * 2
    func sizeThatFits(proposal p: ProposedViewSize, subviews v: Subviews, cache: inout ()) -> CGSize { v.first?.sizeThatFits(.init(width: p.width, height: Self.most)) ?? .zero }
    func placeSubviews(in r: CGRect, proposal: ProposedViewSize, subviews v: Subviews, cache: inout ()) { v.first?.place(at: r.origin, proposal: .init(r.size)) }
}

/// 拼在一起的几张图
struct PhotoGrid: View {
    let draft: ComposerDraft
    /// 由外面给：全拿掉以后还要淡出一会儿
    let images: [PendingImage]
    let desk: PhotoDesk
    /// 拖着哪张、鼠标在哪；顺序先改在这里，松手才写回去
    @State private var held: UUID?
    @State private var at = CGPoint.zero
    @State private var order: [UUID] = []
    /// 刚跟哪张换过：鼠标没离开它之前不再换回来（大小不一样的两张会来回跳）
    @State private var passed: UUID?
    @State private var hover: UUID?
    @GestureState private var pressing = false
    /// 拖着的那张最大多大；拼图最高露出多少
    static let most: CGFloat = 150, tall: CGFloat = 380
    static let room = PhotoSheet.width - PhotoSheet.pad * 2

    /// 拖到 p 时的新顺序。over：鼠标现在压着哪张
    static func moved(_ l: [UUID], _ id: UUID, frames: [CGRect], p: CGPoint, passed: UUID?) -> (order: [UUID], over: UUID?) {
        guard let from = l.firstIndex(of: id), let i = frames.firstIndex(where: { $0.contains(p) }), l.indices.contains(i), l[i] != id else { return (l, nil) }
        guard l[i] != passed else { return (l, passed) }
        var n = l; let over = l[i]; n.remove(at: from); n.insert(id, at: i); return (n, over)
    }
    static func small(_ s: CGSize) -> CGSize { let k = min(1, most / max(s.width, s.height, 1)); return CGSize(width: s.width * k, height: s.height * k) }

    var body: some View {
        let list = held == nil ? images : order.compactMap { id in images.first { $0.id == id } }
        let l = PhotoMosaic.layout(list.map(\.aspect), width: Self.room)
        ScrollView {
            ZStack(alignment: .topLeading) {
                ForEach(list) { img in
                    let i = list.firstIndex(of: img) ?? 0
                    if l.frames.indices.contains(i) { tile(img, i, l.frames[i], frames: l.frames, count: list.count) }
                }
            }
            .frame(width: Self.room, height: l.height, alignment: .topLeading).coordinateSpace(name: "photos")
            .animation(Motion.row, value: list.map(\.id)).padding(.horizontal, PhotoSheet.pad)
        }
        .scrollIndicators(.never).scrollDisabled(held != nil || l.height <= Self.tall).scrollClipDisabled(held != nil).frame(height: min(l.height, Self.tall))
        // 拖到一半被打断不会有「松手」：晚一拍看还没落下，就放回原处
        .onChange(of: pressing) { _, on in if !on { DispatchQueue.main.async { if held != nil { withAnimation(Motion.row) { held = nil } } } } }
    }
    private func tile(_ img: PendingImage, _ i: Int, _ r: CGRect, frames: [CGRect], count: Int) -> some View {
        let mine = held == img.id, size = mine ? Self.small(r.size) : r.size
        return PhotoTile(image: img, size: size, tools: held == nil && (hover == img.id || desk.probeHover == i), act: { act($0, img) })
            .shadow(color: .black.opacity(mine ? 0.28 : 0), radius: 10, y: 4)
            .animation(Motion.row, value: mine)
            .position(mine ? at : CGPoint(x: r.midX, y: r.midY)).zIndex(mine ? 1 : 0)
            .onHover { hover = $0 ? img.id : hover == img.id ? nil : hover }
            .highPriorityGesture(DragGesture(minimumDistance: 4, coordinateSpace: .named("photos")).updating($pressing) { _, s, _ in s = true }.onChanged { g in
                guard images.count > 1 else { return }
                at = g.location
                if held == nil { order = images.map(\.id); passed = nil; held = img.id }
                guard held == img.id else { return }
                let n = Self.moved(order, img.id, frames: frames, p: g.location, passed: passed)
                if n.order != order { withAnimation(Motion.row) { order = n.order } }
                passed = n.over
            }.onEnded { _ in
                guard held == img.id else { return }
                let o = order
                withAnimation(Motion.row) { draft.images = o.compactMap { id in draft.images.first { $0.id == id } } + draft.images.filter { !o.contains($0.id) }; held = nil }
            }).firstMouse()
            .help(count > 1 ? "\(img.name)（拖动可以换先后）" : img.name)
            .accessibilityElement(children: .contain).accessibilityLabel("第 \(i + 1) 张，共 \(count) 张")
            .accessibilityAction(named: "往前挪") { step(i, -1) }.accessibilityAction(named: "往后挪") { step(i, 1) }
            .transition(.opacity)
    }
    private func step(_ i: Int, _ d: Int) { if draft.images.indices.contains(i), draft.images.indices.contains(i + d) { draft.images.swapAt(i, i + d) } }
    private func act(_ a: PhotoTile.Act, _ img: PendingImage) {
        switch a {
        case .crop: desk.editing = .init(id: img.id, tool: .crop)
        case .paint: desk.editing = .init(id: img.id, tool: .paint)
        case .remove: withAnimation(Motion.row) { draft.images.removeAll { $0.id == img.id } }
        case .restore: if let old = img.restored, let i = draft.images.firstIndex(of: img) { draft.images[i] = old }
        }
    }
}

extension PendingImage { var aspect: CGFloat { thumb.size.height > 0 ? thumb.size.width / thumb.size.height : 1 } }

struct PhotoTile: View {
    enum Act { case crop, paint, remove, restore }
    let image: PendingImage, size: CGSize, tools: Bool
    let act: (Act) -> Void
    @State private var sharp: NSImage?
    @State private var moving = false
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Image(nsImage: sharp ?? image.thumb).resizable().aspectRatio(contentMode: .fill).frame(width: size.width, height: size.height).clipShape(shape)
            .overlay(shape.strokeBorder(Theme.line2.opacity(0.8), lineWidth: 0.5).allowsHitTesting(false)).contentShape(shape)
            .overlay(alignment: .topLeading) {
                if image.restored != nil {
                    Button { act(.restore) } label: { HStack(spacing: 3) { Image(systemName: "arrow.uturn.backward").font(.system(size: 9, weight: .bold)); Text("还原").font(.system(size: 11)) }.foregroundStyle(.white).padding(.horizontal, 7).frame(height: 20).background(.black.opacity(0.55), in: .capsule).contentShape(.capsule) }
                        .buttonStyle(.press).padding(6).help("换回改之前的样子").opacity(tools ? 1 : 0)
                }
            }
            .overlay(alignment: .bottom) {
                HStack(spacing: 0) {
                    key("crop", moving ? "动图改了就不会动了" : "裁剪", off: moving) { act(.crop) }
                    key("paintbrush.pointed", moving ? "动图改了就不会动了" : "涂画", off: moving) { act(.paint) }
                    key("trash", "不发这张") { act(.remove) }
                }.frame(width: 90, height: 30).background(.black.opacity(0.6), in: .capsule).padding(.bottom, 8).opacity(tools ? 1 : 0).allowsHitTesting(tools)
            }
            .animation(.easeOut(duration: Motion.reduced ? Motion.Time.fade : 0.15), value: tools)
            .task(id: image.id) {
                let d = image.data
                let r = await Task.detached(priority: .userInitiated) { (PhotoEdit.open(d, side: 720), PhotoEdit.moving(d)) }.value
                guard !Task.isCancelled else { return }
                moving = r.1; if let i = r.0 { sharp = NSImage(cgImage: i, size: NSSize(width: i.width, height: i.height)) }
            }
    }
    private func key(_ icon: String, _ tip: String, off: Bool = false, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Image(systemName: icon).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(off ? 0.35 : 1)).frame(width: 30, height: 30).contentShape(.rect) }.buttonStyle(.press(0.9)).disabled(off).help(tip).accessibilityLabel(tip)
    }
}
