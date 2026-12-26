import Foundation
import Testing
@testable import ChatCore

// 定时免打扰：旧文件照样读得出来，到点自己去掉，别处关掉时跟着清

@MainActor @Suite struct 定时免打扰 {
    @Test func 没有这个字段的旧文件照样读() throws {
        let d = try JSONDecoder().decode(LocalData.self, from: Data(#"{"mutedChats":["a"],"pinnedChats":["b"]}"#.utf8))
        #expect(d.muteUntil.isEmpty && d.mutedChats == ["a"] && d.pinnedChats == ["b"])
    }
    @Test func 到点去掉没定时的不动() {
        let s = LocalState(file: nil), now = Date()
        s.mute("a", until: now.addingTimeInterval(3600)); s.mute("b", until: nil); s.toggleMute("c")
        #expect(s.isMuted("a") && s.isMuted("b") && s.isMuted("c"))
        #expect(s.muteEnd("a") != nil && s.muteEnd("b") == nil && s.muteEnd("没有") == nil)
        s.endMutes(now: now.addingTimeInterval(3500)); #expect(s.isMuted("a"), "还没到点")
        s.endMutes(now: now.addingTimeInterval(3601)); #expect(!s.isMuted("a") && s.isMuted("b") && s.isMuted("c") && s.data.muteUntil.isEmpty)
    }
    @Test func 别处关掉时时间跟着去掉() {
        let s = LocalState(file: nil), end = Date().addingTimeInterval(3600)
        s.mute("a", until: end); s.toggleMute("a"); #expect(!s.isMuted("a") && s.data.muteUntil.isEmpty)
        // 设置里直接改名单
        s.mute("a", until: end); s.data.mutedChats = []; #expect(s.data.muteUntil.isEmpty)
        // 定了时又改成一直
        s.mute("a", until: end); s.mute("a", until: nil); #expect(s.isMuted("a") && s.muteEnd("a") == nil)
    }
    @Test func 真的等到点() async throws {
        let s = LocalState(file: nil)
        s.mute("a", until: Date().addingTimeInterval(0.2)); #expect(s.isMuted("a"))
        for _ in 0..<60 where s.isMuted("a") { try await Task.sleep(for: .milliseconds(50)) }
        #expect(!s.isMuted("a"))
    }
    @Test func 关着的时候过了点一打开就去掉() async throws {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("ave-mute-\(UUID().uuidString).json"); defer { try? FileManager.default.removeItem(at: f) }
        var d = LocalData(); d.mutedChats = ["a", "b"]; d.muteUntil = ["a": 1000]
        try JSONEncoder().encode(d).write(to: f)
        let s = LocalState(file: f); #expect(s.data.mutedChats == ["b"] && s.data.muteUntil.isEmpty)
    }
}
