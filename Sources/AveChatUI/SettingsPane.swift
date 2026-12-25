import SwiftUI
import AppKit
import ChatCore

/// 中间一栏（设置页）：账号卡片 + 一组一组的入口。选中的那一页是 app.ui.settingsPage
struct SettingsList: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        // 聊天分组页盖着时选中的是它；退回去，选中的又是原来那一页
        let now = app.ui.foldersOpen ? "folders" : SettingsCatalog.normalized(app.ui.settingsPage)
        VStack(spacing: 0) {
            Text("设置").font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.text).frame(height: 52)
            ScrollView {
                VStack(spacing: 0) {
                    AccountCard(on: now == "account")
                    ForEach(Array(SettingsCatalog.groups.enumerated()), id: \.offset) { _, group in
                        VStack(spacing: 2) { ForEach(group) { p in PageEntry(page: p, value: value(p.id), on: now == p.id) } }.padding(.top, 14)
                    }
                }.padding(.horizontal, 8).padding(.top, 2).padding(.bottom, 80)
            }
            // 不留系统滚动条的位置：接着鼠标时它会占掉右边一条，内容就偏左了
            .scrollIndicators(.never)
        }
    }
    /// 入口右边的当前值
    private func value(_ id: String) -> String {
        let set = app.settings
        switch id {
        case "notifications": return set.inAppBanner ? "窗口内提示" : "已关"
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
    var body: some View {
        let store = app.store
        Button { app.ui.openSettings("account") } label: {
            HStack(spacing: 12) {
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
            }.padding(.horizontal, 10).padding(.vertical, 10).background(on ? Theme.accentSolid : hover ? Theme.hover : .clear, in: .rect(cornerRadius: 12)).contentShape(.rect)
        }.buttonStyle(.plain).onHover { hover = $0 }.accessibilityLabel("我的账号")
    }
}

/// 一个入口：彩色小方块 + 名字 + 右边的当前值和箭头；选中是主色实底
private struct PageEntry: View {
    @Environment(AppModel.self) private var app
    let page: SettingsPage, value: String, on: Bool
    @State private var hover = false
    var body: some View {
        Button { app.ui.openSettings(page.id) } label: {
            HStack(spacing: 11) {
                IconTile(icon: page.icon, color: on ? .white.opacity(0.22) : page.color)
                Text(page.name).font(.system(size: 14)).foregroundStyle(on ? .white : Theme.text)
                Spacer(minLength: 8)
                if !value.isEmpty { Text(value).font(.system(size: 12.5)).foregroundStyle(on ? .white.opacity(0.85) : Theme.muted).lineLimit(1) }
                Image(systemName: "chevron.right").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(on ? .white.opacity(0.7) : Theme.faint)
            }.padding(.horizontal, 10).frame(height: 40).background(on ? Theme.accentSolid : hover ? Theme.hover : .clear, in: .rect(cornerRadius: 10)).contentShape(.rect)
        }.buttonStyle(.plain).onHover { hover = $0 }.accessibilityAddTraits(on ? .isSelected : [])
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
    static func write(_ app: AppModel) -> String { app.demo ? "演示数据不受限" : app.store.canWrite ? "可以发送和撤回" : "只读" }
}

/// 右边（设置页）：选中那一页的内容
struct SettingsDetail: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let id = SettingsCatalog.normalized(app.ui.settingsPage)
        Group {
            switch id {
            case "account": AccountPage()
            case "notifications": NotificationsPage()
            case "privacy": PrivacyPage()
            case "data": DataPage()
            case "appearance": AppearancePage()
            case "shortcuts": ShortcutsPage()
            case "about": AboutPage()
            default: GeneralPage()
            }
        }.id(id)
    }
}

/// 弹出面板的外框：标题 + 右上角关闭（Esc 也能关）
private struct SheetFrame<Content: View>: View {
    let title: String, width: CGFloat
    @Environment(\.dismiss) private var dismiss
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text(title).font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.text)
                HStack { Spacer(); Button { dismiss() } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.text2).frame(width: 26, height: 26).background(Theme.chip, in: .circle).contentShape(.circle) }.buttonStyle(.plain).keyboardShortcut(.cancelAction).help("关闭").accessibilityLabel("关闭") }.padding(.trailing, 14)
            }.frame(height: 50)
            content()
        }.frame(width: width).background(Theme.canvas)
    }
}

/// 快捷键一览（⌘/）：两列，键帽样式
struct ShortcutsSheet: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let groups = CommandCatalog.shortcutGroups(sendWithEnter: app.settings.sendWithEnter)
        // 左右两列尽量一样高：前两组在左，后两组在右
        let left = Array(groups.prefix(2)), right = Array(groups.dropFirst(2))
        SheetFrame(title: "快捷键", width: 720) {
            HStack(alignment: .top, spacing: 18) {
                VStack(spacing: 18) { ForEach(left) { ShortcutCard(group: $0, compact: true) } }
                VStack(spacing: 18) { ForEach(right) { ShortcutCard(group: $0, compact: true) } }
            }.padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 22)
        }
    }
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
                }.padding(.horizontal, 14).padding(.vertical, l.note.isEmpty ? 0 : 7).frame(minHeight: compact ? 38 : 44)
            }
        }
    }
}

/// 关于：标志、版本、一段说明、三类功能的图例
struct AboutSheet: View {
    var body: some View {
        SheetFrame(title: "关于", width: 520) {
            VStack(alignment: .leading, spacing: 18) { AboutBody(compact: true) }.padding(.horizontal, 22).padding(.bottom, 24)
        }
    }
}
