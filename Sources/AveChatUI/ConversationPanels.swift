import SwiftUI
import AppKit
import ChatCore

private struct PanelShownKey: EnvironmentKey { static let defaultValue = true }
extension EnvironmentValues {
    /// 小面板出现了没有。出现时玻璃只变大、不调透明度，里面的字淡入：整块一起淡入的话，头一帧玻璃糊不住，后面的消息会和菜单的字叠在一起
    var panelShown: Bool { get { self[PanelShownKey.self] } set { self[PanelShownKey.self] = newValue } }
}
private struct PopPanel: ViewModifier {
    let radius: CGFloat
    @Environment(\.panelShown) private var shown
    func body(content: Content) -> some View { content.animation(.easeOut(duration: 0.2)) { $0.opacity(shown ? 1 : 0) }.background(Theme.chip.opacity(GlassLook.native ? 0.45 : 0), in: .rect(cornerRadius: radius, style: .continuous)).glassPanel(radius) }
}

/// 小面板怎么来、怎么走：从按钮那一点长出来，收起时只淡掉、不缩回去
@MainActor enum PanelGrow {
    static let from: CGFloat = 0.3
    static var come: Animation { Motion.reduced ? .easeOut(duration: Motion.Time.fade) : .spring(duration: 0.4, bounce: 0) }
    static var go: Animation { .easeOut(duration: 0.15) }
    /// 自己带 .grows 的面板用：出现归 .grows 管，这里只管淡出
    static var transition: AnyTransition { .asymmetric(insertion: .identity, removal: .opacity.animation(go)) }
}
/// 浮层从某一点长出来（那个按钮的位置）。自己记着出没出现过，不用外面配动画；收起由外面的淡出管，比出现快
private struct GrowFrom: ViewModifier {
    let anchor: UnitPoint
    @State private var shown = false
    func body(content: Content) -> some View {
        content.scaleEffect(shown ? 1 : Motion.scale(PanelGrow.from), anchor: anchor).environment(\.panelShown, shown).onAppear { withAnimation(PanelGrow.come) { shown = true } }
    }
}
extension View {
    /// 窗口不在最前面时，第一下就能拖：系统默认只有按钮这样，自己写的手势头一下只用来把窗口叫到前面
    @ViewBuilder func firstMouse() -> some View { if #available(macOS 15, *) { allowsWindowActivationEvents(true) } else { self } }
    func grows(from p: UnitPoint) -> some View { modifier(GrowFrom(anchor: p)) }
    /// 压在消息上的小面板：玻璃上垫一层薄灰底，后面的头像颜色不会糊到字和图标上。老系统不垫
    func popPanel(_ radius: CGFloat = 16) -> some View { modifier(PopPanel(radius: radius)) }
}

extension Tag {
    /// 放在玻璃上：灰底的标签换成半透明的底，不然和玻璃混成一片
    @MainActor var onGlass: Tag { GlassLook.native && tone == Theme.muted ? Tag(text: text, tone: tone, fill: Theme.onGlassHover) : self }
}

/// 浮层菜单里的一行：图标 + 名字 + 右边的小标签（仅本机 / 演示）。附件菜单、顶栏的「更多」都用它
struct PanelRow: View {
    enum Mark { case none, local, demo }
    let icon: String, title: String
    var mark: Mark = .none
    var danger = false, disabled = false
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 13.5)).frame(width: 20)
                Text(title).font(.system(size: 13.5)).lineLimit(1)
                Spacer(minLength: 12)
                switch mark { case .local: Tag.local.onGlass; case .demo: Tag.demo; case .none: EmptyView() }
            }
            .foregroundStyle(disabled ? Theme.faint : danger ? Theme.crit : Theme.text)
            .padding(.horizontal, 9).frame(height: 32).background(hover && !disabled ? Theme.onGlassHover : .clear, in: .rect(cornerRadius: 10)).contentShape(.rect)
        }.buttonStyle(.plain).disabled(disabled).onHover { hover = $0 }
    }
}
struct PanelDivider: View { var body: some View { Rectangle().fill(Theme.line2.opacity(0.7)).frame(height: 0.5).padding(.horizontal, 9).padding(.vertical, 4) } }

/// 点附件按钮弹出来的菜单
struct AttachMenu: View {
    let onImages: () -> Void, onQuick: () -> Void
    var onVoice: () -> Void = {}
    let onDemo: (String) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelRow(icon: "photo", title: "图片（一次最多 \(PendingImage.maxCount) 张）", action: onImages)
            PanelRow(icon: "doc", title: "文件", mark: .demo) { onDemo("发文件") }
            PanelRow(icon: "gift", title: "红包", mark: .demo) { onDemo("发红包") }
            PanelRow(icon: "chart.line.uptrend.xyaxis", title: "代币卡片", mark: .demo) { onDemo("发代币卡片") }
            PanelDivider()
            PanelRow(icon: "text.bubble", title: "常用话术", mark: .local, action: onQuick)
            PanelRow(icon: "mic", title: "语音输入", action: onVoice)
            Text("图片也可以直接粘贴，或者拖进聊天区").font(.system(size: 11)).foregroundStyle(Theme.faint).padding(.horizontal, 9).padding(.top, 5).padding(.bottom, 3)
        }.padding(6).frame(width: 244).popPanel()
            // 附件按钮在左下角外面一点
            .grows(from: UnitPoint(x: 20 / 244, y: 1.05))
    }
}

/// 常用话术怎么增删。只存在这台电脑上（app.local.data.quickReplies）
@MainActor enum QuickReplies {
    static let maxCount = 50
    /// 新的一条放最前面；一样的不重复存（挪到最前）；空的、超过一条消息上限的不存。回 nil = 没存，why 是原因
    static func add(_ text: String, to list: [String]) -> (list: [String]?, why: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return (nil, "先写点内容再存") }
        if t.unicodeScalars.count > ChatStore.maxText { return (nil, "一条话术最多 \(ChatStore.maxText) 个字") }
        let rest = list.filter { $0 != t }
        if rest.count >= maxCount { return (nil, "最多存 \(maxCount) 条，先删掉几条") }
        return ([t] + rest, "")
    }
    static func remove(_ text: String, from list: [String]) -> [String] { list.filter { $0 != text } }
}

/// 常用话术面板：点一条填进输入框；能新增、删除
struct QuickReplyPanel: View {
    @Environment(AppModel.self) private var app
    /// 输入框里现在写着的（可以一键存成话术）
    let current: String
    let onPick: (String) -> Void
    @State private var new = ""
    @FocusState private var typing: Bool

    var body: some View {
        let list = app.local.data.quickReplies
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("常用话术").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text)
                Tag.local.onGlass
                Spacer()
                if !list.isEmpty { Text("\(list.count) 条").font(.system(size: 11.5).monospacedDigit()).foregroundStyle(Theme.muted) }
            }.padding(.horizontal, 12).padding(.top, 11).padding(.bottom, 7)
            if list.isEmpty {
                Text("还没有常用话术。把常说的话存在这里，点一下就填进输入框。只保存在这台电脑上。").font(.system(size: 12.5)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 12).padding(.vertical, 10)
            } else {
                ScrollView { VStack(spacing: 1) { ForEach(list, id: \.self) { s in QuickReplyRow(text: s, onPick: { onPick(s) }, onDelete: { app.local.data.quickReplies = QuickReplies.remove(s, from: list) }) } }.padding(.horizontal, 5) }
                    .scrollIndicators(.never).frame(maxHeight: min(CGFloat(list.count) * 45, 225))   // 上面地方不够时矮一点，照样能滚
            }
            Rectangle().fill(Theme.line2.opacity(0.7)).frame(height: 0.5).padding(.top, 5)
            HStack(spacing: 6) {
                TextField("新增一条，回车保存", text: $new).textFieldStyle(.plain).font(.system(size: 13)).focused($typing).onSubmit { save(new) }
                if !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, new.isEmpty {
                    PushButton(title: "存下输入框里的", height: 26) { save(current) }
                } else {
                    PushButton(title: "保存", kind: .main, height: 26, disabled: new.isEmpty) { save(new) }
                }
            }.padding(.leading, 12).padding(.trailing, 8).frame(height: 40)
        }
        .frame(width: 324).popPanel()
        // 话术按钮在输入框里、表情按钮左边
        .grows(from: UnitPoint(x: 1 - 53 / 324, y: 1.05))
    }
    private func save(_ s: String) {
        let r = QuickReplies.add(s, to: app.local.data.quickReplies)
        guard let list = r.list else { app.toast(r.why); return }
        app.local.data.quickReplies = list; new = ""
    }
}

private struct QuickReplyRow: View {
    let text: String
    let onPick: () -> Void, onDelete: () -> Void
    @State private var hover = false
    var body: some View {
        HStack(spacing: 4) {
            Button(action: onPick) { Text(text).font(.system(size: 13)).foregroundStyle(Theme.text).lineLimit(2).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).frame(height: 44).contentShape(.rect) }.buttonStyle(.plain).help("填进输入框")
            // 删除键一直在（颜色淡）：只在鼠标移上去才出现的话，不知道的人找不到
            Button(action: onDelete) { Image(systemName: "trash").font(.system(size: 11.5)).foregroundStyle(hover ? Theme.crit : Theme.faint).frame(width: 26, height: 26).contentShape(.rect) }.buttonStyle(.plain).help("删掉这条").accessibilityLabel("删掉这条")
        }
        .padding(.leading, 8).padding(.trailing, 3).background(hover ? Theme.onGlassHover : .clear, in: .rect(cornerRadius: 11)).onHover { hover = $0 }
    }
}

/// 拖着一张待发的图换位置：拖的那张跟着鼠标，它越过的那几张各让出一格。松手才真的改顺序
struct PendingMove: Equatable {
    static let step: CGFloat = 64 + 8
    var id: UUID, from: Int, count: Int, dx: CGFloat = 0
    /// 现在松手会落在第几个
    var to: Int { min(count - 1, max(0, from + Int((dx / Self.step).rounded()))) }
    /// 第 i 张（按原来的顺序）该挪多少
    func shift(_ i: Int) -> CGFloat {
        if i == from { return dx }
        if to > from, i > from, i <= to { return -Self.step }
        if to < from, i < from, i >= to { return Self.step }
        return 0
    }
    func apply(_ list: [PendingImage]) -> [PendingImage] {
        // 拖着的时候又加了、删了几张：按现在的名单算
        guard let i = list.firstIndex(where: { $0.id == id }) else { return list }
        var l = list; let x = l.remove(at: i); l.insert(x, at: min(l.count, to)); return l
    }
}

/// 输入框里最上面那一排待发的图：能一张张拿掉、拖着换先后。和输入框是同一块玻璃，自己不带底
struct PendingStrip: View {
    let draft: ComposerDraft
    /// 画哪几张：由外面给，不在这里读 draft。全拿掉以后它还要淡出一会儿，读 draft 的话那时已经空了
    let images: [PendingImage]
    let limit: Int
    /// 打开预览窗（裁剪、涂画）
    var open: () -> Void = {}
    @State private var held: PendingMove?
    @GestureState private var pressing = false
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text("待发 \(images.count) 张图片").font(.system(size: 12, weight: .regular)).foregroundStyle(Theme.text2)
                Text("发送时每张压到 \(limit / 1024) KB 以内").font(.system(size: 11.5)).foregroundStyle(Theme.muted).lineLimit(1)
                Spacer(minLength: 6)
                Button(action: open) { Text("编辑").font(.system(size: 11.5)).foregroundStyle(Theme.accentInk).padding(.horizontal, 8).frame(height: 22).background(Theme.accentSoft, in: .capsule) }.buttonStyle(.plain).help("放大看、裁剪、涂画")
                Button { draft.images = [] } label: { Text("全部拿掉").font(.system(size: 11.5)).foregroundStyle(Theme.muted).padding(.horizontal, 8).frame(height: 22).background(Theme.onGlassChosen, in: .capsule) }.buttonStyle(.plain)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(images.enumerated()), id: \.element.id) { i, img in
                        let mine = held?.id == img.id, shift = held?.shift(i) ?? 0
                        Image(nsImage: img.thumb).resizable().aspectRatio(contentMode: .fill).frame(width: 64, height: 64).clipShape(.rect(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.line2.opacity(0.8), lineWidth: 0.5))
                            .overlay(alignment: .topTrailing) {
                                Button { draft.images.removeAll { $0.id == img.id } } label: { Image(systemName: "xmark").font(.system(size: 8.5, weight: .bold)).foregroundStyle(.white).frame(width: 18, height: 18).background(.black.opacity(0.62), in: .circle).contentShape(.circle) }
                                    .buttonStyle(.plain).padding(3).help("不发这张").accessibilityLabel("不发这张")
                            }
                            .onTapGesture(perform: open).help(images.count > 1 ? "\(img.name)（点开能裁剪、涂画，拖动可以换先后）" : "\(img.name)（点开能裁剪、涂画）")
                            .scaleEffect(mine ? Motion.scale(1.06) : 1).shadow(color: .black.opacity(mine ? 0.22 : 0), radius: 6, y: 2).animation(Motion.row, value: mine)
                            // 拖着的那张紧跟鼠标，不带动画；让位的那几张 0.2 秒挪过去
                            .offset(x: shift).animation(mine ? nil : Motion.row, value: shift).zIndex(mine ? 1 : 0)
                            .contentShape(.rect).highPriorityGesture(DragGesture(minimumDistance: 4, coordinateSpace: .global).updating($pressing) { _, s, _ in s = true }.onChanged { g in
                                guard images.count > 1 else { return }
                                if held == nil { held = PendingMove(id: img.id, from: i, count: images.count) }
                                if held?.id == img.id { held?.dx = g.translation.width }
                            }.onEnded { _ in
                                guard let h = held else { return }
                                // 改顺序、去掉偏移在同一段动画里：别的图两样正好抵消、不动，拖着的那张从手里滑进自己的格子
                                withAnimation(Motion.row) { draft.images = h.apply(draft.images); held = nil }
                            }).firstMouse()
                    }
                }.padding(.vertical, 3)
            }.padding(.vertical, -3) // 提起来的那张大一点点，上下各留 3 点免得被滚动区裁掉
        }
        // 拖到一半被打断（窗口失去焦点之类）不会有「松手」：晚一拍看还没落下，就放回原处
        .onChange(of: pressing) { _, on in if !on { DispatchQueue.main.async { if held != nil { withAnimation(Motion.row) { held = nil } } } } }
        .padding(.leading, 14).padding(.trailing, 12).padding(.top, 11).padding(.bottom, 3).frame(maxWidth: .infinity, alignment: .leading)
    }
}
