import SwiftUI
import AppKit
import ChatCore

/// 「设置 › 通知」里的几样：提示音、发送成功音、程序坞图标弹一下、提示条带不带内容。都存在 settings.extra，键名以 notify. 开头。
/// 只在应用开着时管用，不向系统申请通知权限，不弹系统通知
@MainActor enum NotifySettings {
    static let sound = "notify.sound", sent = "notify.sent", bounce = "notify.bounce", text = "notify.text"
    struct Sound: Identifiable, Equatable { let id: String, name: String, icon: String, tint: UInt32, note: String }
    /// 都是系统自带的声音，备注照实际听到的长短、高低写。第一个是不出声
    static let sounds = [
        Sound(id: "", name: "无", icon: "speaker.slash.fill", tint: 0x8b8e9a, note: "不出声"),
        Sound(id: "Pop", name: "气泡", icon: "bubble.left.fill", tint: 0x5b63ee, note: "短短一下，最不打扰"),
        Sound(id: "Glass", name: "玻璃", icon: "wineglass.fill", tint: 0x0ea5b7, note: "清脆，有余音"),
        Sound(id: "Ping", name: "叮", icon: "bell.fill", tint: 0xf09a37, note: "清亮的一声铃"),
        Sound(id: "Purr", name: "咕噜", icon: "cat.fill", tint: 0xd9730d, note: "低低的，像猫"),
        Sound(id: "Blow", name: "吹气", icon: "wind", tint: 0x64a6d8, note: "柔和，拖得最长"),
        Sound(id: "Bottle", name: "瓶口", icon: "waterbottle.fill", tint: 0x2f9e8f, note: "圆圆的一声"),
        Sound(id: "Submarine", name: "水下", icon: "water.waves", tint: 0x3478f6, note: "像从水底传来"),
        Sound(id: "Hero", name: "号角", icon: "megaphone.fill", tint: 0xe5533d, note: "最响，不容易错过"),
        Sound(id: "Frog", name: "蛙鸣", icon: "leaf.fill", tint: 0x34a853, note: "俏皮，很短"),
        Sound(id: "Morse", name: "电报", icon: "antenna.radiowaves.left.and.right", tint: 0x6b7280, note: "干脆的一点"),
        Sound(id: "Funk", name: "放克", icon: "music.note", tint: 0x8b5fe0, note: "有弹性的低音")
    ]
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
@MainActor @Observable final class NotifyBell {
    static let shared = NotifyBell()
    /// 正在试听哪个：设置里那一格的图标跟着动
    private(set) var trying: String?
    @ObservationIgnored private var tries = 0
    /// 测试里换掉这几样，看该不该响、响的是哪个
    @ObservationIgnored var player: ((String) -> Void)?
    @ObservationIgnored var bouncer: (() -> Void)?
    @ObservationIgnored var clock: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    @ObservationIgnored private var last = -Double.infinity
    @ObservationIgnored private var playing: NSSound?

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
    func preview(_ s: String, _ app: AppModel) {
        tries += 1; let n = tries
        guard !s.isEmpty else { playing?.stop(); trying = nil; return }
        play(s, app); trying = s
        Task { try? await Task.sleep(for: .seconds(0.9)); if n == tries { trying = nil } }
    }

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

/// 一格一个声音：图标、名字、听起来什么样。点哪个用哪个，当场响一声，图标跟着动
struct SoundPicker: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let now = NotifySettings.chosen(app.settings), trying = NotifyBell.shared.trying
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 168), spacing: 8)], spacing: 8) {
            ForEach(NotifySettings.sounds) { s in
                SoundTile(s: s, on: s.id == now, ringing: s.id == trying) { app.settings.extra[NotifySettings.sound] = s.id; NotifyBell.shared.preview(s.id, app) }
            }
        }.padding(12)
    }
}
private struct SoundTile: View {
    let s: NotifySettings.Sound, on: Bool, ringing: Bool, pick: () -> Void
    @State private var hover = false
    /// 点一次跳一下：连着点同一个也跳，别的格子不跟着跳
    @State private var hops = 0
    var body: some View {
        Button { if !Motion.reduced { hops += 1 }; pick() } label: {
            HStack(spacing: 10) {
                IconTile(icon: s.icon, color: Color(hex: s.tint), size: 32).symbolEffect(.bounce, value: hops)
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.name).font(.system(size: 13.5, weight: .medium)).foregroundStyle(on ? Theme.accentInk : Theme.text)
                    Text(s.note).font(.system(size: 11.5)).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.85)
                }.frame(maxWidth: .infinity, alignment: .leading)
                // 响着：声波；选着：对勾；鼠标放上来：播放
                ZStack {
                    if ringing { Image(systemName: "waveform").symbolEffect(.variableColor.iterative, options: .repeating, isActive: !Motion.reduced) }
                    else if on { Image(systemName: "checkmark.circle.fill") }
                    else if hover, !s.id.isEmpty { Image(systemName: "play.circle").foregroundStyle(Theme.faint) }
                }.font(.system(size: 15)).foregroundStyle(Theme.accent).frame(width: 20)
            }
            .padding(.horizontal, 10).frame(height: 54)
            .background(on ? Theme.accentSoft : hover ? Theme.hover : Theme.chip.opacity(0.6), in: .rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.accent.opacity(on ? 0.7 : 0), lineWidth: 1.5) }.contentShape(.rect)
        }
        .buttonStyle(.press).onHover { hover = $0 }.animation(Motion.row, value: on).animation(Motion.row, value: hover)
        .help(s.id.isEmpty ? "不出声" : "点一下就响").accessibilityLabel("\(s.name)，\(s.note)").accessibilityAddTraits(on ? .isSelected : [])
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
