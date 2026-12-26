import SwiftUI
import AppKit
import ChatCore

/// 光标前面正在打的那个「@关键词」。位置都按 NSString 的算法（UTF-16），跟 NSTextView 的光标对得上
struct MentionQuery: Equatable {
    /// 从 @ 到光标的这一段
    var range: NSRange
    var keyword: String
    static let maxKeyword = 24

    /// 光标前没有正在打的 @ 回 nil。@ 前面紧挨着英文字母、数字的不算（那是邮箱），中间有空格、换行的不算
    static func find(in text: String, caret: Int) -> MentionQuery? {
        let ns = text as NSString
        guard caret > 0, caret <= ns.length else { return nil }
        var i = caret - 1
        while i >= 0, caret - i <= maxKeyword + 1 {
            let c = ns.character(at: i)
            if c == 0x40 || c == 0xFF20 {
                if i > 0, let before = Unicode.Scalar(ns.character(at: i - 1)), before.isASCII, CharacterSet.alphanumerics.contains(before) { return nil }
                return MentionQuery(range: NSRange(location: i, length: caret - i), keyword: ns.substring(with: NSRange(location: i + 1, length: caret - i - 1)))
            }
            if let s = Unicode.Scalar(c), CharacterSet.whitespacesAndNewlines.contains(s) { return nil }
            i -= 1
        }
        return nil
    }
    /// 选中一个人以后，输入框里这一段换成什么
    static func insertion(_ name: String) -> String { "@\(name) " }
}

/// 这条草稿里 @ 过谁。发的时候只算还留在正文里的：选了人又把那段删掉，就不提醒他
struct MentionBook: Equatable {
    struct Pick: Equatable { var name: String, id: String }
    static let allName = "所有人"
    /// 接口一条消息最多 @ 30 个人
    static let limit = 30
    private(set) var picks: [Pick] = []
    private(set) var all = false
    var isEmpty: Bool { picks.isEmpty && !all }
    init() {}
    /// 跟着草稿存到本机、再读回来（见 DraftBox）
    init(_ old: DraftBox.Mentions) { add(old) }
    mutating func add(_ old: DraftBox.Mentions) { for p in old.picks { add(name: p.name, id: p.id) }; all = all || old.all }
    var saved: DraftBox.Mentions { .init(picks: picks.map { .init(name: $0.name, id: $0.id) }, all: all) }

    mutating func add(name: String, id: String) {
        guard !name.isEmpty, !id.isEmpty else { return }
        picks.removeAll { $0.id == id }
        picks.append(Pick(name: name, id: id))
    }
    mutating func addAll() { all = true }

    /// 正文里还在的那些 @：账号按在正文里出现的先后排，不重复，最多 30 个。
    /// 名字长的先对：选了「小周」和「小周同学」，正文里的「@小周同学」只算后一个
    func resolve(_ text: String) -> (ids: [String], atAll: Bool) {
        let ns = text as NSString
        var taken: [NSRange] = [], found: [(at: Int, id: String)] = [], atAll = false
        var names: [(name: String, id: String?)] = picks.map { ($0.name, $0.id) }
        if all { names.append((Self.allName, nil)) }
        for n in names.sorted(by: { ($0.name as NSString).length > ($1.name as NSString).length }) {
            let needle = "@" + n.name
            var from = 0
            while from < ns.length {
                let r = ns.range(of: needle, options: [], range: NSRange(location: from, length: ns.length - from))
                guard r.location != NSNotFound else { break }
                from = r.location + max(1, r.length)
                if taken.contains(where: { NSIntersectionRange($0, r).length > 0 }) { continue }
                taken.append(r)
                if let id = n.id { found.append((r.location, id)) } else { atAll = true }
            }
        }
        var ids: [String] = []
        for f in found.sorted(by: { $0.at < $1.at }) where !ids.contains(f.id) { ids.append(f.id) }
        return (Array(ids.prefix(Self.limit)), atAll)
    }
}

/// 选人面板里的一行
enum MentionOption: Identifiable, Equatable {
    case all
    case member(Member)
    var id: String { if case let .member(m) = self { return m.id }; return "@all" }

    /// 列表里放谁：手里已有的成员先按关键词筛一遍（马上有结果），再接上服务器按昵称搜到的；不放自己。
    /// 群主、管理员在最前面多一行「所有人」
    static func list(loaded: [Member], found: [Member], keyword: String, me: String, canAtAll: Bool, max: Int = 50) -> [MentionOption] {
        let k = keyword.trimmingCharacters(in: .whitespaces).lowercased()
        var out: [MentionOption] = []
        if canAtAll, k.isEmpty || MentionBook.allName.hasPrefix(k) || "all".hasPrefix(k) { out.append(.all) }
        var seen = Set<String>([me])
        for m in loaded.filter({ k.isEmpty || $0.name.lowercased().contains(k) }) + found where seen.insert(m.id).inserted { out.append(.member(m)) }
        return Array(out.prefix(max))
    }
}

/// 输入「@」后浮在输入框上面的成员列表。键盘（上下、回车、Tab、Esc）由输入框转过来，这里只管画和点
struct MentionPicker: View {
    @Environment(AppModel.self) private var app
    let options: [MentionOption]
    let selected: Int
    let loading: Bool
    let memberCount: Int
    /// 正在问「真的要 @所有人 吗」
    let confirmingAll: Bool
    let onPick: (MentionOption) -> Void
    let onConfirmAll: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if confirmingAll { confirm } else { list }
        }
        .frame(width: 300).popPanel()
        // 从输入框里正在打的那个 @ 的方向长出来
        .grows(from: UnitPoint(x: 0.1, y: 1.05))
    }

    private var confirm: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("确定要 @所有人 吗？").font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.text)
            Text("发出去以后，群里\(memberCount > 0 ? "全部 \(memberCount) 位" : "所有")成员都会收到提醒。").font(.system(size: 12.5)).foregroundStyle(Theme.text2).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Spacer()
                PushButton(title: "不 @ 了", height: 28) { onConfirmAll(false) }
                PushButton(title: "确定（回车）", kind: .main, height: 28) { onConfirmAll(true) }
            }
        }.padding(14)
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("选择要 @ 的人").font(.system(size: 11.5, weight: .regular)).foregroundStyle(Theme.muted)
                if loading { ProgressView().controlSize(.mini) }
                Spacer()
            }.padding(.horizontal, 12).padding(.top, 9).padding(.bottom, 5)
            if options.isEmpty {
                Text(loading ? "正在取成员…" : "没有找到这个人").font(.system(size: 13)).foregroundStyle(Theme.muted).padding(.horizontal, 12).padding(.vertical, 10)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 1) { ForEach(Array(options.enumerated()), id: \.element.id) { i, o in row(o, i == selected).id(o.id) } }.padding(.horizontal, 5)
                    }
                    .scrollIndicators(.never).frame(maxHeight: min(CGFloat(options.count) * 41, 246))   // 上面地方不够时矮一点，照样能滚
                    .onChange(of: selected) { _, i in if options.indices.contains(i) { proxy.scrollTo(options[i].id) } }
                }
            }
            Text("↑ ↓ 选择 · 回车或 Tab 确认 · Esc 关闭").font(.system(size: 11)).foregroundStyle(Theme.faint).padding(.horizontal, 12).padding(.top, 6).padding(.bottom, 9)
        }
    }

    private func row(_ o: MentionOption, _ on: Bool) -> some View {
        Button { onPick(o) } label: {
            HStack(spacing: 9) {
                switch o {
                case .all:
                    Image(systemName: "megaphone.fill").font(.system(size: 12)).foregroundStyle(on ? Theme.accent : .white).frame(width: 28, height: 28).background(on ? .white : Theme.accent, in: .circle)
                    Text(MentionBook.allName).font(.system(size: 13.5, weight: .regular)).foregroundStyle(on ? .white : Theme.text)
                    Text("提醒全部成员").font(.system(size: 11.5)).foregroundStyle(on ? .white.opacity(0.8) : Theme.muted)
                case let .member(m):
                    Avatar(name: m.name, key: m.id, path: app.store.mediaPath(m.avatarURL), size: 28)
                    Text(m.name).font(.system(size: 13.5)).foregroundStyle(on ? .white : Theme.text).lineLimit(1)
                    if let t = Tag.role(m.role) { if on { Tag(text: t.text, tone: .white, fill: .white.opacity(0.22)) } else { t } }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 7).frame(height: 40).background(on ? Theme.accentSolid : .clear, in: .rect(cornerRadius: 11)).contentShape(.rect)
        }.buttonStyle(.plain)
    }
}
