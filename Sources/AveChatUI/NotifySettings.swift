import SwiftUI
import AppKit
import ChatCore

/// 「设置 › 通知」里的几样：提示音、发送成功音、程序坞图标弹一下、提示条带不带内容。都存在 settings.extra，键名以 notify. 开头。
/// 只在应用开着时管用，不向系统申请通知权限，不弹系统通知
@MainActor enum NotifySettings {
    static let sound = "notify.sound", sent = "notify.sent", bounce = "notify.bounce", text = "notify.text"
    struct Sound: Identifiable, Equatable { let id: String, name: String }
    /// 都是系统自带的声音。第一个是不出声
    static let sounds = [Sound(id: "", name: "无"), Sound(id: "Pop", name: "气泡"), Sound(id: "Glass", name: "玻璃"), Sound(id: "Ping", name: "叮"), Sound(id: "Purr", name: "咕噜"),
                         Sound(id: "Blow", name: "吹气"), Sound(id: "Bottle", name: "瓶口"), Sound(id: "Submarine", name: "水下"), Sound(id: "Hero", name: "号角")]
    /// 消息发出去以后那一声：短、轻，和上面的都不重样
    static let sentSound = "Tink"

    /// 不认识的名字（以后换了一批）当作不出声
    static func chosen(_ s: AppSettings) -> String { let v = s.extra[sound] ?? ""; return sounds.contains { $0.id == v } ? v : "" }
    static func showsText(_ s: AppSettings) -> Bool { s.flag(text, true) }
    /// 设置入口右边的一句
    static func summary(_ s: AppSettings) -> String {
        switch (s.inAppBanner, !chosen(s).isEmpty) {
        case (true, true): "提示条和声音"
        case (true, false): "窗口内提示"
        case (false, true): "只有声音"
        case (false, false): "已关"
        }
    }
    /// 这一页的开关回到刚装好的样子。免打扰的名单不动：那是一个个挑出来的
    static func restore(_ s: AppSettings) {
        s.inAppBanner = true
        s.extra = s.extra.filter { !$0.key.hasPrefix("notify.") && $0.key != "dockBadge" }
    }
    static func untouched(_ s: AppSettings) -> Bool { s.inAppBanner && s.flag("dockBadge", true) && !s.extra.contains { $0.key.hasPrefix("notify.") } }
}

/// 真的出声、弹图标的地方。截图检查和测试里不出声：那时候人可能正用着这台电脑
@MainActor final class NotifyBell {
    static let shared = NotifyBell()
    /// 测试里换掉这几样，看该不该响、响的是哪个
    var player: ((String) -> Void)?, bouncer: (() -> Void)?
    var clock: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    private var last = -Double.infinity
    private var playing: NSSound?

    /// 别的群来了新消息（免打扰的、正看着的已经挑掉了）
    func arrived(_ app: AppModel) {
        let s = NotifySettings.chosen(app.settings)
        // 几个群同时来、一阵阵来：同一秒里只响一次
        if !s.isEmpty, clock() - last >= 1 { last = clock(); play(s, app) }
        if app.settings.flag(NotifySettings.bounce) { bounce(app) }
    }
    /// 自己的消息，服务器收下了
    func sent(_ app: AppModel) { if app.settings.flag(NotifySettings.sent) { play(NotifySettings.sentSound, app) } }
    /// 设置里点一下试听：每次都响，不受「一秒一次」管
    func preview(_ s: String, _ app: AppModel) { if s.isEmpty { playing?.stop() } else { play(s, app) } }

    private func play(_ name: String, _ app: AppModel) {
        if let player { player(name); return }
        guard !app.probing else { return }
        // 上一声还没完就停掉，不叠着响
        playing?.stop(); playing = NSSound(named: name); playing?.play()
    }
    private func bounce(_ app: AppModel) {
        if let bouncer { bouncer(); return }
        // 应用就在最前面时系统本来也不弹
        guard !app.probing, !NSApp.isActive else { return }
        NSApp.requestUserAttention(.informationalRequest)
    }
}

/// 一排排小块，点哪个用哪个，顺便响一声
struct SoundPicker: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let now = NotifySettings.chosen(app.settings)
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 8)], spacing: 8) {
            ForEach(NotifySettings.sounds) { s in
                let on = s.id == now
                Button { app.settings.extra[NotifySettings.sound] = s.id; NotifyBell.shared.preview(s.id, app) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: s.id.isEmpty ? "speaker.slash" : on ? "speaker.wave.2.fill" : "speaker.wave.2").font(.system(size: 11.5)).frame(width: 16)
                        Text(s.name).font(.system(size: 13, weight: on ? .medium : .regular))
                    }
                    .foregroundStyle(on ? Theme.accentInk : Theme.text2).frame(maxWidth: .infinity).frame(height: 34)
                    .background(on ? Theme.accentSoft : Theme.chip, in: .rect(cornerRadius: 10))
                    .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.accent.opacity(on ? 0.7 : 0), lineWidth: 1.5) }.contentShape(.rect)
                }
                .buttonStyle(.press).animation(Motion.row, value: on).help(s.id.isEmpty ? "不出声" : "点一下试听").accessibilityLabel(s.name).accessibilityAddTraits(on ? .isSelected : [])
            }
        }.padding(12)
    }
}

/// 免打扰的名单：一个个关，或者全部取消。从通知页更深一级滑进来
struct MutedPage: View {
    @Environment(AppModel.self) private var app
    let back: () -> Void
    /// 打开时有哪些。关掉一个以后那一行还在，点错了能当场开回来
    @State private var ids: [String]?
    static func order(_ app: AppModel) -> [String] {
        let all = app.local.data.mutedChats, known = app.store.groups.map(\.id).filter(all.contains)
        return known + all.subtracting(known).sorted()
    }
    /// 只关还开着的
    static func clear(_ app: AppModel) { for id in order(app) where app.local.isMuted(id) { app.local.toggleMute(id) } }
    var body: some View {
        let list = ids ?? Self.order(app), left = app.local.data.mutedChats.count
        CoverFrame(title: "免打扰的会话", back: back) { EmptyView() } content: {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if list.isEmpty {
                        EmptyNote(icon: "bell", title: "没有免打扰的会话", detail: "在会话上点右键可以设成免打扰").frame(height: 260)
                    } else {
                        SettingsSection(title: "\(left) 个会话免打扰", tag: .local, footer: "免打扰的会话来了新消息不出提示条、不响、程序坞图标不弹。只保存在这台电脑上，手机 App 里不受影响。") {
                            ForEach(list, id: \.self) { row($0) }
                        }
                        SettingsSection {
                            SettingsAction(title: "全部取消免打扰", icon: "bell", danger: true, disabled: left == 0) {
                                Confirm.ask("全部取消免打扰？", "\(left) 个会话都会重新提示新消息，想改回来要逐个再设。", ok: "全部取消", danger: true) { Self.clear(app) }
                            }
                        }
                    }
                }
                .frame(maxWidth: 640).padding(.horizontal, 28).padding(.top, 4).padding(.bottom, 36).frame(maxWidth: .infinity)
            }.scrollIndicators(.never)
        }
        .onAppear { if ids == nil { ids = Self.order(app) } }
    }
    private func row(_ id: String) -> some View {
        let g = app.store.group(id), name = g?.name ?? "已经不在列表里的会话", on = app.local.isMuted(id)
        return HStack(spacing: 11) {
            Avatar(name: name, key: id, path: g.flatMap { app.store.mediaPath($0.avatarURL) }, size: 32)
            Text(name).font(.system(size: 13.5)).foregroundStyle(on ? Theme.text : Theme.muted).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Toggle("免打扰：\(name)", isOn: Binding(get: { on }, set: { if $0 != app.local.isMuted(id) { app.local.toggleMute(id) } })).aveSwitch().labelsHidden()
        }.padding(.horizontal, 14).frame(minHeight: 50)
    }
}
