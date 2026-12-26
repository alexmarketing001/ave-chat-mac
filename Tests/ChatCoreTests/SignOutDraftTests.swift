import Foundation
import Testing
@testable import ChatCore

/// 和接口的测试共用一个假网络，不能同时跑
extension 接口 {
    @MainActor @Test func 草稿_退出登录的半路上先收到登录过期_还是抹掉() async {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("drafts-\(UUID().uuidString).json"); defer { try? FileManager.default.removeItem(at: file) }
        var over = false
        Stub.handler = { r in
            let p = r.url!.path
            // 退出的请求迟迟不回；这时别的请求已经收到「登录过期」
            if p.hasSuffix("/logout") { Thread.sleep(forTimeInterval: 0.4); return (200, "{}", [:]) }
            if over { return (401, "{}", [:]) }
            if p.hasSuffix("/chat/groups") { return (200, #"{"ok":true,"connected":true,"mapped":true,"imUserId":"me","mediaHosts":[],"groups":[{"group_id":"g1","name":"甲","last_message_at":5,"unread_count":0}]}"#, [:]) }
            return (200, #"{"messages":[],"hasMore":false}"#, [:])
        }
        let a = ChatAPI(base: .production, protocols: [Stub.self]); a.setToken("tok")
        let s = ChatStore(api: a, vault: MemoryVault("tok"), canWrite: true), box = DraftBox(file: file); s.draftBox = box; s.afterSend = []; await s.start()
        s.drafts["g1"] = "没写完的"; box.flush(); #expect(DraftBox(file: file).drafts("me").count == 1)
        over = true; let out = Task { await s.signOut() }
        try? await Task.sleep(for: .milliseconds(80)); await s.poll(); #expect(s.me.isEmpty, "账号先被清掉了")
        await out.value; #expect(DraftBox(file: file).drafts("me").isEmpty, "自己退出的：草稿不留在电脑上")
    }
    /// 停在「没有连上」那一页时还不知道是谁：照上次进来的那个账号删
    @MainActor @Test func 草稿_没连上时退出登录_也抹掉() async {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("drafts-\(UUID().uuidString).json"); defer { try? FileManager.default.removeItem(at: file) }
        var down = false, who = "me"
        Stub.handler = { r in
            let p = r.url!.path
            if p.hasSuffix("/chat/groups") { return down ? (502, "{}", [:]) : (200, #"{"ok":true,"connected":true,"mapped":true,"imUserId":"\#(who)","mediaHosts":[],"groups":[{"group_id":"g1","name":"甲","last_message_at":5,"unread_count":0}]}"#, [:]) }
            return (200, #"{"messages":[],"hasMore":false}"#, [:])
        }
        @MainActor func open() async -> ChatStore {
            let a = ChatAPI(base: .production, protocols: [Stub.self]); a.setToken("tok")
            let s = ChatStore(api: a, vault: MemoryVault("tok"), canWrite: true); s.draftBox = DraftBox(file: file); s.afterSend = []; await s.start(); s.stop(); return s
        }
        who = "别人"; let x = await open(); x.drafts["g1"] = "别人的"; x.draftBox?.flush()
        who = "me"; let a = await open(); a.drafts["g1"] = "没写完的"; a.draftBox?.flush()
        down = true; let b = await open(); guard case .notice = b.phase else { Issue.record("应该停在没有连上"); return }
        await b.signOut(); #expect(b.phase == .loggedOut(nil) && DraftBox(file: file).drafts("me").isEmpty)
        #expect(DraftBox(file: file).drafts("别人").count == 1, "以前登录过的别的账号的不动")
    }
    /// 刚换了个账号登录就没连上，或者文件是旧版本留下的：分不清是谁的，全删
    @MainActor @Test func 草稿_分不清是谁的就全删() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("drafts-\(UUID().uuidString).json"); defer { try? FileManager.default.removeItem(at: file) }
        try Data(#"[{"me":"me","drafts":{"g1":{"text":"旧版本存的"}}}]"#.utf8).write(to: file)
        #expect(DraftBox(file: file).drafts("me")["g1"]?.text == "旧版本存的", "旧的样子也读得出来")
        let a = DraftBox(file: file); a.belongs(to: "me"); a.belongs(to: ""); #expect(DraftBox(file: file).drafts("me").count == 1)
        a.forget(""); #expect(DraftBox(file: file).drafts("me").isEmpty)
    }
}
