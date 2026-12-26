import Foundation
import Security
import Testing
@testable import ChatCore

/// 存着登录，但钥匙串不一定让读：先照 answers 一次次答，答完就给出登录
private final class ShutVault: SessionVault, @unchecked Sendable {
    private let lock = NSLock(); private var answers: [SessionRead]; private(set) var reads = 0; private(set) var cleared = false
    init(_ a: [SessionRead]) { answers = a }
    func read() -> SessionRead { lock.withLock { reads += 1; return answers.isEmpty ? .token("tok") : answers.removeFirst() } }
    func save(_ t: String) {}
    func clear() { cleared = true }
}
extension 接口 {
    @MainActor private func store(_ v: SessionVault) -> ChatStore {
        Stub.seen = []
        Stub.handler = { r in
            r.url!.path.hasSuffix("/chat/groups") ? (200, #"{"ok":true,"connected":true,"mapped":true,"imUserId":"me","mediaHosts":[],"groups":[{"group_id":"g1","name":"甲","last_message_at":5,"unread_count":0}]}"#, [:])
                : (200, #"{"messages":[],"hasMore":false}"#, [:])
        }
        let s = ChatStore(api: ChatAPI(base: .production, protocols: [Stub.self]), vault: v, canWrite: false); s.afterSend = []; return s
    }
    private func shut(_ p: ChatStore.Phase) -> Bool { if case let .notice(t, _) = p { t == "还没读到登录信息" } else { false } }

    @MainActor @Test func 锁着屏读不到登录_不当成没登录_解锁后自己进去() async {
        let v = ShutVault([.blocked(locked: true), .blocked(locked: true)]), s = store(v); defer { s.stop() }
        await s.start(); #expect(shut(s.phase) && Stub.seen.isEmpty && !v.cleared, "写清原因，不出登录页，也不带着空登录去问服务器")
        await s.resume(); #expect(shut(s.phase), "还锁着：接着等")
        await s.resume(); #expect(s.phase == .ready && v.reads == 3)
        await s.resume(); #expect(v.reads == 3, "进去以后不再读")
    }
    @MainActor @Test func 问过没放行_不反复弹_点再试一次才再问() async {
        let v = ShutVault([.blocked(locked: false)]), s = store(v); defer { s.stop() }
        await s.start(); await s.resume(); #expect(shut(s.phase) && v.reads == 1)
        await s.retryEnter(); #expect(s.phase == .ready && v.reads == 2)
    }
    @Test func 钥匙串的回答怎么算() {
        #expect(SessionRead.from(errSecSuccess, Data("t".utf8), screenLocked: false) == .token("t"))
        #expect(SessionRead.from(errSecItemNotFound, nil, screenLocked: true) == .none)
        #expect(SessionRead.from(errSecInteractionNotAllowed, nil, screenLocked: false) == .blocked(locked: true))
        #expect(SessionRead.from(errSecAuthFailed, nil, screenLocked: true) == .blocked(locked: true), "锁着时不管报什么，解锁后都再试一次")
        #expect(SessionRead.from(errSecUserCanceled, nil, screenLocked: false) == .blocked(locked: false))
    }
}
