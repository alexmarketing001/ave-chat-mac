import SwiftUI
import AppKit
import ChatCore

/// 输入框上面的两条：正在听写、发送前的链接预览。样子和引用条一套，不带底，和输入框是同一块玻璃

/// 正在听写：声音大小、一句说明、停
struct DictationStrip: View {
    @Environment(AppModel.self) private var app
    let asking: Bool
    let stop: () -> Void
    var body: some View {
        HStack(spacing: 9) {
            VoiceBars().frame(width: 20, height: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(asking ? "正在打开麦克风…" : "正在听，说的话会写进输入框").font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.accentInk).lineLimit(1)
                Text("只在这台电脑上识别，不会自动发送").font(.system(size: 12)).foregroundStyle(Theme.text2).lineLimit(1)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button(action: stop) { HStack(spacing: 5) { RoundedRectangle(cornerRadius: 2).fill(.white).frame(width: 8, height: 8); Text("停").font(.system(size: 12.5, weight: .medium)) }.foregroundStyle(.white).padding(.horizontal, 11).frame(height: 26).background(PushButton.red, in: .capsule).contentShape(.capsule) }
                .buttonStyle(.press).help("不听了（Esc）").accessibilityLabel("停止语音输入")
        }.padding(.leading, 14).padding(.trailing, 8).padding(.top, 8).padding(.bottom, 1).accessibilityElement(children: .contain)
    }
}
/// 跟着声音高低动的几根竖条。只有它在听的时候重画
private struct VoiceBars: View {
    private static let share = [0.45, 0.8, 1, 0.7, 0.4]
    var body: some View {
        let v = Motion.reduced ? 0.5 : Dictation.shared.level
        HStack(spacing: 2.5) { ForEach(0..<Self.share.count, id: \.self) { i in Capsule().fill(PushButton.red).frame(width: 2, height: max(3, 18 * v * Self.share[i])) } }
            .animation(Motion.reduced ? nil : .easeOut(duration: 0.12), value: v).accessibilityHidden(true)
    }
}

/// 草稿里有没有链接、要不要先看一眼。停手 0.5 秒才去取，取到了才展开；自己收起过的不再出来
@MainActor @Observable final class LinkGlance {
    static let pause = 0.5
    private(set) var targets: [PreviewTarget] = []
    @ObservationIgnored private var closed: Set<PreviewTarget> = []
    @ObservationIgnored private let wait: @Sendable (Double) async -> Void
    init(wait: @escaping @Sendable (Double) async -> Void = { try? await Task.sleep(for: .seconds($0)) }) { self.wait = wait }
    /// 草稿变了就来一次；又变了，上一次作废（由 .task(id:) 取消）
    func typed(_ text: String, _ previews: PreviewStore) async {
        // 发出去了、清空了：马上收，不等
        if text.isEmpty { closed = []; if !targets.isEmpty { targets = [] }; return }
        await wait(Self.pause)
        guard !Task.isCancelled else { return }
        let t = PreviewPick.targets(text: text).filter { !closed.contains($0) }
        if t != targets { targets = t }
        if !t.isEmpty { previews.look(t) }
    }
    func close() { closed.formUnion(targets); targets = [] }
    /// 草稿变没变，先比长度：几千字的草稿直接比，每敲一下都要从头比到尾
    struct Draft: Equatable {
        var text: String
        nonisolated static func == (a: Self, b: Self) -> Bool { a.text.utf16.count == b.text.utf16.count && a.text == b.text }
    }
    /// 条上的两行字和小图
    struct Line: Equatable { var title: String, detail: String, picture: String }
    static func line(_ p: LinkPreview) -> Line {
        func flat(_ s: String) -> String { s.split(whereSeparator: \.isNewline).joined(separator: " ") }
        switch p {
        case let .token(i):
            let name = i.symbol.isEmpty ? (i.name.isEmpty ? "代币" : i.name) : i.symbol
            let bits = [i.price == nil ? nil : TokenPreview.price(i.price), i.change24h.map { "24h " + TokenPreview.change(PieceFormat.change(String($0)) ?? 0) }, i.chain.isEmpty ? nil : TokenPreview.chain(i.chain)].compactMap { $0 }
            return Line(title: name, detail: i.honeypot ? "貔貅：买了可能卖不掉" : bits.isEmpty ? "代币" : bits.joined(separator: " · "), picture: i.logo)
        case let .post(i): return Line(title: i.name.isEmpty ? "推文" : i.name, detail: i.text.isEmpty ? "@\(i.handle)" : flat(i.text), picture: i.images.first?.url ?? i.avatar)
        case let .page(i): return Line(title: i.title.isEmpty ? (i.site.isEmpty ? i.url.host ?? "网页" : i.site) : flat(i.title), detail: i.detail.isEmpty ? i.url.host ?? i.site : flat(i.detail), picture: i.image?.url ?? "")
        }
    }
}

/// 发送前的链接预览条：发出去以后消息下面会带上的那张卡片，先看一眼对不对
struct LinkStrip: View {
    let line: LinkGlance.Line
    let close: () -> Void
    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "link").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.accent)
            RoundedRectangle(cornerRadius: 1).fill(Theme.accent).frame(width: 2, height: 30)
            if !line.picture.isEmpty { PreviewPicture(url: line.picture, box: CGSize(width: 30, height: 30)) { Theme.chip }.frame(width: 30, height: 30).clipShape(.rect(cornerRadius: 4)).accessibilityHidden(true) }
            VStack(alignment: .leading, spacing: 1) {
                Text(line.title).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.accentInk).lineLimit(1)
                Text(line.detail).font(.system(size: 12.5)).foregroundStyle(Theme.text2).lineLimit(1)
            }.frame(maxWidth: .infinity, alignment: .leading).id(line.title).transition(.opacity)
            IconButton(icon: "xmark", help: "收起这一条。只是不在这里看，发出去的消息不变", size: 26, action: close)
        }.padding(.leading, 14).padding(.trailing, 8).padding(.top, 8).padding(.bottom, 1).animation(Motion.row, value: line.title).accessibilityElement(children: .contain).accessibilityLabel("链接预览")
    }
}
