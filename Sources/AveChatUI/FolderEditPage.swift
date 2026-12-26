import SwiftUI
import AppKit
import ChatCore

/// 一个分组的编辑页：盖在「聊天分组」页上面的第二层。改了马上生效，没有「保存」。
/// 会话可能有几百个：整页是一个懒加载的列表，会话的白卡是一行一行拼出来的，只画看得见的那几行
struct FolderEditPage: View {
    @Environment(AppModel.self) private var app
    let id: String
    /// 搭页面那一刻的样子。删掉以后页面还要滑出去，那一小会儿接着画它
    let start: LocalData.Folder?
    /// 会话按打开那一刻的顺序摆，见 ChatListLogic.keep
    let order: [String]
    let back: () -> Void
    @State private var name: String
    @FocusState private var naming: Bool
    /// 加一次，「按名字找」那个框拿一次焦点
    @State private var find = 0
    private static let list = "folder-chats"

    init(id: String, start: LocalData.Folder?, order: [String], back: @escaping () -> Void) {
        self.id = id; self.start = start; self.order = order; self.back = back
        _name = State(initialValue: start?.name ?? "")
    }
    static func order(_ page: CoverPage, _ app: AppModel) -> [String] {
        guard case let .folder(id) = page else { return [] }
        return ChatListLogic.editOrder(app.store.groups, pinned: app.local.data.pinnedChats, first: Set(app.local.data.folders.first { $0.id == id }?.chats ?? []))
    }
    private var index: Int? { app.local.data.folders.firstIndex { $0.id == id } }

    var body: some View {
        @Bindable var ui = app.ui
        let f = index.map { app.local.data.folders[$0] } ?? start ?? LocalData.Folder(id: id, name: "")
        let q = ChatListLogic.normalized(ui.folderQuery)
        CoverFrame(title: "编辑分组") { back() } trailing: {
            PushButton(title: "删除", kind: .remove, height: 36) { FolderActions.askRemove(f, app) }.help("删除这个分组").accessibilityLabel("删除分组")
        } content: {
            ScrollViewReader { proxy in ScrollView {
                LazyVStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 22) {
                        SettingsSection(title: "名字") {
                            TextField("", text: $name, prompt: Text("分组的名字").foregroundStyle(Theme.faint)).textFieldStyle(.plain).font(.system(size: 14)).foregroundStyle(Theme.text)
                                .focused($naming).onSubmit { naming = false }.accessibilityLabel("分组的名字")
                                // 整个白框都能点：字只有中间那一条
                                .padding(.horizontal, 14).frame(height: 44)
                                .background { Button { naming = true } label: { Color.clear.contentShape(.rect) }.buttonStyle(.plain).focusable(false).accessibilityHidden(true) }
                        }
                        SettingsSection(title: "图标") { icons(f) }
                        if f.kind == .chats { chatsHead(f).id(Self.list) }
                    }
                    if f.kind == .chats { chats(f, q) } else {
                        SettingsNote(icon: "envelope.badge", text: "这个分组按规则算：有没看过的新消息的会话会自己进来，看完就出去。只能改名字和图标，不用挑会话。").padding(.top, 22)
                    }
                }
                .frame(maxWidth: 640).padding(.horizontal, 28).padding(.top, 2).padding(.bottom, 36).frame(maxWidth: .infinity)
            }.scrollIndicators(.never)
            // 从右键「添加会话」来的：直接停在选会话那里。焦点等页面停稳再给，滑的时候给会顿一下
            .onChange(of: ChatListState.shared.addTo, initial: true) { _, to in
                guard to == id, f.kind == .chats else { return }
                ChatListState.shared.addTo = nil
                DispatchQueue.main.async { proxy.scrollTo(Self.list, anchor: .top) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { if ui.pages.last == .folder(id) { find += 1 } }
            } }
        }
        .onAppear {
            ui.folderQuery = ""
            // 刚建的：等页面停下来就能直接打名字。滑的时候不抢焦点，会顿一下
            if ui.newFolder == id { ui.newFolder = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { if ui.pages.last == .folder(id) { naming = true } } }
        }
        .onDisappear { ui.folderQuery = "" }
        .onChange(of: name) { _, v in
            // 输入法拼到一半的拼音不算名字，不写进去
            guard (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return }
            let short = ChatListLogic.clipName(v)
            if short != v { name = short }
            save(short)
        }
        .onChange(of: naming) { _, on in if !on { save(name); name = index.map { app.local.data.folders[$0].name } ?? name } }
    }

    /// 空的、太长的由 tidyName 收拾：分组栏上不会出现一片空白
    private func save(_ v: String) { let n = ChatListLogic.tidyName(v); if let i = index, app.local.data.folders[i].name != n { app.local.data.folders[i].name = n } }

    private func icons(_ f: LocalData.Folder) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 38, maximum: 38), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(ChatListLogic.folderIcons, id: \.self) { icon in
                let on = f.icon == icon
                Button { if let i = index { app.local.data.folders[i].icon = icon } } label: {
                    Image(systemName: icon).symbolVariant(.fill).font(.system(size: 16)).foregroundStyle(on ? .white : Theme.text2).frame(width: 38, height: 38).background(on ? Theme.accentSolid : Theme.chip, in: .rect(cornerRadius: 10)).contentShape(.rect)
                }.buttonStyle(.plain).accessibilityLabel(ChatListLogic.iconName(icon)).accessibilityAddTraits(on ? .isSelected : [])
            }
        }.padding(14)
    }

    private func chatsHead(_ f: LocalData.Folder) -> some View {
        @Bindable var ui = app.ui
        return HStack(spacing: 6) {
            Text("包含的会话").font(.system(size: 12)).foregroundStyle(Theme.muted)
            Text("已选 \(ChatListLogic.count(f, app.store.groups, .init())) 个").font(.system(size: 12).monospacedDigit()).foregroundStyle(Theme.faint)
            Spacer()
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Theme.muted)
                ChatListSearchField(text: $ui.folderQuery, placeholder: "按名字找", focusTick: find, tabs: true, onEscape: { ui.folderQuery = "" }).frame(width: 150, height: 18)
            }.padding(.horizontal, 10).frame(height: 28).background(Theme.card, in: .capsule).overlay(Capsule().strokeBorder(Theme.line, lineWidth: 0.5))
        }.padding(.leading, 14).padding(.bottom, 7)
    }

    @ViewBuilder private func chats(_ f: LocalData.Folder, _ q: String) -> some View {
        let all = ChatListLogic.keep(order, app.store.groups)
        let shown = q.isEmpty ? all : ChatListLogic.search(q, groups: all, people: [], conversations: [:], me: app.store.me).chats
        let has = Set(f.chats), last = shown.last?.id, head = shown.first?.id
        ForEach(shown) { g in
            FolderChatRow(group: g, on: has.contains(g.id), archived: app.local.isArchived(g.id), path: app.store.mediaPath(g.avatarURL), first: g.id == head, last: g.id == last) {
                ChatListLogic.toggle(g.id, in: id, &app.local.data.folders)
            }
        }
        if shown.isEmpty { Text(all.isEmpty ? "还没有会话" : "没有叫「\(q)」的会话").font(.system(size: 13)).foregroundStyle(Theme.muted).frame(maxWidth: .infinity).frame(height: 64).card() }
    }
}

/// 一个会话：勾、头像、名字。整张白卡是由这些行拼起来的，头尾两行带圆角
private struct FolderChatRow: View {
    let group: ChatGroup, on: Bool, archived: Bool, path: String?, first: Bool, last: Bool
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: first ? 14 : 0, bottomLeadingRadius: last ? 14 : 0, bottomTrailingRadius: last ? 14 : 0, topTrailingRadius: first ? 14 : 0)
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 18)).foregroundStyle(on ? Theme.accent : Theme.line2)
                Avatar(name: group.name, key: group.id, path: path, size: 32)
                Text(group.name).font(.system(size: 13.5)).foregroundStyle(Theme.text).lineLimit(1)
                Spacer(minLength: 6)
                if archived { Tag(text: "已归档") }
                if group.isDirect { Tag.demo }
            }
            .padding(.horizontal, 14).frame(height: 48).background(hover ? Theme.hover : Theme.card)
            .overlay(alignment: .bottom) { if !last { Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, 86) } }
            .clipShape(shape).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { hover = $0 }
        .accessibilityElement(children: .ignore).accessibilityLabel(group.name).accessibilityValue(on ? "在分组里" : "不在分组里").accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton).accessibilityAction(.default, action)
    }
}
