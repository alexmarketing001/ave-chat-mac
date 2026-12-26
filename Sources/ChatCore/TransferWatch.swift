import Foundation

/// 盯着一次传输走了多少（0…1），给进度环用。只看数，不碰内容；跳转照样不跟（和整个会话一个规矩）。
/// 往上传的还管半路停下：请求体没有整个交出去之前停，服务器收不到完整的请求，不会发进群；交完了就停不了了。
/// 「交出去」是交给系统，不是服务器收到了：系统一口气能收下一两兆，几百 KB 的图常常一下就到头，所以环上要留一段给「等回话」（见 UploadState.most）
final class TransferWatch: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    enum Way { case down, up }
    private let way: Way, tell: @Sendable (Double) -> Void
    /// 一共多大，头一次知道时说一遍
    private let total: (@Sendable (Int64) -> Void)?
    private let lock = NSLock()
    private var seen: NSKeyValueObservation?, last = 0.0, told = false
    private var task: URLSessionTask?, whole = false, stopped = false
    /// 请求体一共多大。发之前就知道，不等网络层说
    var size: Int64 = 0
    init(_ way: Way, total: (@Sendable (Int64) -> Void)? = nil, _ tell: @escaping @Sendable (Double) -> Void) { self.way = way; self.total = total; self.tell = tell }
    func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest: URLRequest) async -> URLRequest? { nil }
    func urlSession(_ s: URLSession, didCreateTask task: URLSessionTask) {
        // 往上传的不看这几个属性，看下面那个回调：头一次变的时候「一共多少」还是 0（实测），小图又只变这一次，等于一声都没报
        let o: NSKeyValueObservation? = way == .down ? task.observe(\.countOfBytesReceived) { [weak self] t, _ in self?.note(t.countOfBytesReceived, t.countOfBytesExpectedToReceive) } : nil
        let halt = lock.withLock { () -> Bool in seen = o; self.task = task; return stopped }
        // 请求还没建好就点了取消
        if halt { task.cancel() }
    }
    func urlSession(_ s: URLSession, task: URLSessionTask, didSendBodyData n: Int64, totalBytesSent done: Int64, totalBytesExpectedToSend all: Int64) { if way == .up { note(done, max(all, size)) } }
    /// 收场时网络层给的总账，比一路报过来的准：点取消那一下，最后一段可能刚好交出去、还没来得及报
    func urlSession(_ s: URLSession, task: URLSessionTask, didFinishCollecting m: URLSessionTaskMetrics) {
        guard way == .up, size > 0, m.transactionMetrics.contains(where: { $0.countOfRequestBodyBytesSent >= size }) else { return }
        lock.withLock { whole = true }
    }
    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError e: Error?) { lock.withLock { seen = nil } }
    /// 走了不到百分之一不报：一张大图会来几百次，没必要每次都重画。对方没说多大就不报
    func note(_ done: Int64, _ all: Int64) {
        guard let p = Self.share(done, all) else { return }
        if let total, lock.withLock({ let first = !told; told = true; return first }) { total(all) }
        let go = lock.withLock { () -> Bool in if p >= 1 { whole = true }; guard p > last, p - last >= 0.01 || p >= 1 else { return false }; last = p; return true }
        if go { tell(p) }
    }
    static func share(_ done: Int64, _ all: Int64) -> Double? { all > 0 && done > 0 ? min(1, Double(done) / Double(all)) : nil }

    /// 现问网络层一次，不只看报过来的：最后那一声可能还在路上。交完过就一直算交完（断线重传时数会从头来）
    private func full() -> Bool { if !whole, let t = task, case let n = t.countOfBytesSent, n > 0, n >= max(size, t.countOfBytesExpectedToSend) { whole = true }; return whole }
    /// 请求体整个交出去了
    var gone: Bool { lock.withLock { full() } }
    /// 是被 stop 停下的
    var halted: Bool { lock.withLock { stopped } }
    /// 停下。回 false：已经整个交出去了，服务器可能收下了，停不了
    func stop() -> Bool {
        let (ok, t) = lock.withLock { () -> (Bool, URLSessionTask?) in if full() { return (false, nil) }; stopped = true; return (true, task) }
        t?.cancel(); return ok
    }
}
