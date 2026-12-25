import SwiftUI
import AppKit
import ChatCore

/// 群资料里「图片和视频 / 文件 / 链接」三栏。接口没有按类型查消息，只能从这台电脑已经取到的消息里找，
/// 所以每一栏上面都写明「只包含已加载的消息」，并给一个「再往前取一些」

/// 三栏共用的那句说明 + 往前取
struct GroupInfoLoadedNote: View {
    @Environment(AppModel.self) private var app
    let group: ChatGroup
    let found: String
    var body: some View {
        let c = app.store.conversations[group.id] ?? Conversation()
        VStack(spacing: 6) {
            // verbatim：字面量直接放进 Text 会给数字加千分位（1,150 条），和上面的「5000 位成员」写法对不上
            Text(verbatim: "只包含已加载的消息：\(c.messages.count) 条里\(found)").font(.system(size: 11.5)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            if c.loadingOlder { ProgressView().controlSize(.small) }
            else if c.hasOlder { Button("再往前取一些") { Task { await app.store.loadOlder(group.id) } }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Theme.accentInk) }
            else if c.loaded { Text("更早的已经没有了").font(.system(size: 11.5)).foregroundStyle(Theme.faint) }
        }.frame(maxWidth: .infinity).padding(.horizontal, 16).padding(.vertical, 10)
    }
}

private struct GroupInfoEmpty: View {
    let icon: String, text: String
    var body: some View {
        VStack(spacing: 8) { Image(systemName: icon).font(.system(size: 26, weight: .light)).foregroundStyle(Theme.faint); Text(text).font(.system(size: 13)).foregroundStyle(Theme.muted) }.frame(maxWidth: .infinity).padding(.top, 34).padding(.bottom, 16)
    }
}

/// 「名字 · 时间」
@MainActor private func byline(_ app: AppModel, _ uid: String, _ at: Int) -> String { "\(uid == app.store.me ? "我" : app.name(of: uid)) · \(Contacts.when(at))" }

struct GroupInfoMedia: View {
    @Environment(AppModel.self) private var app
    let group: ChatGroup
    var body: some View {
        let store = app.store
        let items = Contacts.media(store.conversations[group.id]?.messages ?? [], hidden: app.local.data.hiddenMessages[group.id] ?? [])
        GroupInfoLoadedNote(group: group, found: items.isEmpty ? "没有图片和视频" : "找到 \(items.count) 个")
        if items.isEmpty { GroupInfoEmpty(icon: "photo.on.rectangle.angled", text: "已加载的消息里没有图片和视频") }
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 3), spacing: 3) {
            ForEach(items) { m in
                Button {
                    // 图片直接看大图；视频的播放器在消息里，跳回那条消息去看
                    if !m.video, let full = store.mediaPath(m.full) { app.ui.viewer = Viewing(thumb: store.mediaPath(m.thumb), full: full, title: byline(app, m.sender, m.at)) } else { app.jump(to: m.seq, in: group.id) }
                } label: {
                    Color.clear.aspectRatio(1, contentMode: .fit)
                        .overlay { RemoteImage(path: store.mediaPath(m.thumb)) { ZStack { Theme.chip; Image(systemName: m.video ? "video" : "photo").font(.system(size: 18)).foregroundStyle(Theme.faint) } } }
                        .clipShape(.rect(cornerRadius: 6))
                        .overlay { if m.video { Image(systemName: "play.fill").font(.system(size: 12)).foregroundStyle(.white).frame(width: 30, height: 30).background(.black.opacity(0.5), in: .circle) } }
                        .overlay(alignment: .bottomTrailing) { if m.video, m.seconds > 0 { Text(String(format: "%d:%02d", m.seconds / 60, m.seconds % 60)).font(.system(size: 10).monospacedDigit()).foregroundStyle(.white).padding(.horizontal, 4).padding(.vertical, 1).background(.black.opacity(0.5), in: .capsule).padding(4) } }
                        .contentShape(.rect)
                }.buttonStyle(.plain).help(m.video ? "回到这条视频消息" : "点开看大图")
            }
        }.padding(.horizontal, 12)
    }
}

struct GroupInfoFiles: View {
    @Environment(AppModel.self) private var app
    let group: ChatGroup
    var body: some View {
        let items = Contacts.files(app.store.conversations[group.id]?.messages ?? [], hidden: app.local.data.hiddenMessages[group.id] ?? [])
        GroupInfoLoadedNote(group: group, found: items.isEmpty ? "没有文件" : "找到 \(items.count) 个")
        if items.isEmpty { GroupInfoEmpty(icon: "doc", text: "已加载的消息里没有文件") }
        ForEach(items) { f in
            GroupInfoItemRow(icon: "doc.fill", title: f.name.isEmpty ? "—" : f.name, line: "\(Contacts.size(f.size)) · \(byline(app, f.sender, f.at))", tag: .demo, help: "下载文件（演示）", locate: { app.jump(to: f.seq, in: group.id) }) { app.demoOnly("下载文件") }
        }
    }
}

struct GroupInfoLinks: View {
    @Environment(AppModel.self) private var app
    let group: ChatGroup
    var body: some View {
        let items = Contacts.links(app.store.conversations[group.id]?.messages ?? [], hidden: app.local.data.hiddenMessages[group.id] ?? [])
        GroupInfoLoadedNote(group: group, found: items.isEmpty ? "没有链接" : "找到 \(items.count) 个")
        if items.isEmpty { GroupInfoEmpty(icon: "link", text: "已加载的消息里没有链接") }
        ForEach(items) { l in
            GroupInfoItemRow(icon: "link", title: l.url.host ?? "—", line: byline(app, l.sender, l.at), detail: l.url.absoluteString, help: "用默认浏览器打开", locate: { app.jump(to: l.seq, in: group.id) }) { app.openExternal(l.url) }
        }
    }
}

/// 文件、链接的一行：左边图标方块，中间两三行字，右边「回到那条消息」
private struct GroupInfoItemRow: View {
    let icon: String, title: String, line: String
    var detail = ""
    var tag: Tag? = nil
    let help: String
    let locate: () -> Void
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
          HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 15)).foregroundStyle(Theme.accent).frame(width: 38, height: 38).background(Theme.accentSoft, in: .rect(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) { Text(title).font(.system(size: 13.5, weight: .regular)).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.middle); if let tag { tag } }
                if !detail.isEmpty { Text(detail).font(.system(size: 11.5)).foregroundStyle(Theme.accentInk).lineLimit(1).truncationMode(.middle) }
                Text(line).font(.system(size: 11.5)).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 34)
          }.padding(.horizontal, 10).frame(minHeight: 54).background(hover ? Theme.hover : .clear, in: .rect(cornerRadius: 10)).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { hover = $0 }.help(help)
        // 按钮不能套按钮：「回到这条消息」叠在这一行右边
        .overlay(alignment: .trailing) { IconButton(icon: "text.bubble", help: "回到这条消息", size: 28, action: locate).padding(.trailing, 8) }
        .padding(.horizontal, 6)
    }
}
