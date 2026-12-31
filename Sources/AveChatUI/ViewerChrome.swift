import SwiftUI
import AppKit
import ChatCore

/// 看大图窗口里画的东西：图在下面那块画布上，这里是来源、按钮、左右箭头、菜单。
/// 上面不放按钮；点空白、Esc、空格关掉。尺寸、颜色照参考图量的
struct MediaViewer: View {
    let model: ViewerModel, canvas: ViewerCanvas, stage: ViewerStage
    @Environment(AppModel.self) private var app
    /// 名字、按钮平时的灰，鼠标放上去变白
    static let name = Color(white: 0.6), icon = Color(white: 0.745)
    static let margin: CGFloat = 80, face: CGFloat = 60, cell: CGFloat = 60, bottom: CGFloat = 46
    var body: some View {
        let m = model
        ZStack(alignment: .topLeading) {
            ViewerCanvasHost(canvas: canvas)
            if m.isVideo, m.landed {
                VideoStage(path: m.item.full, thumb: m.item.thumb, session: m.video, item: m.item).id(m.item.full)
                    .frame(width: m.stage.width, height: m.stage.height).offset(x: m.stage.minX + m.drag, y: m.stage.minY)
            }
            if !m.isVideo { waiting.frame(maxWidth: .infinity, maxHeight: .infinity).padding(.bottom, ViewerMath.strip - 86) }
            HStack(spacing: 0) {
                PageArrow(icon: "chevron.left", title: "上一张", on: m.hasPrev && m.landed) { stage.press(.back, app) }
                Spacer(minLength: 0).allowsHitTesting(false)
                PageArrow(icon: "chevron.right", title: "下一张", on: m.hasNext && m.landed) { stage.press(.forward, app) }
            }.padding(.bottom, ViewerMath.strip).opacity(m.shown ? 1 : 0)
            VStack { Spacer(minLength: 0); strip }.opacity(m.shown ? 1 : 0).allowsHitTesting(m.shown)
            GeometryReader { g in film(g.size) }.opacity(m.shown ? 1 : 0).allowsHitTesting(m.shown)
            if let at = m.menu { menu(at) }
            ConfirmLayer()
        }
        // 提示条在底下那一排上面：主窗口里的那条被这个窗口挡着，看不见
        .overlay(alignment: .bottom) { if let t = app.ui.toast { ToastView(text: t).padding(.bottom, ViewerMath.strip - 12) } }
        .animation(.easeOut(duration: 0.16), value: app.ui.toast)
        .ignoresSafeArea()
        // 图上有字时才跟着鼠标算：什么时候收起来、什么时候再露出来
        .onContinuousHover { if case let .active(p) = $0, !m.caption.isEmpty { m.clock.moved(CaptionClock.spot(p, picture: canvas.rest.rect, height: canvas.bounds.height)) } }
        // 开着的时候来了新图、有图被撤回：张数和左右能不能翻跟着变
        .onChange(of: app.store.conversations[m.item.from.chat]?.messages.count) { stage.recount() }
        .onChange(of: m.video.phase) { stage.videoReady() }
    }

    /// 取得慢才出进度环；取不到写清楚，给一个「再试一次」
    @ViewBuilder private var waiting: some View {
        switch model.phase {
        case .loading: if model.slow { QuietRing(state: app.loader.state(model.item.full), wait: 0).transition(.opacity) }
        case .failed:
            VStack(spacing: 12) {
                Image(systemName: "photo").font(.system(size: 34, weight: .light)).foregroundStyle(.white.opacity(0.7))
                Text("图片没有取到").font(.system(size: 15, weight: .medium)).foregroundStyle(.white)
                PushButton(title: "再试一次") { stage.retry() }
            }.padding(24).background(.black.opacity(0.45), in: .rect(cornerRadius: 20))
        case .ready: EmptyView()
        }
    }

    // ---- 正中的缩略图条、图上的字 ----
    @ViewBuilder private func film(_ s: CGSize) -> some View {
        let m = model, w = m.total > 1 ? FilmMath.width(s.width) : nil, up = Self.bottom + Self.cell + 14
        ZStack(alignment: .bottom) {
            Color.clear.allowsHitTesting(false)
            if let w { ViewerFilm(model: m, width: w).padding(.bottom, Self.bottom + (Self.cell - FilmMath.height) / 2) }
            if !m.caption.isEmpty, m.clock.shown {
                CaptionBox(text: m.caption, clock: m.clock).frame(maxWidth: min(ViewerCaption.wide, s.width - Self.margin * 2)).padding(.bottom, up)
                    .id(m.item.spot).transition(.opacity)
            }
        }.animation(.easeOut(duration: ViewerMath.fade), value: m.clock.shown)
    }

    // ---- 底下那一排 ----
    private var strip: some View {
        let m = model
        return HStack(alignment: .center, spacing: 0) {
            SourceLabel(v: m.item, line: line, open: { ViewerActions.openSource(m.item, app) }, locate: ViewerAction.items(m.item).contains(.locate) ? { stage.choose(.locate) } : nil)
                // 正中有缩略图条时，长名字让着它
                .frame(maxWidth: m.total > 1 && FilmMath.width(canvas.bounds.width) != nil ? FilmMath.side - Self.margin - 12 : nil, alignment: .leading)
            Spacer(minLength: 24)
            HStack(spacing: 0) {
                if !m.isVideo {
                    StripButton(icon: "minus", title: "缩小", lens: true, off: m.zoom <= 1, dims: false) { stage.press(.zoomOut, app) }
                    StripButton(icon: "plus", title: "放大", lens: true, off: m.zoom >= ViewerMath.most || m.phase == .failed) { stage.press(.zoomIn, app) }
                    StripButton(icon: "rotate.left.fill", title: "旋转", size: 15.5, nudge: CGSize(width: -2, height: 1), off: m.phase == .failed) { stage.press(.rotate, app) }
                    Color.clear.frame(width: Self.cell, height: 1).allowsHitTesting(false)
                }
                StripButton(icon: "arrowshape.down.fill", title: "存到「下载」", size: 16.5, nudge: CGSize(width: -0.5, height: 0.5)) { stage.choose(.save) }
                StripButton(icon: "ellipsis", title: "更多", size: 25, nudge: CGSize(width: -0.5, height: 1), lit: m.menu?.up == true) {
                    m.hot = nil; m.asking = nil
                    stage.unaim(); withAnimation(Motion.pop) { m.menu = m.menu == nil ? (CGPoint(x: canvas.bounds.width - Self.margin - Self.cell / 2, y: canvas.bounds.height - Self.bottom - Self.cell - 2), true) : nil }
                }
            }.catchesClicks()
        }
        .padding(.leading, Self.margin).padding(.trailing, Self.margin).padding(.bottom, Self.bottom)
        .frame(maxWidth: .infinity).frame(height: ViewerMath.strip, alignment: .bottom)
        // 放大的图伸到这一排后面时垫一层暗的，不然白图上的灰字看不见
        .background { LinearGradient(stops: [.init(color: .black.opacity(0), location: 0), .init(color: .black.opacity(0.62), location: 0.5), .init(color: .black.opacity(0.78), location: 1)], startPoint: .top, endPoint: .bottom).opacity(m.under ? 1 : 0).animation(.easeInOut(duration: ViewerMath.fade), value: m.under).allowsHitTesting(false) }
    }
    /// 名字下面那一行：什么时候发的、第几张共几张
    private var line: String {
        let m = model, t = Timeline()
        let when = m.item.from.at > 0 ? "\(t.dayLabel(m.item.from.at)) \(t.clock(m.item.from.at))" : ""
        return [when, m.total > 1 ? "第 \(m.index + 1) 张，共 \(m.total) 张" : ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    // ---- 菜单 ----
    @ViewBuilder private func menu(_ at: (at: CGPoint, up: Bool)) -> some View {
        let m = model, l = ViewerAction.items(m.item, qr: m.qr), size = ViewerMenuSize.size(l)
        let r = ViewerMenuSize.place(at.at, size, in: canvas.bounds.size, up: at.up)
        // 点菜单外面只是收起菜单，不关大图
        Color.clear.contentShape(.rect).gesture(DragGesture(minimumDistance: 0).onEnded { _ in stage.shutMenu() })
        VStack(spacing: 0) {
            ForEach(Array(l.enumerated()), id: \.element) { i, a in
                if i > 0, l[i - 1].group != a.group { Rectangle().fill(.white.opacity(0.12)).frame(height: 1).padding(.horizontal, 9).frame(height: ViewerMenuSize.rule) }
                ViewerMenuRow(action: a, video: m.isVideo, hot: m.hot == a, asking: m.asking == a, qr: m.qr) { stage.choose(a) }
                    .onHover { h in if h { m.hot = a; if m.asking != a { m.asking = nil } } else if m.hot == a { m.hot = nil } }
            }
        }
        .padding(ViewerMenuSize.pad).frame(width: size.width, height: size.height)
        .background(Color(white: 0.17).opacity(0.72), in: .rect(cornerRadius: 14, style: .continuous)).glassPanel(14)
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.1), lineWidth: 0.5).allowsHitTesting(false))
        .offset(x: r.minX, y: r.minY)
        .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: UnitPoint(x: min(1, max(0, (at.at.x) / max(1, canvas.bounds.width))), y: min(1, max(0, at.at.y / max(1, canvas.bounds.height)))))))
    }
}

/// 左下角：是谁的、什么时候发的
private struct SourceLabel: View {
    let v: Viewing, line: String
    let open: () -> Void, locate: (() -> Void)?
    @State private var over = false
    @State private var overLine = false
    var body: some View {
        let can = ViewerActions.canOpenSource(v), f = v.from, lit = over && can
        HStack(spacing: 10) {
            Button(action: open) {
                Avatar(name: f.name, key: f.uid.isEmpty ? f.group : f.uid, path: f.avatar, size: MediaViewer.face).opacity(lit ? 1 : 0.7).contentShape(.circle)
            }.buttonStyle(.plain).disabled(!can).onHover { over = $0 }.accessibilityLabel(can ? "打开\(f.name)的资料" : f.name)
            VStack(alignment: .leading, spacing: 4) {
                Button(action: open) { Text(f.name.isEmpty ? v.title : f.name).font(.system(size: 18, weight: .medium)).foregroundStyle(lit ? .white : MediaViewer.name).lineLimit(1).contentShape(.rect) }
                    .buttonStyle(.plain).disabled(!can).onHover { over = $0 }.help(can ? "打开资料" : "")
                if !line.isEmpty {
                    Button { locate?() } label: { Text(line).font(.system(size: 14)).monospacedDigit().foregroundStyle(overLine && locate != nil ? .white : MediaViewer.name).lineLimit(1).contentShape(.rect) }
                        .buttonStyle(.plain).disabled(locate == nil).onHover { overLine = $0 }.help(locate == nil ? "" : "回到这条消息")
                }
            }
        }
        .catchesClicks()
        .animation(.easeInOut(duration: 0.15), value: over).animation(.easeInOut(duration: 0.15), value: overLine)
    }
}
private extension View {
    /// 点在按钮之间的缝里、点了现在不能用的按钮：什么都不做，不当成「点空白」把大图关掉
    func catchesClicks() -> some View { background { Color.clear.contentShape(.rect).onTapGesture {} } }
}
/// 右下角的一个按钮：平时灰，放上去变白，不能用时更暗
private struct StripButton: View {
    let icon: String, title: String
    /// 实心的放大镜：系统符号里没有，用实心圆的加减号配一根短柄拼出来
    var lens = false
    /// nudge：符号自己的留白不匀，挪一点才在格子正中。dims：停用时要不要变暗（没放大时「缩小」照参考图不变暗，只是点了没反应）
    var size: CGFloat = 17, nudge = CGSize.zero, off = false, dims = true, lit = false
    let action: () -> Void
    @State private var over = false
    var body: some View {
        Button { if !off { action() } } label: {
            mark.foregroundStyle((over || lit) && !off ? .white : MediaViewer.icon).opacity(off && dims ? 0.35 : 1)
                .frame(width: MediaViewer.cell, height: MediaViewer.cell).contentShape(.rect)
        }
        .buttonStyle(.plain).disabled(off && dims).onHover { over = $0 }.help(title).accessibilityLabel(title)
        .animation(.easeInOut(duration: 0.15), value: over).animation(.easeInOut(duration: 0.15), value: off)
    }
    @ViewBuilder private var mark: some View {
        if lens {
            ZStack {
                Image(systemName: icon + ".circle.fill").resizable().fontWeight(.light).frame(width: 13.5, height: 13.5).offset(x: -1.9, y: -1.9)
                Capsule().frame(width: 7.5, height: 2.3).rotationEffect(.degrees(45)).offset(x: 5.4, y: 5.4)
            }.frame(width: 17.5, height: 17.5)
        } else { Image(systemName: icon).font(.system(size: size, weight: .bold)).offset(nudge) }
    }
}
/// 左右两边翻页的那一条：平时看不见，鼠标到了才淡出来
private struct PageArrow: View {
    let icon: String, title: String, on: Bool
    let action: () -> Void
    @State private var over = false
    var body: some View {
        Group {
            if on {
                Button(action: action) {
                    Image(systemName: icon).font(.system(size: 24, weight: .medium)).foregroundStyle(.white).shadow(color: .black.opacity(0.5), radius: 3)
                        .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(.rect)
                }.buttonStyle(.plain).opacity(over ? 1 : 0.001).onHover { over = $0 }.help(title).accessibilityLabel(title).onDisappear { over = false }
            } else { Color.clear.allowsHitTesting(false) }
        }.frame(width: ViewerMath.edge).animation(.easeInOut(duration: 0.25), value: over)
    }
}
private struct ViewerMenuRow: View {
    let action: ViewerAction, video: Bool, hot: Bool, asking: Bool, qr: QRCode?
    let run: () -> Void
    var body: some View {
        let bad = action == .hide
        Button(action: run) {
            HStack(spacing: 10) {
                Image(systemName: action.icon).font(.system(size: 13)).frame(width: 18)
                Text(asking ? "再点一次，在本机删除" : action.title(video: video)).font(.system(size: 13)).lineLimit(1).layoutPriority(1)
                Spacer(minLength: 8)
                if action == .openQR, let q = qr { Text(q.host).font(.system(size: 12)).opacity(0.6).lineLimit(1).truncationMode(.head) }
                if !action.shortcut.isEmpty { Text(action.shortcut).font(.system(size: 12)).opacity(0.55) }
            }
            .foregroundStyle(bad ? (hot ? .white : Color(red: 1, green: 0.42, blue: 0.4)) : .white)
            .padding(.horizontal, 9).frame(height: ViewerMenuSize.row)
            .background(hot ? (bad ? Theme.crit : Theme.accent) : .clear, in: .rect(cornerRadius: 8, style: .continuous)).contentShape(.rect)
        }.buttonStyle(.plain).help(action == .openQR || action == .copyQR ? String((qr?.text ?? "").prefix(300)) : "")
    }
}
