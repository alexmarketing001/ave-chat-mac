import Foundation
import Network
import Observation

/// 「电脑有没有网」从哪听。平时听系统的；测试里换成假的
@MainActor public protocol LinkSource: AnyObject {
    /// 一听上就先报一次现在的，以后变了再报
    func listen(_ tell: @escaping @MainActor (Bool) -> Void)
}
/// 系统自己的网络监听。一直开着：它是等通知，平时不花力气，也不发任何请求
@MainActor public final class SystemLink: LinkSource {
    private let monitor = NWPathMonitor()
    public init() {}
    public func listen(_ tell: @escaping @MainActor (Bool) -> Void) {
        monitor.pathUpdateHandler = { p in let yes = p.status == .satisfied; MainActor.assumeIsolated { tell(yes) } }
        monitor.start(queue: .main)
    }
    deinit { monitor.cancel() }
}

/// 整个应用只有这一处知道电脑有没有网。没网满 1 秒才算断（抖一下不闪），有网立刻算好。
/// 不给 source 就当一直有网：演示数据、截图检查、本机假服务器都不受这台电脑真实网络的影响
@MainActor @Observable public final class LinkWatch {
    /// 断了多久才算
    @ObservationIgnored var patience = 1.0
    /// 系统刚说的
    public private(set) var online = true
    /// 没网满 patience 秒了：界面看这个
    public private(set) var down = false
    /// 网回来过几次
    @ObservationIgnored private(set) var turn = 0
    /// 网回来了。带的是：之前算不算断了
    @ObservationIgnored var back: (Bool) -> Void = { _ in }
    @ObservationIgnored private let source: LinkSource?
    @ObservationIgnored private var timer: Task<Void, Never>?
    public init(_ source: LinkSource? = nil) { self.source = source; source?.listen { [weak self] in self?.heard($0) } }
    private func heard(_ yes: Bool) {
        // 换了一个网、多了一条线路也会报：有没有网没变就不算
        guard yes != online else { return }
        online = yes; timer?.cancel(); timer = nil
        guard yes else {
            let wait = patience
            timer = Task { [weak self] in try? await Task.sleep(for: .seconds(wait)); if !Task.isCancelled { self?.down = true } }
            return
        }
        turn += 1
        let was = down; if was { down = false }
        back(was)
    }
    /// 算断了以后还真的取到了东西：系统说没网也不信它（有的代理、虚拟网卡会让它报错）。
    /// 还没到 1 秒的不管：那多半是断之前就在路上的
    func proved() { if down { down = false } }
}

/// 两个循环（取消息、取群列表）歇着的那一下。网回来时叫醒；叫的时候正忙着取，就让它取完这次马上再来一次
@MainActor final class Naps {
    private var asleep: [Int: Task<Void, Never>] = [:], owed = Set<Int>()
    func rest(_ k: Int, _ seconds: Double) async {
        if owed.remove(k) != nil { return }
        let t = Task { _ = try? await Task.sleep(for: .seconds(seconds)) }
        asleep[k] = t
        await withTaskCancellationHandler { await t.value } onCancel: { t.cancel() }
        if asleep[k] == t { asleep[k] = nil }
    }
    func wake() { for k in 0...1 { if let t = asleep[k] { asleep[k] = nil; t.cancel() } else { owed.insert(k) } } }
}
