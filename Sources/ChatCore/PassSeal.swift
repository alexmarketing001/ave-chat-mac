import Foundation
import CommonCrypto
import Security

/// 密码锁的密码怎么存：只存「加盐、反复散列很多轮」以后的结果，存进钥匙串。密码本身哪儿都不留，忘了就找不回来
public struct PassSeal: Codable, Equatable, Sendable {
    /// 散列多少轮：这台电脑上大约零点几秒。拿到钥匙串里这一条的人，想一个个试密码也得每个都花这么久
    public static let rounds = 600_000
    public let salt: Data, rounds: Int, hash: Data

    /// 新设一个密码。盐每次都是新的随机数：同一个密码存两次，结果也不一样。取不到随机数就不设，不拿差的凑合
    public init?(_ word: String, rounds: Int = PassSeal.rounds) {
        var raw = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, raw.count, &raw) == errSecSuccess, let h = Self.stretch(word, Data(raw), rounds) else { return nil }
        salt = Data(raw); self.rounds = rounds; hash = h
    }
    /// 对不对。一个字节一个字节比到底，不在第一个不同的地方提前停
    public func opens(_ word: String) -> Bool {
        guard let h = Self.stretch(word, salt, rounds), h.count == hash.count, !h.isEmpty else { return false }
        return zip(h, hash).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }
    /// 同一个字可能有两种编码（é 是一个字，也可能是 e 加一撇）：先统一，免得换个输入法就开不了
    private static func stretch(_ word: String, _ salt: Data, _ rounds: Int) -> Data? {
        let word = Array(word.precomposedStringWithCanonicalMapping.utf8).map { CChar(bitPattern: $0) }, salt = [UInt8](salt)
        guard !word.isEmpty, !salt.isEmpty, rounds > 0, rounds <= Int(UInt32.max) else { return nil }
        var out = [UInt8](repeating: 0, count: 32)
        let r = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), word, word.count, salt, salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(rounds), &out, out.count)
        return r == kCCSuccess ? Data(out) : nil
    }
}

/// 上面那一条存哪
public protocol PassVault: Sendable {
    /// 设没设过密码。只看有没有，不读内容，所以不会弹出系统的钥匙串窗口。说不准时算设过：宁可锁着
    var exists: Bool { get }
    func load() -> PassSeal?
    /// 没存进去回 false：不能让人以为锁上了
    func save(_ s: PassSeal) -> Bool
    @discardableResult func clear() -> Bool
}

/// 只放内存：截图检查、测试用
public final class MemoryPassVault: PassVault, @unchecked Sendable {
    private let lock = NSLock(); private var value: PassSeal?
    public init(_ v: PassSeal? = nil) { value = v }
    public var exists: Bool { load() != nil }
    public func load() -> PassSeal? { lock.withLock { value } }
    public func save(_ s: PassSeal) -> Bool { lock.withLock { value = s }; return true }
    @discardableResult public func clear() -> Bool { lock.withLock { value = nil }; return true }
}

/// 钥匙串里单独一条，和登录用的那条分开。不同步到 iCloud
public struct KeychainPassVault: PassVault {
    let service: String, account = "passcode"
    public init(service: String = "ai.ave.chat.prototype.lock") { self.service = service }
    private var query: [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account] }
    public var exists: Bool { SecItemCopyMatching(query as CFDictionary, nil) != errSecItemNotFound }
    public func load() -> PassSeal? {
        var out: CFTypeRef?
        let q = query.merging([kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]) { $1 }
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return try? JSONDecoder().decode(PassSeal.self, from: d)
    }
    public func save(_ s: PassSeal) -> Bool {
        guard let d = try? JSONEncoder().encode(s) else { return false }
        // 已经有一条就换掉里面的内容，不先删再加：加不进去时原来的密码还在
        let r = SecItemUpdate(query as CFDictionary, [kSecValueData as String: d] as CFDictionary)
        if r != errSecItemNotFound { return r == errSecSuccess }
        return SecItemAdd(query.merging([kSecValueData as String: d, kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]) { $1 } as CFDictionary, nil) == errSecSuccess
    }
    @discardableResult public func clear() -> Bool { let r = SecItemDelete(query as CFDictionary); return r == errSecSuccess || r == errSecItemNotFound }
}
