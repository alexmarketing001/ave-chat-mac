import SwiftUI
import AppKit
import ChatCore

/// 中间一栏（设置页）：搜索框、账号卡片 + 一组一组的入口。选中的那一页是 app.ui.settingsPage。搜着的时候下面换成结果
struct SettingsList: View {
    @Environment(AppModel.self) private var app
    @State private var query = ""
    @State private var hits: [SettingsHit] = []
    @State private var at = 0
    /// 只剩一列头像
    @Environment(\.listSlim) private var slim
    /// 展开以后把焦点给搜索框、收起时放开；焦点现在在不在它那里
    @State private var focus = 0
    @State private var blur = 0
    @State private var typing = false
    /// 一列头像时点了放大镜：等列表展开、搜索框出来再给焦点
    @State private var wants = false
    var body: some View {
        let searching = !query.trimmingCharacters(in: .whitespaces).isEmpty
        ScrollViewReader { proxy in
            ScrollView { if searching { SettingsResults(hits: hits, query: query, at: at) { open($0) } } else { entries } }
                // 不留系统滚动条的位置：接着鼠标时它会占掉右边一条，内容就偏左了
                .scrollIndicators(.never)
                .floatingTop(Theme.card) { if slim { slimHead } else { VStack(spacing: 0) {
                    Text("设置").font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.text).frame(maxWidth: .infinity).frame(height: 52)
                    SettingsSearchBox(query: $query, focus: focus, blur: blur, onFocus: { typing = $0 }) { d in
                        guard !hits.isEmpty else { return }
                        at = min(max(0, at + d), hits.count - 1); proxy.scrollTo(hits[at].id)
                    } onSubmit: { open(at) }.onAppear { if wants { wants = false; DispatchQueue.main.async { focus += 1 } } }
                } } }
        }
        // 一列头像时点放大镜：展开来搜，搜完收回去
        .onChange(of: typing || searching) { _, on in if !on { app.ui.frame.fold() } }
        .onChange(of: slim) { _, on in if on { wants = false; query = ""; typing = false; blur += 1 } }
        .onAppear { app.ui.frame.fold() }
        .onChange(of: query) { _, q in hits = SettingsIndex.find(q, SettingsIndex.all(sendWithEnter: app.settings.sendWithEnter)); at = 0 }
    }
    private func open(_ i: Int) {
        guard hits.indices.contains(i) else { return }
        at = i; SettingsSpot.open(hits[i], app)
        // 展开的那一截盖着设置页的左边：选好了就收回去，不然看不全落在哪一行
        if app.ui.frame.peeking { query = ""; blur += 1 }
    }
    private var slimHead: some View {
        IconButton(icon: "magnifyingglass", help: "搜索设置", look: GlassLook.native ? .glass : .bare, rim: true) {
            wants = true; withAnimation(ListFrame.snap) { app.ui.frame.peek = true }
        }.glassFollowsLook().frame(maxWidth: .infinity).padding(.top, app.settings.foldersOnTop ? 36 : 10).padding(.bottom, 8)
    }
    private var entries: some View {
        // 聊天分组页盖着时选中的是它；退回去，选中的又是原来那一页
        let now = app.ui.foldersOpen ? "folders" : SettingsCatalog.normalized(app.ui.settingsPage)
        return VStack(spacing: 0) {
            AccountCard(on: now == "account").flowItem("account")
            ForEach(Array(SettingsCatalog.groups.enumerated()), id: \.offset) { _, group in
                VStack(spacing: 2) { ForEach(group) { p in PageEntry(page: p, value: value(p.id), on: now == p.id).flowItem(p.id) } }.padding(.top, 14)
            }
        }
        // 选中的那一块从原来那一项滑到新的一项，不是各自亮灭
        .flowPill(now, RoundedRectangle(cornerRadius: 11, style: .continuous), .fill(Theme.accentSolid)).padding(.horizontal, 8).padding(.top, 2).padding(.bottom, slim ? TabBar.slimRoom + 14 : 80)
    }
    /// 入口右边的当前值
    private func value(_ id: String) -> String {
        let set = app.settings
        switch id {
        case "notifications": return NotifySettings.summary(set)
        case "privacy": return app.demo ? "演示不受限" : set.allowSend ? "可以发送" : "只读"
        case "data": return app.demo ? "演示数据" : "正式站"
        case "appearance": return SettingsLogic.appearanceName(set.appearance)
        case "folders": return app.local.data.folders.isEmpty ? "" : "\(app.local.data.folders.count)"
        case "shortcuts": return "⌘ /"
        case "about": return SettingsLogic.version(Bundle.main.infoDictionary)
        default: return ""
        }
    }
}

/// 账号卡片：头像、显示名、App 账号、现在连的是哪里
private struct AccountCard: View {
    @Environment(AppModel.self) private var app
    let on: Bool
    @State private var hover = false
    @Environment(\.listSlim) private var slim
    var body: some View {
        let store = app.store
        Button { SettingsDepth.shared.page = nil; app.ui.openSettings("account") } label: {
            if slim { PersonAvatar(uid: store.me, name: store.myName.isEmpty ? store.me : store.myName, size: 50).frame(maxWidth: .infinity).padding(.vertical, 8).contentShape(.rect) } else { HStack(spacing: 12) {
                PersonAvatar(uid: store.me, name: store.myName.isEmpty ? store.me : store.myName, size: 58)
                VStack(alignment: .leading, spacing: 3) {
                    Text(store.myName.isEmpty ? "—" : store.myName).font(.system(size: 15.5, weight: .medium)).foregroundStyle(on ? .white : Theme.text).lineLimit(1)
                    Text(store.me.isEmpty ? "App 账号 —" : "App 账号 \(store.me)").font(.system(size: 12.5).monospacedDigit()).foregroundStyle(on ? .white.opacity(0.85) : Theme.muted).lineLimit(1)
                    HStack(spacing: 5) {
                        Circle().fill(on ? .white : app.demo ? Theme.warn : Theme.good).frame(width: 6, height: 6)
                        Text(ConnectionText.short(app)).font(.system(size: 12)).foregroundStyle(on ? .white.opacity(0.85) : Theme.muted).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(on ? .white.opacity(0.7) : Theme.faint)
            }.padding(.horizontal, 10).padding(.vertical, 10).background(hover && !on ? Theme.hover : .clear, in: .rect(cornerRadius: 12)).contentShape(.rect).animation(Motion.row, value: on) }
        }.buttonStyle(.plain).onHover { hover = $0 }.accessibilityLabel("我的账号")
    }
}

/// 一个入口：彩色小方块 + 名字 + 右边的当前值和箭头；选中是主色实底
private struct PageEntry: View {
    @Environment(AppModel.self) private var app
    let page: SettingsPage, value: String, on: Bool
    @State private var hover = false
    @Environment(\.listSlim) private var slim
    var body: some View {
        Button { SettingsDepth.shared.page = nil; app.ui.openSettings(page.id) } label: {
            if slim { IconTile(icon: page.icon, color: on ? .white.opacity(0.22) : page.color, size: 30).frame(maxWidth: .infinity).frame(height: 46).background(hover && !on ? Theme.hover : .clear, in: .rect(cornerRadius: 11)).contentShape(.rect).help(page.name) } else { HStack(spacing: 11) {
                IconTile(icon: page.icon, color: on ? .white.opacity(0.22) : page.color)
                Text(page.name).font(.system(size: 14)).foregroundStyle(on ? .white : Theme.text)
                Spacer(minLength: 8)
                if !value.isEmpty { Text(value).font(.system(size: 12.5)).foregroundStyle(on ? .white.opacity(0.85) : Theme.muted).lineLimit(1) }
                Image(systemName: "chevron.right").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(on ? .white.opacity(0.7) : Theme.faint)
            }.padding(.horizontal, 10).frame(height: 40).background(hover && !on ? Theme.hover : .clear, in: .rect(cornerRadius: 10)).contentShape(.rect).animation(Motion.row, value: on) }
        }.buttonStyle(.plain).onHover { hover = $0 }.accessibilityLabel(page.name).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// 「现在连的是哪里」的几种说法，设置页、登录页、关于页共用
@MainActor enum ConnectionText {
    static func short(_ app: AppModel) -> String {
        if app.demo { return "演示数据" }
        let base = app.store.api.base
        return base.isLocal ? "本机假服务器 \(base.url.host ?? "")" : "正式站 \(base.url.host ?? "")"
    }
    static func long(_ app: AppModel) -> String {
        if app.demo { return "演示数据：都是编的，只在这台电脑上，不联网，不影响正式站" }
        let base = app.store.api.base
        return base.isLocal ? "本机假服务器 \(base.url.host ?? "")，开发调试用" : "正式站 \(base.url.host ?? "")，和网页版同一个账号，默认只读"
    }
    static func write(_ app: AppModel) -> String { app.demo ? "演示数据不受限" : app.store.canWrite ? "可以发送、撤回和禁言" : "只读" }
}

/// 一组快捷键：一张白卡
struct ShortcutCard: View {
    let group: ShortcutGroup
    var compact = false
    var body: some View {
        SettingsSection(title: group.name) {
            ForEach(group.lines) { l in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(l.title).font(.system(size: 13.5)).foregroundStyle(Theme.text).lineLimit(compact ? 1 : 2)
                        if !l.note.isEmpty { Text(l.note).font(.system(size: 11.5)).foregroundStyle(Theme.muted).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    KeyCombo(combos: l.combos)
                }.padding(.horizontal, 14).padding(.vertical, l.note.isEmpty ? 0 : 7).frame(minHeight: compact ? 38 : 44).settingsSpot(.row, l.title)
            }
        }
    }
}
