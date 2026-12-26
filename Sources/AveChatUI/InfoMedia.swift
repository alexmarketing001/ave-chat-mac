import SwiftUI
import AppKit
import ChatCore

/// 资料页里的一墙图片、视频：方格紧挨着，按月分开。点开看大图，右键能回到消息、转发、存、复制链接、在本机删除，还能多选

/// 对选中的几张做的事。右键一张、多选一批都走这里
@MainActor enum InfoMediaActions {
    static func locate(_ m: Contacts.Media, in chat: String, _ app: AppModel) { app.ui.stopPicking(); app.locate(m.seq, in: chat) }
    /// 转发按消息走：一条消息里选了几张也只转发一次
    static func forward(_ l: [Contacts.Media], in chat: String, _ app: AppModel) { let s = seqs(l); if !s.isEmpty { app.ui.sheet = .forward(chat: chat, seqs: s) } }
    static func seqs(_ l: [Contacts.Media]) -> [Int] { Array(Set(l.map(\.seq))).sorted() }
    /// 图片、视频自己的原地址，不是带会话的中转地址
    static func copyLink(_ m: Contacts.Media, _ app: AppModel) {
        guard !m.full.isEmpty else { app.toast("这张没有地址，没有复制"); return }
        app.copy(m.full); app.toast("链接已复制")
    }
    /// 只在这台电脑上删掉。留在这一页，几秒内能撤销
    static func hide(_ l: [Contacts.Media], in chat: String, _ app: AppModel) {
        let s = seqs(l); guard !s.isEmpty else { return }
        MenuActions.hide(chat, s, app); app.ui.stopPicking()
        app.toast("已在本机删除 \(s.count) 条消息", button: "撤销") { [weak app] in if let app { MenuActions.unhide(app.local, chat, s); MenuCenter.shared.undo = nil; app.toast("已恢复 \(s.count) 条消息") } }
    }
    private(set) static var saving = false
    /// 存到「下载」。一张张来，不同时发几十个请求；取不到的跳过，最后说清楚成了几张
    static func save(_ l: [Contacts.Media], _ app: AppModel) {
        guard !l.isEmpty else { return }
        guard !saving else { app.toast("上一批还没存完，等一下再存"); return }
        saving = true; if app.ui.mediaPicking { withAnimation(Motion.row) { app.ui.stopPicking() } }
        let dir = MediaSave.folder(app), place = MediaSave.place(app), store = app.store
        if l.count > 1 { app.toast("正在存 \(l.count) 个…") }
        Task {
            defer { saving = false }
            var done: [URL] = [], why = ""
            for m in l {
                do { done.append(try await write(m, to: dir, store)) } catch { why = (error as? ChatError)?.text ?? error.localizedDescription }
            }
            app.toast(said(done.map(\.lastPathComponent), failed: l.count - done.count, why: why, place: place), saved: done)
        }
    }
    static func said(_ names: [String], failed: Int, why: String, place: String) -> String {
        guard let first = names.first else { return "没有存上：\(why)" }
        return (names.count == 1 ? "已存到\(place)：\(first)" : "已存 \(names.count) 个到\(place)") + (failed > 0 ? "，还有 \(failed) 个没有取到" : "")
    }
    private static func write(_ m: Contacts.Media, to dir: URL, _ store: ChatStore) async throws -> URL {
        guard let path = store.mediaPath(m.full, kind: m.video ? .video : .image) else { throw ChatError.failed("地址不在允许的范围里") }
        return try await MediaSave.keep(path, video: m.video, in: dir, store.api)
    }
}

/// 格子怎么排、拖着连选时碰到了谁
enum InfoGrid {
    /// 格子至少多宽、隔多远。列数 = (宽 + 1) / 111 往下取整，最少 3 列
    static let least: CGFloat = 110, gap: CGFloat = 1, head: CGFloat = 30
    static func columns(_ width: CGFloat) -> Int { max(3, Int((width + gap) / (least + gap))) }
    /// 一个月那一块里，这一点是第几格。空隙、最后一行空着的地方算最近的那一格
    static func index(_ p: CGPoint, width: CGFloat, count: Int) -> Int? {
        guard count > 0, width > 0 else { return nil }
        let n = columns(width), step = (width + gap) / CGFloat(n)
        let col = min(n - 1, max(0, Int(p.x / step))), row = max(0, Int(p.y / step))
        return min(count - 1, row * n + col)
    }
    /// 拖着连选：从第一格到手指这一格全改成同一个样（第一格原来没选就全选上，选了就全去掉），往回拖的恢复原样
    static func sweep(_ base: Set<String>, _ ids: [String], from: Int, to: Int) -> Set<String> {
        guard ids.indices.contains(from), ids.indices.contains(to) else { return base }
        let run = Set(ids[min(from, to)...max(from, to)])
        return base.contains(ids[from]) ? base.subtracting(run) : base.union(run)
    }
}

/// 拖着连选的过程。各个月那一块在哪，拖的时候才去问：平时一直报的话，要给整页内容套一层坐标系，打开群资料会多排一遍版
@MainActor final class InfoSweep {
    /// 月份 → 格子那一块（不含标题）的位置，y 朝下
    var frames: [Int: CGRect] = [:]
    /// 垫在各个月格子底下的那一块。滚走了就没了
    private let places = NSMapTable<NSNumber, NSView>.strongToWeakObjects()
    func put(_ v: NSView, for month: Int) { if places.object(forKey: month as NSNumber) !== v { places.setObject(v, forKey: month as NSNumber) } }
    private var base: Set<String> = [], from: Int?
    /// 在整串里是第几格
    func hit(_ p: CGPoint, _ months: [Contacts.Month]) -> Int? {
        var before = 0, last: Int?
        for m in months {
            // 还没排出来的月份不会被碰到；落在两个月之间算上一个月的最后一格
            if let f = frames[m.id] {
                if p.y < f.minY { return last ?? (from == nil ? nil : before) }
                if p.y <= f.maxY { return InfoGrid.index(CGPoint(x: p.x - f.minX, y: p.y - f.minY), width: f.width, count: m.items.count).map { $0 + before } }
            }
            before += m.items.count; last = before - 1
        }
        return from == nil ? nil : last
    }
    func drag(_ start: CGPoint, _ now: CGPoint, _ months: [Contacts.Month], _ ui: UIState) {
        if from == nil { base = ui.mediaPicked; from = hit(start, months) }
        guard let from, let to = hit(now, months) else { return }
        let next = InfoGrid.sweep(base, months.flatMap { $0.items.map(\.id) }, from: from, to: to)
        if next != ui.mediaPicked { ui.mediaPicked = next }
    }
    /// 手指的位置是相对它按下去的那个月的格子算的，各个月的位置也换成窗口里的，两边才对得上
    func drag(_ start: CGPoint, _ now: CGPoint, in month: Int, _ months: [Contacts.Month], _ ui: UIState) {
        guard let v = places.object(forKey: month as NSNumber), v.window != nil else { return }
        let at = { (p: CGPoint) in let q = v.convert(p, to: nil); return CGPoint(x: q.x, y: -q.y) }
        frames = [:]
        for m in months {
            guard let v = places.object(forKey: m.id as NSNumber), v.window != nil else { continue }
            let f = v.convert(v.bounds, to: nil); frames[m.id] = CGRect(x: f.minX, y: -f.maxY, width: f.width, height: f.height)
        }
        drag(at(start), at(now), months, ui)
    }
    func end() { from = nil }
}

/// 垫在一个月的格子底下，只用来问它在哪
struct SweepPlace: NSViewRepresentable {
    final class V: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
    }
    let month: Int, sweep: InfoSweep
    func makeNSView(context: Context) -> V { let v = V(); sweep.put(v, for: month); return v }
    func updateNSView(_ v: V, context: Context) { sweep.put(v, for: month) }
}

struct GroupInfoMedia: View {
    @Environment(AppModel.self) private var app
    let group: ChatGroup, shelf: InfoShelf, feed: InfoFeed, sweep: InfoSweep
    var hold = false
    var body: some View {
        let items = hold ? [] : shelf.media, wait = InfoWait.now(app.store.conversations[group.id], feed, hold: hold)
        GroupInfoLoadedNote(group: group, feed: feed, found: items.isEmpty ? wait.found("没有图片和视频") : "找到 \(items.count) 个", pickable: !items.isEmpty)
        if items.isEmpty, wait != .none { Skeleton(.grid(3)).slice(last: true) } else if items.isEmpty { GroupInfoEmpty(icon: "photo.on.rectangle.angled", text: "已加载的消息里没有图片和视频") } else {
            let last = shelf.months.last?.id
            ForEach(shelf.months) { m in InfoMediaMonth(month: m, chat: group.id, last: m.id == last, months: shelf.months, sweep: sweep) }
        }
    }
}

/// 一个月的图片
struct InfoMediaMonth: View {
    @Environment(AppModel.self) private var app
    let month: Contacts.Month, chat: String, last: Bool
    var months: [Contacts.Month] = []
    /// 给了才能多选
    var sweep: InfoSweep?
    var body: some View {
        let ui = app.ui, picking = sweep != nil && ui.mediaPicking
        VStack(spacing: 0) {
            if !month.title.isEmpty { Text(month.title).font(.system(size: 12)).foregroundStyle(Theme.muted).padding(.leading, 12).frame(maxWidth: .infinity, alignment: .leading).frame(height: InfoGrid.head) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: InfoGrid.least), spacing: InfoGrid.gap)], spacing: InfoGrid.gap) {
                ForEach(month.items) { m in
                    InfoMediaCell(item: m, chat: chat, picking: picking, on: picking && ui.mediaPicked.contains(m.id), pickable: sweep != nil)
                }
            }
            .background { if let sweep { SweepPlace(month: month.id, sweep: sweep).accessibilityHidden(true) } }
            // 拖超过 10 点才算连选，免得点一下手抖也算
            .gesture(DragGesture(minimumDistance: 10, coordinateSpace: .local).onChanged { v in sweep?.drag(v.startLocation, v.location, in: month.id, months, ui) }.onEnded { _ in sweep?.end() }, including: picking ? .all : .subviews)
        }.slice(last: last)
    }
}

/// 一格。没有圆角，四边紧挨着
struct InfoMediaCell: View {
    @Environment(AppModel.self) private var app
    let item: Contacts.Media, chat: String
    var picking = false, on = false
    /// 菜单里给不给「选择」：只有群资料能多选
    var pickable = false
    /// 来自哪个群。一个人的资料页里各张不在同一个群，鼠标停上去写出来
    var from: String?
    var body: some View {
        Button {
            if picking { app.ui.mediaPicked.formSymmetricDifference([item.id]); return }
            // 图片、视频都在大图里看。地址不是本站中转的（看不了）就回到那条消息
            if let v = MediaGallery.viewing(item, in: chat, app) { app.ui.viewer = v } else { app.locate(item.seq, in: chat) }
        } label: {
            InfoThumb(item: item, picking: picking).flies(MediaGallery.spot(item, in: chat), corner: 0)
                .scaleEffect(on ? Motion.scale(0.92) : 1)
                .overlay(alignment: .topTrailing) { if picking { PickCircle(on: on).padding(6).transition(Motion.appear(.scale(scale: 0.5))) } }
                .contentShape(.rect)
        }
        .buttonStyle(.plain).help(picking ? "" : (item.video ? "播放" : "点开看大图") + (from.map { "（来自 \($0)）" } ?? "")).accessibilityLabel(item.video ? "视频" : "图片").accessibilityAddTraits(on ? .isSelected : [])
        .animation(Motion.row, value: on).animation(Motion.row, value: picking)
        .contextMenu {
            Button { InfoMediaActions.locate(item, in: chat, app) } label: { Label("回到这条消息", systemImage: "text.bubble") }
            Button { InfoMediaActions.forward([item], in: chat, app) } label: { Label("转发", systemImage: "arrowshape.turn.up.right") }
            Button { InfoMediaActions.save([item], app) } label: { Label("存到「下载」", systemImage: "arrow.down.to.line") }
            Button { InfoMediaActions.copyLink(item, app) } label: { Label("复制链接", systemImage: "link") }
            if pickable { Button { app.ui.mediaPicking = true; app.ui.mediaPicked.insert(item.id) } label: { Label("选择", systemImage: "checkmark.circle") } }
            Divider()
            Button(role: .destructive) { InfoMediaActions.hide([item], in: chat, app) } label: { Label("在本机删除", systemImage: "trash") }
        }
    }
}

/// 多选的圆勾
private struct PickCircle: View {
    let on: Bool
    var body: some View {
        ZStack {
            Circle().fill(.black.opacity(0.25)); Circle().strokeBorder(.white, lineWidth: 1.5)
            if on { ZStack { Circle().fill(Theme.accentSolid); Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white) }.overlay(Circle().strokeBorder(.white, lineWidth: 1.5)).transition(Motion.appear(.scale(scale: 0.5))) }
        }.frame(width: 22, height: 22).shadow(color: .black.opacity(0.2), radius: 2, y: 1)
    }
}

/// 一张方图；视频中间有播放标记，左上角是时长
private struct InfoThumb: View {
    @Environment(AppModel.self) private var app
    let item: Contacts.Media
    /// 正在多选：点哪儿都是选，正中的重取箭头不接
    var picking = false
    var body: some View {
        let path = app.store.mediaPath(item.thumb)
        Color.clear.aspectRatio(1, contentMode: .fit)
            .overlay { RemoteImage(path: path, ringed: true) { SoftBase(path: app.store.mediaPath(item.small), fetch: false) { ZStack { Theme.chip; if path == nil || item.video { Image(systemName: item.video ? "video" : "photo").font(.system(size: 20)).foregroundStyle(Theme.faint) } } } } }
            .clipped()
            .overlay { if let path, !item.video { MediaRing(path: path, side: LoadRing.small, quiet: true).id(path).allowsHitTesting(!picking) } }
            .overlay { if item.video { Image(systemName: "play.fill").font(.system(size: 14)).foregroundStyle(.white).offset(x: 1).frame(width: 36, height: 36).background(.black.opacity(0.5), in: .circle) } }
            .overlay(alignment: .topLeading) { if item.video, item.seconds > 0 { Text(PieceFormat.clock(item.seconds)).font(.system(size: 10).monospacedDigit()).foregroundStyle(.white).padding(.horizontal, 5).frame(height: 16).background(.black.opacity(0.6), in: .rect(cornerRadius: 8)).padding(5) } }
            .contentShape(.rect)
    }
}

/// 多选时底下浮着的那一条
struct InfoPickBar: View {
    @Environment(AppModel.self) private var app
    let chat: String, shelf: InfoShelf
    static let height: CGFloat = 54, bottom: CGFloat = 14
    var body: some View {
        let ui = app.ui, l = shelf.media.filter { ui.mediaPicked.contains($0.id) }, none = l.isEmpty
        HStack(spacing: 4) {
            Text(verbatim: none ? "点图片，或者按住拖过去选" : "已选 \(l.count) 个").font(.system(size: 13, weight: .medium)).monospacedDigit().foregroundStyle(none ? Theme.muted : Theme.text).lineLimit(1).padding(.leading, 8)
            Spacer(minLength: 12)
            key("arrowshape.turn.up.right", "转发", none) { InfoMediaActions.forward(l, in: chat, app) }
            key("arrow.down.to.line", "存到「下载」", none) { InfoMediaActions.save(l, app) }
            key("trash", "在本机删除", none) { InfoMediaActions.hide(l, in: chat, app) }
            Rectangle().fill(Theme.line2).frame(width: 0.5, height: 22).padding(.horizontal, 4)
            key("xmark", "退出多选（Esc）", false) { withAnimation(Motion.row) { ui.stopPicking() } }
        }
        .padding(.horizontal, 10).frame(width: 400, height: Self.height).glassPanel(Self.height / 2)
        .padding(.bottom, Self.bottom)
        .transition(Motion.appear(.move(edge: .bottom)))
    }
    private func key(_ icon: String, _ help: String, _ off: Bool, _ run: @escaping () -> Void) -> some View {
        IconButton(icon: icon, help: help, size: 36, glyph: 15, action: run).disabled(off).opacity(off ? 0.35 : 1)
    }
}
