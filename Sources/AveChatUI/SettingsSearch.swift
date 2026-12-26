import SwiftUI
import AppKit
import ChatCore

/// 设置里搜索。能搜到什么是一张写好的表（SettingsIndex），标题和页面上的那一行一字不差：点了以后靠它找到那一行，滚过去闪一下。
/// 表里的每一条都有测试真的走一遍，页面上改了名字、表里没跟着改会测出来
struct SettingsHit: Identifiable, Equatable {
    enum Kind { case page, section, row }
    let page: String, title: String
    var kind = Kind.row
    /// 在哪一组下面，写在结果的第二行
    var section = ""
    /// 别的叫法：标题里没有、但人会这么搜的词
    var words = ""
    /// 快捷键那几条右边画的键帽
    var combos: [[String]] = []
    var id: String { "\(page)|\(kind)|\(section)|\(title)" }
}

enum SettingsIndex {
    static let fixed: [SettingsHit] = [
        .init(page: "general", title: "发送键", section: "输入", words: "回车 换行 enter command"),
        .init(page: "general", title: "打字符脸换成表情", section: "打字时", words: "emoji 笑脸 自动替换"),
        .init(page: "general", title: "拼写检查", section: "打字时", words: "英文 红线 单词 spell"),
        .init(page: "general", title: "紧凑列表", section: "界面", words: "行高 密度 会话列表"),
        .init(page: "general", title: "大表情", section: "界面", words: "emoji 放大"),
        .init(page: "general", title: "在菜单栏显示图标", section: "界面", words: "状态栏 未读数"),
        .init(page: "general", title: "省电", section: "省电", words: "动图 动画 电池 减弱动态"),
        .init(page: "general", title: "启动时打开上次的会话", section: "启动", words: "开机 恢复"),
        .init(page: "general", title: "语言", kind: .section, words: "中文 英文 english language"),
        .init(page: "notifications", title: "新消息提示条", section: "窗口里的提示", words: "弹窗 横幅 banner"),
        .init(page: "notifications", title: "提示条里显示消息内容", section: "窗口里的提示", words: "预览 隐私"),
        .init(page: "notifications", title: "提示音", kind: .section, words: "声音 铃声 静音 sound"),
        .init(page: "notifications", title: "发送成功时响一声", section: "发送", words: "声音 提示音"),
        .init(page: "notifications", title: "程序坞角标", section: "程序坞", words: "dock 红点 未读数 图标"),
        .init(page: "notifications", title: "图标上数什么", section: "程序坞", words: "角标 会话数 消息条数 未读数 dock"),
        .init(page: "notifications", title: "免打扰的也算进角标", section: "程序坞", words: "静音 未读数 dock"),
        .init(page: "notifications", title: "来新消息时图标弹一下", section: "程序坞", words: "dock 跳动"),
        .init(page: "notifications", title: "macOS 系统通知", section: "系统通知", words: "通知中心 权限"),
        .init(page: "notifications", title: "免打扰的会话", section: "免打扰", words: "静音 屏蔽 mute"),
        .init(page: "notifications", title: "恢复默认", words: "重置 通知"),
        .init(page: "privacy", title: "允许发送、撤回和禁言", section: "对正式站的写操作", words: "只读 发不了 权限 群管理"),
        .init(page: "privacy", title: "把已读同步到服务器", section: "对正式站的写操作", words: "已读 未读 只读"),
        // 设了密码以后下面的几行会变，落在这一整段上，设没设都找得到
        .init(page: "privacy", title: "密码锁", kind: .section, words: "锁屏 上锁 自动锁 触控 指纹 touch id 修改密码 忘记密码"),
        .init(page: "privacy", title: "代币卡片", section: "链接预览", words: "合约 地址 价格 市值 币"),
        .init(page: "privacy", title: "链接预览", section: "链接预览", words: "推文 网页 推特 twitter x"),
        .init(page: "privacy", title: "登录状态", section: "登录", words: "账号"),
        .init(page: "privacy", title: "登录保存在哪", section: "登录", words: "钥匙串 密码 keychain"),
        .init(page: "privacy", title: "多久过期", section: "登录", words: "会话 重新登录"),
        .init(page: "privacy", title: "退出登录", section: "登录", words: "登出 注销 换账号 logout"),
        .init(page: "privacy", title: "保存的位置", section: "本机数据", words: "文件夹 路径 访达"),
        .init(page: "data", title: "数据来源", kind: .section, words: "演示数据 正式站 切换"),
        .init(page: "data", title: "图片缓存", section: "缓存", words: "内存 占用 清理"),
        .init(page: "data", title: "聊天消息", section: "缓存", words: "聊天记录 保存 硬盘"),
        .init(page: "data", title: "语音和视频", section: "缓存", words: "临时文件 播放"),
        .init(page: "data", title: "全部清空", section: "仅本机数据", words: "删除 清理 重置"),
        .init(page: "appearance", title: "浅色和深色", kind: .section, words: "夜间 黑夜 白天 暗色 主题 定时 自动 跟随系统 dark light"),
        .init(page: "appearance", title: "主色", kind: .section, words: "颜色 配色 主题色 自定义 色号"),
        .init(page: "appearance", title: "聊天背景", kind: .section, words: "壁纸 图片 自选图 图案 渐变 纯色 虚化 wallpaper"),
        .init(page: "appearance", title: "消息字体", kind: .section, words: "圆体 宋体 苹方 font"),
        .init(page: "appearance", title: "消息字号", kind: .section, words: "字体大小 放大 缩小 文字"),
        .init(page: "folders", title: "显示分组标签", words: "分组名 会话列表"),
        .init(page: "folders", title: "分组栏位置", kind: .section, words: "左边 上面 标签栏"),
        .init(page: "account", title: "显示名", section: "账号", words: "昵称 名字 头像"),
        .init(page: "account", title: "App 账号", section: "账号", words: "id 复制 uid"),
        .init(page: "about", title: "三类功能", kind: .section, words: "仅本机 演示 真功能 标签"),
    ]
    private static let pageWords = ["general": "常用 基本", "notifications": "提醒 消息", "privacy": "安全 权限 登录", "data": "缓存 存储 清理", "appearance": "主题 皮肤 颜色 夜间", "folders": "文件夹 分类", "shortcuts": "键盘 热键 按键", "about": "版本 版本号 说明", "account": "个人 头像 昵称"]

    /// 全部：每一页本身、每一页里的行，加上快捷键一览里的每一条、可以逐类清空的每一类
    static func all(sendWithEnter: Bool) -> [SettingsHit] {
        SettingsCatalog.all.map { SettingsHit(page: $0.id, title: $0.name, kind: .page, words: pageWords[$0.id] ?? "") } + fixed
            + LocalCategory.allCases.map { SettingsHit(page: "data", title: $0.name, section: "仅本机数据", words: "清空 删除") }
            + CommandCatalog.shortcutGroups(sendWithEnter: sendWithEnter).flatMap { g in g.lines.map { SettingsHit(page: "shortcuts", title: $0.title, section: g.name, combos: $0.combos) } }
    }

    /// 按标题、别的叫法、所在的组和页找；也认拼音全拼和首字母。最像的排前面，一样像的照表里的先后；快捷键那几十条除了名字一字不差的，都排在设置后面
    static func find(_ query: String, _ list: [SettingsHit]) -> [SettingsHit] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return [] }
        let tight = q.replacingOccurrences(of: " ", with: ""), latin = tight.unicodeScalars.allSatisfy { ("a"..."z").contains($0) }
        func score(_ h: SettingsHit) -> Int? {
            let t = h.title.lowercased(), late = h.combos.isEmpty ? 0 : 20
            if t == q { return 0 }
            if t.hasPrefix(q) { return 2 + late }
            if t.contains(q) { return 4 + late }
            if latin {
                let key = Contacts.pinyin(h.title), first = Contacts.initials(key), full = key.replacingOccurrences(of: " ", with: "")
                if first.hasPrefix(tight) || full.hasPrefix(tight) { return 6 + late }
                // 一两个字母在中间撞上的太多：三个起才往中间找
                if tight.count > 2, first.contains(tight) || full.contains(tight) { return 8 + late }
            }
            if h.words.lowercased().contains(q) { return 10 + late }
            if latin, tight.count == 2, Contacts.initials(Contacts.pinyin(h.title)).contains(tight) { return 11 + late }
            if latin, tight.count > 1, h.words.split(separator: " ").contains(where: { let k = Contacts.pinyin(String($0)); return Contacts.initials(k) == tight || k.replacingOccurrences(of: " ", with: "").hasPrefix(tight) }) { return 12 + late }
            if h.kind != .page, h.section.lowercased().contains(q) || SettingsCatalog.page(h.page).name.lowercased().contains(q) { return 14 + late }
            return nil
        }
        return list.enumerated().compactMap { i, h in score(h).map { (h, $0, i) } }.sorted { ($0.1, $0.2) < ($1.1, $1.2) }.map(\.0)
    }
}

// ---- 落到那一行 ----
/// 从搜索结果点过来要落在哪一行。那一行自己认出来，滚到眼前、垫一层主色闪一下
@MainActor @Observable final class SettingsSpot {
    static let shared = SettingsSpot()
    struct Target: Equatable { let page: String, kind: SettingsHit.Kind, title: String, tick: Int }
    private(set) var target: Target?
    /// 闪过的那一次：整页重画（换主色）时不再闪一遍
    @ObservationIgnored fileprivate(set) var played = 0
    static let come = 0.2, hold = 0.45, go = 0.55, alpha = 0.12
    func aim(_ h: SettingsHit) { target = h.kind == .page ? nil : Target(page: h.page, kind: h.kind, title: h.title, tick: (target?.tick ?? played) + 1) }
    static func open(_ h: SettingsHit, _ app: AppModel) { SettingsDepth.shared.page = nil; shared.aim(h); app.ui.openSettings(h.page) }
}

private struct SettingsPageKey: EnvironmentKey { static let defaultValue = "" }
extension EnvironmentValues {
    /// 这一行在设置的哪一页。两页里有同名的行，换页时旧的那页还在淡出，靠它分清
    var settingsPage: String { get { self[SettingsPageKey.self] } set { self[SettingsPageKey.self] = newValue } }
}
extension View {
    /// 挂在设置的一行、一组上：搜索落到它时滚过来闪一下
    func settingsSpot(_ kind: SettingsHit.Kind, _ title: String, radius: CGFloat = 0) -> some View { modifier(SpotMark(kind: kind, title: title, radius: radius)) }
}
private struct SpotMark: ViewModifier {
    let kind: SettingsHit.Kind, title: String, radius: CGFloat
    @Environment(\.settingsPage) private var page
    func body(content: Content) -> some View {
        content.overlay {
            if let t = SettingsSpot.shared.target, t.title == title, t.kind == kind, t.page == page { SpotFlash(tick: t.tick, radius: radius).allowsHitTesting(false).accessibilityHidden(true) }
        }
    }
}
private struct SpotFlash: NSViewRepresentable {
    let tick: Int, radius: CGFloat
    func makeNSView(context: Context) -> Spot { let v = Spot(); v.wantsLayer = true; v.layer?.cornerRadius = radius; v.layer?.opacity = 0; v.tick = tick; return v }
    func updateNSView(_ v: Spot, context: Context) { if v.tick != tick { v.tick = tick; v.play() } }
    final class Spot: NSView {
        var tick = 0
        override var isFlipped: Bool { true }
        override func hitTest(_ p: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window != nil { play() } }
        func play() {
            // 换页那一下这一行还没排好，记住滚动位置的那个（ScrollKeeper）也在下一拍才滚：等它们都过去再滚
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                guard let self, self.window != nil, self.tick > SettingsSpot.shared.played else { return }
                SettingsSpot.shared.played = self.tick
                self.reveal(); self.flash()
            }
        }
        private func reveal() {
            guard let s = enclosingScrollView, let doc = s.documentView else { return }
            let clip = s.contentView, r = convert(bounds, to: doc), top = s.contentInsets.top, room = clip.bounds.height - top
            // 本来就整个看得见：不滚
            if r.minY >= clip.bounds.minY + top + 8, r.maxY <= clip.bounds.maxY - 8 { return }
            let y = max(-top, min(r.minY - top - max(16, (room - r.height) * 0.35), doc.frame.height - clip.bounds.height)), to = NSPoint(x: clip.bounds.minX, y: y)
            guard !Motion.reduced else { clip.setBoundsOrigin(to); s.reflectScrolledClipView(clip); return }
            let from = clip.bounds.minY
            NSAnimationContext.runAnimationGroup { c in
                c.duration = 0.3; c.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                clip.animator().setBoundsOrigin(to)
            }
            // 窗口被整个挡住、屏幕锁着时系统不走这段动画，会停在原处：到点了还没动就直接过去
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.34) { [weak clip, weak s] in
                guard let clip, let s else { return }
                if abs(clip.bounds.minY - from) < 1 { clip.setBoundsOrigin(to) }
                s.reflectScrolledClipView(clip)
            }
        }
        private func flash() {
            guard let layer else { return }
            effectiveAppearance.performAsCurrentDrawingAppearance { layer.backgroundColor = NSColor(Theme.accent).withAlphaComponent(SettingsSpot.alpha).cgColor }
            let all = SettingsSpot.come + SettingsSpot.hold + SettingsSpot.go
            let a = CAKeyframeAnimation(keyPath: "opacity"); a.values = [0, 1, 1, 0]
            a.keyTimes = [0, NSNumber(value: SettingsSpot.come / all), NSNumber(value: (SettingsSpot.come + SettingsSpot.hold) / all), 1]; a.duration = all
            layer.add(a, forKey: "flash")
        }
    }
}

// ---- 左栏里的搜索框和结果 ----
struct SettingsSearchBox: View {
    @Binding var query: String
    /// 加一：把焦点给它、让它放开焦点
    var focus = 0, blur = 0
    var onFocus: (Bool) -> Void = { _ in }
    var onMove: (Int) -> Void, onSubmit: () -> Void
    @State private var leave = 0
    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Theme.muted)
            ChatListSearchField(text: $query, placeholder: "搜索设置", focusTick: focus, blurTick: blur + leave, onMove: onMove, onSubmit: onSubmit, onEscape: { if query.isEmpty { leave += 1 } else { query = "" } }, onFocus: onFocus)
            if !query.isEmpty { Button { query = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(Theme.faint) }.buttonStyle(.plain).help("清空") }
        }.padding(.horizontal, 12).frame(height: 32).background(Theme.chip, in: .capsule).padding(.horizontal, 12).padding(.bottom, 6)
    }
}

struct SettingsResults: View {
    let hits: [SettingsHit], query: String
    /// 上下键挑到哪一条
    let at: Int
    let open: (Int) -> Void
    var body: some View {
        if hits.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 22, weight: .light)).foregroundStyle(Theme.faint)
                Text("设置里没有「\(query.trimmingCharacters(in: .whitespaces))」").font(.system(size: 13)).foregroundStyle(Theme.muted).lineLimit(2).multilineTextAlignment(.center)
            }.padding(.horizontal, 20).padding(.top, 44).frame(maxWidth: .infinity)
        } else {
            LazyVStack(spacing: 2) { ForEach(Array(hits.enumerated()), id: \.element.id) { i, h in SettingsResultRow(hit: h, on: i == at) { open(i) }.id(h.id) } }
                .padding(.horizontal, 8).padding(.top, 2).padding(.bottom, 80)
        }
    }
}
private struct SettingsResultRow: View {
    let hit: SettingsHit, on: Bool
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        let page = SettingsCatalog.page(hit.page)
        Button(action: action) {
            HStack(spacing: 11) {
                IconTile(icon: page.icon, color: on ? .white.opacity(0.22) : page.color)
                VStack(alignment: .leading, spacing: 2) {
                    Text(hit.title).font(.system(size: 13.5)).foregroundStyle(on ? .white : Theme.text).lineLimit(1)
                    if hit.kind != .page { Text(hit.section.isEmpty ? page.name : "\(page.name) › \(hit.section)").font(.system(size: 11.5)).foregroundStyle(on ? .white.opacity(0.85) : Theme.muted).lineLimit(1) }
                }.frame(maxWidth: .infinity, alignment: .leading)
                if let keys = hit.combos.first { Text(keys.joined(separator: " ")).font(.system(size: 12, design: .rounded)).foregroundStyle(on ? .white.opacity(0.85) : Theme.muted).lineLimit(1).fixedSize() }
            }.padding(.horizontal, 10).frame(height: hit.kind == .page ? 40 : 46).background(on ? Theme.accentSolid : hover ? Theme.hover : .clear, in: .rect(cornerRadius: 11)).contentShape(.rect)
        }.buttonStyle(.plain).onHover { hover = $0 }.accessibilityAddTraits(on ? .isSelected : [])
    }
}
