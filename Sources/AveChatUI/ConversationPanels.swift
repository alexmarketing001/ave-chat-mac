import SwiftUI
import AppKit
import ChatCore

/// 浮层菜单里的一行：图标 + 名字 + 右边的小标签（仅本机 / 演示）。附件菜单、顶栏的「更多」都用它
struct PanelRow: View {
    enum Mark { case none, local, demo }
    let icon: String, title: String
    var mark: Mark = .none
    var danger = false, disabled = false
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 13.5)).frame(width: 20)
                Text(title).font(.system(size: 13.5)).lineLimit(1)
                Spacer(minLength: 12)
                switch mark { case .local: Tag.local; case .demo: Tag.demo; case .none: EmptyView() }
            }
            .foregroundStyle(disabled ? Theme.faint : danger ? Theme.crit : Theme.text)
            .padding(.horizontal, 9).frame(height: 32).background(hover && !disabled ? Theme.hover : .clear, in: .rect(cornerRadius: 8)).contentShape(.rect)
        }.buttonStyle(.plain).disabled(disabled).onHover { hover = $0 }
    }
}
struct PanelDivider: View { var body: some View { Rectangle().fill(Theme.line2.opacity(0.7)).frame(height: 0.5).padding(.horizontal, 9).padding(.vertical, 4) } }

/// 点附件按钮弹出来的菜单
struct AttachMenu: View {
    let onImages: () -> Void, onQuick: () -> Void
    let onDemo: (String) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelRow(icon: "photo", title: "图片（一次最多 \(PendingImage.maxCount) 张）", action: onImages)
            PanelRow(icon: "doc", title: "文件", mark: .demo) { onDemo("发文件") }
            PanelRow(icon: "gift", title: "红包", mark: .demo) { onDemo("发红包") }
            PanelRow(icon: "chart.line.uptrend.xyaxis", title: "代币卡片", mark: .demo) { onDemo("发代币卡片") }
            PanelDivider()
            PanelRow(icon: "text.bubble", title: "常用话术", mark: .local, action: onQuick)
            Text("图片也可以直接粘贴，或者拖进聊天区").font(.system(size: 11)).foregroundStyle(Theme.faint).padding(.horizontal, 9).padding(.top, 5).padding(.bottom, 3)
        }.padding(6).frame(width: 244).glass(RoundedRectangle(cornerRadius: 14))
    }
}

/// 常用话术怎么增删。只存在这台电脑上（app.local.data.quickReplies）
@MainActor enum QuickReplies {
    static let maxCount = 50
    /// 新的一条放最前面；一样的不重复存（挪到最前）；空的、超过一条消息上限的不存。回 nil = 没存，why 是原因
    static func add(_ text: String, to list: [String]) -> (list: [String]?, why: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return (nil, "先写点内容再存") }
        if t.unicodeScalars.count > ChatStore.maxText { return (nil, "一条话术最多 \(ChatStore.maxText) 个字") }
        let rest = list.filter { $0 != t }
        if rest.count >= maxCount { return (nil, "最多存 \(maxCount) 条，先删掉几条") }
        return ([t] + rest, "")
    }
    static func remove(_ text: String, from list: [String]) -> [String] { list.filter { $0 != text } }
}

/// 常用话术面板：点一条填进输入框；能新增、删除
struct QuickReplyPanel: View {
    @Environment(AppModel.self) private var app
    /// 输入框里现在写着的（可以一键存成话术）
    let current: String
    let onPick: (String) -> Void
    @State private var new = ""
    @FocusState private var typing: Bool

    var body: some View {
        let list = app.local.data.quickReplies
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("常用话术").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text)
                Tag.local
                Spacer()
                if !list.isEmpty { Text("\(list.count) 条").font(.system(size: 11.5).monospacedDigit()).foregroundStyle(Theme.muted) }
            }.padding(.horizontal, 12).padding(.top, 11).padding(.bottom, 7)
            if list.isEmpty {
                Text("还没有常用话术。把常说的话存在这里，点一下就填进输入框。只保存在这台电脑上。").font(.system(size: 12.5)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 12).padding(.vertical, 10)
            } else {
                ScrollView { VStack(spacing: 1) { ForEach(list, id: \.self) { s in QuickReplyRow(text: s, onPick: { onPick(s) }, onDelete: { app.local.data.quickReplies = QuickReplies.remove(s, from: list) }) } }.padding(.horizontal, 5) }
                    .scrollIndicators(.never).frame(maxHeight: min(CGFloat(list.count) * 45, 225))   // 上面地方不够时矮一点，照样能滚
            }
            Rectangle().fill(Theme.line2.opacity(0.7)).frame(height: 0.5).padding(.top, 5)
            HStack(spacing: 6) {
                TextField("新增一条，回车保存", text: $new).textFieldStyle(.plain).font(.system(size: 13)).focused($typing).onSubmit { save(new) }
                if !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, new.isEmpty {
                    Button { save(current) } label: { Text("存下输入框里的").font(.system(size: 12)).foregroundStyle(Theme.accentInk).padding(.horizontal, 8).frame(height: 24).background(Theme.accentSoft, in: .capsule) }.buttonStyle(.plain)
                } else {
                    Button { save(new) } label: { Text("保存").font(.system(size: 12, weight: .regular)).foregroundStyle(new.isEmpty ? Theme.faint : .white).padding(.horizontal, 10).frame(height: 24).background(new.isEmpty ? Theme.chip : Theme.accent, in: .capsule) }.buttonStyle(.plain).disabled(new.isEmpty)
                }
            }.padding(.leading, 12).padding(.trailing, 8).frame(height: 40)
        }
        .frame(width: 324).glass(RoundedRectangle(cornerRadius: 14))
    }
    private func save(_ s: String) {
        let r = QuickReplies.add(s, to: app.local.data.quickReplies)
        guard let list = r.list else { app.toast(r.why); return }
        app.local.data.quickReplies = list; new = ""
    }
}

private struct QuickReplyRow: View {
    let text: String
    let onPick: () -> Void, onDelete: () -> Void
    @State private var hover = false
    var body: some View {
        HStack(spacing: 4) {
            Button(action: onPick) { Text(text).font(.system(size: 13)).foregroundStyle(Theme.text).lineLimit(2).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).frame(height: 44).contentShape(.rect) }.buttonStyle(.plain).help("填进输入框")
            // 删除键一直在（颜色淡）：只在鼠标移上去才出现的话，不知道的人找不到
            Button(action: onDelete) { Image(systemName: "trash").font(.system(size: 11.5)).foregroundStyle(hover ? Theme.crit : Theme.faint).frame(width: 26, height: 26).contentShape(.rect) }.buttonStyle(.plain).help("删掉这条").accessibilityLabel("删掉这条")
        }
        .padding(.leading, 8).padding(.trailing, 3).background(hover ? Theme.hover : .clear, in: .rect(cornerRadius: 9)).onHover { hover = $0 }
    }
}

/// 输入框上面那一排待发的图：能一张张拿掉
struct PendingStrip: View {
    let draft: ComposerDraft
    let limit: Int
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text("待发 \(draft.images.count) 张图片").font(.system(size: 12, weight: .regular)).foregroundStyle(Theme.text2)
                Text("发送时每张压到 \(limit / 1024) KB 以内").font(.system(size: 11.5)).foregroundStyle(Theme.muted).lineLimit(1)
                Spacer(minLength: 6)
                Button { draft.images = [] } label: { Text("全部拿掉").font(.system(size: 11.5)).foregroundStyle(Theme.muted).padding(.horizontal, 8).frame(height: 22).background(Theme.chip, in: .capsule) }.buttonStyle(.plain)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(draft.images) { img in
                        Image(nsImage: img.thumb).resizable().aspectRatio(contentMode: .fill).frame(width: 64, height: 64).clipShape(.rect(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.line2.opacity(0.8), lineWidth: 0.5))
                            .overlay(alignment: .topTrailing) {
                                Button { draft.images.removeAll { $0.id == img.id } } label: { Image(systemName: "xmark").font(.system(size: 8.5, weight: .bold)).foregroundStyle(.white).frame(width: 18, height: 18).background(.black.opacity(0.62), in: .circle).contentShape(.circle) }
                                    .buttonStyle(.plain).padding(3).help("不发这张").accessibilityLabel("不发这张")
                            }
                            .help(img.name)
                    }
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading).glass(RoundedRectangle(cornerRadius: 16))
    }
}
