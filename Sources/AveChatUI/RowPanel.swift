import SwiftUI
import AppKit
import ChatCore

/// 从一条消息里点开的面板：合并转发里面的消息、刷屏折叠起来的那几条。
/// 画在窗口里（AppShell 挂了一层 RowPanelLayer），不另开系统窗口；合并转发里再套合并转发就往里走一层，有返回
@MainActor @Observable final class RowPanelState {
    static let shared = RowPanelState()
    enum Page: Equatable {
        case relay(RelayCard, chat: String)
        case repeats([ChatMessage], chat: String)
        /// 挑一天跳过去（见 DayPicker）
        case calendar(chat: String)
        var chat: String { switch self { case let .relay(_, c), let .repeats(_, c), let .calendar(c): return c } }
        var width: CGFloat { if case .calendar = self { return DayPicker.width }; return 480 }
    }
    private(set) var stack: [Page] = []
    func open(_ p: Page) { stack = [p] }
    func push(_ p: Page) { stack.append(p) }
    func back() { if stack.count > 1 { stack.removeLast() } else { stack = [] } }
    func close() { stack = [] }
}

/// 面板的底板：新系统是玻璃，老系统照旧实底
private struct PanelPlate: ViewModifier {
    func body(content: Content) -> some View {
        if GlassLook.native { content.background(Theme.chip.opacity(0.62)).clipShape(.rect(cornerRadius: 24, style: .continuous)).glassPlate(24) }
        else {
            // 阴影只给底板：加在整块内容上的话，里面的字和图也各带一圈
            content.clipShape(.rect(cornerRadius: 16))
                .background { RoundedRectangle(cornerRadius: 16).fill(Theme.card).shadow(color: .black.opacity(0.22), radius: 24, y: 10) }
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.line2, lineWidth: 0.5))
        }
    }
}

struct RowPanelLayer: View {
    @Environment(AppModel.self) private var app
    /// 面板里的内容有多高：内容不多时面板跟着它的高矮走，多了才滚动
    @State private var tall: CGFloat = 120
    private struct Tall: PreferenceKey { static let defaultValue: CGFloat = 0; static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) } }
    var body: some View {
        let state = RowPanelState.shared
        GeometryReader { g in ZStack {
            if let page = state.stack.last {
                // 点面板外面收起。用按钮不用点击手势：按钮最稳，截图脚本也点得动
                Button { state.close() } label: { Color.black.opacity(0.3).contentShape(.rect) }.buttonStyle(.plain).accessibilityLabel("关闭面板").transition(.opacity)
                VStack(spacing: 0) {
                    header(page, depth: state.stack.count)
                    if !GlassLook.native { Rectangle().fill(Theme.line).frame(height: 1) }
                    ScrollView {
                        content(page).padding(16).frame(maxWidth: .infinity, alignment: .leading)
                            .background(GeometryReader { c in Color.clear.preference(key: Tall.self, value: c.size.height) })
                    }
                    .scrollIndicators(.never)
                    .frame(height: min(max(tall, 60), max(160, min(548, g.size.height - 170)))).id(state.stack.count)
                    .onPreferenceChange(Tall.self) { tall = $0 }
                    .sheetWell(16).padding([.horizontal, .bottom], GlassLook.native ? 8 : 0)
                }
                .frame(width: min(page.width, g.size.width - 24))
                .modifier(PanelPlate())
                .transition(Motion.reduced ? .opacity : .opacity.combined(with: .scale(scale: GlassLook.native ? 0.9 : 0.98)))
                // Esc：往回一层，到头了就关。上面还盖着别的层（大图、资料页、右键菜单、确认框）时让给它们：监听谁先被叫到不固定
                .background(KeyCatcher { e in guard e.keyCode == 53, app.ui.sheet == nil, app.ui.viewer == nil, app.ui.pages.isEmpty, app.ui.menu == nil, ConfirmCenter.shared.current == nil else { return false }; state.back(); return true })
                // 换了群，面板里的东西就对不上了
                .onChange(of: app.store.selected) { _, now in if now != page.chat { state.close() } }
            }
        }.frame(width: g.size.width, height: g.size.height) }
        .animation(state.stack.isEmpty ? .easeOut(duration: 0.14) : Motion.pop, value: state.stack.count)
    }

    private func header(_ page: RowPanelState.Page, depth: Int) -> some View {
        let state = RowPanelState.shared
        return HStack(spacing: 8) {
            if depth > 1 { IconButton(icon: "chevron.left", help: "返回上一层", size: 28) { state.back() } }
            VStack(alignment: .leading, spacing: 1) {
                switch page {
                case let .relay(c, _):
                    Text(c.title.isEmpty ? "聊天记录" : c.title).font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
                    Text("合并转发" + (c.count > 0 ? " · \(c.count) 条" : "")).font(.system(size: 12)).foregroundStyle(Theme.muted)
                case let .repeats(ms, _):
                    Text("\(ms.count) 条一样的内容").font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.text)
                    Text("同一段话连着发了很多条，列表里只留了第一条").font(.system(size: 12)).foregroundStyle(Theme.muted)
                case .calendar:
                    Text("跳到某一天").font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.text)
                    Text("去那天的第一条 · 日期按 \(RowTime.zone)").font(.system(size: 12)).foregroundStyle(Theme.muted)
                }
            }
            Spacer()
            IconButton(icon: "xmark", help: "关闭（Esc）", size: 28) { state.close() }
        }.padding(.leading, 16).padding(.trailing, 12).frame(height: 52)
    }

    @ViewBuilder private func content(_ page: RowPanelState.Page) -> some View {
        switch page {
        case let .relay(c, chat):
            VStack(alignment: .leading, spacing: 16) {
                if c.items.isEmpty {
                    if c.truncated { note("套得太深了，里面的不再展开") } else if c.abstracts.isEmpty { note("没有内容") }
                    // 只带了摘要（「昵称: 内容」）没带原文的：照摘要画
                    ForEach(Array(c.abstracts.enumerated()), id: \.offset) { Text($0.element).font(TextFace.font(Theme.textSize)).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true) }
                }
                ForEach(Array(c.items.enumerated()), id: \.offset) { _, it in
                    item(name: it.name, key: it.sender.isEmpty ? it.name : it.sender, time: RowTime.full(Double(it.time))) {
                        if it.pieces.isEmpty { note("[空消息]") }
                        ForEach(Array(it.pieces.enumerated()), id: \.offset) { _, p in
                            let ctx = PieceContext(chat: chat, title: it.name, inPanel: true, sender: it.sender, at: Int(it.time))
                            if p.isMedia { MediaPiece(piece: p, ctx: ctx, corner: 10) } else { PieceView(piece: p, ctx: ctx) }
                        }
                    }
                }
            }
        case let .calendar(chat): DayPicker(chat: chat)
        case let .repeats(ms, _):
            VStack(alignment: .leading, spacing: 14) {
                if let first = ms.first {
                    Text(first.plainText).font(TextFace.font(Theme.textSize)).foregroundStyle(Theme.text2).lineLimit(6).fixedSize(horizontal: false, vertical: true)
                        .padding(10).frame(maxWidth: .infinity, alignment: .leading).background(Theme.chip.opacity(0.7), in: .rect(cornerRadius: 10))
                }
                let line = Timeline()
                ForEach(ms) { m in
                    HStack(spacing: 9) {
                        Button { app.ui.profile = m.senderID } label: { Avatar(name: m.name, key: m.senderID, path: app.store.mediaPath(m.avatarURL), size: 30) }.buttonStyle(.plain)
                        Text(app.name(of: m.senderID, fallback: m.name)).font(.system(size: 13, weight: .medium)).foregroundStyle(NameColor.of(m.senderID)).lineLimit(1)
                        Tag.role(m.role)
                        Spacer()
                        Text(line.clock(m.sentAt)).font(.system(size: 11.5).monospacedDigit()).foregroundStyle(Theme.faint)
                    }
                }
            }
        }
    }
    private func note(_ s: String) -> some View { Text(s).font(.system(size: 13)).foregroundStyle(Theme.muted) }
    private func item<C: View>(name: String, key: String, time: String, @ViewBuilder _ body: () -> C) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Avatar(name: name, key: key, path: nil, size: 30)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    Text(name).font(.system(size: 13, weight: .medium)).foregroundStyle(NameColor.of(key)).lineLimit(1)
                    if !time.isEmpty { Text(time).font(.system(size: 11).monospacedDigit()).foregroundStyle(Theme.faint) }
                }
                body()
            }
        }
    }
}
