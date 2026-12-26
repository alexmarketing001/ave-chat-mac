import Foundation

public enum ChatError: Error, Equatable {
    /// 没登录、登录过期、账号停用：回登录页
    case unauthorized
    /// 服务端明确拒了，或者明确没连上
    case failed(String)
    /// 发出去以后没拿到明确结果：消息可能已经进群
    case unknownOutcome
    /// 根本没连上：请求没有发出去
    static let offline = ChatError.failed("连不上服务器，请检查网络")
    public var text: String {
        switch self {
        case .unauthorized: return "登录已失效，请重新登录"
        case let .failed(s): return s
        case .unknownOutcome: return "不确定是否已发出，请先看看群里有没有，再决定要不要重发"
        }
    }
}

/// 只连一个地址：正式站，或者本机假服务器。别的一律不认，免得会话被发到别处
public struct ServerBase: Equatable, Sendable {
    public let url: URL
    public let isLocal: Bool
    public static let production = ServerBase("https://mkt.ave.ai")!
    public init?(_ raw: String) {
        guard let u = URL(string: raw), let host = u.host, u.user == nil, u.path.isEmpty || u.path == "/" else { return nil }
        let local = u.scheme == "http" && ["127.0.0.1", "localhost"].contains(host)
        guard local || (u.scheme == "https" && host == "mkt.ave.ai" && u.port == nil) else { return nil }
        url = u; isLocal = local
    }
    /// 路径和参数都已经编好码的地址
    func endpoint(_ path: String) -> URL { URL(string: url.absoluteString.trimmingCharacters(in: ["/"]) + path)! }
}

public final class ChatAPI: NSObject, @unchecked Sendable, URLSessionTaskDelegate {
    public static let cookieName = "kol_session"
    public let base: ServerBase
    private let lock = NSLock()
    private var token: String?
    private var session: URLSession!
    /// 请求都由进程里的演示数据回：系统不会报往上传了多少
    private let staged: Bool

    public init(base: ServerBase, protocols: [AnyClass] = []) {
        self.base = base; staged = protocols.contains { $0 == DemoBackend.self }
        super.init()
        // 临时会话：不落磁盘缓存；Cookie 不交给系统管，只由下面 request() 自己加在请求头上
        let c = URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.timeoutIntervalForRequest = 60
        c.waitsForConnectivity = false
        if !protocols.isEmpty { c.protocolClasses = protocols }
        session = URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }

    public func setToken(_ t: String?) { lock.withLock { token = t } }

    /// 不跟随任何跳转：接口不会跳，跳了多半是登录页或者被劫持，跟过去会把会话带走
    public func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest: URLRequest) async -> URLRequest? { nil }

    static func encode(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~")) ?? "" }

    func request(_ path: String, body: [String: Any]? = nil) throws -> URLRequest {
        var r = URLRequest(url: base.endpoint(path))
        // 不带 Origin：服务端的跨站检查只在带了 Origin 时核对；写请求必须是 JSON
        if let t = lock.withLock({ token }) { r.setValue("\(Self.cookieName)=\(t)", forHTTPHeaderField: "Cookie") }
        r.setValue("AveChatMac/prototype", forHTTPHeaderField: "User-Agent")
        if let body { r.httpMethod = "POST"; r.setValue("application/json", forHTTPHeaderField: "Content-Type"); r.httpBody = try JSONSerialization.data(withJSONObject: body) }
        return r
    }

    private static let neverSent: Set<URLError.Code> = [.cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .notConnectedToInternet, .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate]

    /// sending：发消息的请求。它断在半路、回 5xx 网关页、回看不懂的内容，都算「结果未知」。
    /// watch：盯着请求体传了多少，还能从它那里半路停下
    func call(_ path: String, body: [String: Any]? = nil, sending: Bool = false, seconds: Double? = nil, watch: TransferWatch? = nil) async throws -> JSONValue {
        let data: Data, res: URLResponse
        if staged, let watch { try await DemoBackend.pretend(watch) }
        do { var r = try request(path, body: body); if let seconds { r.timeoutInterval = seconds }; watch?.size = Int64(r.httpBody?.count ?? 0); (data, res) = try await session.data(for: r, delegate: watch) } catch let e as URLError {
            if e.code == .cancelled { throw CancellationError() }
            if sending, !Self.neverSent.contains(e.code) { throw ChatError.unknownOutcome }
            throw e.code == .timedOut ? ChatError.failed("服务器没有响应，稍后再试") : .offline
        }
        let status = (res as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 { throw ChatError.unauthorized }
        guard let j = try? JSONValue(data: data), j.isObject else {
            if sending, (200..<300).contains(status) || status >= 500 { throw ChatError.unknownOutcome }
            throw ChatError.failed("服务器返回了错误（HTTP \(status)）")
        }
        if (200..<300).contains(status) { return j }
        if sending, j["unknown"].bool || status == 500 { throw ChatError.unknownOutcome }
        throw ChatError.failed(j["error"].text.isEmpty ? "服务器返回了错误（HTTP \(status)）" : j["error"].text)
    }

    // ---- 登录 ----
    public func loginOptions() async throws -> (lark: Bool, password: Bool) { let j = try await call("/api/login/options"); return (j["lark"].bool, j["password"].bool) }
    public var larkLoginURL: URL { base.endpoint("/auth/lark/login?next=%2F") }
    public func displayName() async throws -> String { try await call("/api/session")["user"]["name"].text }
    public func logout() async { _ = try? await call("/api/logout", body: [:]) }

    // ---- 群聊 ----
    public func groups() async throws -> GroupPage {
        let j = try await call("/social/api/chat/groups"); let me = j["imUserId"].text
        // 同一个群回了两遍只留第一个：同 id 的行列表会画乱，按 id 建字典的地方会崩
        var seen = Set<String>()
        var p = GroupPage(connected: j["connected"].bool, mapped: j["mapped"].bool, me: me, mediaHosts: j["mediaHosts"].list.map(\.text), groups: j["groups"].list.map { ChatGroup($0, me: me) }.filter { !$0.id.isEmpty && seen.insert($0.id).inserted })
        if j["imageMax"].int > 0 { p.imageMax = j["imageMax"].int }; p.speech = j["speech"].bool; p.govern = j["govern"].bool
        return p
    }
    func inGroup(_ gid: String, _ tail: String) -> String { "/social/api/chat/groups/\(Self.encode(gid))/\(tail)" }
    /// 一律回旧到新（接口在不带 after 时是新到旧）
    public func messages(_ gid: String, _ q: PageQuery) async throws -> MessagePage {
        let j = try await call(inGroup(gid, "messages?\(q.string)"))
        return MessagePage(messages: j["messages"].list.map(ChatMessage.init).filter { $0.seq > 0 }.sorted { $0.seq < $1.seq }, hasMore: j["hasMore"].bool)
    }
    /// 回消息序号
    public func send(_ gid: String, label: String, item: Outgoing) async throws -> Int? {
        var b: [String: Any] = ["text": item.text, "requestId": item.id, "label": label]
        if let q = item.quote { b["replySeq"] = q.seq }
        if !item.atIDs.isEmpty { b["atUserIds"] = Array(item.atIDs.prefix(30)) }
        if item.atAll { b["atAll"] = true }
        let n = try await call(inGroup(gid, "messages"), body: b, sending: true)["data"]["msg_seq"].int
        return n > 0 ? n : nil
    }
    /// 发图片：内容要先压到 imageMax 以内（JPG / PNG / GIF / WebP）
    public func sendImage(_ gid: String, label: String, item: Outgoing) async throws -> Int? { try await sendImage(gid, label: label, item: item, watch: nil) }
    func sendImage(_ gid: String, label: String, item: Outgoing, watch: TransferWatch?) async throws -> Int? {
        let n = try await call(inGroup(gid, "image"), body: ["data": (item.image ?? Data()).base64EncodedString(), "requestId": item.id, "label": label], sending: true, watch: watch)["data"]["msg_seq"].int
        return n > 0 ? n : nil
    }
    /// 撤回自己发的（7 天内）。text 只进操作记录
    public func recall(_ gid: String, seq: Int, text: String) async throws { _ = try await call(inGroup(gid, "messages/\(seq)/recall"), body: ["text": text]) }
    public func members(_ gid: String, keyword: String = "", page: Int = 1, limit: Int = 50) async throws -> (members: [Member], hasMore: Bool) {
        let j = try await call(inGroup(gid, "members?keyword=\(Self.encode(keyword))&page=\(page)&limit=\(limit)"))
        return (j["members"].list.map(Member.init).filter { !$0.id.isEmpty }, j["hasMore"].bool)
    }
    public func markRead(_ gid: String, seq: Int) async throws { _ = try await call(inGroup(gid, "read"), body: ["seq": seq]) }

    /// 合约地址对应的代币：服务端代查，本机不需要数据接口的 key。hit 是 null = 没有这个代币。服务端最多等 8 秒就回，这里 12 秒没回就算没取到
    func tokenCard(_ address: String, chain: String?) async throws -> JSONValue { try await call("/social/api/chat/token?address=\(Self.encode(address))" + (chain.map { "&chain=\(Self.encode($0))" } ?? ""), seconds: 12) }

    public enum MediaKind: String, Sendable { case image = "", video, audio }
    /// 图片、视频、语音都走本站中转。回 nil：地址不在白名单，不发请求
    public func mediaPath(_ raw: String, hosts: [String], kind: MediaKind = .image) -> String? {
        guard !raw.isEmpty, raw.count <= 4096, let u = URL(string: raw), u.scheme == "https", u.user == nil, u.port == nil, let h = u.host?.lowercased(),
              hosts.contains(where: { h == $0 || h.hasSuffix(".\($0)") }) else { return nil }
        return "/social/api/chat/media?u=\(Self.encode(raw))" + (kind == .image ? "" : "&t=\(kind.rawValue)")
    }
    /// 带着会话的中转请求。不要交给系统播放器：它自己发请求、会跟跳转，会话可能被带到别的主机。视频用下面的 mediaFile
    @available(*, deprecated, message: "带会话的请求不要交给系统播放器，视频用 mediaFile(path:)")
    public func mediaRequest(_ path: String) -> URLRequest? { try? request(path) }
    /// 视频：用自己的会话边收边写到临时文件（不占内存；和别的请求一样不跟跳转、会话只发给本站），是 200 和 video/* 才交出去。
    /// 回的临时文件归调用的人：挪走或者用完自己删
    /// size：一共多少字节，知道了就回一次；progress：走了多少（0…1）。都不在主线程上
    public func mediaFile(path: String, size: (@Sendable (Int64) -> Void)? = nil, progress: (@Sendable (Double) -> Void)? = nil) async throws -> (file: URL, mime: String) {
        let (got, r) = try await session.download(for: request(path), delegate: progress.map { TransferWatch(.down, total: size, $0) })
        // 系统给的那份随时可能被收走：先挪到自己起名的地方
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("AveChatDownload-\(UUID().uuidString)")
        do { try FileManager.default.moveItem(at: got, to: file) } catch { try? FileManager.default.removeItem(at: got); throw ChatError.failed("内容取不到") }
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard let h = r as? HTTPURLResponse, h.statusCode == 200, let mime = h.mimeType?.lowercased(), mime.hasPrefix("video/"), size > 0 else { try? FileManager.default.removeItem(at: file); throw ChatError.failed("内容取不到") }
        return (file, mime)
    }
    /// 任意类型的中转内容（语音、小视频整段取下来）
    public func mediaData(path: String, progress: (@Sendable (Double) -> Void)? = nil) async throws -> (data: Data, mime: String) {
        let (d, r) = try await session.data(for: request(path), delegate: progress.map { TransferWatch(.down, $0) })
        guard let h = r as? HTTPURLResponse, (200..<300).contains(h.statusCode) else { throw ChatError.failed("内容取不到") }
        return (d, h.mimeType ?? "")
    }
    /// progress：下载走了多少（0…1），不在主线程上回。对方没报大小时一次都不回
    public func media(path: String, progress: (@Sendable (Double) -> Void)? = nil) async throws -> Data {
        let (d, r) = try await session.data(for: request(path), delegate: progress.map { TransferWatch(.down, $0) })
        guard let h = r as? HTTPURLResponse, h.statusCode == 200, h.mimeType?.hasPrefix("image/") == true else { throw ChatError.failed("图片取不到") }
        return d
    }
}

public enum PageQuery: Equatable, Sendable {
    case latest(limit: Int), before(Int), after(Int)
    var string: String {
        switch self {
        case let .latest(n): return "limit=\(n)"
        case let .before(s): return "before=\(s)&limit=50"
        case let .after(s): return "after=\(s)&limit=100"
        }
    }
}
