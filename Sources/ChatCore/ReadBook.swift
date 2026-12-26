import Foundation

/// 每个会话看到了哪里，记在这台电脑上，重启后接着算。
/// 正式站默认不把已读告诉服务器，服务器给的未读数就一直是累计的：不记的话，每次重开应用，看过的群又显示几十条未读、
/// 点进去停在几十条前，看过的 @ 也重新冒出来。只有会话和序号，没有消息内容；不告诉服务器，也不多发请求。
/// 不放进 LocalState：那是一整份会通知界面的数据，看一条新消息就写一次的话，会话列表和聊天区每次都要全部重算
@MainActor public final class ReadBook {
    /// 打开会话的那一刻整个会话就算已读了，其实还没看到的要另外记着：没看完就退出，重启后才接得上
    public struct Spot: Codable, Equatable, Sendable {
        /// 已读到哪条
        public var seq: Int
        /// 还没看到的从哪条开始。都看到了就是空
        public var from: Int?
        /// 没看过的 @
        public var at: [Int]?
        public init(seq: Int, from: Int? = nil, at: [Int]? = nil) { self.seq = seq; self.from = from; self.at = at }
    }
    /// 第一版的文件只有序号（seqs），没看完的也记成看过了，分不出来：不认它，按服务器的未读数重来一次，宁可多提示
    private struct Page: Codable { var me: String, spots: [String: Spot] }
    private let file: URL?
    private var pages: [Page]
    private var pending: Task<Void, Never>?
    /// 换过几个账号都各记各的，最多留这么多
    static let keep = 4
    public init(file: URL?) {
        self.file = file
        pages = file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([Page].self, from: $0) } ?? []
    }
    public func spots(_ me: String) -> [String: Spot] { pages.first { $0.me == me }?.spots ?? [:] }
    /// 照给的写。能不能往后走由 ChatStore.keep 定
    func note(_ me: String, _ id: String, _ spot: Spot) {
        guard !me.isEmpty else { return }
        var all = spots(me)
        guard all[id] != spot else { return }
        all[id] = spot
        pages.removeAll { $0.me == me }; pages.insert(Page(me: me, spots: all), at: 0); pages = Array(pages.prefix(Self.keep))
        guard file != nil else { return }
        // 滚着看的时候一直在变：一秒最多写一次
        if pending == nil { pending = Task { [weak self] in try? await Task.sleep(for: .seconds(1)); if !Task.isCancelled { self?.write() } } }
    }
    /// 马上写（退出前用，不等那一秒）
    public func flush() { if pending != nil { pending?.cancel(); write() } }
    /// 全部忘掉（忘了密码锁的密码、清掉本机数据时用）：几个账号的都不留
    public func wipe() {
        pending?.cancel(); pending = nil; pages = []
        if let file { try? FileManager.default.removeItem(at: file) }
    }
    private func write() {
        pending = nil
        guard let file, let raw = try? JSONEncoder().encode(pages) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? raw.write(to: file, options: .atomic)
    }
}
