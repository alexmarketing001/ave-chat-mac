import SwiftUI
import AppKit
import ChatCore

/// 群资料里「图片和视频 / 文件 / 链接 / 语音」几栏。接口没有按类型查消息，只能从这台电脑已经取到的消息里找，
/// 所以每一栏上面都写明「只包含已加载的消息」、查到了哪一天。快滚到底时自动往前取（见 InfoFeed），也能自己点

/// 几栏那张卡的第一行：这句说明 + 往前取
struct GroupInfoLoadedNote: View {
    @Environment(AppModel.self) private var app
    let group: ChatGroup, feed: InfoFeed
    let found: String
    /// 图片那一栏：多一个「选择」
    var pickable = false
    var body: some View {
        let c = app.store.conversations[group.id] ?? Conversation(), picking = app.ui.mediaPicking
        HStack(spacing: 10) {
            // verbatim：字面量直接放进 Text 会给数字加千分位（1,150 条），和上面的「5000 位成员」写法对不上
            Text(verbatim: c.loaded ? Self.text(c, found: found) : "只包含已加载的消息").font(.system(size: 12.5)).foregroundStyle(Theme.muted).lineLimit(1)
            Spacer(minLength: 0)
            if feed.busy || c.loadingOlder || !c.loaded && c.error == nil { Spinner(size: .line) }
            else if c.hasOlder { PushButton(title: "再往前取一些", height: 26) { feed.pull() }.environment(\.flatButtons, true) }
            else if c.loaded { Text("更早的已经没有了").font(.system(size: 12)).foregroundStyle(Theme.faint).lineLimit(1) }
            if pickable { PushButton(title: picking ? "完成" : "选择", height: 26) { withAnimation(Motion.row) { if picking { app.ui.stopPicking() } else { app.ui.mediaPicking = true } } }.environment(\.flatButtons, true) }
        }.padding(.leading, 16).padding(.trailing, 12).frame(height: 46).overlay(alignment: .bottom) { CardLine(inset: 16) }.slice(first: true)
    }
    static func text(_ c: Conversation, found: String, _ t: Timeline = Timeline()) -> String {
        "只包含已加载的消息：\(c.messages.count) 条里\(found)" + (c.messages.first.map { $0.sentAt > 0 ? "，已查到 \(Contacts.day($0.sentAt, t))" : "" } ?? "")
    }
}

/// 一栏里还一样都没有时，是真的没有，还是还没找完
enum InfoWait: Equatable {
    /// first：第一页还没到；more：手里的找过了没有，还在往前取
    case none, first, more
    @MainActor static func now(_ c: Conversation?, _ feed: InfoFeed, hold: Bool) -> InfoWait {
        guard let c, !hold else { return .first }
        if !c.loaded { return c.error == nil ? .first : .none }
        // 停稳了才开始往前取：还没开始的那一小会儿也算在找，不然先闪一下「没有」
        return feed.busy || c.loadingOlder || c.hasOlder && !feed.tried ? .more : .none
    }
    func found(_ none: String) -> String { self == .none ? none : "还没有找到" }
}
/// 文件、链接、语音三栏空着时：第一页没到画三行骨架，还在往前取写「正在往前找…」，都找完了才说没有
private struct InfoEmptyOr: View {
    let wait: InfoWait, icon: String, text: String
    var body: some View {
        if wait == .first { Skeleton(.files(3)).padding(.vertical, 3).slice(last: true) } else { GroupInfoEmpty(icon: icon, text: wait == .more ? "正在往前找…" : text) }
    }
}

struct GroupInfoEmpty: View {
    let icon: String, text: String
    var body: some View {
        VStack(spacing: 10) { Image(systemName: icon).font(.system(size: 28, weight: .light)).foregroundStyle(Theme.faint); Text(text).font(.system(size: 13)).foregroundStyle(Theme.muted) }.frame(maxWidth: .infinity).frame(height: 180).slice(last: true)
    }
}

/// 「名字 · 时间」；from：在哪个群里发的（一个人的资料页里要写）
@MainActor private func byline(_ app: AppModel, _ uid: String, _ at: Int, from chat: String? = nil) -> String {
    let who = chat.map { app.store.group($0)?.name ?? "—" } ?? (uid == app.store.me ? "我" : app.name(of: uid))
    return "\(who) · \(Contacts.when(at))"
}

struct GroupInfoFiles: View {
    @Environment(AppModel.self) private var app
    let group: ChatGroup, shelf: InfoShelf, feed: InfoFeed
    var hold = false
    var body: some View {
        let items = hold ? [] : shelf.files, wait = InfoWait.now(app.store.conversations[group.id], feed, hold: hold)
        GroupInfoLoadedNote(group: group, feed: feed, found: items.isEmpty ? wait.found("没有文件") : "找到 \(items.count) 个")
        if items.isEmpty { InfoEmptyOr(wait: wait, icon: "doc", text: "已加载的消息里没有文件") }
        ForEach(items) { f in InfoFileRow(item: f, chat: group.id, last: f.id == items.last?.id) }
    }
}
struct GroupInfoLinks: View {
    @Environment(AppModel.self) private var app
    let group: ChatGroup, shelf: InfoShelf, feed: InfoFeed
    var hold = false
    var body: some View {
        let items = hold ? [] : shelf.links, wait = InfoWait.now(app.store.conversations[group.id], feed, hold: hold)
        GroupInfoLoadedNote(group: group, feed: feed, found: items.isEmpty ? wait.found("没有链接") : "找到 \(items.count) 个")
        if items.isEmpty { InfoEmptyOr(wait: wait, icon: "link", text: "已加载的消息里没有链接") }
        ForEach(items) { l in InfoLinkRow(item: l, chat: group.id, last: l.id == items.last?.id) }
    }
}
struct GroupInfoVoices: View {
    @Environment(AppModel.self) private var app
    let group: ChatGroup, shelf: InfoShelf, feed: InfoFeed
    var hold = false
    var body: some View {
        let items = hold ? [] : shelf.voices, wait = InfoWait.now(app.store.conversations[group.id], feed, hold: hold)
        GroupInfoLoadedNote(group: group, feed: feed, found: items.isEmpty ? wait.found("没有语音") : "找到 \(items.count) 条")
        if items.isEmpty { InfoEmptyOr(wait: wait, icon: "waveform", text: "已加载的消息里没有语音") }
        ForEach(items) { v in InfoVoiceRow(item: v, chat: group.id, last: v.id == items.last?.id) }
    }
}

// MARK: - 文件、链接、语音各自的一行。群资料、个人资料都用。place：写在哪个群发的，不写是谁发的

struct InfoFileRow: View {
    @Environment(AppModel.self) private var app
    let item: Contacts.FileItem, chat: String
    var place = false
    let last: Bool
    var body: some View {
        GroupInfoItemRow(last: last, icon: "doc.fill", title: item.name.isEmpty ? "—" : item.name, line: "\(Contacts.size(item.size)) · \(byline(app, item.sender, item.at, from: place ? chat : nil))", tag: .demo, help: "下载文件（演示）", locate: { app.locate(item.seq, in: chat) }) { app.demoOnly("下载文件") }
    }
}
struct InfoLinkRow: View {
    @Environment(AppModel.self) private var app
    let item: Contacts.Link, chat: String
    var place = false
    let last: Bool
    var body: some View {
        GroupInfoItemRow(last: last, icon: "link", title: item.url.host ?? "—", line: byline(app, item.sender, item.at, from: place ? chat : nil), detail: item.url.absoluteString, help: "用默认浏览器打开", locate: { app.locate(item.seq, in: chat) }) { app.openExternal(item.url) }
            .contextMenu {
                Button { app.openExternal(item.url) } label: { Label("打开链接", systemImage: "safari") }
                Button { app.copy(item.url.absoluteString); app.toast("链接已复制") } label: { Label("复制链接", systemImage: "link") }
                Button { app.locate(item.seq, in: chat) } label: { Label("回到这条消息", systemImage: "text.bubble") }
            }
    }
}
/// 一条语音：点一下在这里播，和聊天里的语音条是同一个播放器，同时只有一条在响
struct InfoVoiceRow: View {
    @Environment(AppModel.self) private var app
    let item: Contacts.Voice, chat: String
    var place = false
    let last: Bool
    @State private var hover = false
    /// 右边那行字：没播时是总长，播着是「已播 / 总长」，播不了写原因
    static func line(_ phase: VoicePlayer.Phase, elapsed: Double, duration: Double, seconds: Int) -> String {
        switch phase {
        case .idle: PieceFormat.clock(seconds)
        case .loading: "正在取…"
        case let .failed(why): why
        case .playing, .paused: VoiceShape.clock(elapsed: elapsed, duration: duration, width: VoiceShape.roomy)
        }
    }
    var body: some View {
        let p = VoicePlayer.shared, on = p.key == item.url, phase = on ? p.phase : .idle, bad = if case .failed = phase { true } else { false }
        Button { VoiceBar.toggle(item.url, app) } label: {
            HStack(spacing: 12) {
                ZStack {
                    Circle().fill(Theme.accent)
                    switch phase {
                    case .loading: ButtonRing(share: p.share, side: 40)
                    case .playing: Image(systemName: "pause.fill").font(.system(size: 15))
                    case .failed: Image(systemName: "arrow.clockwise").font(.system(size: 15, weight: .semibold))
                    default: Image(systemName: "play.fill").font(.system(size: 15)).offset(x: 1)
                    }
                }.foregroundStyle(.white).frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(place ? app.store.group(chat)?.name ?? "—" : item.sender == app.store.me ? "我" : app.name(of: item.sender)).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1)
                    HStack(spacing: 0) {
                        Text(Self.line(phase, elapsed: on ? p.elapsed : 0, duration: on ? p.duration : 0, seconds: item.seconds)).foregroundStyle(bad ? Theme.crit : on ? Theme.accentInk : Theme.muted)
                        Text(" · \(Contacts.when(item.at))").foregroundStyle(Theme.muted)
                    }.font(.system(size: 12).monospacedDigit()).lineLimit(1)
                }
                Spacer(minLength: 40)
            }.padding(.horizontal, 14).frame(height: 52).background(hover ? Theme.hover : .clear).contentShape(.rect)
                .overlay(alignment: .bottom) { if !last { CardLine(inset: 66) } }
        }
        .buttonStyle(.plain).onHover { hover = $0 }.help(phase == .playing ? "暂停" : phase == .loading ? "取消" : "播放语音").accessibilityLabel(phase == .playing ? "暂停语音" : phase == .loading ? "取消播放" : "播放语音，\(item.seconds) 秒")
        .overlay(alignment: .trailing) { IconButton(icon: "text.bubble", help: "回到这条消息", size: 30) { app.locate(item.seq, in: chat) }.padding(.trailing, 12) }
        .slice(last: last)
    }
}

/// 文件、链接的一行：左边图标方块，中间两三行字，右边「回到那条消息」
private struct GroupInfoItemRow: View {
    let last: Bool
    let icon: String, title: String, line: String
    var detail = ""
    var tag: Tag? = nil
    let help: String
    let locate: () -> Void
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 16)).foregroundStyle(Theme.accent).frame(width: 40, height: 40).background(Theme.accentSoft, in: .rect(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) { Text(title).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.middle); if let tag { tag } }
                    if !detail.isEmpty { Text(detail).font(.system(size: 12)).foregroundStyle(Theme.accentInk).lineLimit(1).truncationMode(.middle) }
                    Text(line).font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 40)
            }.padding(.horizontal, 14).padding(.vertical, 8).frame(minHeight: 58).background(hover ? Theme.hover : .clear).contentShape(.rect)
                .overlay(alignment: .bottom) { if !last { CardLine(inset: 66) } }
        }
        .buttonStyle(.plain).onHover { hover = $0 }.help(help)
        // 按钮不能套按钮：「回到这条消息」叠在这一行右边
        .overlay(alignment: .trailing) { IconButton(icon: "text.bubble", help: "回到这条消息", size: 30, action: locate).padding(.trailing, 12) }
        .slice(last: last)
    }
}
