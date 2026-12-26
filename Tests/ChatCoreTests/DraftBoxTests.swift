import Foundation
import Testing
@testable import ChatCore

/// 和接口的测试共用一个假网络，不能同时跑
extension 接口 {
    @MainActor private func enter(_ box: DraftBox?, me: String = "me", expired: @escaping () -> Bool = { false }) async -> ChatStore {
        Stub.seen = []
        Stub.handler = { r in
            if expired() { return (401, "{}", [:]) }
            let p = r.url!.path
            if p.hasSuffix("/chat/groups") { return (200, #"{"ok":true,"connected":true,"mapped":true,"imUserId":"\#(me)","mediaHosts":[],"groups":[{"group_id":"g1","name":"甲","last_message_at":5,"unread_count":0},{"group_id":"g2","name":"乙","last_message_at":4,"unread_count":0}]}"#, [:]) }
            if p.hasSuffix("messages"), r.httpMethod != "POST" { return (200, #"{"messages":[{"msg_seq":3,"sender_user_id":"b","sent_at":5,"body":[]}],"hasMore":false}"#, [:]) }
            return (200, #"{"ok":true,"data":{"msg_seq":9}}"#, [:])
        }
        let a = ChatAPI(base: .production, protocols: [Stub.self]); a.setToken("tok")
        let s = ChatStore(api: a, vault: MemoryVault("tok"), canWrite: true); s.draftBox = box; s.afterSend = []
        await s.start(); return s
    }
    private func temp() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("drafts-\(UUID().uuidString).json") }

    @MainActor @Test func 草稿_重启后正文引用和艾特都还在() async {
        let file = temp(); defer { try? FileManager.default.removeItem(at: file) }
        let a = await enter(DraftBox(file: file))
        a.drafts["g1"] = "@小周 写了一半\n第二行"; a.quotes["g1"] = Quote(seq: 3, name: "乙", summary: "原话"); a.draftMentions["g1"] = .init(picks: [.init(name: "小周", id: "u1")], all: true)
        a.quotes["g2"] = Quote(seq: 2, name: "丙", summary: "只引用了、没写字"); a.draftBox?.flush(); a.stop()
        let b = await enter(DraftBox(file: file)); defer { b.stop() }
        #expect(b.drafts == ["g1": "@小周 写了一半\n第二行"] && b.quotes["g1"] == Quote(seq: 3, name: "乙", summary: "原话") && b.quotes["g2"]?.seq == 2)
        #expect(b.draftMentions["g1"] == .init(picks: [.init(name: "小周", id: "u1")], all: true))
        #expect(b.listDrafts.isEmpty, "开着的那个会话不在列表上显示草稿"); await b.open("g2"); #expect(b.listDrafts.keys.sorted() == ["g1"])
    }
    @MainActor @Test func 草稿_停手半秒才写_换会话马上写() async {
        let file = temp(); defer { try? FileManager.default.removeItem(at: file) }
        let box = DraftBox(file: file), s = await enter(box); defer { s.stop() }
        #expect(s.selected == "g1" && box.writes == 0, "刚进来没有草稿，不写文件")
        for i in 1...8 { s.drafts["g1"] = String(repeating: "字", count: i); try? await Task.sleep(for: .milliseconds(40)) }
        #expect(box.writes == 0, "还在敲")
        for _ in 0..<200 where box.writes == 0 { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(box.writes == 1 && box.drafts("me")["g1"]?.text == "字字字字字字字字")
        try? await Task.sleep(for: .milliseconds(700)); #expect(box.writes == 1, "闲着不再写")
        s.drafts["g1"] = "改了"; await s.open("g2"); #expect(box.writes == 2 && box.drafts("me")["g1"]?.text == "改了")
        await s.open("g1"); box.flush(); #expect(box.writes == 2, "没变就不写")
    }
    @MainActor @Test func 草稿_发出去就清_退出登录抹掉_过期留着() async {
        let file = temp(); defer { try? FileManager.default.removeItem(at: file) }
        var expired = false, sent = 0
        let a = await enter(DraftBox(file: file), expired: { expired }); a.onSent = { sent += 1 }
        a.drafts["g1"] = "发这句"; a.drafts["g2"] = "留着"; a.draftBox?.flush()
        await a.send(); #expect(sent == 1)
        #expect(DraftBox(file: file).drafts("me").mapValues(\.text) == ["g2": "留着"], "发出去的马上从文件里去掉，重启不会再冒出来")
        // 登录过期：手里的清掉，没来得及写的先写好
        a.drafts["g2"] = "留着，又加了几个字"; expired = true; await a.poll()
        #expect(a.phase == .loggedOut("登录已失效，请重新登录") && a.drafts.isEmpty && DraftBox(file: file).drafts("me")["g2"]?.text == "留着，又加了几个字")
        expired = false
        // 换一个账号看不到；回到原来的账号还在；自己退出登录就抹掉
        let other = await enter(DraftBox(file: file), me: "别人"); #expect(other.drafts.isEmpty); other.stop()
        let b = await enter(DraftBox(file: file)); #expect(b.drafts["g2"] == "留着，又加了几个字")
        await b.signOut(); #expect(DraftBox(file: file).drafts("me").isEmpty && b.drafts.isEmpty)
        try? await Task.sleep(for: .milliseconds(600)); #expect(DraftBox(file: file).drafts("me").isEmpty, "清手里的那一下不会又写回去")
    }
    @MainActor @Test func 草稿_手里已经写了的不被旧的盖掉_坏文件当没有() async {
        let file = temp(); defer { try? FileManager.default.removeItem(at: file) }
        try? Data("不是 JSON".utf8).write(to: file); #expect(DraftBox(file: file).drafts("me").isEmpty)
        let a = await enter(DraftBox(file: file)); a.drafts["g1"] = "旧"; a.drafts["g2"] = "旧二"; a.draftBox?.flush()
        a.drafts["g1"] = "新"; await a.retryEnter(); defer { a.stop() }
        #expect(a.drafts["g1"] == "新" && a.drafts["g2"] == "旧二")
    }
}
