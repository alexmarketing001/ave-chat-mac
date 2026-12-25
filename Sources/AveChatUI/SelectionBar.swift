import SwiftUI
import ChatCore

/// 多选时顶替输入框的那一条：已选几条、复制、收藏、在本机删除、转发、取消
struct SelectionBar: View {
    @Environment(AppModel.self) private var app
    let chat: String
    /// 「确认删除」的实底红：深浅色都要压得住白字（Theme.crit 在深色下是浅红，只适合当字色）
    static let dangerFill = Color(red: 0.80, green: 0.25, blue: 0.21)
    /// 删除要再点一次才做
    @State private var confirming = false

    var body: some View {
        let n = MenuActions.chosen(chat, app).count
        // 聊天区窄的时候（旁边开着群资料）带字的按钮放不下、又压不扁，会把整个窗口撑宽：这时换成只有图标的一排
        ViewThatFits(in: .horizontal) { row(n, compact: false); row(n, compact: true) }
        .padding(.leading, 8).padding(.trailing, 8).frame(height: 48).glass(Capsule())
        .padding(EdgeInsets(top: 8, leading: 16, bottom: 12, trailing: 16))
        .environment(\.selectionActive, n > 0)
        // 等确认的状态几秒后自己退回去；选的东西变了也退回去
        .task(id: confirming) { if confirming { try? await Task.sleep(for: .seconds(4)); confirming = false } }
        .onChange(of: app.ui.selection) { confirming = false }
    }

    private func row(_ n: Int, compact: Bool) -> some View {
        HStack(spacing: 6) {
            IconButton(icon: "xmark", help: "取消多选（Esc）", size: 32) { app.ui.stopSelecting() }
            Text(n == 0 ? "点消息来选择" : "已选 \(n) 条").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(n == 0 ? Theme.muted : Theme.text).monospacedDigit().lineLimit(1)
            Spacer(minLength: 8)
            pill("复制", "doc.on.doc", compact, help: "按时间顺序复制成文字（⌘C）") { MenuActions.copySelection(chat, app) }
            pill("收藏", "bookmark", compact, help: "收藏（仅本机，别人看不到）") { MenuActions.saveSelection(chat, app) }
            // 等确认的那一下字不能省：只剩图标的时候也写「确认」
            pill(confirming ? (compact ? "确认" : "确认删除 \(n) 条") : "在本机删除", "trash", compact && !confirming, tone: Theme.crit, filled: confirming, help: "只在这台电脑上不再显示，群里的消息还在") {
                if confirming { MenuActions.hideSelection(chat, app) } else { confirming = true }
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
            HStack(spacing: 5) { Image(systemName: icon).font(.system(size: 12, weight: .medium)); if !bare { Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1).fixedSize() } }
                .foregroundStyle(tone).padding(.horizontal, 12).frame(height: 32)
                .background(fill ?? Theme.text.opacity(hover ? 0.11 : 0.06), in: .capsule).contentShape(.capsule)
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

    var body: some View {
        let center = MenuCenter.shared
        // 在本机删掉的置顶消息不画（撤销删除后会回来）
        let pins = MenuActions.shownPins(chat, app)
        let listing = center.pinList == chat && !pins.isEmpty
        VStack(spacing: 0) {
            if !pins.isEmpty { bar(pins, listing) }
            // 高度为 0 的一条：下拉列表和撤销小条从这里往下挂，盖在消息列表上面，不挤占列表的高度
            Color.clear.frame(height: 0)
                .overlay(alignment: .top) {
                    if let u = center.undo, u.chat == chat, !listing {
                        UndoChip(count: u.seqs.count) { MenuActions.undoHide(app) }.fixedSize().padding(.top, 8).transition(.opacity)
                            // 过几秒自己收起（收起以后就不能撤销了）
                            .task(id: u.tick) { try? await Task.sleep(for: .seconds(7)); if center.undo?.tick == u.tick { center.undo = nil } }
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if listing {
                        PinnedList(chat: chat, pins: pins).fixedSize(horizontal: false, vertical: true).padding(.trailing, 12).padding(.top, 4).transition(.opacity)
                            .background(GeometryReader { g in Color.clear.onAppear { listFrame = g.frame(in: .global) }.onChange(of: g.frame(in: .global)) { _, f in listFrame = f } })
                    }
                }
        }
        // 下拉列表、撤销小条要画在消息列表上面
        .zIndex(1)
        .animation(.easeOut(duration: 0.16), value: center.undo)
        .animation(.easeOut(duration: 0.14), value: listing)
        .onAppear { keys.attach(app, chat: chat) }
        .onDisappear { keys.detach(); outside.stop(); if center.pinList == chat { center.pinList = nil } }
        .onChange(of: listing) { _, on in
            // 开着的时候点别处就收起（点「列表」按钮自己会切换，所以按钮那一块不算）
            if on { outside.start(skip: { [listFrame.insetBy(dx: 0, dy: -60)] }) { if center.pinList == chat { center.pinList = nil } } } else { outside.stop() }
        }
    }

    private func bar(_ pins: [Int], _ listing: Bool) -> some View {
        let center = MenuCenter.shared
        let i = PinLogic.index(center.pinIndex[chat], count: pins.count), seq = pins[i]
        let m = app.store.conversations[chat]?.messages.first { $0.seq == seq }
        let seg = PinLogic.segments(count: pins.count, current: i)
        return HStack(spacing: 4) {
            Button {
                app.jump(to: seq, in: chat)
                center.pinIndex[chat] = PinLogic.next(i, count: pins.count)
            } label: {
                HStack(spacing: 10) {
                    VStack(spacing: 2) { ForEach(0..<seg.total, id: \.self) { k in RoundedRectangle(cornerRadius: 1.25).fill(Theme.accent.opacity(k == seg.lit ? 1 : 0.28)).frame(width: 2.5) } }.frame(height: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(pins.count > 1 ? "置顶消息 \(i + 1)/\(pins.count)" : "置顶消息").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.accentInk).monospacedDigit()
                            Tag.local
                        }
                        Text(Self.summary(m)).font(.system(size: 13)).foregroundStyle(Theme.text2).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }.contentShape(.rect)
            }.buttonStyle(.plain).help(pins.count > 1 ? "跳到这条消息，再点看上一条置顶" : "跳到这条消息")
            IconButton(icon: "list.bullet", help: "全部置顶消息", size: 30, active: listing) { center.pinList = listing ? nil : chat }
            IconButton(icon: "xmark", help: "取消置顶这一条", size: 30) { app.local.togglePin(chat, seq); app.toast("已取消置顶") }
        }
        .padding(.leading, 14).padding(.trailing, 8).frame(height: 46).glass(RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 2)
    }
    /// 置顶条上那一行摘要：消息不在手里（太早，还没取到）就如实写
    static func summary(_ m: ChatMessage?) -> String { m.map { "\($0.name)：\($0.summary.replacingOccurrences(of: "\n", with: " "))" } ?? "较早的消息" }
}

/// 点「列表」后在置顶条下面展开的全部置顶消息（画在窗口里，不另开系统窗口）
private struct PinnedList: View {
    @Environment(AppModel.self) private var app
    let chat: String, pins: [Int]
    static let rowHeight: CGFloat = 54
    var body: some View {
        let ms = app.store.conversations[chat]?.messages ?? [], t = Timeline()
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) { Text("置顶消息 · \(pins.count) 条").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text); Tag.local; Spacer() }.padding(.horizontal, 14).frame(height: 38)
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
        }.frame(width: 330).glass(RoundedRectangle(cornerRadius: 14))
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
            Button(action: undo) { Text("撤销").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.accentInk).padding(.horizontal, 10).frame(height: 24).background(Theme.accentSoft, in: .capsule).contentShape(.capsule) }.buttonStyle(.plain).help("恢复显示（⌘Z）")
        }.padding(.leading, 12).padding(.trailing, 5).frame(height: 34).glass(Capsule())
    }
}
