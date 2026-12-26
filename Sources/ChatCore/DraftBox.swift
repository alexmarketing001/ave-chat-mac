import Foundation

/// 没发出去的草稿，记在这台电脑上，重启后还在：正文、引用的是哪条、@ 过谁。待发的图不记。
/// 和 ReadBook 一样单独一个文件，不放进 LocalState：每敲几个字就写一次，不能惊动会话列表。
/// 敲字时只做一个记号，停手半秒才去拿一次全部草稿来写；换会话、退到后台、退出、发出去时马上写
@MainActor public final class DraftBox {
    /// @ 过谁。all：@ 了所有人
    public struct Mentions: Codable, Equatable, Sendable {
        public struct One: Codable, Equatable, Sendable { public var name: String, id: String; public init(name: String, id: String) { self.name = name; self.id = id } }
        public var picks: [One], all: Bool
        public init(picks: [One] = [], all: Bool = false) { self.picks = picks; self.all = all }
        public var isEmpty: Bool { picks.isEmpty && !all }
    }
    struct Quoted: Codable, Equatable { var seq: Int, name: String, summary: String }
    /// 一个会话的草稿
    struct Draft: Codable, Equatable {
        var text = ""
        var quote: Quoted?
        var mentions: Mentions?
        /// 只剩 @ 的名单、正文已经空了的不用留
        var isEmpty: Bool { text.isEmpty && quote == nil }
    }
    private struct Page: Codable, Equatable { var me: String, drafts: [String: Draft] }
    /// 文件里的样子。owner：这次登录是哪个账号；还没连上服务器、不知道是谁的时候是空的
    private struct Disk: Codable { var owner: String?, pages: [Page] }
    let file: URL?
    private var pages: [Page]
    private var owner: String?
    private var pending: Task<Void, Never>?
    private var touched = Date.distantPast
    /// 停手多久写
    static let quiet: Double = 0.5
    /// 换过几个账号都各记各的，最多留这么多
    static let keep = 4
    /// 现在是哪个账号、手里有哪些草稿。由 ChatStore 给；账号空着（还没进来、已经退出）时什么都不写
    var source: () -> (me: String, drafts: [String: Draft]) = { ("", [:]) }
    /// 写过几次文件（测试看有没有白写）
    private(set) var writes = 0

    /// file 为 nil：只放内存
    public init(file: URL?) {
        self.file = file
        let raw = file.flatMap { try? Data(contentsOf: $0) }, disk = raw.flatMap { try? JSONDecoder().decode(Disk.self, from: $0) }
        // 以前的文件只有那一串，没记是哪个账号
        pages = disk?.pages ?? raw.flatMap { try? JSONDecoder().decode([Page].self, from: $0) } ?? []
        owner = disk?.owner
    }
    /// 这次登录是哪个账号。刚登录、还不知道是谁时传空的。没有草稿就不用写文件
    func belongs(to me: String) {
        let new = me.isEmpty ? nil : me
        guard owner != new else { return }
        owner = new; if !pages.isEmpty { write() }
    }
    func drafts(_ me: String) -> [String: Draft] { pages.first { $0.me == me }?.drafts ?? [:] }
    /// 草稿变了
    func touch() {
        touched = Date()
        guard pending == nil else { return }
        pending = Task { [weak self] in
            while let self, !Task.isCancelled {
                let left = Self.quiet - Date().timeIntervalSince(self.touched)
                if left <= 0 { self.save(); return }
                try? await Task.sleep(for: .seconds(left))
            }
        }
    }
    /// 马上写（换会话、退到后台、退出前用，不等停手那半秒）。没有没写的就什么都不做
    public func flush() { if pending != nil { pending?.cancel(); save() } }
    /// 退出登录：这个账号的草稿不留在电脑上。me 空着（停在「没有连上」那一页，还没问到是谁）就照记着的那个账号删；
    /// 连记着的也没有，分不清是谁的，全部删掉：宁可少留，不能说了不留还留着
    func forget(_ me: String) {
        pending?.cancel(); pending = nil
        let who = me.isEmpty ? owner : me, rest = pages.filter { who != nil && $0.me != who }
        owner = nil
        guard rest.count != pages.count else { return }
        pages = rest; write()
    }
    /// 全部忘掉（忘了密码锁的密码、清掉本机数据时用）：别的账号留下的也不留
    public func wipe() {
        pending?.cancel(); pending = nil; owner = nil; pages = []
        if let file { try? FileManager.default.removeItem(at: file) }
    }
    /// 登录过期时还没发出去的话：接在那个账号这个会话的草稿前面。自己退出登录的（owner 已经清掉）不留
    func putBack(_ text: String, quote: Quote?, mentions: Mentions?, to chat: String, of who: String) {
        guard owner == who else { return }
        var page = pages.first { $0.me == who } ?? Page(me: who, drafts: [:]), d = page.drafts[chat] ?? Draft()
        d.text = d.text.isEmpty ? text : text + "\n" + d.text
        if d.quote == nil { d.quote = quote.map { Quoted(seq: $0.seq, name: $0.name, summary: $0.summary) } }
        if let m = mentions, !m.isEmpty {
            let had = d.mentions ?? Mentions()
            d.mentions = Mentions(picks: had.picks + m.picks.filter { x in !had.picks.contains { $0.id == x.id } }, all: had.all || m.all)
        }
        page.drafts[chat] = d
        pages.removeAll { $0.me == who }; pages.insert(page, at: 0); pages = Array(pages.prefix(Self.keep))
        write()
    }
    private func save() {
        pending = nil
        let now = source()
        guard !now.me.isEmpty else { return }
        let page = Page(me: now.me, drafts: now.drafts.filter { !$0.value.isEmpty })
        guard page != (pages.first { $0.me == now.me } ?? Page(me: now.me, drafts: [:])) else { return }
        pages.removeAll { $0.me == now.me }
        if !page.drafts.isEmpty { pages.insert(page, at: 0); pages = Array(pages.prefix(Self.keep)) }
        write()
    }
    private func write() {
        guard let file, let raw = try? JSONEncoder().encode(Disk(owner: owner, pages: pages)) else { return }
        writes += 1
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? raw.write(to: file, options: .atomic)
    }
}
