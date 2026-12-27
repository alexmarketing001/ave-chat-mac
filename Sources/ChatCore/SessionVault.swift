import Foundation

/// 登录存哪。正式站存成这台电脑上的一个小文件；本机假服务器只放内存
public protocol SessionVault: Sendable { func load() -> String?
    /// 回 false = 没存上（磁盘满、文件夹不让写）：这次照样能用，下次打开要重新登录
    @discardableResult func save(_ token: String) -> Bool
    func clear()
}

public final class MemoryVault: SessionVault, @unchecked Sendable {
    private let lock = NSLock(); private var value: String?
    public init(_ v: String? = nil) { value = v }
    public func load() -> String? { lock.withLock { value } }
    @discardableResult public func save(_ t: String) -> Bool { lock.withLock { value = t }; return true }
    public func clear() { lock.withLock { value = nil } }
}

/// 一个文件，只有自己这个账户能读写。不用钥匙串：这个应用是临时签名，每换一个新版本系统都会问一次电脑密码
public struct FileVault: SessionVault {
    let file: URL
    public init(file: URL) { self.file = file }
    public func load() -> String? {
        guard let d = try? Data(contentsOf: file), let t = String(data: d, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }
    @discardableResult public func save(_ t: String) -> Bool {
        let fm = FileManager.default, dir = file.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        // 从建出来那一刻起就只有自己能读：先写成别人能读的、再改权限，中间会漏一下。写好了再换上去，写到一半断电也不会留半截
        let part = dir.appendingPathComponent(".\(file.lastPathComponent).\(UUID().uuidString)")
        guard fm.createFile(atPath: part.path, contents: Data(t.utf8), attributes: [.posixPermissions: 0o600]) else { try? fm.removeItem(at: part); return false }
        guard rename(part.path, file.path) == 0 else { try? fm.removeItem(at: part); return false }
        // 不进「时间机器」备份
        var u = file, v = URLResourceValues(); v.isExcludedFromBackup = true; try? u.setResourceValues(v)
        return true
    }
    public func clear() { try? FileManager.default.removeItem(at: file) }
}
