import SwiftUI
import ChatCore

/// 设置这一块不带界面的部分：有哪些页、有哪些命令和快捷键、仅本机数据怎么分类、提示条和 Esc 的判断。
/// 都是纯函数和常量，测试在 Tests/AveChatUITests/SettingsTests.swift

// ---- 设置里的页 ----
struct SettingsPage: Identifiable, Equatable {
    let id, icon, name: String
    /// 左边小方块的底色（固定色，深浅色都用这一个）
    let tint: UInt32
    var color: Color { Color(red: Double(tint >> 16 & 255) / 255, green: Double(tint >> 8 & 255) / 255, blue: Double(tint & 255) / 255) }
}

enum SettingsCatalog {
    /// 一组一组的入口（账号卡片不在里面，它的页是 account）
    static let groups: [[SettingsPage]] = [
        [SettingsPage(id: "general", icon: "gearshape.fill", name: "通用", tint: 0x8a8f9c),
         SettingsPage(id: "notifications", icon: "bell.badge.fill", name: "通知", tint: 0xe5534b),
         SettingsPage(id: "privacy", icon: "lock.fill", name: "隐私与安全", tint: 0x3478f6),
         SettingsPage(id: "data", icon: "cylinder.split.1x2.fill", name: "数据与存储", tint: 0x2fae60)],
        [SettingsPage(id: "appearance", icon: "paintbrush.pointed.fill", name: "外观", tint: 0x24a0dc),
         // 这一页不在设置里换，是整页滑进来的（见 PageEntry）
         SettingsPage(id: "folders", icon: "folder.fill", name: "聊天分组", tint: 0x5a6be8),
         SettingsPage(id: "shortcuts", icon: "keyboard.fill", name: "快捷键", tint: 0xee8f1f)],
        [SettingsPage(id: "about", icon: "info", name: "关于", tint: 0x8b5fe0)],
    ]
    static let account = SettingsPage(id: "account", icon: "person.fill", name: "我的账号", tint: 0xd9508a)
    static let all: [SettingsPage] = groups.flatMap { $0 } + [account]
    static func page(_ id: String) -> SettingsPage { all.first { $0.id == id } ?? groups[0][0] }
    /// 不认识的名字回到「通用」
    static func normalized(_ id: String) -> String { page(id).id }
}

// ---- 命令和快捷键 ----
/// 一条菜单命令。菜单栏、快捷键一览、「设置 › 快捷键」都从这里取，免得三处写的不一样
struct CommandSpec: Identifiable, Equatable {
    enum Key: Equatable { case char(Character), up, down, escape, enter }
    enum Mod: String { case control = "⌃", option = "⌥", shift = "⇧", command = "⌘" }
    /// AppCommands.run 认的名字
    let id: String
    let title: String
    var key: Key? = nil
    var mods: [Mod] = [.command]
    /// 同一件事的另一种按法。菜单里一项只能标一组键，这一组由按键监听接（见 AppChords），一览里并排写出来
    struct Chord: Equatable { let key: Key, mods: [Mod] }
    var other: Chord? = nil
    /// 键帽上的字，从左到右
    var keys: [String] { key.map { Self.caps($0, mods) } ?? [] }
    /// 一览里写的几种按法
    var combos: [[String]] { key == nil ? [] : [keys] + (other.map { [Self.caps($0.key, $0.mods)] } ?? []) }
    static func caps(_ key: Key, _ mods: [Mod]) -> [String] {
        let last: String
        switch key {
        case let .char(c): last = String(c).uppercased()
        case .up: last = "↑"
        case .down: last = "↓"
        case .escape: last = "Esc"
        case .enter: last = "↩"
        }
        return [Mod.control, .option, .shift, .command].filter(mods.contains).map(\.rawValue) + [last]
    }
    var shortcut: KeyboardShortcut? {
        guard let key else { return nil }
        var m: EventModifiers = []
        for x in mods { switch x { case .control: m.insert(.control); case .option: m.insert(.option); case .shift: m.insert(.shift); case .command: m.insert(.command) } }
        switch key {
        case let .char(c): return KeyboardShortcut(KeyEquivalent(c), modifiers: m)
        case .up: return KeyboardShortcut(.upArrow, modifiers: m)
        case .down: return KeyboardShortcut(.downArrow, modifiers: m)
        case .escape: return KeyboardShortcut(.escape, modifiers: m)
        case .enter: return KeyboardShortcut(.return, modifiers: m)
        }
    }
}

/// 快捷键一览里的一行（不一定是菜单命令，比如发送键）
struct ShortcutLine: Identifiable, Equatable {
    var id: String { title }
    let title: String
    /// 几种按法并列，比如「↩」或「⌘ ↩」
    let combos: [[String]]
    var note = ""
}
struct ShortcutGroup: Identifiable, Equatable { var id: String { name }; let name: String; let lines: [ShortcutLine] }

enum CommandCatalog {
    static let chat: [CommandSpec] = [
        CommandSpec(id: "search", title: "搜索", key: .char("k"), other: .init(key: .char("f"), mods: [.shift, .command])),
        CommandSpec(id: "write", title: "写消息", key: .char("l")),
        CommandSpec(id: "attach", title: "选图片", key: .char("o")),
        CommandSpec(id: "prev", title: "上一个会话", key: .up, mods: [.option, .command], other: .init(key: .up, mods: [.option])),
        CommandSpec(id: "next", title: "下一个会话", key: .down, mods: [.option, .command], other: .init(key: .down, mods: [.option])),
        // ⇧⌘R：⌘R 留给消息右键菜单里的「回复」
        CommandSpec(id: "refresh", title: "马上取一次", key: .char("r"), mods: [.shift, .command]),
        CommandSpec(id: "readall", title: "一键已读"),
        CommandSpec(id: "info", title: "群资料", key: .char("i")),
        CommandSpec(id: "find", title: "群内搜索", key: .char("f")),
        CommandSpec(id: "back", title: "返回上一页", key: .char("[")),
    ]
    static let view: [CommandSpec] = [
        // ⌘1–⌘9 给了「切换分组」（和 Telegram 一样），这两个让到 ⌃⌘
        CommandSpec(id: "chats", title: "聊天", key: .char("1"), mods: [.control, .command]),
        CommandSpec(id: "contacts", title: "通讯录", key: .char("2"), mods: [.control, .command]),
        CommandSpec(id: "saved", title: "收藏的消息", key: .char("0")),
        CommandSpec(id: "settings", title: "设置", key: .char(",")),
        CommandSpec(id: "appearance-next", title: "切换外观（跟随系统 / 浅色 / 深色）", key: .char("d"), mods: [.shift, .command]),
        CommandSpec(id: "compact", title: "紧凑列表"),
    ]
    static let help: [CommandSpec] = [
        // ⌘L 是「写消息」
        CommandSpec(id: "lock", title: "锁上", key: .char("l"), mods: [.control, .command]),
        CommandSpec(id: "shortcuts", title: "快捷键一览", key: .char("/")),
        CommandSpec(id: "about", title: "关于 Ave 群聊"),
    ]
    static let all = chat + view + help
    static func spec(_ id: String) -> CommandSpec { all.first { $0.id == id } ?? CommandSpec(id: id, title: id) }

    /// 快捷键一览：菜单命令里有键的 + 不在菜单里的几样。sendWithEnter 决定「发送」那两行怎么写
    static func shortcutGroups(sendWithEnter: Bool) -> [ShortcutGroup] {
        func lines(_ l: [CommandSpec]) -> [ShortcutLine] { l.filter { $0.key != nil }.map { ShortcutLine(title: $0.title, combos: $0.combos) } }
        return [
            ShortcutGroup(name: "会话", lines: lines(chat) + [
                ShortcutLine(title: "切换分组", combos: [["⌘", "1–9"]], note: "按分组栏的先后；列表回到最上面"),
                ShortcutLine(title: "打开第几个会话", combos: [["⌥", "⌘", "1–9"]], note: "当前分组里从上往下数"),
                ShortcutLine(title: "最近的会话", combos: [["⌃", "Tab"]], note: "按住 ⌃ 接着按 Tab 往后挑，加 ⇧ 往前；松开 ⌃ 打开，Esc 取消"),
            ]),
            ShortcutGroup(name: "输入", lines: [
                ShortcutLine(title: "发送", combos: [sendWithEnter ? ["↩"] : ["⌘", "↩"]], note: "在「通用 › 发送键」里改"),
                ShortcutLine(title: "换行", combos: [sendWithEnter ? ["⇧", "↩"] : ["↩"]]),
                ShortcutLine(title: "回复一条消息", combos: [["双击"]], note: "双击那条消息"),
                ShortcutLine(title: "选要回复的消息", combos: [["⌘", "↑"], ["⌘", "↓"]], note: "输入框为空时；从最新一条往上选，越过最新的就不引用了"),
                ShortcutLine(title: "消息菜单", combos: [["右键"]], note: "菜单开着时：⌘R 回复、⌘C 复制、⌘S 存图片和视频、⌘D 收藏、⌘⌫ 在本机删除；停在「转发」上按 → 直接挑人，← 收起"),
                ShortcutLine(title: "粘贴图片到待发区", combos: [["⌘", "V"]]),
                ShortcutLine(title: "撤掉上一笔", combos: [["⌘", "Z"]], note: "在图片上涂画时"),
                ShortcutLine(title: "联想表情", combos: [["："]], note: "打冒号再接着打字；← → 选，回车或 Tab 确认，Esc 收起"),
                ShortcutLine(title: "上一个 / 下一个会话", combos: [["↑"], ["↓"]], note: "输入框为空时；到头就停"),
                ShortcutLine(title: "消息翻一屏", combos: [["PageUp"], ["PageDown"]]),
                ShortcutLine(title: "回到输入框", combos: [["Tab"]], note: "焦点不在别的输入框里时"),
            ]),
            ShortcutGroup(name: "显示", lines: lines(view)),
            ShortcutGroup(name: "看大图", lines: [
                ShortcutLine(title: "另存为", combos: [["⌘", "S"]], note: "自己选存到哪；想直接存到「下载」，点右下角的箭头"),
                ShortcutLine(title: "复制图片", combos: [["⌘", "C"]]),
                ShortcutLine(title: "上一张 / 下一张", combos: [["←"], ["→"]]),
                ShortcutLine(title: "放大 / 缩小", combos: [["+"], ["−"]], note: "0 回到原来大小；双击也能放大"),
                ShortcutLine(title: "向左转 90 度", combos: [["⌘", "R"]]),
                ShortcutLine(title: "关掉大图", combos: [["空格"], ["Esc"]], note: "看视频时空格是播放和暂停"),
            ]),
            ShortcutGroup(name: "触控板", lines: [
                ShortcutLine(title: "返回", combos: [["右滑"]], note: "资料、聊天分组这类整页盖着时，两指往右滑；窗口窄成一栏时，在聊天上右滑回到列表"),
                ShortcutLine(title: "回复", combos: [["左滑"]], note: "在一条消息上两指往左滑"),
                ShortcutLine(title: "置顶、归档一个会话", combos: [["左滑"]], note: "在会话列表的一行上；一直滑到底就直接归档"),
                ShortcutLine(title: "已读、标为未读", combos: [["右滑"]], note: "同上；已读、未读只在允许同步时才告诉服务器"),
            ]),
            ShortcutGroup(name: "窗口和其他", lines: [
                ShortcutLine(title: "收起 / 退出", combos: [["Esc"]], note: "依次：菜单、大图、盖着的整页 → 多选 → 群内搜索 → 列表里的搜索 → 回到「全部」分组"),
            ] + lines(help) + [
                ShortcutLine(title: "关闭窗口", combos: [["⌘", "W"]], note: "只是收起来，应用不退出；点程序坞图标回来"),
                ShortcutLine(title: "退出", combos: [["⌘", "Q"]]),
            ]),
        ]
    }
}

// ---- 仅本机数据的分类 ----
/// 「设置 › 数据与存储」里可以逐类清空的东西。每一类对应 LocalData 里的哪几项写在这里
enum LocalCategory: String, CaseIterable, Identifiable {
    case pins, mutes, archive, folders, reactions, pinnedMessages, hidden, saved, remarks, quickReplies
    var id: String { rawValue }
    var name: String {
        switch self {
        case .pins: "置顶的会话"
        case .mutes: "免打扰"
        case .archive: "归档和标为未读"
        case .folders: "自定义分组"
        case .reactions: "表情回应"
        case .pinnedMessages: "置顶的消息"
        case .hidden: "只在本机删除的消息"
        case .saved: "收藏的消息"
        case .remarks: "备注名、星标和屏蔽"
        case .quickReplies: "常用话术"
        }
    }
    /// 清空以后会怎样
    var effect: String {
        switch self {
        case .pins: "这些会话不再排在最上面。"
        case .mutes: "这些会话重新开始提示新消息。"
        case .archive: "归档的会话回到列表里，手动标的未读取消。"
        case .folders: "自己建的分组都会删掉，会话本身不受影响。"
        case .reactions: "你在这台电脑上点过的表情都会去掉，最近用过的表情也清空。"
        case .pinnedMessages: "各个群里你置顶的消息都取消置顶。"
        case .hidden: "这些消息会重新显示出来。"
        case .saved: "收藏夹清空，消息本身还在群里。"
        case .remarks: "备注名、星标联系人、屏蔽名单都清空。"
        case .quickReplies: "保存的常用话术都删掉。"
        }
    }
    func count(_ d: LocalData) -> Int {
        switch self {
        case .pins: d.pinnedChats.count
        case .mutes: d.mutedChats.count
        case .archive: d.archivedChats.count + d.unreadMarks.count
        case .folders: d.folders.count
        case .reactions: d.reactions.values.reduce(0) { $0 + $1.values.reduce(0) { $0 + $1.count } }
        case .pinnedMessages: d.pinnedMessages.values.reduce(0) { $0 + $1.count }
        case .hidden: d.hiddenMessages.values.reduce(0) { $0 + $1.count }
        case .saved: d.saved.count
        case .remarks: d.remarks.count + d.starredPeople.count + d.blockedPeople.count
        case .quickReplies: d.quickReplies.count
        }
    }
    func clear(_ d: inout LocalData) {
        switch self {
        case .pins: d.pinnedChats = []
        case .mutes: d.mutedChats = []; d.muteUntil = [:]
        case .archive: d.archivedChats = []; d.unreadMarks = []
        case .folders: d.folders = []
        case .reactions: d.reactions = [:]; d.recentEmoji = []
        case .pinnedMessages: d.pinnedMessages = [:]
        case .hidden: d.hiddenMessages = [:]
        case .saved: d.saved = []
        case .remarks: d.remarks = [:]; d.starredPeople = []; d.blockedPeople = []
        case .quickReplies: d.quickReplies = []
        }
    }
    static func total(_ d: LocalData) -> Int { allCases.reduce(0) { $0 + $1.count(d) } }
    static func clearAll(_ d: inout LocalData) { for c in allCases { c.clear(&d) } }
}

// ---- 提示条、Esc、菜单栏图标、启动 ----
enum EscTarget: Equatable { case menu, profile, viewer, panel, selection, chatSearch, listSearch, folder }
/// 按回车该怎么办：点确认框的确认、吞掉、照常往下传
enum EnterMove: Equatable { case accept, swallow, pass }

/// 菜单栏小图标上的内容
struct StatusModel: Equatable {
    struct Chat: Equatable { var id, name: String; var unread: Int }
    /// 图标旁边的数字；没有未读是空的
    var title = ""
    var chats: [Chat] = []
    /// 没列出来的、还有未读的会话数
    var more = 0
}

enum SettingsLogic {
    /// 窗口里的提示条要看的一个会话的几项
    struct ChatSnap: Equatable { var id, name: String; var lastSeq, unread: Int; var lastText: String }

    /// 比较上一次和这一次的群列表，挑出要提示的会话（顺序同列表，最新的在前）。
    /// seen：上一次每个会话的最新序号。没见过的会话（刚进的群、第一次取列表）不提示，只记下来
    static func freshChats(seen: [String: Int], now: [ChatSnap], selected: String?, muted: Set<String>) -> [ChatSnap] {
        now.filter { g in
            guard let old = seen[g.id], g.lastSeq > old else { return false }
            // 正在看的、免打扰的、没有未读的（多半是自己发的）都不提示
            return g.id != selected && !muted.contains(g.id) && g.unread > 0 && !g.lastText.hasPrefix("我：")
        }
    }
    /// 预览一行里把「谁：说了什么」拆开
    static func split(_ lastText: String) -> (who: String, what: String) {
        guard let r = lastText.range(of: "：") else { return ("", lastText) }
        return (String(lastText[..<r.lowerBound]), String(lastText[r.upperBound...]))
    }

    /// 按一下 Esc 该收起哪一层：先是盖在最上面的菜单、大图（它盖住整个窗口，从群资料里点开的也在群资料上面）、整页（资料、聊天分组），再是多选，最后是群内搜索。
    /// profile：盖满内容区的整页开着（资料、聊天分组、分组的编辑页）。typing：焦点在某个输入框里。这时多选和群内搜索交给那一页自己处理（比如搜索框里按 Esc 是清空）
    /// 都没有了再轮到左边的列表：清掉搜索词（listSearch），然后从别的分组回到「全部」（folder）。
    /// panel：输入框边上的面板（附件、表情、话术）开着，而焦点不在任何输入框里。焦点在聊天输入框里时由它自己收。
    /// blank：焦点虽然在聊天输入框里，但框是空的、没引用也没开面板。焦点平时都在那儿，不放过这种的话列表这两步永远轮不到
    static func escTarget(menu: Bool, profile: Bool, viewer: Bool, selecting: Bool, chatSearch: Bool, typing: Bool, blank: Bool = false, panel: Bool = false, listSearch: Bool = false, folder: Bool = false) -> EscTarget? {
        if menu { return .menu }
        if viewer { return .viewer }
        if profile { return .profile }
        if typing, !blank || selecting || chatSearch { return nil }
        if panel { return .panel }
        if selecting { return .selection }
        if chatSearch { return .chatSearch }
        if listSearch { return .listSearch }
        return folder ? .folder : nil
    }

    /// 按一下回车该怎么办。confirm：确认框开着；covered：资料页、分组页、大图、消息面板盖在聊天上；
    /// composing：焦点在聊天输入框这种多行的框里（单行的搜索框、备注框不算）；plain：没带 ⌘、Shift 这些键
    static func enterMove(confirm: Bool, covered: Bool, composing: Bool, plain: Bool) -> EnterMove {
        if confirm, plain { return .accept }
        // 上面盖着东西时，回车（⌘ 回车、Shift 回车也一样）落到后面的输入框里，会把看不见的草稿发出去或者改掉
        return (confirm || covered) && composing ? .swallow : .pass
    }
    /// 启动时要不要把两个写开关关掉：连的是正式站，而开关是在演示数据里打开的
    static func dropsDemoWrites(demo: Bool, markedInDemo: Bool) -> Bool { !demo && markedInDemo }

    static func nextAppearance(_ a: String) -> String { a == "auto" ? "light" : a == "light" ? "dark" : "auto" }
    static func appearanceName(_ a: String) -> String { a == "light" ? "浅色" : a == "dark" ? "深色" : a == NightHours.mode ? "定时深色" : "跟随系统" }
    static let accentTitles = ["indigo": "靛蓝", "blue": "天蓝", "green": "青绿", "orange": "橙色", "pink": "玫红"]
    static let wallpapers: [(id: String, name: String)] = [("pattern", "图案"), ("gradient", "渐变"), ("plain", "纯色")]

    /// 版本号：读不到写「—」
    static func version(_ info: [String: Any]?) -> String {
        let v = info?["CFBundleShortVersionString"] as? String ?? "", b = info?["CFBundleVersion"] as? String ?? ""
        return v.isEmpty ? "—" : b.isEmpty ? v : "\(v)（\(b)）"
    }

    static func badgeText(_ n: Int) -> String { n <= 0 ? "" : n > 99 ? "99+" : "\(n)" }
    /// 菜单栏图标：数字是有未读的会话数，菜单里列前几个
    static func statusModel(_ chats: [StatusModel.Chat], limit: Int = 5) -> StatusModel {
        let unread = chats.filter { $0.unread > 0 }
        return StatusModel(title: badgeText(unread.count), chats: Array(unread.prefix(limit)), more: max(0, unread.count - limit))
    }

    /// 启动后要不要换到上次的会话：开关开着、上次那个群还在、现在停的不是它
    static func restoreTarget(enabled: Bool, last: String?, selected: String?, groups: [String]) -> String? {
        guard enabled, let last, !last.isEmpty, last != selected, groups.contains(last) else { return nil }
        return last
    }
}
