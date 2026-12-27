import Foundation
import Testing
@testable import ChatCore

/// 登录存成一个只有自己能读的文件。用的是临时文件夹里的假内容
@Suite struct 登录存成文件 {
    private func box() -> (FileVault, URL) {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("AveChatVault-\(UUID().uuidString)/里面还有一层"); return (FileVault(file: d.appendingPathComponent("session")), d)
    }
    private func mode(_ u: URL) -> Int { ((try? FileManager.default.attributesOfItem(atPath: u.path))?[.posixPermissions] as? Int) ?? 0 }
    @Test func 存_取_换_清() throws {
        let (v, d) = box(); defer { try? FileManager.default.removeItem(at: d.deletingLastPathComponent()) }
        #expect(v.load() == nil); v.clear()
        v.save("甲"); #expect(v.load() == "甲"); v.save("乙"); #expect(v.load() == "乙")
        #expect(mode(v.file) == 0o600, "别的账户读不到"); #expect(try FileManager.default.contentsOfDirectory(atPath: d.path) == ["session"], "不留临时文件")
        #expect(try v.file.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        v.clear(); #expect(v.load() == nil && !FileManager.default.fileExists(atPath: v.file.path))
    }
    @Test func 原来那个别人能读_换上去以后不能() throws {
        let (v, d) = box(); defer { try? FileManager.default.removeItem(at: d.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true); #expect(FileManager.default.createFile(atPath: v.file.path, contents: Data("旧\n".utf8), attributes: [.posixPermissions: 0o644]))
        #expect(v.load() == "旧"); v.save("新"); #expect(v.load() == "新" && mode(v.file) == 0o600)
    }
    @Test func 存不上时说得出来_不留半截() throws {
        let (v, d) = box(); defer { try? FileManager.default.removeItem(at: d.deletingLastPathComponent()) }
        #expect(v.save("甲"))
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: d.path); defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: d.path) }
        #expect(!v.save("乙") && v.load() == "甲"); #expect(try FileManager.default.contentsOfDirectory(atPath: d.path) == ["session"])
    }
    @Test func 空的_坏的当没登录() throws {
        let (v, d) = box(); defer { try? FileManager.default.removeItem(at: d.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        for bad in [Data(), Data(" \n".utf8), Data([0xff, 0xfe, 0x00])] { try bad.write(to: v.file); #expect(v.load() == nil) }
    }
}
