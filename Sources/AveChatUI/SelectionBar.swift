import SwiftUI
import ChatCore

/// 多选时顶替输入框的那一条：已选几条、复制、收藏、在本机删除、转发、取消
struct SelectionBar: View {
    @Environment(AppModel.self) private var app
    let chat: String
    /// 「确认删除」的实底红：深浅色都要压得住白字（Theme.crit 在深色下是浅红，只适合当字色）
    static let dangerFill = Color(red: 0.80, green: 0.25, blue: 0.21)
    /// 删除要再点一次才做（按 Delete 也走它，所以记在外面）
    private var confirming: Bool { MenuCenter.shared.confirming }

    var body: some View {
        let ms = MenuActions.chosen(chat, app), n = ms.count, pics = MenuActions.pictures(ms).count
        // 聊天区窄的时候（窗口缩到最小）带字的按钮放不下、又压不扁，会把整个窗口撑宽：这时换成只有图标的一排
        ViewThatFits(in: .horizontal) { row(n, pics, compact: false); row(n, pics, compact: true) }
        .padding(.leading, 8).padding(.trailing, 8).frame(height: 48).glass(Capsule())
        .padding(EdgeInsets(top: 8, leading: 12, bottom: 12, trailing: 12))
        .environment(\.selectionActive, n > 0)
        // 等确认的状态几秒后自己退回去；选的东西变了也退回去
        .task(id: confirming) { if confirming { try? await Task.sleep(for: .seconds(4)); if !Task.isCancelled { MenuCenter.shared.confirming = false } } }
        .onChange(of: app.ui.selection) { MenuCenter.shared.confirming = false }
        .onDisappear { MenuCenter.shared.confirming = false }
    }

    private func row(_ n: Int, _ pics: Int, compact: Bool) -> some View {
        HStack(spacing: 6) {
            IconButton(icon: "xmark", help: "取消多选（Esc）", size: 32) { app.ui.stopSelecting() }
            Text(n == 0 ? "点消息来选择" : "已选 \(n) 条").font(.system(size: 13.5, weight: .medium)).foregroundStyle(n == 0 ? Theme.onGlassMuted : Theme.text).monospacedDigit().lineLimit(1)
            Spacer(minLength: 8)
            pill("复制", "doc.on.doc", compact, help: "按时间顺序复制成文字（⌘C）") { MenuActions.copySelection(chat, app) }
            if pics > 0 { pill("存图片", "square.and.arrow.down", compact, help: "把选中的 \(pics) 张图片存到「下载」") { MenuActions.savePictures(chat, app) } }
            pill("收藏", "bookmark", compact, help: "收藏（仅本机，别人看不到）") { MenuActions.saveSelection(chat, app) }
            // 等确认的那一下字不能省：只剩图标的时候也写「确认」
            pill(confirming ? (compact ? "确认" : "确认删除 \(n) 条") : "在本机删除", "trash", compact && !confirming, tone: Theme.crit, filled: confirming, help: "只在这台电脑上不再显示，群里的消息还在") {
                MenuActions.askHide(chat, app)
            }
            pill("转发", "arrowshape.turn.up.right.fill", compact, tone: .white, filled: true, fill: Theme.accentSolid, help: "转发到别的会话") { MenuActions.forwardSelection(chat, app) }
        }
    }

    private func pill(_ title: String, _ icon: String, _ bare: Bool, tone: Color = Theme.text, filled: Bool = false, fill: Color = SelectionBar.dangerFill, help: String, _ act: @escaping () -> Void) -> some View {
        SelectionPill(title: title, icon: icon, bare: bare, tone: filled ? .white : tone, fill: filled ? fill : nil, help: help, action: act)
    }
}

private struct SelectionActiveKey: EnvironmentKey { static let defaultValue = true }
private extension EnvironmentValues { var selectionActive: Bool { get { self[SelectionActiveKey.self] } set { self[SelectionActiveKey.self] = newValue } } }

/// 多选条上的一个按钮：图标 + 字。没选中任何消息时是灰的
private struct SelectionPill: View {
    let title: String, icon: String
    /// 只画图标（地方不够时）：名字还在悬停提示和朗读里
    var bare = false
    let tone: Color
    var fill: Color? = nil
    let help: String
    let action: () -> Void
    @Environment(\.selectionActive) private var enabled
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) { Image(systemName: icon).font(.system(size: 12, weight: .medium)); if !bare { Text(title).font(.system(size: 13, weight: .regular)).lineLimit(1).fixedSize() } }
                .foregroundStyle(tone).padding(.horizontal, 12).frame(height: 32)
                .background(fill ?? (GlassLook.native ? (hover ? Theme.onGlassHover : .clear) : Theme.text.opacity(hover ? 0.11 : 0.06)), in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(.plain).disabled(!enabled).opacity(enabled ? 1 : 0.4).onHover { hover = $0 }.help(bare ? "\(title)：\(help)" : help).accessibilityLabel(title)
    }
}

/// 顶栏下面的置顶消息条：这个群有置顶消息（仅本机）时才出现，没有时不占任何高度。
/// 聊天区的快捷键和「刚在本机删除 · 撤销」的小条也挂在这里：只要开着一个会话，这个条就一直在
struct PinnedBar: View {
    @Environment(AppModel.self) private var app
    let chat: String
    @State private var keys = ChatKeys()
    @State private var outside = OutsideClick()
    /// 下拉列表占的地方（窗口坐标）：点在它外面就收起
    @State private var listFrame = CGRect.zero
    @State private var way = PinWay()
    @Namespace private var space
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let center = MenuCenter.shared
        // 在本机删掉的置顶消息不画（撤销删除后会回来）
        let pins = MenuActions.shownPins(chat, app)
        let listing = center.pinList == chat && !pins.isEmpty
        VStack(spacing: 0) {
            if !pins.isEmpty { bar(pins, listing).transition(.opacity) }
            // 高度为 0 的一条：下拉列表和撤销小条从这里往下挂，盖在消息列表上面，不挤占列表的高度
            Color.clear.frame(height: 0)
                .overlay(alignment: .top) {
                    if let u = center.undo, u.chat == chat, !listing {
                        UndoChip(count: u.seqs.count) { MenuActions.undoHide(app) }.fixedSize().glassID("undo", in: space).padding(.top, 8).transition(.opacity)
                            // 过几秒自己收起（收起以后就不能撤销了）
                            .task(id: u.tick) { try? await Task.sleep(for: .seconds(7)); if center.undo?.tick == u.tick { center.undo = nil } }
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if listing {
                        PinnedList(chat: chat, pins: pins).fixedSize(horizontal: false, vertical: true).glassID("pins", in: space).padding(.top, 6).transition(ConversationLayout.grow(.topTrailing))
                            .background(GeometryReader { g in Color.clear.onAppear { listFrame = g.frame(in: .global) }.onChange(of: g.frame(in: .global)) { _, f in listFrame = f } })
                    }
                }
        }
        // 下拉列表、撤销小条要画在消息列表上面
        .zIndex(1)
        .animation(Motion.pop, value: center.undo)
        .animation(Motion.pop, value: listing)
        .animation(Motion.pop, value: pins.isEmpty)
        .onAppear { keys.attach(app, chat: chat) }
        .onDisappear { keys.detach(); outside.stop(); if center.pinList == chat { center.pinList = nil } }
        // 列表开着时切换深浅色，这一组玻璃不会跟着换（见 glassFollowsLook）：收起列表就好了
        .onChange(of: scheme) { if GlassLook.native, center.pinList == chat { center.pinList = nil } }
        .onChange(of: listing) { _, on in
            // 开着的时候点别处就收起（点「列表」按钮自己会切换，所以按钮那一块不算）
            if on { outside.start(skip: { [listFrame.insetBy(dx: 0, dy: -60)] }) { if center.pinList == chat { center.pinList = nil } } } else { outside.stop() }
        }
    }

    private func bar(_ pins: [Int], _ listing: Bool) -> some View {
        let center = MenuCenter.shared
        let i = PinLogic.index(center.pinIndex[chat], count: pins.count), seq = pins[i]
        let m = app.store.conversations[chat]?.messages.first { $0.seq == seq }
        let seg = PinLogic.segments(count: pins.count, current: i), _ = way.look(at: i)
        let pic = m.flatMap { $0.recalled ? nil : MenuBuilder.media($0) }.flatMap(Self.thumb).flatMap { app.store.mediaPath($0) }
        return HStack(spacing: 4) {
            Button {
                app.jump(to: seq, in: chat)
                center.pinIndex[chat] = PinLogic.next(i, count: pins.count)
            } label: {
                HStack(spacing: 10) {
                    PinMarks(total: seg.total, lit: seg.lit)
                    if let pic { RemoteImage(path: pic) { Theme.chip }.frame(width: 30, height: 30).clipShape(.rect(cornerRadius: 4)).id(seq).transition(.opacity).accessibilityHidden(true) }
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(pins.count > 1 ? "置顶消息 \(i + 1)/\(pins.count)" : "置顶消息").font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.accentInk).monospacedDigit().contentTransition(.numericText())
                            Tag.local
                        }
                        // 换一条时旧的往走的方向移出一行高、边走边淡，新的在原处淡进来；移出这一行的裁掉
                        ZStack(alignment: .leading) {
                            Text(Self.summary(m)).font(.system(size: 13)).foregroundStyle(Theme.text2).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                                .id(seq).transition(.asymmetric(insertion: .opacity, removal: .modifier(active: PinLeave(way: way, gone: true), identity: PinLeave(way: way, gone: false))))
                        }.clipped()
                    }
                    Spacer(minLength: 0)
                }.contentShape(.rect).animation(Motion.reduced ? .easeOut(duration: Motion.Time.fade) : .easeInOut(duration: 0.2), value: seq)
            }.buttonStyle(.plain).help(pins.count > 1 ? "跳到这条消息，再点看上一条置顶" : "跳到这条消息")
            IconButton(icon: "list.bullet", help: "全部置顶消息", size: 30, active: listing) { center.pinList = listing ? nil : chat }
            IconButton(icon: "xmark", help: "取消置顶这一条", size: 30) { app.local.togglePin(chat, seq); app.toast("已取消置顶") }
        }
        .padding(.leading, 14).padding(.trailing, 8).frame(height: 46).glassPanel(14).glassID("pin", in: space)
    }
    private static func thumb(_ p: Piece) -> String? { switch p { case let .image(thumb, _, _, _, _): return thumb; case let .video(cover, _, _, _, _, _): return cover.isEmpty ? nil : cover; default: return nil } }
    /// 置顶条上那一行摘要：消息不在手里（太早，还没取到）就如实写
    static func summary(_ m: ChatMessage?) -> String { m.map { "\($0.name)：\($0.summary.replacingOccurrences(of: "\n", with: " "))" } ?? "较早的消息" }
}

/// 换置顶时往哪边走：换到更早的往下，换到更新的往上。
/// 单独放在一个盒子里：旧的那行离开时用的还是它最后一次画的时候那份参数，只有从外面现取才知道这次往哪边
@MainActor final class PinWay {
    private var last: Int?
    private(set) var down = true
    func look(at i: Int) { if let last, last != i { down = i < last }; last = i }
}
private struct PinLeave: ViewModifier {
    let way: PinWay, gone: Bool
    static let line: CGFloat = 17
    func body(content: Content) -> some View { content.offset(y: gone ? Motion.shift(way.down ? Self.line : -Self.line) : 0).opacity(gone ? 0 : 1) }
}

/// 置顶条最左边的小竖条：底下几段淡的，上面一段亮的跟着滑
struct PinMarks: View {
    let total: Int, lit: Int
    static let height: CGFloat = 30, gap: CGFloat = 2
    static func piece(_ total: Int) -> CGFloat { (height - gap * CGFloat(max(1, total) - 1)) / CGFloat(max(1, total)) }
    static func top(_ total: Int, _ i: Int) -> CGFloat { CGFloat(i) * (piece(total) + gap) }
    var body: some View {
        let h = Self.piece(total)
        VStack(spacing: Self.gap) { ForEach(0..<total, id: \.self) { _ in RoundedRectangle(cornerRadius: 1.25).fill(Theme.accent.opacity(0.28)) } }
            .overlay(alignment: .top) { RoundedRectangle(cornerRadius: 1.25).fill(Theme.accent).frame(height: h).offset(y: Self.top(total, lit)) }
            .frame(width: 2.5, height: Self.height)
    }
}

/// 点「列表」后在置顶条下面展开的全部置顶消息（画在窗口里，不另开系统窗口）
private struct PinnedList: View {
    @Environment(AppModel.self) private var app
    let chat: String, pins: [Int]
    static let rowHeight: CGFloat = 54
    var body: some View {
        let ms = app.store.conversations[chat]?.messages ?? [], t = Timeline()
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) { Text("置顶消息 · \(pins.count) 条").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text); Tag.local; Spacer() }.padding(.horizontal, 14).frame(height: 38)
            Rectangle().fill(Theme.line2).frame(height: 1)
            ScrollView {
                VStack(spacing: 0) {
                    // 最新置顶的在最上面
                    ForEach(Array(pins.enumerated()).reversed(), id: \.element) { i, seq in
                        let m = ms.first { $0.seq == seq }
                        HStack(spacing: 6) {
                            Button { MenuCenter.shared.pinList = nil; MenuCenter.shared.pinIndex[chat] = i; app.jump(to: seq, in: chat) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(m.map { "\($0.name) · \(t.dayLabel($0.sentAt)) \(t.clock($0.sentAt))" } ?? "较早的消息").font(.system(size: 11.5)).foregroundStyle(Theme.muted).lineLimit(1).monospacedDigit()
                                    Text(m.map { $0.summary.replacingOccurrences(of: "\n", with: " ") } ?? "还没有取到，点一下去找").font(.system(size: 13)).foregroundStyle(Theme.text).lineLimit(1)
                                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                            }.buttonStyle(.plain).help("跳到这条消息")
                            IconButton(icon: "pin.slash", help: "取消置顶", size: 28) { app.local.togglePin(chat, seq) }
                        }.padding(.leading, 14).padding(.trailing, 8).frame(height: Self.rowHeight - 1)
                        Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, 14)
                    }
                }
            }
            .scrollIndicators(.never)
            // 高度写死：最多露出 5 条，多的滚动看
            .frame(height: CGFloat(min(pins.count, 5)) * Self.rowHeight)
            Text("置顶只保存在这台电脑上，群里的其他人看不到").font(.system(size: 11.5)).foregroundStyle(Theme.muted).padding(.horizontal, 14).frame(height: 32)
        }.frame(width: 330).glassPanel(14)
    }
}

/// 「已在本机删除 N 条 · 撤销」
private struct UndoChip: View {
    let count: Int
    let undo: () -> Void
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "trash").font(.system(size: 11.5)).foregroundStyle(Theme.muted)
            Text("已在本机删除 \(count) 条，群里的消息还在").font(.system(size: 12.5)).foregroundStyle(Theme.text2).monospacedDigit()
            Button(action: undo) { Text("撤销").font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.accentInk).padding(.horizontal, 10).frame(height: 24).background(Theme.accentSoft, in: .capsule).contentShape(.capsule) }.buttonStyle(.plain).help("恢复显示（⌘Z）")
        }.padding(.leading, 12).padding(.trailing, 5).frame(height: 34).glass(Capsule())
    }
}
