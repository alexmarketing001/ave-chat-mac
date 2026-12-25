import Foundation
import Security

/// 会话存哪。正式站存钥匙串；本机假服务器只放内存
public protocol SessionVault: Sendable { func load() -> String?; func save(_ token: String); func clear() }

public final class MemoryVault: SessionVault, @unchecked Sendable {
    private let lock = NSLock(); private var value: String?
    public init(_ v: String? = nil) { value = v }
    public func load() -> String? { lock.withLock { value } }
    public func save(_ t: String) { lock.withLock { value = t } }
    public func clear() { lock.withLock { value = nil } }
}

public struct KeychainVault: SessionVault {
    let service: String, account: String
    public init(service: String = "ai.ave.chat.prototype", account: String) { self.service = service; self.account = account }
    private var query: [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account] }
    public func load() -> String? {
        var out: CFTypeRef?
        let q = query.merging([kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]) { $1 }
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    public func save(_ t: String) {
        clear()
        // 默认不同步到 iCloud。「仅本机、解锁时可读」要正式签名后改用数据保护钥匙串才真正生效，原型是临时签名，用的是登录钥匙串
        let q = query.merging([kSecValueData as String: Data(t.utf8), kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]) { $1 }
        SecItemAdd(q as CFDictionary, nil)
    }
    public func clear() { SecItemDelete(query as CFDictionary) }
}
