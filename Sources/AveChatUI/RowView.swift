import SwiftUI
import AppKit
import ChatCore

/// 输入框上面那一行「正在回复谁」
struct QuoteLine: View {
    let quote: Quote
    var body: some View {
        HStack(spacing: 5) { RoundedRectangle(cornerRadius: 1).fill(Theme.accent).frame(width: 2, height: 18); Text("回复 \(quote.name)：\(quote.recalled ? "原消息已撤回" : quote.summary)").font(.system(size: 13)).foregroundStyle(Theme.text2).lineLimit(1) }
    }
}

/// 消息列表里的一行。行高由 MessageTable 量：这里不放会让高度事后变化的东西（图片按消息里的宽高先占位）。
/// 右键菜单、双击回复、正文选字（见 TextPick）都在表格那一层，行上不挂 contextMenu、正文不用系统的 textSelection，免得抢右键
struct RowView: View {
    let row: Row
    let chat: String
    /// 是不是同一个人连着说的最后一条。从外面传进来：行自己去查的话，每一行都会订阅整个会话的数据，别的会话一动它也跟着重算
    var end = true
    @Environment(AppModel.self) private var app

    var body: some View {
        switch row {
        case let .day(_, label): Pill(text: label).padding(.top, 10).padding(.bottom, 4)
        case .unread:
            Text("以下是新消息").font(.system(size: 12, weight: .regular)).foregroundStyle(Theme.accentInk)
                .frame(maxWidth: .infinity).frame(height: 24).rowPlate(Capsule()).padding(.top, 10).padding(.bottom, 2)
        case let .tip(_, text, time): Pill(text: text, time: time).padding(.top, 6).padding(.bottom, 1)
        case let .message(m, mine, joined, time): MessageRow(m: m, mine: mine, joined: joined, time: time, chat: chat, end: end)
        case let .outgoing(o, joined, time): OutgoingRow(item: o, joined: joined, time: time, chat: chat, end: end)
        case let .folded(_, messages, _): FoldedRow(messages: messages, chat: chat)
        }
    }
}

/// 居中的小胶囊：日期、系统提示（撤回、红包领取、禁言……）
struct Pill: View {
    let text: String
    var time = ""
    var body: some View {
        HStack(spacing: 6) {
            Text(text).lineLimit(2).multilineTextAlignment(.center)
            if !time.isEmpty { Text(time).monospacedDigit().foregroundStyle(Theme.faint) }
        }
        .font(.system(size: 12, weight: .regular)).foregroundStyle(Theme.text2)
        .padding(.horizontal, 11).padding(.vertical, 4).frame(minHeight: 24)
        .rowPlate(RoundedRectangle(cornerRadius: 12))
        .frame(maxWidth: .infinity)
    }
}

/// 刷屏折叠：「还有 N 条一样的内容 · 展开」。点了在面板里看是谁、什么时候发的
private struct FoldedRow: View {
    let messages: [ChatMessage], chat: String
    @Environment(AppModel.self) private var app
    var body: some View {
        Button { RowPanelState.shared.open(.repeats(messages, chat: chat)) } label: {
            HStack(spacing: 5) {
                Image(systemName: "square.stack.3d.up").font(.system(size: 11, weight: .medium))
                Text("还有 \(messages.count) 条一样的内容"); Text("·").foregroundStyle(Theme.faint); Text("展开").foregroundStyle(Theme.accentInk)
            }
            .font(.system(size: 12, weight: .regular)).foregroundStyle(Theme.text2)
            .padding(.horizontal, 11).frame(height: 24).rowPlate(Capsule()).contentShape(.capsule)
        }
        .buttonStyle(.plain).help("同一段话连着发了很多条，这里收起来了").frame(maxWidth: .infinity).padding(.top, 5).padding(.bottom, 1)
    }
}

/// 气泡里的引用：竖线 + 引用的那张图（是图片、视频时）+ 名字 + 一行摘要，点了跳到原文
struct QuoteBlock: View {
    let quote: Quote, chat: String
    /// 画在红包这种深色底上
    var onDark = false
    static let side: CGFloat = 30, gap: CGFloat = 6
    @Environment(AppModel.self) private var app
    /// 原消息晚到时这个数会变：读一下，变了才会重画、把小图添上（见 RowGroups.outside）
    @Environment(\.rowExtra) private var extra
    var body: some View {
        let _ = extra, picture = RowGroups.shared.picture(quote, chat: chat), ink = onDark ? Color.white : Theme.accentInk
        Button { app.jump(to: RowGroups.shared.shown(quote.seq, chat: chat, app: app), in: chat) } label: {
            HStack(spacing: Self.gap) {
                if let picture { RemoteImage(path: picture) { Theme.chip }.frame(width: Self.side, height: Self.side).clipShape(.rect(cornerRadius: 4)).accessibilityHidden(true) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(quote.name.isEmpty ? "—" : quote.name).font(.system(size: 12.5, weight: .medium)).foregroundStyle(ink).lineLimit(1)
                    Text(quote.recalled ? "原消息已撤回" : quote.summary.replacingOccurrences(of: "\n", with: " ")).font(.system(size: 12.5)).foregroundStyle(onDark ? Color.white.opacity(0.85) : Theme.text2).lineLimit(1)
                }
            }
            .padding(.leading, 10).padding(.trailing, 9).padding(.vertical, 4)
            .background(ink.opacity(0.10)).overlay(alignment: .leading) { ink.frame(width: 3) }
            .clipShape(.rect(cornerRadius: 5)).contentShape(.rect)
        }
        .buttonStyle(.plain).help(quote.recalled ? "原消息已撤回" : "跳到原文")
    }
}
