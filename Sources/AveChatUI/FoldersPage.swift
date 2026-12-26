import SwiftUI
import AppKit
import ChatCore

/// 「聊天分组」页：从右边滑进来盖满内容区（见 PageSlide.swift）。左下角按钮、设置里的「聊天分组」打开的都是它。
/// 从上到下：插图和说明、自定义分组（拖动排序）、推荐、显示分组标签、分组栏放哪
struct FoldersPage: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var still
    let back: () -> Void
    var body: some View {
        let set = app.settings, folders = app.local.data.folders, top = set.foldersOnTop
        CoverFrame(title: "聊天分组") { back() } trailing: { EmptyView() } content: {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(spacing: 10) {
                        FolderArt().frame(width: 104, height: 98)
                        VStack(spacing: 4) {
                            Text("把会话归到不同的分组里，在\(top ? "会话列表上面" : "左边一栏")快速切换。").font(.system(size: 13.5)).foregroundStyle(Theme.text2)
                            Text("只保存在这台电脑上：别人看不到，换一台电脑也没有。").font(.system(size: 12)).foregroundStyle(Theme.muted)
                        }.multilineTextAlignment(.center)
                    }.frame(maxWidth: .infinity)

                    SettingsSection(title: "分组", footer: folders.count > 1 ? "拖动可以改顺序，右键可以删除。" : folders.isEmpty ? "" : "右键可以删除。") { FolderRows() }

                    if !folders.contains(where: { $0.kind == .unread }) {
                        SettingsSection(title: "推荐") {
                            SettingsRow(title: "未读", detail: "所有会话里没看过的新消息") {
                                PushButton(title: "添加", kind: .main, height: 28, flat: true) { withAnimation(still ? nil : .snappy(duration: 0.28)) { _ = ChatListLogic.addUnread(&app.local.data.folders) } }.accessibilityLabel("添加未读分组")
                            }
                        }.transition(.opacity)
                    }
                    SettingsSection(footer: "会话列表里每个会话带上它所在的分组名。") {
                        SettingsToggle(title: "显示分组标签", isOn: Binding(get: { set.folderTags }, set: { set.folderTags = $0 }))
                    }
                    SettingsSection(title: "分组栏位置", footer: "分组多的时候，放在左边更好找。") {
                        HStack(spacing: 0) {
                            FolderPlace(name: "在上面", top: true, on: top) { FolderActions.place(true, app, still: still) }
                            FolderPlace(name: "在左边", top: false, on: !top) { FolderActions.place(false, app, still: still) }
                        }.padding(.vertical, 16).frame(maxWidth: .infinity)
                    }
                }
                .frame(maxWidth: 640).padding(.horizontal, 28).padding(.top, 2).padding(.bottom, 36).frame(maxWidth: .infinity)
            }.scrollIndicators(.never)
        }.environment(\.settingsPage, "folders")
    }
}

/// 整页的外框：左上角返回、居中的标题、右边可以放一个按钮，下面是内容。标题那一条不跟着滚
struct CoverFrame<Trailing: View, Content: View>: View {
    let title: String
    let back: () -> Void
    @ViewBuilder let trailing: () -> Trailing
    @ViewBuilder let content: () -> Content
    var body: some View {
        content().frame(maxWidth: .infinity, maxHeight: .infinity).floatingTop(Theme.page) {
            Text(title).font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.text).frame(maxWidth: .infinity).frame(height: 52).accessibilityAddTraits(.isHeader)
                .overlay(alignment: .topLeading) { PageBack(action: back) }
                .overlay(alignment: .trailing) { trailing().padding(.trailing, 12) }
        }.background(Theme.page)
    }
}

/// 系统的开关、玻璃按钮第一次用时要现装一遍，会算进这一页（和里面的编辑页）第一次滑进来之前的停顿里（量过，约占六分之一）。
/// 应用开起来、人还没点之前先各建一个扔掉。分两拍，每拍十毫秒左右，正在做的事不会顿
@MainActor enum FoldersWarm {
    private static var done = false
    static func run() async {
        guard GlassLook.native, !done else { return }
        try? await Task.sleep(for: .seconds(1)); if Task.isCancelled || done { return }
        done = true
        build(Toggle("", isOn: .constant(false)).aveSwitch().labelsHidden())
        try? await Task.sleep(for: .milliseconds(200))
        build(PushButton(title: "删除", kind: .remove, height: 36) {})
    }
    private static func build<V: View>(_ v: V) { let h = NSHostingView(rootView: v); h.frame.size = h.fittingSize; h.layoutSubtreeIfNeeded() }
}

/// 自定义分组一行一个，最后一行「新建分组」。按住一行上下拖就能改顺序：拿起来的那行跟着鼠标，别的行让开，松手落到位
struct FolderRows: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var still
    static let row: CGFloat = 46
    /// 手里拖着哪一个、拖了多远
    @State private var held: (id: String, dy: CGFloat)?
    @GestureState private var pressing = false
    private var spring: Animation? { still ? nil : .snappy(duration: 0.26) }

    var body: some View {
        let folders = app.local.data.folders, x = app.chatListInput, groups = app.store.groups
        let from = held.flatMap { h in folders.firstIndex { $0.id == h.id } }
        let to = from.map { ChatListLogic.slot($0, moved: held?.dy ?? 0, row: Self.row, count: folders.count) }
        VStack(spacing: 0) {
            ForEach(Array(folders.enumerated()), id: \.element.id) { i, f in
                row(f, i, from: from, to: to, last: folders.count - 1, count: ChatListLogic.count(f, groups, x))
            }
            FolderAddRow { FolderActions.create(app) }
        }
        // 拖到一半被打断（窗口失去焦点之类）不会有「松手」：晚一拍看还没落下，就放回原处
        .onChange(of: pressing) { _, on in if !on { DispatchQueue.main.async { if held != nil { withAnimation(spring) { held = nil } } } } }
    }
    private func row(_ f: LocalData.Folder, _ i: Int, from: Int?, to: Int?, last: Int, count: Int) -> some View {
        let mine = from == i
        return FolderRow(folder: f, count: count, lifted: mine) { app.ui.openFolders(f.id) }
            .offset(y: shift(i, from: from, to: to, last: last))
            // 手里那一行紧跟鼠标，不带动画；别的行让位时才带
            .animation(mine ? nil : spring, value: to)
            .zIndex(mine ? 1 : 0)
            .highPriorityGesture(drag(f.id))
            .contextMenu {
                Button("编辑") { app.ui.openFolders(f.id) }
                Button("删除", role: .destructive) { FolderActions.askRemove(f, app) }
            }
            .accessibilityAction(named: "上移") { step(f.id, -1) }.accessibilityAction(named: "下移") { step(f.id, 1) }
            .accessibilityAction(named: "删除") { FolderActions.askRemove(f, app) }
            .transition(.opacity)
    }
    /// 这一行现在该偏多少。手里那行跟着鼠标，但不拖出卡片（卡片外面是裁掉的）；别的行让开一格
    private func shift(_ i: Int, from: Int?, to: Int?, last: Int) -> CGFloat {
        guard let from, let to else { return 0 }
        if i != from { return CGFloat(ChatListLogic.gap(i, from: from, to: to)) * Self.row }
        let up = -CGFloat(i) * Self.row - 8, down = CGFloat(last - i) * Self.row + 8
        return min(max(held?.dy ?? 0, up), down)
    }
    private func drag(_ id: String) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .updating($pressing) { _, s, _ in s = true }
            .onChanged { v in held = (id, v.translation.height) }
            .onEnded { v in
                let l = app.local.data.folders
                guard let i = l.firstIndex(where: { $0.id == id }) else { held = nil; return }
                // 换顺序和「手松开」写在同一个动画里：手里那行从现在的位置落下去，别的行本来就让好了位置，不会再动
                withAnimation(spring) { ChatListLogic.place(id, at: ChatListLogic.slot(i, moved: v.translation.height, row: Self.row, count: l.count), &app.local.data.folders); held = nil }
            }
    }
    private func step(_ id: String, _ d: Int) { withAnimation(spring) { ChatListLogic.move(id, by: d, &app.local.data.folders) } }
}

private struct FolderRow: View {
    let folder: LocalData.Folder, count: Int, lifted: Bool
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        let name = ChatListLogic.tidyName(folder.name)
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: folder.icon).symbolVariant(.fill).font(.system(size: 17)).foregroundStyle(Theme.muted).frame(width: 26)
                Text(name).font(.system(size: 13.5)).foregroundStyle(Theme.text).lineLimit(1)
                Spacer(minLength: 8)
                Text("\(count)").font(.system(size: 13).monospacedDigit()).foregroundStyle(Theme.muted)
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.faint)
            }
            .padding(.horizontal, 14).frame(height: 46)
            .background(lifted ? Theme.card : hover ? Theme.hover : .clear)
            .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, 52).opacity(lifted ? 0 : 1) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { hover = $0 }
        .background { if lifted { RoundedRectangle(cornerRadius: 10).fill(Theme.card).shadow(color: .black.opacity(0.22), radius: 9, y: 3) } }
        .accessibilityLabel("\(name)，\(count) 个会话").accessibilityHint("打开编辑")
    }
}
private struct FolderAddRow: View {
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack { Text("新建分组").font(.system(size: 13.5)).foregroundStyle(Theme.accentInk); Spacer(); Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.faint) }
                .padding(.horizontal, 14).frame(height: 46).background(hover ? Theme.hover : .clear).contentShape(.rect)
        }.buttonStyle(.plain).onHover { hover = $0 }
    }
}

/// 分组的新建和删除：分组页、编辑页、右键菜单走同一处
@MainActor enum FolderActions {
    /// 分组栏换到上面 / 左边。换的动画见 RailSlide
    static func place(_ top: Bool, _ app: AppModel, still: Bool) {
        let set = app.settings
        guard set.foldersOnTop != top else { return }
        if still { set.foldersOnTop = top } else { RailSlide.run(in: AppLifecycle.mainWindow) { set.foldersOnTop = top } }
    }
    /// 新建一个，直接进它的编辑页。chats：先放进去的会话
    static func create(_ app: AppModel, chats: [String] = []) {
        let f = LocalData.Folder(name: ChatListLogic.newFolderName(app.local.data.folders), chats: chats)
        app.local.data.folders.append(f); app.ui.newFolder = f.id; app.ui.openFolders(f.id)
    }
    static func askRemove(_ f: LocalData.Folder, _ app: AppModel) {
        Confirm.ask("删除「\(ChatListLogic.tidyName(f.name))」？", "只删这个分组，里面的会话不受影响。", ok: "删除", danger: true) { remove(f.id, app) }
    }
    static func remove(_ id: String, _ app: AppModel) {
        // 正开着它的编辑页：先退回分组页
        if app.ui.pages.last == .folder(id) { app.ui.back() }
        let wasOn = app.ui.folder == id
        // 列表正停在这个分组上：回到「全部」
        if app.ui.folder == id { app.ui.folder = "all" }
        guard let at = app.local.data.folders.firstIndex(where: { $0.id == id }) else { return }
        let f = app.local.data.folders[at]
        withAnimation(Motion.reduced ? nil : .snappy(duration: 0.28)) { _ = ChatListLogic.remove(id, &app.local.data.folders) }
        ListActions.removed(f, at: at, wasOn: wasOn, app)
    }
}

/// 「分组栏位置」的一张示意小图：选中的描主色边、字也用主色
private struct FolderPlace: View {
    let name: String, top: Bool, on: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 9) {
                thumb.frame(width: 136, height: 108, alignment: .top).background(Theme.card).clipShape(.rect(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(on ? Theme.accent : Theme.faint.opacity(0.6), lineWidth: on ? 2 : 1))
                Text(name).font(.system(size: 13, weight: on ? .medium : .regular)).foregroundStyle(on ? Theme.accentInk : Theme.muted)
            }.frame(maxWidth: .infinity).contentShape(.rect)
        }.buttonStyle(.plain).accessibilityLabel("分组栏\(name)").accessibilityAddTraits(on ? .isSelected : [])
    }
    /// 一整张画出来，不用一块块视图去拼：两张拼起来要七八十个小视图，打开这一页时有四分之一的功夫花在排它们上
    private var thumb: some View {
        Canvas { g, size in
            let ink = Theme.faint.opacity(0.55), soft = Theme.accent.opacity(0.28)
            func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ c: Color, round r: CGFloat? = nil) {
                g.fill(Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r ?? min(w, h) / 2), with: .color(c))
            }
            var from: CGFloat = 0, y: CGFloat = 34
            if !top {
                // 左边那一栏是内缩的一块圆角玻璃，和真的一样
                box(4, 4, 25, size.height - 8, Theme.chip, round: 7)
                g.stroke(Path(roundedRect: CGRect(x: 4.25, y: 4.25, width: 24.5, height: size.height - 8.5), cornerRadius: 6.75), with: .color(Theme.line2), lineWidth: 0.5)
                for i in 0..<4 { box(9, 12 + CGFloat(i) * 21, 15, 15, i == 1 ? Theme.accent : soft) }
                from = 29
            }
            let left = from + 9, right = size.width - 9
            box(left, 9, right - left, 15, ink)
            if top {
                // 分组排成一条胶囊，选中的垫一块
                let each = (right - left - 4) / 3
                box(left, 30, right - left, 15, Theme.chip); box(left + 2, 32, each, 11, Theme.accent.opacity(0.16))
                for i in 0..<3 { box(left + 2 + each * (CGFloat(i) + 0.5) - 11, 36, 22, 3.5, i == 0 ? Theme.accent : soft) }
                y = 52
            }
            g.fill(Path(CGRect(x: from, y: y, width: size.width - from, height: 1)), with: .color(ink))
            // 下面几行会话：头像、名字和时间、两行字。最后一行露一半
            for i in 0..<3 {
                let t = y + 9 + CGFloat(i) * 40, x = left + 41
                box(left, t, 32, 32, ink); box(x, t + 4, 24, 3.5, ink); box(right - 10, t + 4, 10, 3.5, ink)
                for d in [14.5, 25] as [CGFloat] { box(x, t + d, right - x, 3.5, ink) }
            }
        }
    }
}

/// 一叠带彩色标签页的牛皮纸文件夹。自己画的，不用外部图片；深色模式里整体压暗一点，不刺眼
struct FolderArt: View {
    @Environment(\.colorScheme) private var scheme
    private func hex(_ h: UInt32) -> Color { Color(red: Double(h >> 16 & 255) / 255, green: Double(h >> 8 & 255) / 255, blue: Double(h & 255) / 255) }
    var body: some View {
        Canvas { g, size in
            // 按 104×98 的稿子画，再缩放到给的大小
            g.scaleBy(x: size.width / 104, y: size.height / 98)
            let edge = hex(0xa36f3a), tabs: [UInt32] = [0xf59a23, 0x4a5cf0, 0xe5383b]
            // 从后往前六张，后面的窄一点、高一点；每张左 / 中 / 右各露一个标签页
            for i in 0..<6 {
                let d = Double(5 - i), left = 5 + d * 1.7, right = 104 - left, y = 3 + Double(i) * 4.7, w = 25.0
                let x = left + 4 + Double(i % 3) * (right - left - 8 - w) / 2
                var tab = Path()
                tab.move(to: CGPoint(x: x, y: y + 9)); tab.addLine(to: CGPoint(x: x + 2.4, y: y + 2.2)); tab.addQuadCurve(to: CGPoint(x: x + 5.4, y: y), control: CGPoint(x: x + 3.2, y: y))
                tab.addLine(to: CGPoint(x: x + w - 5.4, y: y)); tab.addQuadCurve(to: CGPoint(x: x + w - 2.4, y: y + 2.2), control: CGPoint(x: x + w - 3.2, y: y)); tab.addLine(to: CGPoint(x: x + w, y: y + 9)); tab.closeSubpath()
                g.fill(tab, with: .linearGradient(Gradient(colors: [hex(tabs[i % 3]).opacity(0.86), hex(tabs[i % 3])]), startPoint: CGPoint(x: x, y: y), endPoint: CGPoint(x: x, y: y + 8)))
                let sheet = Path(roundedRect: CGRect(x: left, y: y + 5.6, width: right - left, height: 40), cornerRadius: 2.5)
                g.fill(sheet, with: .color(hex(i % 2 == 0 ? 0xe2b176 : 0xd8a467))); g.stroke(sheet, with: .color(edge), lineWidth: 0.8)
            }
            let box = Path(roundedRect: CGRect(x: 3, y: 35, width: 98, height: 60), cornerRadius: 5)
            g.fill(box, with: .linearGradient(Gradient(colors: [hex(0xf0c891), hex(0xdba869)]), startPoint: CGPoint(x: 52, y: 35), endPoint: CGPoint(x: 52, y: 95)))
            g.stroke(box, with: .color(edge), lineWidth: 1.1)
            // 上沿一道亮边、下面两道压痕：看着是一块纸板，不是一个色块
            g.stroke(Path { p in p.move(to: CGPoint(x: 8, y: 37)); p.addLine(to: CGPoint(x: 96, y: 37)) }, with: .color(.white.opacity(0.45)), lineWidth: 1)
            for y in [87.0, 90.5] { g.stroke(Path { p in p.move(to: CGPoint(x: 9, y: y)); p.addLine(to: CGPoint(x: 95, y: y)) }, with: .color(edge.opacity(0.22)), lineWidth: 0.8) }
        }
        .brightness(scheme == .dark ? -0.06 : 0).saturation(scheme == .dark ? 0.92 : 1)
        .accessibilityHidden(true)
    }
}
