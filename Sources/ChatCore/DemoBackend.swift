import Foundation

/// 演示数据：进程里自带的「假服务器」。接口路径和返回形状同真接口（见 mock/server.mjs、mock/contract.mjs），
/// 数据全是编的，不联网、不另起进程。演示模式下 ChatAPI 的请求全部由它回答。
///   DemoWorld.swift  数据怎么存、每个接口怎么回、live 模式下谁在说话
///   DemoData.swift   群、人、聊天内容
///   DemoKit.swift    各种消息体的格式、演示数据里的人
///   DemoMedia.swift  图片、语音、视频、文件（现做）
public final class DemoBackend: URLProtocol, @unchecked Sendable {
    public static let base = ServerBase("http://127.0.0.1:9")!
    public static let me = "demo-1001", myName = "示例运营"
    private static let registry = NSLock()
    nonisolated(unsafe) private static var hosts: [Int: DemoHost] = [:]
    nonisolated(unsafe) private static var nextPort = 20_000
    private static let sharedPort = 9

    static func host(_ port: Int) -> DemoHost? {
        registry.withLock {
            if let h = hosts[port] { return h }
            guard port == sharedPort else { return nil }
            let h = DemoHost(live: false); hosts[port] = h
            return h
        }
    }
    static var shared: DemoHost { host(sharedPort)! }

    /// 重新生成一份演示数据。live：不定时有人说话，我发了消息有人回
    public static func reset(live: Bool = true) {
        // 启动时第一次调：直接按要的样子生成，不先生成一份再换掉（5000 条的群生成一次要二十多毫秒）
        let old: DemoHost? = registry.withLock { if let h = hosts[sharedPort] { return h }; hosts[sharedPort] = DemoHost(live: live); return nil }
        old?.reset(live: live)
    }
    /// 演示数据里「别人点的表情」，给 LocalState.othersReactions
    public static var demoReactions: [String: [Int: [String: Int]]] { shared.read { $0.reactions } }

    /// 发一张图假装传多久（秒）：请求在进程里就回了，不装的话看不到进度环走。0 = 不装，测试里都是这样；真的应用启动时才打开
    nonisolated(unsafe) public static var uploadSeconds = 0.0
    static func pretend(_ w: TransferWatch) async throws {
        let steps = uploadSeconds > 0 ? 10 : 1
        for i in 1...steps {
            if uploadSeconds > 0 { try await Task.sleep(for: .seconds(uploadSeconds / Double(steps))) }
            if w.halted { throw CancellationError() }
            w.note(Int64(i), Int64(steps))
        }
    }

    /// 截图检查用：让演示数据里的一个人马上在这个群里说一句
    public static func say(_ text: String, in chat: String) { shared.say(text, in: chat) }

    /// 另起一份互不干扰的演示数据（测试用）：自己的地址、自己的时钟，别的测试重置共用的那份也碰不到它。
    /// 用法：let box = DemoBackend.sandbox(); let api = ChatAPI(base: box.base, protocols: [DemoBackend.self])
    public static func sandbox(now: Int? = nil, live: Bool = false) -> DemoSandbox {
        registry.withLock {
            nextPort += 1
            let h = DemoHost(live: live, clock: Double(now ?? Int(Date().timeIntervalSince1970)))
            hosts[nextPort] = h
            return DemoSandbox(base: ServerBase("http://127.0.0.1:\(nextPort)")!, port: nextPort, host: h)
        }
    }
    fileprivate static func drop(_ port: Int) { registry.withLock { hosts[port] = nil } }

    private let stopLock = NSLock()
    private var stopped = false
    public override class func canInit(with request: URLRequest) -> Bool { true }
    public override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    public override func stopLoading() { stopLock.withLock { stopped = true } }
    public override func startLoading() {
        var body = request.httpBody ?? Data()
        if body.isEmpty, let s = request.httpBodyStream {
            s.open(); defer { s.close() }
            var buf = [UInt8](repeating: 0, count: 65536)
            while s.hasBytesAvailable { let n = s.read(&buf, maxLength: buf.count); if n <= 0 { break }; body.append(buf, count: n) }
        }
        guard let url = request.url, let comps = URLComponents(url: url, resolvingAgainstBaseURL: false), let host = Self.host(url.port ?? Self.sharedPort) else { return finish(.json(404, ["error": "not found"])) }
        var query: [String: String] = [:]
        for q in comps.queryItems ?? [] where query[q.name] == nil { query[q.name] = q.value ?? "" }
        let req = request
        let work = { [self] in finish(host.respond(method: req.httpMethod ?? "GET", path: comps.percentEncodedPath, query: query, range: req.value(forHTTPHeaderField: "Range"), body: body)) }
        // 第一次做视频要一会儿：放到后台去，别堵着别的请求
        if comps.percentEncodedPath == "/social/api/chat/media", DemoMedia.isSlow(kind: query["t"] ?? "") { DispatchQueue.global(qos: .userInitiated).async(execute: work) } else { work() }
    }
    private func finish(_ r: DemoReply) {
        guard !stopLock.withLock({ stopped }), let url = request.url else { return }
        let headers = r.headers.merging(["Content-Type": r.type, "Content-Length": "\(r.data.count)"]) { $1 }
        guard let res = HTTPURLResponse(url: url, statusCode: r.status, httpVersion: "HTTP/1.1", headerFields: headers) else { return }
        client?.urlProtocol(self, didReceive: res, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: r.data)
        client?.urlProtocolDidFinishLoading(self)
    }
}

/// 一份演示数据 + 它的锁和时钟
final class DemoHost: @unchecked Sendable {
    private let lock = NSLock()
    private var world: DemoWorld
    /// 测试用的假时钟：有它就不看墙上的钟，也不起定时器
    private var clock: Double?
    private var timer: DispatchSourceTimer?
    private var now: Double { clock ?? Date().timeIntervalSince1970 }

    init(live: Bool, clock: Double? = nil) {
        self.clock = clock
        world = DemoWorld(now: Int(clock ?? Date().timeIntervalSince1970), live: live)
        tick(live)
    }
    deinit { timer?.cancel() }

    func reset(live: Bool) {
        // 先在锁外面生成，再换上去：生成的这几毫秒里别的请求照常回
        let fresh = DemoWorld(now: Int(now), live: live)
        lock.withLock { world = fresh }
        tick(live)
    }
    private func tick(_ live: Bool) {
        timer?.cancel(); timer = nil
        guard live, clock == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        t.schedule(deadline: .now() + 0.5, repeating: 0.5, leeway: .milliseconds(100))
        t.setEventHandler { [weak self] in guard let self else { return }; self.lock.withLock { self.world.advance(to: self.now) } }
        t.resume(); timer = t
    }
    func read<T>(_ f: (DemoWorld) -> T) -> T { lock.withLock { f(world) } }
    func say(_ text: String, in chat: String) {
        let at = DemoBuilder.mentions(text)
        lock.withLock { if let i = world.groups.firstIndex(where: { $0.id == chat }) { world.groups[i].push(world.groups[i].people.first { $0 != DemoCast.me } ?? 1, text: text, at: Int(now), ats: at.0, atAll: at.1) } }
    }
    /// 假时钟往前走这么多秒，到点的消息都发出来
    func advance(by seconds: Double) { lock.withLock { clock = (clock ?? Date().timeIntervalSince1970) + seconds; world.advance(to: now) } }

    func respond(method: String, path: String, query: [String: String], range: String?, body: Data) -> DemoReply {
        if path == "/social/api/chat/media" {
            guard method == "GET" else { return .json(404, ["ok": false, "error": "没有这个接口"]) }
            let raw = query["u"] ?? ""
            // 传上来的图原样回；别的现做，不占着数据的锁
            if let up = lock.withLock({ URL(string: raw).flatMap { world.uploads[$0.path] } }) { return DemoReply(status: 200, type: up.type, data: up.data, headers: ["Cache-Control": "private, max-age=3600"]) }
            return DemoMedia.reply(url: raw, kind: query["t"] ?? "", range: range)
        }
        return lock.withLock { world.advance(to: now); return world.handle(method: method, path: path, query: query, body: body, now: now) }
    }
}

/// DemoBackend.sandbox() 给的那一份
public struct DemoSandbox: Sendable {
    public let base: ServerBase
    let port: Int
    let host: DemoHost
    /// 时钟往前拨（live 模式下：到点的接话、回复都会发出来）
    public func advance(by seconds: Double) { host.advance(by: seconds) }
    public var reactions: [String: [Int: [String: Int]]] { host.read { $0.reactions } }
    /// 用完丢掉
    public func close() { DemoBackend.drop(port) }
}
