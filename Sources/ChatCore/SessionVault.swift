import Foundation
import Security
import CoreGraphics

/// 会话存哪。正式站存钥匙串；本机假服务器只放内存
public protocol SessionVault: Sendable { func read() -> SessionRead; func save(_ token: String); func clear() }
extension SessionVault { public func load() -> String? { if case let .token(t) = read() { t } else { nil } } }

/// 读会话的结果。读不到和没登录是两回事：混在一起的话，锁着屏打开新换的包会冒出登录页，像是被退出了
public enum SessionRead: Equatable, Sendable {
    case token(String), none
    /// 存着，但系统没让读。locked：电脑锁着，系统问不了人，解锁后可以自己再读一次；否则是问过了没放行，等人点「再试一次」
    case blocked(locked: Bool)

    static func from(_ status: OSStatus, _ data: Data?, screenLocked: Bool) -> SessionRead {
        switch status {
        case errSecSuccess: data.flatMap { String(data: $0, encoding: .utf8) }.map(SessionRead.token) ?? .none
        case errSecItemNotFound: .none
        case errSecInteractionNotAllowed, errSecInteractionRequired: .blocked(locked: true)
        default: .blocked(locked: screenLocked)
        }
    }
}

public final class MemoryVault: SessionVault, @unchecked Sendable {
    private let lock = NSLock(); private var value: String?
    public init(_ v: String? = nil) { value = v }
    public func read() -> SessionRead { lock.withLock { value.map(SessionRead.token) ?? .none } }
    public func save(_ t: String) { lock.withLock { value = t } }
    public func clear() { lock.withLock { value = nil } }
}

public struct KeychainVault: SessionVault {
    let service: String, account: String
    public init(service: String = "ai.ave.chat.prototype", account: String) { self.service = service; self.account = account }
    private var query: [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account] }
    public func read() -> SessionRead {
        var out: CFTypeRef?
        let q = query.merging([kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]) { $1 }
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        let locked = (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
        return .from(status, out as? Data, screenLocked: locked)
    }
    public func save(_ t: String) {
        clear()
        // 默认不同步到 iCloud。「仅本机、解锁时可读」要正式签名后改用数据保护钥匙串才真正生效，原型是临时签名，用的是登录钥匙串
        let q = query.merging([kSecValueData as String: Data(t.utf8), kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]) { $1 }
        SecItemAdd(q as CFDictionary, nil)
    }
    public func clear() { SecItemDelete(query as CFDictionary) }
}
