import Foundation
import Testing
@testable import ChatCore

private func full() -> LocalData {
    var d = LocalData()
    d.pinnedChats = ["g2", "g1"]; d.mutedChats = ["g1"]; d.muteUntil = ["g1": 4_000_000_000]; d.archivedChats = ["g3"]; d.unreadMarks = ["g2"]
    d.folders = [.init(id: "f1", name: "重点", icon: "star", chats: ["g1"])]
    d.reactions = ["g1": ["7": ["\u{1F44D}"]]]; d.pinnedMessages = ["g1": [3, 9]]; d.hiddenMessages = ["g1": [4]]
    d.saved = [.init(chat: "g1", seq: 7, name: "示例甲", text: "记一下", at: 1_797_000_000)]
    d.remarks = ["u1": "备注"]; d.starredPeople = ["u1"]; d.blockedPeople = ["u2"]; d.quickReplies = ["稍等"]; d.recentEmoji = ["\u{1F389}"]
    return d
}
private func object(_ d: LocalData) throws -> [String: Any] { try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(d)) as? [String: Any]) }
private func decode(_ o: [String: Any]) throws -> LocalData { try JSONDecoder().decode(LocalData.self, from: JSONSerialization.data(withJSONObject: o)) }
private func temp() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("ave-local-test-\(UUID().uuidString).json") }

@Suite struct 仅本机数据 {
    @Test func 存了再读一字不差() throws {
        let d = full()
        #expect(try decode(object(d)) == d)
        #expect(try decode(object(LocalData())) == LocalData())
        // 每一项都要在 init(from:) 里有一行。加了新的一项：那里补上、上面的 full() 里也填一个值，再改这个数
        let keys = try object(d).count
        #expect(Mirror(reflecting: d).children.count == 15 && keys == 15)
    }
    @Test func 少了键的旧文件照样读其余的都在() throws {
        let d = full()
        for key in try object(d).keys {
            var o = try object(d); o[key] = nil
            let got = try decode(o)
            var o2 = try object(got); o2[key] = try object(d)[key]
            #expect(try decode(o2) == d, "少了 \(key)：别的项都还在")
            #expect(got != d, "\(key) 那一项是默认值")
        }
        #expect(try decode([:]) == LocalData(), "空对象 = 全是默认值")
        #expect(try decode(["pinnedChats": ["g1"], "以后才有的一项": ["a": 1]]).pinnedChats == ["g1"], "多出来不认识的键不碍事")
    }
    @Test func 分组少了后加的字段也能读() throws {
        var o = try object(full()); o["folders"] = [["id": "f1", "name": "重点"]]
        #expect(try decode(o).folders == [.init(id: "f1", name: "重点", icon: "folder", chats: [])])
    }
    @Test func 分组的种类_老文件当手选的_写回去不丢() throws {
        // 老文件里没有 kind
        var o = try object(full()); o["folders"] = [["id": "f1", "name": "重点", "icon": "star", "chats": ["g1", "g2"]]]
        let old = try decode(o); #expect(old.folders == [.init(id: "f1", name: "重点", icon: "star", chats: ["g1", "g2"], kind: .chats)])
        #expect(try decode(object(old)) == old, "写回去再读，别的都还在")
        var d = full(); d.folders.append(.init(id: "f2", name: "未读", icon: "envelope", kind: .unread))
        #expect(try decode(object(d)) == d)
        // 以后的版本写了这里不认识的种类：当手选的，不能让整份数据作废
        o["folders"] = [["id": "f1", "name": "甲", "kind": "以后才有的"]]; #expect(try decode(o).folders.first?.kind == .chats && decode(o).pinnedChats == full().pinnedChats)
    }
    @Test func 类型不对的不悄悄当成空的() {
        #expect(throws: (any Error).self) { try decode(["pinnedChats": "不是数组"]) }
        #expect(throws: (any Error).self) { try decode(["folders": [["name": "没有 id"]]]) }
    }
    @MainActor @Test func 旧文件读得出来读不出来的改名留底() async throws {
        let file = temp(), bad = file.appendingPathExtension("bad"); defer { for f in [file, bad] { try? FileManager.default.removeItem(at: f) } }
        #expect(LocalState(file: file).data == LocalData() && !FileManager.default.fileExists(atPath: bad.path), "没有文件：空数据，不留底")
        // 旧版本写的：没有后来加的几项
        var o = try object(full()); o["recentEmoji"] = nil; o["quickReplies"] = nil; o["blockedPeople"] = nil
        try JSONSerialization.data(withJSONObject: o).write(to: file)
        let old = LocalState(file: file)
        #expect(old.data.pinnedChats == ["g2", "g1"] && old.data.remarks == ["u1": "备注"] && old.data.saved.count == 1 && old.data.recentEmoji.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: bad.path))
        // 坏了的：原样留成 .bad，之后存盘盖不到它
        let junk = Data(#"{"pinnedChats":"坏了","remarks":{"u1":"还想找回来"}}"#.utf8)
        try junk.write(to: file)
        let s = LocalState(file: file)
        #expect(s.data == LocalData() && !FileManager.default.fileExists(atPath: file.path))
        #expect(try Data(contentsOf: bad) == junk)
        s.togglePin("g9")
        for _ in 0..<200 where !FileManager.default.fileExists(atPath: file.path) { try await Task.sleep(for: .milliseconds(10)) }
        let kept = try Data(contentsOf: bad)
        #expect(LocalState(file: file).data.pinnedChats == ["g9"] && kept == junk, "新数据存成新文件，留底的没动")
    }
}
