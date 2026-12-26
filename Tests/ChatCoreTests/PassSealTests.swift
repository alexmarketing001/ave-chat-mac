import Foundation
import Security
import Testing
@testable import ChatCore

// 密码锁的密码怎么存。钥匙串那几条用单独的、每次都不一样的条目名，用完就删，不碰应用自己的那一条

@Suite(.serialized) struct 密码锁的密码 {
    @Test func 对得上错不了() throws {
        let s = try #require(PassSeal("示例密码123", rounds: 1000))
        #expect(s.opens("示例密码123"))
        for w in ["", "示例密码12", "示例密码1234", "示例密码123 ", "Example"] { #expect(!s.opens(w), "\(w)") }
        #expect(PassSeal("", rounds: 1000) == nil, "空的不算密码")
    }
    @Test func 每次的盐都不一样_存的不是密码() throws {
        let a = try #require(PassSeal("abcd1234", rounds: 1000)), b = try #require(PassSeal("abcd1234", rounds: 1000))
        #expect(a.salt != b.salt && a.hash != b.hash && a.salt.count == 32 && a.hash.count == 32)
        #expect(!String(decoding: try JSONEncoder().encode(a), as: UTF8.self).contains("abcd1234"))
        #expect(PassSeal.rounds >= 600_000, "少了就容易一个个试出来")
    }
    @Test func 算法和标准的对得上() throws {
        // PBKDF2-HMAC-SHA256 公开的测试数据：password / salt / 4096 轮
        let want = Data([0xc5, 0xe4, 0x78, 0xd5, 0x92, 0x88, 0xc8, 0x41, 0xaa, 0x53, 0x0d, 0xb6, 0x84, 0x5c, 0x4c, 0x8d, 0x96, 0x28, 0x93, 0xa0, 0x01, 0xce, 0x4e, 0x11, 0xa4, 0x96, 0x38, 0x73, 0xaa, 0x98, 0x13, 0x4a])
        let raw = try JSONSerialization.data(withJSONObject: ["salt": Data("salt".utf8).base64EncodedString(), "rounds": 4096, "hash": want.base64EncodedString()])
        #expect(try JSONDecoder().decode(PassSeal.self, from: raw).opens("password"))
    }
    @Test func 同一个字的两种编码都认() throws { #expect(try #require(PassSeal("caf\u{e9}s", rounds: 1000)).opens("cafe\u{301}s")) }
    @Test func 存进钥匙串再读出来_改_删() throws {
        let v = KeychainPassVault(service: "ai.ave.chat.test.lock.\(UUID().uuidString)"); defer { v.clear() }
        #expect(!v.exists && v.load() == nil)
        let a = try #require(PassSeal("第一个密码", rounds: 1000)), b = try #require(PassSeal("第二个密码", rounds: 1000))
        try #require(v.save(a)); #expect(v.exists && v.load() == a)
        #expect(v.save(b) && v.load() == b, "改密码是换掉，不是多一条")
        #expect(v.clear() && !v.exists && v.load() == nil); #expect(v.clear(), "没有时再删一次也算删干净了")
    }
    @MainActor @Test func 看到哪和草稿能全部清掉() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ave-lock-\(UUID().uuidString)"); defer { try? FileManager.default.removeItem(at: dir) }
        let a = dir.appendingPathComponent("read.json"), b = dir.appendingPathComponent("drafts.json")
        let book = ReadBook(file: a); book.note("me", "g1", .init(seq: 9)); book.note("别人", "g1", .init(seq: 3)); book.flush(); #expect(FileManager.default.fileExists(atPath: a.path))
        book.wipe(); #expect(book.spots("me").isEmpty && ReadBook(file: a).spots("别人").isEmpty && !FileManager.default.fileExists(atPath: a.path))
        let box = DraftBox(file: b); box.belongs(to: "me"); box.source = { ("me", ["g1": .init(text: "没发完")]) }; box.touch(); box.flush(); #expect(!DraftBox(file: b).drafts("me").isEmpty)
        box.source = { ("", [:]) }; box.wipe(); #expect(box.drafts("me").isEmpty && !FileManager.default.fileExists(atPath: b.path))
    }
}
