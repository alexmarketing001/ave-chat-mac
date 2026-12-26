import SwiftUI
import AppKit
import ChatCore

/// 设置里各页的内容（外观页在 SettingsAppearance.swift）

/// 几个页共用的动作：都要先确认
@MainActor enum SettingsActions {
    static var localFolder: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("AveChat") }

    /// 演示数据 ↔ 正式站
    static func switchMode(_ app: AppModel) {
        if app.demo {
            // 截图检查只能用演示数据：这里拦住，绝不连正式站
            guard !app.probing else { app.toast("截图检查时只用演示数据，不连正式站"); return }
            Confirm.ask("退出演示，连正式站？", "连上以后看到的是真实的群和消息。默认只读，不会发出任何东西；还没登录的话会先到登录页。", ok: "连正式站") { app.switchMode(demo: false) }
        } else {
            // 还有没发完的先不换：换过去以后看不到它们，也停不下来
            func busy() -> Bool { let n = QuitAsk.left(app.store); if n > 0 { app.toast("还有 \(n) 条没发完，发完再换") }; return n > 0 }
            guard !busy() else { return }
            Confirm.ask("换成演示数据？", "换成一套编好的示例群和消息，不联网，随便点、随便发都不影响正式站。之后可以再换回来，不用重新登录。", ok: "用演示数据") { if !busy() { app.switchMode(demo: true) } }
        }
    }
    static func signOut(_ app: AppModel) {
        // 用真实账号出截图时不许退出登录：会清掉钥匙串里的会话
        guard !app.realShots else { app.toast("出截图时不退出登录"); return }
        let detail = app.demo ? "退出后回到登录页。演示数据不用真的登录，随时可以再进来。" : "退出后要重新用 Lark 登录才能再看群。只存在这台电脑上的数据（置顶、收藏、备注这些）不会删。"
        // 退出后界面回到刚进来的样子：不然再登录（或换一个账号）时还停在原来那一页，群内搜索、选中的联系人也都带着
        Confirm.ask("退出登录？", detail, ok: "退出登录", danger: true) { Task { await app.store.signOut(); app.ui.reset() } }
    }
    /// 打开「允许发送」前问一次。演示数据时这个开关不起限制作用，切到正式站时会自动关掉
    static func allowSend(_ app: AppModel) {
        let lead = app.demo ? "现在是演示数据，这个开关不起作用；切到正式站时会自动关掉，到时要用再打开。\n\n" : ""
        Confirm.ask("允许发送、撤回和禁言？", lead + "打开后，在这里发的消息会真的发到群里，群成员看到的是你本人发的；撤回、禁言也是真的。随时可以回来关掉。", ok: "允许发送") { app.settings.allowSend = true; noteWriteOn(app) }
    }
    /// 打开「同步已读」前也问一次：它同样是往正式站写，清掉的未读数改不回来
    static func allowRead(_ app: AppModel) {
        let lead = app.demo ? "现在是演示数据，这个开关不起作用；切到正式站时会自动关掉，到时要用再打开。\n\n" : ""
        Confirm.ask("把已读同步到服务器？", lead + "打开后，在这里看过的群会在服务器上标成已读，手机 App 里这些群的未读数会跟着清掉；已经清掉的，关掉开关也不会回来。随时可以回来关掉。", ok: "同步已读") { app.settings.allowRead = true; noteWriteOn(app) }
    }
    /// 演示数据里打开的写开关不能带到正式站。在应用里切换时 AppModel.switchMode 会关；这里管另一条路：
    /// 演示里开着就退出应用，下次启动直接连的是正式站。所以打开时记一笔是在哪儿开的，启动时发现是演示里开的就关掉
    static let demoWriteKey = "writeOnInDemo"
    static func noteWriteOn(_ app: AppModel) { app.settings.extra[demoWriteKey] = app.demo ? "1" : nil }
    static func dropDemoWrites(_ app: AppModel) {
        let set = app.settings
        guard SettingsLogic.dropsDemoWrites(demo: app.demo, markedInDemo: set.extra[demoWriteKey] == "1") else { return }
        set.allowSend = false; set.allowRead = false; set.extra[demoWriteKey] = nil
    }
    static func clear(_ c: LocalCategory, _ app: AppModel) {
        let n = c.count(app.local.data)
        Confirm.ask("清空「\(c.name)」？", "共 \(n) 项。\(c.effect)\n清空后不能恢复；只动这台电脑上的数据，别人和服务器不受影响。", ok: "清空", danger: true) { c.clear(&app.local.data); app.toast("已清空「\(c.name)」") }
    }
    static func clearAll(_ app: AppModel) {
        Confirm.ask("清空全部仅本机数据？", "置顶、免打扰、分组、表情回应、收藏、备注等共 \(LocalCategory.total(app.local.data)) 项都会清掉，不能恢复。别人和服务器不受影响。", ok: "全部清空", danger: true) { LocalCategory.clearAll(&app.local.data); app.toast("仅本机数据已全部清空") }
    }
    static func revealLocalFolder(_ app: AppModel) {
        guard !app.probing else { app.toast("截图检查时不打开访达"); return }
        if FileManager.default.fileExists(atPath: localFolder.path) { NSWorkspace.shared.activateFileViewerSelecting([localFolder]) } else { app.toast("这个文件夹还没有建：还没保存过仅本机的数据") }
    }
}

// ---- 通用 ----
struct GeneralPage: View {
    @Environment(AppModel.self) private var app
    private func flag(_ k: String) -> Binding<Bool> { let set = app.settings; return Binding(get: { set.flag(k) }, set: { set.setFlag(k, $0) }) }
    var body: some View {
        @Bindable var set = app.settings
        let sendKey = Binding(get: { set.sendWithEnter ? "enter" : "cmd" }, set: { set.sendWithEnter = $0 == "enter" })
        let reopen = Binding(get: { set.flag("reopenLast", true) }, set: { set.setFlag("reopenLast", $0) })
        SettingsScaffold(title: "通用") {
            SettingsSection(title: "输入", footer: set.sendWithEnter ? "按回车发送，Shift + 回车换行。" : "按 ⌘ + 回车发送，回车换行。") {
                SettingsRow(title: "发送键") { GlassSegments(options: [("enter", "回车发送"), ("cmd", "⌘ 回车发送")], selection: sendKey) }
            }
            SettingsSection(title: "打字时") {
                SettingsToggle(title: "打字符脸换成表情", detail: "打 :) 再按空格、换行或发送，变成 🙂。换错了按 ⌘Z 换回来。", isOn: flag(Emoticon.key))
                SettingsToggle(title: "拼写检查", detail: "写错的英文单词下面画红线。用的是系统自带的检查，不联网。", isOn: flag(ComposerSend.spell))
            }
            SettingsSection(title: "界面") {
                SettingsToggle(title: "紧凑列表", detail: "会话列表每行矮一些，一屏能多看几个群。", isOn: $set.compactList)
                SettingsToggle(title: "大表情", detail: "只有一到三个表情的消息放大显示。", isOn: $set.largeEmoji)
                SettingsToggle(title: "在菜单栏显示图标", detail: "屏幕顶部的菜单栏里放一个 Ave 小图标，有未读时旁边显示数字。只在应用开着时有，退出就没了。", isOn: $set.menuBarIcon)
            }
            SettingsSection(title: "省电") {
                SettingsToggle(title: "省电", detail: "动图停在第一帧，滑动、弹出的动画直接到位。功能都不变；系统里开了「减弱动态效果」时动画本来就是这样。", isOn: flag(PowerSave.key))
            }
            SettingsSection(title: "启动") {
                SettingsToggle(title: "启动时打开上次的会话", detail: "关掉后，启动时打开最新有消息的那个会话。", isOn: reopen)
            }
            SettingsSection(title: "语言") {
                SettingsRow(title: "简体中文") { Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.accent) }
                SettingsValue(title: "English", tag: .demo) { app.demoOnly("多语言") }
            }
            SettingsSection(title: "快捷键") {
                SettingsValue(title: "快捷键一览", value: "⌘ /", chevron: true) { app.ui.settingsPage = "shortcuts" }
            }
        }
    }
}

// ---- 通知 ----
struct NotificationsPage: View {
    @Environment(AppModel.self) private var app
    private func flag(_ k: String, _ fallback: Bool = false) -> Binding<Bool> { let set = app.settings; return Binding(get: { set.flag(k, fallback) }, set: { set.setFlag(k, $0) }) }
    var body: some View {
        @Bindable var set = app.settings
        let badge = flag("dockBadge", true)
        let count = DockBadge.count(app), muted = app.local.data.mutedChats.count
        SettingsScaffold(title: "通知") {
            SettingsSection(title: "窗口里的提示") {
                SettingsToggle(title: "新消息提示条", detail: "没在看的群来了新消息时，窗口右上角滑出一条小提示，几秒后自己收起；点一下打开那个群。免打扰的群不提示。", isOn: $set.inAppBanner)
                SettingsToggle(title: "提示条里显示消息内容", detail: "关掉后只显示是哪个群来了消息，不显示谁说的、说了什么。", isOn: flag(NotifySettings.text, true), disabled: !set.inAppBanner)
                SettingsAction(title: "看一下提示条的样子", icon: "eye") { BannerCenter.shared.preview(app) }
            }
            SettingsSection(title: "提示音", footer: "没在看的群来了新消息时响一声，点一下可以试听。同一秒里来再多也只响一次；免打扰的群不响。应用关着时不会响。") { SoundPicker() }
            SettingsSection(title: "发送") {
                SettingsToggle(title: "发送成功时响一声", detail: "消息真的发到群里以后，轻轻响一下。", isOn: Binding(get: { set.flag(NotifySettings.sent) }, set: { set.setFlag(NotifySettings.sent, $0); if $0 { NotifyBell.shared.preview(NotifySettings.sentSound, app) } }))
            }
            SettingsSection(title: "程序坞") {
                SettingsToggle(title: "程序坞角标", detail: "在程序坞的图标上显示有多少未读。现在是 \(count)。", isOn: badge)
                SettingsRow(title: "图标上数什么", tone: badge.wrappedValue ? Theme.text : Theme.muted) {
                    GlassSegments(options: [("chats", "会话数"), ("messages", "消息条数")], selection: Binding(get: { set.flag(DockBadge.messages) ? "messages" : "chats" }, set: { set.setFlag(DockBadge.messages, $0 == "messages") })).disabled(!badge.wrappedValue)
                }
                SettingsToggle(title: "免打扰的也算进角标", isOn: flag(DockBadge.muted, true), disabled: !badge.wrappedValue)
                SettingsToggle(title: "来新消息时图标弹一下", detail: "应用不在最前面时，程序坞里的图标跳一下。免打扰的群不跳。", isOn: flag(NotifySettings.bounce))
            }
            SettingsSection(title: "系统通知", footer: "这一版不向系统申请通知权限，所以不会弹系统通知，通知中心里也没有；新消息只在窗口里提示，或者响一声。") {
                SettingsToggle(title: "macOS 系统通知", detail: "未开通：这一版不做。", tag: Tag(text: "演示 · 未开通", tone: Theme.warn, fill: Theme.warnSoft), isOn: .constant(false), disabled: true)
            }
            SettingsSection(title: "免打扰", tag: .local, footer: "在会话上点右键可以设成免打扰，点开这里能逐个改。只保存在这台电脑上，手机 App 里不受影响。") {
                SettingsValue(title: "免打扰的会话", value: muted == 0 ? "没有" : "\(muted) 个", chevron: true) { SettingsDepth.shared.page = SettingsDepth.muted }
            }
            SettingsSection {
                SettingsAction(title: "恢复默认", icon: "arrow.counterclockwise", disabled: NotifySettings.untouched(set)) {
                    Confirm.ask("通知设置恢复默认？", "提示条、声音、程序坞这几项回到刚装好的样子。免打扰的会话不变。", ok: "恢复默认") { NotifySettings.restore(set) }
                }
            }
        }
    }
}

// ---- 隐私与安全 ----
struct PrivacyPage: View {
    @Environment(AppModel.self) private var app
    static let tokenNote = "消息里有合约地址时，在下面显示这个代币的价格、市值、流动性。数据来自 Ave，由 mkt.ave.ai 代查；代币图标从它所在的网站直接取。"
    static let linkNote = "消息里有推文、网页链接时，在下面显示内容。推文内容经 FxTwitter 这个公开服务取，取不到时直接问 X；头像和图片直接从 X 取；网页由这台电脑直接去取。这些网站都会看到你的网络地址。"
    var body: some View {
        let set = app.settings, store = app.store
        // 打开要先确认，关掉马上生效
        let send = Binding(get: { set.allowSend }, set: { on in if on { SettingsActions.allowSend(app) } else { set.allowSend = false } })
        let read = Binding(get: { set.allowRead }, set: { on in if on { SettingsActions.allowRead(app) } else { set.allowRead = false } })
        let tokens = Binding(get: { set.flag(PreviewStore.tokenFlag, true) }, set: { set.setFlag(PreviewStore.tokenFlag, $0) })
        let links = Binding(get: { set.flag(PreviewStore.linkFlag, true) }, set: { set.setFlag(PreviewStore.linkFlag, $0) })
        SettingsScaffold(title: "隐私与安全") {
            if app.demo {
                SettingsNote(icon: "sparkles.rectangle.stack", text: "现在用的是演示数据：发送、撤回、已读都不受下面两个开关限制，发出去的东西只在这台电脑上，不影响正式站。切到正式站时两个开关会自动关掉，要用得到正式站后再打开。", tone: Theme.warn, fill: Theme.warnSoft)
            } else {
                SettingsNote(icon: "lock.shield", text: "现在连的是正式站 \(store.api.base.url.host ?? "")，默认只读：只看不写。要发消息、撤回、禁言、同步已读，得你自己在下面打开。")
            }
            SettingsSection(title: "对正式站的写操作", footer: "两项默认都是关的，只能在这里由你自己打开。") {
                SettingsToggle(title: "允许发送、撤回和禁言", detail: "打开后，在这里发的消息会真的发到群里，群成员看到的是你本人发的；撤回、禁言也是真的。关着时只能看，不能发。", isOn: send)
                SettingsToggle(title: "把已读同步到服务器", detail: "打开后，在这里看过的群会在服务器上标成已读，手机 App 里的未读数会跟着清掉。关着时，已读只记在这台电脑上。", isOn: read)
                SettingsValue(title: "现在的状态", value: app.demo ? "演示数据不受限" : "\(store.canWrite ? "可以发送、撤回和禁言" : "只读") · \(store.canMarkRead ? "同步已读" : "已读只记在本机")")
            }
            PassLockSection()
            SettingsSection(title: "链接预览", footer: "关掉就不再去取，已经显示的卡片马上收起。") {
                SettingsToggle(title: "代币卡片", detail: Self.tokenNote, isOn: tokens)
                SettingsToggle(title: "链接预览", detail: Self.linkNote, isOn: links)
            }
            SettingsSection(title: "登录") {
                SettingsValue(title: "登录状态", value: app.demo ? "演示数据，不用登录" : store.me.isEmpty ? "已登录" : "已登录 · \(store.me)")
                SettingsRow(title: "登录保存在哪", detail: "保存在这台 Mac 的钥匙串里，不同步到 iCloud。账号密码只进 Lark 的登录页，本应用不经手、不保存。")
                SettingsRow(title: "多久过期", detail: "以服务器为准。过期或账号被停用后会回到登录页，重新登录就行。")
                SettingsAction(title: "退出登录", icon: "rectangle.portrait.and.arrow.right", danger: true) { SettingsActions.signOut(app) }
            }
            SettingsSection(title: "本机数据", tag: .local, footer: "聊天消息和图片不存在这里：它们只在内存里，退出应用就没了。语音和视频播放时会临时放到系统的临时文件夹，播完就删。") {
                SettingsRow(title: "保存的位置", detail: "~/Library/Application Support/AveChat") { PushButton(title: "在访达里显示", height: 26) { SettingsActions.revealLocalFolder(app) } }
                SettingsValue(title: "里面有什么", detail: "置顶、免打扰、分组、表情回应、置顶消息、收藏、备注名、常用话术。这些功能接口里没有，只存在这台电脑上，别人看不到。", value: "去清理", chevron: true) { app.ui.settingsPage = "data" }
            }
        }
    }
}

// ---- 数据与存储 ----
struct DataPage: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let data = app.local.data, total = LocalCategory.total(data)
        SettingsScaffold(title: "数据与存储") {
            SettingsSection(title: "数据来源") {
                SettingsValue(title: "现在用的", detail: ConnectionText.long(app), value: ConnectionText.short(app))
                SettingsAction(title: app.demo ? "退出演示，连正式站" : "用演示数据体验", icon: "arrow.left.arrow.right",
                               detail: app.demo ? "连上以后看到的是真实的群和消息，默认只读；还没登录会先到登录页。" : "换成一套编好的示例群和消息，随便点、随便发都不影响正式站。") { SettingsActions.switchMode(app) }
            }
            SettingsSection(title: "缓存") {
                SettingsRow(title: "图片缓存", detail: "看过的图片只放在内存里（最多约 200 MB），不写到硬盘。") { Text("退出即清").font(.system(size: 13)).foregroundStyle(Theme.muted) }
                SettingsRow(title: "聊天消息", detail: "消息也只在内存里，每次打开重新从服务器取，这台电脑上不留聊天记录。") { Text("退出即清").font(.system(size: 13)).foregroundStyle(Theme.muted) }
                SettingsRow(title: "语音和视频", detail: "播放时要先整段取下来，临时存到系统的临时文件夹，播完或停下就删，退出时再清一遍；万一没删掉（比如闪退），下次启动时清掉。") { Text("播完即删").font(.system(size: 13)).foregroundStyle(Theme.muted) }
            }
            SettingsSection(title: "仅本机数据", tag: .local, footer: "这些功能接口里没有，只存在这台电脑上（~/Library/Application Support/AveChat）。演示数据和正式站各存各的，这里清的是现在用的这一套。清空不能恢复。") {
                ForEach(LocalCategory.allCases) { c in
                    let n = c.count(data)
                    SettingsRow(title: c.name) {
                        Text(n == 0 ? "没有" : "\(n) 项").font(.system(size: 13).monospacedDigit()).foregroundStyle(Theme.muted)
                        PushButton(title: "清空", kind: .remove, height: 26, disabled: n == 0) { SettingsActions.clear(c, app) }
                    }
                }
                SettingsAction(title: "全部清空", icon: "trash", danger: true, disabled: total == 0) { SettingsActions.clearAll(app) }
            }
        }
    }
}

// ---- 我的账号 ----
struct AccountPage: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let store = app.store
        SettingsScaffold(title: "我的账号") {
            VStack(spacing: 6) {
                PersonAvatar(uid: store.me, name: store.myName.isEmpty ? store.me : store.myName, size: 84).peeks(person: store.me, name: store.myName, size: 84)
                Text(store.myName.isEmpty ? "—" : store.myName).font(.system(size: 19, weight: .medium)).foregroundStyle(Theme.text).padding(.top, 6)
                HStack(spacing: 6) {
                    Circle().fill(app.demo ? Theme.warn : Theme.good).frame(width: 6, height: 6)
                    Text(ConnectionText.short(app)).font(.system(size: 12.5)).foregroundStyle(Theme.muted)
                }
            }.frame(maxWidth: .infinity).padding(.top, 6)
            SettingsSection(title: "账号", footer: "头像和昵称要在手机 App 里改，这里只能看。") {
                SettingsValue(title: "显示名", value: store.myName.isEmpty ? "—" : store.myName)
                SettingsValue(title: "App 账号", value: store.me.isEmpty ? "—" : store.me, chevron: false) { if !store.me.isEmpty { app.copy(store.me); app.toast("App 账号已复制") } }
                SettingsValue(title: "所在的会话", value: "\(store.groups.count) 个")
                SettingsValue(title: "见过的群友", detail: "消息里出现过的、成员列表里取到的人。接口里没有「好友」。", value: "\(store.people.count) 位")
            }
            SettingsSection(title: "连接") {
                SettingsValue(title: "数据来源", detail: ConnectionText.long(app), value: ConnectionText.short(app), chevron: true) { app.ui.settingsPage = "data" }
                SettingsValue(title: "发送权限", value: ConnectionText.write(app), chevron: true) { app.ui.settingsPage = "privacy" }
            }
            SettingsSection {
                SettingsAction(title: app.demo ? "退出演示，连正式站" : "用演示数据体验", icon: "arrow.left.arrow.right") { SettingsActions.switchMode(app) }
                SettingsAction(title: "退出登录", icon: "rectangle.portrait.and.arrow.right", danger: true) { SettingsActions.signOut(app) }
            }
        }
    }
}

// ---- 快捷键 ----
struct ShortcutsPage: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        SettingsScaffold(title: "快捷键") {
            ForEach(CommandCatalog.shortcutGroups(sendWithEnter: app.settings.sendWithEnter)) { ShortcutCard(group: $0) }
            Text("随时按 ⌘ / 可以调出这张表；菜单栏的「会话」「显示」「帮助」里也都有。").font(.system(size: 12)).foregroundStyle(Theme.muted).padding(.horizontal, 14)
        }
    }
}

// ---- 关于 ----
struct AboutPage: View {
    var body: some View { SettingsScaffold(title: "关于") { AboutBody(compact: false) } }
}

/// 关于的内容：设置里的「关于」页和「关于」面板共用
struct AboutBody: View {
    @Environment(AppModel.self) private var app
    let compact: Bool
    var body: some View {
        VStack(spacing: 5) {
            LogoTile(size: compact ? 62 : 76).padding(.bottom, 8)
            HStack(spacing: 7) { Text("Ave 群聊").font(.system(size: 20, weight: .medium)).foregroundStyle(Theme.text); Tag(text: "内部试用版", tone: Theme.accentInk, fill: Theme.accentSoft) }
            Text("Mac 版 · 版本 \(SettingsLogic.version(Bundle.main.infoDictionary))").font(.system(size: 12.5)).foregroundStyle(Theme.muted)
        }.frame(maxWidth: .infinity).padding(.top, compact ? 0 : 4)
        SettingsSection(title: "这是什么") {
            Text("用自己的 App 账号在 Mac 上看所在的群、在群里回复。这是内部试用版，先给团队里的人用，功能还在补。\n\n连正式站（mkt.ave.ai）时默认只读：发消息、撤回、禁言、同步已读，都要你自己到「设置 › 隐私与安全」里打开。\n\n有一部分功能现在只做了样子、还没有接口，界面上都标了出来，看下面的图例。")
                .font(.system(size: 13)).foregroundStyle(Theme.text2).lineSpacing(3).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(14)
        }
        SettingsSection(title: "三类功能") {
            legend(Tag(text: "真功能", tone: Theme.good, fill: Theme.good.opacity(0.13)), "界面上不标", "接口已经有，做了就是真的：看群、看消息、发文字、引用回复、@ 人、发图片、撤回、禁言、群成员、看图 / 视频 / 语音。")
            legend(.local, "带这个小标签，或做完提示一句", "接口里没有，只存在这台电脑上，别人看不到，换一台电脑也没有：置顶、免打扰、分组、表情回应、置顶消息、只在本机删除、收藏、备注名、常用话术。")
            legend(.demo, "带这个小标签，或点了以后提示", "只展示样子，没有接口也不保存：私聊、通话、举报、退群和解散群、系统通知、多语言。")
        }
        if !compact {
            SettingsSection(title: "现在") {
                SettingsValue(title: "数据来源", value: ConnectionText.short(app), chevron: true) { app.ui.settingsPage = "data" }
                SettingsValue(title: "发送权限", value: ConnectionText.write(app), chevron: true) { app.ui.settingsPage = "privacy" }
            }
        }
    }
    private func legend(_ tag: Tag, _ how: String, _ what: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) { tag; Text(how).font(.system(size: 12)).foregroundStyle(Theme.muted) }
            Text(what).font(.system(size: 12.5)).foregroundStyle(Theme.text2).lineSpacing(2.5).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.vertical, 11)
    }
}
