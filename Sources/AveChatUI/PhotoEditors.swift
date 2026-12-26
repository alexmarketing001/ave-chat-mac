import SwiftUI
import AppKit

/// 裁剪、涂画的外框：标题一行、中间是图、下面是工具，最下面「取消」「完成」。窗口小的时候图那一块先让，工具一行放不下就折成两行
private struct EditorFrame<Stage: View, Tools: View, More: View>: View {
    @Environment(AppModel.self) private var app
    let title: String
    var busy = false, changed = false
    let cancel: () -> Void, ok: () -> Void
    /// 给的是图最多能画多大
    @ViewBuilder let stage: (CGSize) -> Stage
    @ViewBuilder let tools: () -> Tools
    /// 靠右的那几个（重来、撤、清空）
    @ViewBuilder let more: () -> More
    var body: some View {
        VStack(spacing: 0) {
            Text(title).font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.text).frame(height: PhotoSheet.bar).accessibilityAddTraits(.isHeader)
            GeometryReader { g in stage(EditorSize.room(g.size)).frame(width: g.size.width, height: g.size.height) }
                .frame(minHeight: 160, idealHeight: EditorSize.stage.height + EditorSize.gap, maxHeight: EditorSize.stage.height + EditorSize.gap).background(Theme.text.opacity(0.06))
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) { tools(); Spacer(minLength: 12); more() }.frame(height: 52)
                VStack(spacing: 8) { tools(); more() }.padding(.vertical, 10)
            }.padding(.horizontal, 16)
            HStack(spacing: 10) {
                PushButton(title: "取消", height: 34, wide: true, action: cancel).keyboardShortcut(.cancelAction).help("不改了（Esc）")
                PushButton(title: busy ? "正在保存…" : "完成", kind: .main, height: 34, wide: true, disabled: busy || !changed, action: ok).keyboardShortcut(.defaultAction)
            }.padding(.horizontal, 16).padding(.bottom, 16)
        }
        // 老系统的弹窗不会自己跟着窗口收窄，照着窗口现在多宽给
        .sheetWidth(GlassLook.native ? PhotoSheet.wide : EditorSize.wide(window: app.ui.frame.window))
    }
}
enum EditorSize {
    /// 图最大画多大；上下、左右一共留多少边
    static let stage = CGSize(width: 532, height: 380), gap: CGFloat = 24, side: CGFloat = 48
    static func room(_ s: CGSize) -> CGSize { CGSize(width: min(stage.width, max(1, s.width - side)), height: min(stage.height, max(1, s.height - gap))) }
    /// 0 = 还没量到窗口
    static func wide(window w: CGFloat) -> CGFloat { w > 0 ? min(PhotoSheet.wide, w - 40) : PhotoSheet.wide }
    static func fit(_ i: CGSize, in stage: CGSize) -> CGSize { guard i.width > 0, i.height > 0 else { return .zero }; let k = min(stage.width / i.width, stage.height / i.height); return CGSize(width: (i.width * k).rounded(), height: (i.height * k).rounded()) }
}

/// 裁剪：拖四角、四边、整个挪；左转 90 度；几种固定的比例
struct PhotoCrop: View {
    let image: PendingImage
    /// nil = 不改了
    let done: (Data?) -> Void
    @State private var base: CGImage?
    @State private var shown: CGImage?
    @State private var turns = 0
    @State private var box = CropBox.whole
    @State private var ratio = "free"
    @State private var from: (box: CGRect, grip: CropBox.Grip)?
    @State private var busy = false
    static let ratios: [(id: String, name: String, value: CGFloat?)] = [("free", "随意", nil), ("1", "1:1", 1), ("43", "4:3", 4.0 / 3), ("34", "3:4", 3.0 / 4), ("169", "16:9", 16.0 / 9)]

    /// 图有多大（像素）。摆在面板里多大由面板给的地方定
    private var pixels: CGSize { shown.map { CGSize(width: $0.width, height: $0.height) } ?? image.thumb.size }
    /// 图上「几分之几」的比例：图本身不是方的，要换算
    private func want(_ id: String) -> CGFloat? { Self.ratios.first { $0.id == id }?.value.map { $0 * pixels.height / max(1, pixels.width) } }

    var body: some View {
        EditorFrame(title: "裁剪", busy: busy, changed: turns % 4 != 0 || box != CropBox.whole, cancel: { done(nil) }, ok: save) { room in
            let size = EditorSize.fit(pixels, in: room)
            ZStack {
                Group { if let shown { Image(decorative: shown, scale: 1).resizable() } else { Image(nsImage: image.thumb).resizable() } }.frame(width: size.width, height: size.height)
                CropCover(box: box, lines: from != nil).frame(width: size.width, height: size.height)
                    // 手势的范围比图大一圈：角正好在图边上时也抓得住
                    .padding(12).contentShape(.rect)
                    .gesture(DragGesture(minimumDistance: 1).onChanged { g in
                        let p = CGPoint(x: g.startLocation.x - 12, y: g.startLocation.y - 12)
                        if from == nil { guard let k = CropBox.grip(p, CGRect(x: box.minX * size.width, y: box.minY * size.height, width: box.width * size.width, height: box.height * size.height)) else { return }; from = (box, k) }
                        if let f = from { box = CropBox.drag(f.box, f.grip, CGSize(width: g.translation.width / size.width, height: g.translation.height / size.height), ratio: want(ratio)) }
                    }.onEnded { _ in from = nil }).firstMouse()
                    .padding(-12)
                    .accessibilityLabel("裁剪框")
            }
        } tools: {
            HStack(spacing: 12) {
                IconButton(icon: "rotate.left", help: "往左转 90 度", size: 34, glyph: 15) { turn() }
                GlassSegments(options: Self.ratios.map { ($0.id, $0.name) }, selection: Binding(get: { ratio }, set: { r in ratio = r; withAnimation(Motion.row) { if let w = want(r) { box = CropBox.fit(w) } } }))
            }
        } more: {
            PushButton(title: "重来", height: 28, disabled: turns % 4 == 0 && box == CropBox.whole) { turns = 0; shown = base; ratio = "free"; withAnimation(Motion.row) { box = CropBox.whole } }
        }
        .task {
            let d = image.data
            let i = await Task.detached(priority: .userInitiated) { PhotoEdit.open(d, side: 1400) }.value
            guard !Task.isCancelled else { return }
            base = i; shown = i.flatMap { PhotoEdit.turned($0, turns) }
        }
    }
    private func turn() {
        guard let base else { return }
        turns = (turns + 1) % 4; shown = PhotoEdit.turned(base, turns)
        // 定了比例的，转过来以后照这个比例重新放；随意的跟着转
        box = want(ratio).map(CropBox.fit) ?? CropBox.turned(box)
    }
    private func save() {
        let d = image.data, t = turns, b = box; busy = true
        Task { let r = await Task.detached(priority: .userInitiated) { PhotoEdit.apply(d, turns: t, crop: b) }.value; busy = false; done(r) }
    }
}
/// 裁剪框外面压暗，框上画边、四个角；拖的时候画三分线
private struct CropCover: View {
    let box: CGRect, lines: Bool
    var body: some View {
        Canvas { c, s in
            let r = CGRect(x: box.minX * s.width, y: box.minY * s.height, width: box.width * s.width, height: box.height * s.height)
            var out = Path(CGRect(origin: .zero, size: s)); out.addRect(r)
            c.fill(out, with: .color(.black.opacity(0.5)), style: FillStyle(eoFill: true))
            if lines {
                var g = Path()
                for k in 1...2 { let x = r.minX + r.width * CGFloat(k) / 3, y = r.minY + r.height * CGFloat(k) / 3; g.move(to: CGPoint(x: x, y: r.minY)); g.addLine(to: CGPoint(x: x, y: r.maxY)); g.move(to: CGPoint(x: r.minX, y: y)); g.addLine(to: CGPoint(x: r.maxX, y: y)) }
                c.stroke(g, with: .color(.white.opacity(0.55)), lineWidth: 0.5)
            }
            let e = r.insetBy(dx: 0.75, dy: 0.75), a = min(18, e.width / 3, e.height / 3), i = r.insetBy(dx: 1.5, dy: 1.5)
            c.stroke(Path(e), with: .color(.white.opacity(0.9)), lineWidth: 1.5)
            var k = Path()
            for (x, y, dx, dy) in [(i.minX, i.minY, a, a), (i.maxX, i.minY, -a, a), (i.minX, i.maxY, a, -a), (i.maxX, i.maxY, -a, -a)] { k.move(to: CGPoint(x: x + dx, y: y)); k.addLine(to: CGPoint(x: x, y: y)); k.addLine(to: CGPoint(x: x, y: y + dy)) }
            c.stroke(k, with: .color(.white), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
        }
    }
}

/// 涂画：选颜色、粗细，直接在图上画；能一笔一笔撤
struct PhotoPaint: View {
    let image: PendingImage
    let done: (Data?) -> Void
    @State private var shown: CGImage?
    @State private var strokes: [PhotoEdit.Stroke] = []
    @State private var now: PhotoEdit.Stroke?
    @State private var color = PhotoPaint.colors[0].v
    @State private var width = PhotoPaint.widths[1]
    @State private var busy = false
    static let colors: [(v: UInt32, name: String)] = [(0xf23b30, "红"), (0xff9f0a, "橙"), (0xffd60a, "黄"), (0x30c95a, "绿"), (0x2f7cf6, "蓝"), (0x111216, "黑"), (0xffffff, "白")]
    static let widths: [CGFloat] = [0.005, 0.01, 0.022]
    private var pixels: CGSize { shown.map { CGSize(width: $0.width, height: $0.height) } ?? image.thumb.size }

    var body: some View {
        EditorFrame(title: "涂画", busy: busy, changed: !strokes.isEmpty, cancel: { done(nil) }, ok: save) { room in
            let size = EditorSize.fit(pixels, in: room)
            Group { if let shown { Image(decorative: shown, scale: 1).resizable() } else { Image(nsImage: image.thumb).resizable() } }
                .frame(width: size.width, height: size.height)
                // 画完的一层不跟着鼠标重画，正在画的那一笔单独一层
                .overlay { InkLayer(strokes: strokes) }.overlay { InkLayer(strokes: now.map { [$0] } ?? []) }.clipped()
                .contentShape(.rect).gesture(DragGesture(minimumDistance: 0).onChanged { g in
                    let p = CGPoint(x: g.location.x / size.width, y: g.location.y / size.height)
                    if now == nil { now = .init(color: color, width: width, points: [p]) } else if let l = now?.points.last, hypot((p.x - l.x) * size.width, (p.y - l.y) * size.height) >= 2 { now?.points.append(p) }
                }.onEnded { _ in if let s = now { strokes.append(s) }; now = nil }).firstMouse()
                .accessibilityLabel("在图上画")
        } tools: {
            HStack(spacing: 7) {
                ForEach(Self.colors, id: \.v) { c in
                    let on = color == c.v
                    Button { color = c.v } label: {
                        Circle().fill(Color(cgColor: PhotoEdit.color(c.v))).overlay(Circle().strokeBorder(.primary.opacity(0.28), lineWidth: 1)).padding(on ? 4 : 2)
                            .overlay { Circle().strokeBorder(Theme.accent, lineWidth: on ? 2 : 0) }.frame(width: 26, height: 26).contentShape(.circle)
                    }.buttonStyle(.press(0.9)).animation(Motion.small, value: on).help(c.name).accessibilityLabel(c.name).accessibilityAddTraits(on ? .isSelected : [])
                }
                Rectangle().fill(Theme.line2).frame(width: 1, height: 20).padding(.horizontal, 4)
                ForEach(Array(Self.widths.enumerated()), id: \.offset) { i, w in
                    let on = width == w, name = ["细", "中", "粗"][i]
                    Button { width = w } label: { Circle().fill(on ? Theme.accent : Theme.text2).frame(width: [5, 9, 14][i], height: [5, 9, 14][i]).frame(width: 28, height: 28).background(on ? Theme.accentSoft : .clear, in: .circle).contentShape(.circle) }
                        .buttonStyle(.press(0.9)).help(name).accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        } more: {
            HStack(spacing: 7) {
                IconButton(icon: "arrow.uturn.backward", help: "撤掉上一笔（⌘Z）", size: 32, glyph: 14) { if !strokes.isEmpty { strokes.removeLast() } }.keyboardShortcut("z", modifiers: .command).disabled(strokes.isEmpty).opacity(strokes.isEmpty ? 0.4 : 1)
                PushButton(title: "清空", height: 28, disabled: strokes.isEmpty) { strokes = [] }
            }
        }
        .task { let d = image.data, i = await Task.detached(priority: .userInitiated) { PhotoEdit.open(d, side: 1400) }.value; if !Task.isCancelled { shown = i } }
    }
    private func save() {
        let d = image.data, s = strokes; busy = true
        Task { let r = await Task.detached(priority: .userInitiated) { PhotoEdit.apply(d, strokes: s) }.value; busy = false; done(r) }
    }
}
private struct InkLayer: View, Equatable {
    let strokes: [PhotoEdit.Stroke]
    nonisolated static func == (a: Self, b: Self) -> Bool { a.strokes == b.strokes }
    var body: some View {
        Canvas { c, s in
            for k in strokes { c.stroke(Path(PhotoEdit.path(k.points, in: s)), with: .color(Color(cgColor: PhotoEdit.color(k.color))), style: StrokeStyle(lineWidth: max(1, k.width * max(s.width, s.height)), lineCap: .round, lineJoin: .round)) }
        }.allowsHitTesting(false)
    }
}
