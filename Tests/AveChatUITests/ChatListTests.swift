import AppKit
import SwiftUI
import Testing
@testable import ChatCore
@testable import AveChatUI

private func json(_ o: [String: Any]) -> JSONValue { try! JSONValue(data: JSONSerialization.data(withJSONObject: o)) }
/// 一个会话。last：(序号, 发的人账号, 昵称, 摘要)
private func chat(_ id: String, _ name: String? = nil, at: Int = 0, unread: Int = 0, direct: Bool = false, last: (Int, String, String, String)? = nil) -> ChatGroup {
    var o: [String: Any] = ["group_id": id, "name": name ?? id, "last_message_at": at, "unread_count": unread, "member_count": 10]
    if direct { o["type"] = "direct"; o["peer_id"] = "p-" + id }
    if let l = last { o["last_message"] = ["msg_seq": l.0, "sender_user_id": l.1, "sender_nickname": l.2, "summary": l.3, "recalled": false] }
    return ChatGroup(json(o), me: "me")
}
private func msg(_ seq: Int, _ from: String, _ text: String?, at: Int? = nil, ats: [String] = [], all: Bool = false) -> ChatMessage {
    ChatMessage(json(["msg_seq": seq, "sender_user_id": from, "sender_nickname": "昵称" + from, "sent_at": at ?? 1000 + seq, "recalled": text == nil,
                      "body": text.map { [["MsgType": "TIMTextElem", "MsgContent": ["Text": $0]]] as Any } ?? NSNull(), "at_user_ids": ats, "at_all": all]))
}
private func person(_ id: String, _ name: String, seen: Int = 0) -> Person { Person(id: id, name: name, avatarURL: "", roles: ["g1": "Member"], lastSeenAt: seen) }
private typealias L = ChatListLogic

@Suite struct 会话列表排序和分组 {
    private let groups = [chat("a", at: 50), chat("b", at: 90, unread: 3), chat("c", at: 70), chat("d", at: 70, direct: true), chat("e", at: 10, unread: 1)]

    @Test func 置顶在前其余按最新消息时间() {
        #expect(L.sort(groups, pinned: []).map(\.id) == ["b", "c", "d", "a", "e"])
        // 置顶的按置顶的先后，不按时间；时间一样的保持原来的先后
        #expect(L.sort(groups, pinned: ["e", "a"]).map(\.id) == ["e", "a", "b", "c", "d"])
        // 置顶名单里有已经退掉的群、重复的，不出错
        #expect(L.sort(groups, pinned: ["x", "c", "c"]).map(\.id) == ["c", "b", "d", "a", "e"])
        #expect(L.sort([], pinned: ["a"]).isEmpty)
    }

    @Test func 各个分组各看各的() {
        var x = L.Input(unread: ["b": 3, "e": 1], mentions: ["e"])
        x.data.unreadMarks = ["a"]
        x.data.folders = [.init(id: "f1", name: "重点", chats: ["c", "e", "不存在"])]
        func ids(_ f: String) -> [String] { L.arrange(groups, folder: f, x).map(\.id) }
        #expect(ids("all") == ["b", "c", "d", "a", "e"])
        #expect(ids("mentions") == ["e"])
        #expect(ids("groups") == ["b", "c", "a", "e"])
        #expect(ids("direct") == ["d"])
        #expect(ids("archived").isEmpty)
        #expect(ids("f1") == ["c", "e"])
        // 分组被删了、界面还停在它上面：当成「全部」
        #expect(ids("删掉的分组") == ids("all"))
        // 以前有过「未读」分组，现在没有了：同样当成「全部」
        #expect(ids("unread") == ids("all") && L.existing("unread", x.data) == "all" && L.existing("删掉的分组", x.data) == "all")
        for f in ["all", "mentions", "groups", "direct", "archived", "f1"] { #expect(L.existing(f, x.data) == f) }
    }

    @Test func 归档的只在归档里出现() {
        var x = L.Input(unread: ["b": 3, "e": 1], mentions: ["b"])
        x.data.archivedChats = ["b", "d"]; x.data.pinnedChats = ["d"]
        x.data.folders = [.init(id: "f1", name: "重点", chats: ["b", "c"])]
        func ids(_ f: String) -> [String] { L.arrange(groups, folder: f, x).map(\.id) }
        #expect(ids("archived") == ["d", "b"])
        for f in ["all", "mentions", "groups", "direct", "f1"] { #expect(!ids(f).contains("b") && !ids(f).contains("d"), "\(f)") }
        #expect(ids("f1") == ["c"])
    }

    @Test func 分组栏角标数的是有未读的会话() {
        var x = L.Input(unread: ["b": 3, "e": 1])
        x.data.mutedChats = ["e"]; x.data.folders = [.init(id: "f1", name: "x", chats: ["e"])]
        #expect(L.badge(groups, folder: "all", x).count == 2)
        #expect(L.badge(groups, folder: "all", x).muted == false)
        // 手动标的未读没有数字，也算进「全部」的角标
        x.data.unreadMarks = ["a"]; #expect(L.badge(groups, folder: "all", x).count == 3); x.data.unreadMarks = []
        #expect(L.badge(groups, folder: "direct", x).count == 0 && !L.badge(groups, folder: "direct", x).muted)
        // 全是免打扰的：灰色
        #expect(L.badge(groups, folder: "f1", x) == (1, true))
        x.data.archivedChats = ["b"]
        #expect(L.badge(groups, folder: "all", x).count == 1)
        #expect(L.badge(groups, folder: "archived", x).count == 1)
    }

    @Test func 标题跟着分组走() {
        var d = LocalData(); d.folders = [.init(id: "f1", name: "重点")]
        #expect(L.title("all", d) == "聊天" && L.title("unread", d) == "聊天" && L.title("mentions", d) == "@我" && L.title("f1", d) == "重点" && L.title("没有", d) == "聊天")
        #expect(L.builtins.map(\.id) == ["all", "mentions", "groups", "direct", "archived"])
    }

    @Test func 上下键换会话() {
        let l = ["a", "b", "c"]
        #expect(L.step(l, from: "a", by: 1) == "b" && L.step(l, from: "b", by: -1) == "a")
        // 到头停住
        #expect(L.step(l, from: "c", by: 1) == nil && L.step(l, from: "a", by: -1) == nil)
        // 没选中、或者选中的不在这个分组里
        #expect(L.step(l, from: nil, by: 1) == "a" && L.step(l, from: "x", by: -1) == "c")
        #expect(L.step([], from: nil, by: 1) == nil && L.step(l, from: "a", by: 0) == nil)
    }
}

@Suite struct 会话行上的标记 {
    @Test func 有人提到我且未读才算() {
        let g = chat("g", at: 9, unread: 2, last: (12, "u2", "小明", "好的"))
        let ms = [msg(10, "u2", "@我 看一下", ats: ["me"]), msg(11, "me", "收到"), msg(12, "u2", "好的")]
        func hit(_ m: [ChatMessage], read: Int, unread: Int = 2, group: ChatGroup? = nil) -> Bool { L.mentioned(group ?? g, messages: m, me: "me", myName: "阿新", readSeq: read, unread: unread) }
        #expect(hit(ms, read: 9))
        #expect(!hit(ms, read: 10))                       // 那一条已经读过了
        #expect(!hit(ms, read: 9, unread: 0))             // 正在看这个群、或者已经标了已读
        #expect(!hit([msg(10, "me", "@所有人", all: true)], read: 0))   // 自己发的不算
        #expect(hit([msg(10, "u3", "大家注意", all: true)], read: 0, group: chat("g", unread: 1, last: (10, "u3", "昵称", "大家注意"))))
        #expect(!hit([msg(10, "u3", nil, ats: ["me"])], read: 0))        // 撤回了的不算
        #expect(!L.mentioned(g, messages: ms, me: "", myName: "", readSeq: 0, unread: 2))
    }

    @Test func 后台先取好的群只看最新几条未读() {
        // 没打开过：readSeq 是 0，手里却有一整页，多半早就读过了
        let g = chat("g", unread: 2, last: (14, "u2", "小明", "@阿新 旧话"))
        let ms = [msg(10, "u2", "@我 很久以前", ats: ["me"]), msg(11, "u2", "a"), msg(12, "me", "b"), msg(13, "u2", "c"), msg(14, "u3", "d")]
        #expect(!L.mentioned(g, messages: ms, me: "me", myName: "阿新", readSeq: 0, unread: 2), "未读的只有 13、14")
        #expect(L.mentioned(g, messages: ms, me: "me", myName: "阿新", readSeq: 0, unread: 4), "未读多到包含那一条")
        // 群列表已经到 17、手里只到 14：没读的是还没取到的那三条，14 里的 @ 早读过了
        let ahead = chat("g", unread: 3, last: (17, "u2", "小明", "好的")), old = [msg(13, "u2", "c"), msg(14, "u3", "@我", ats: ["me"])]
        #expect(!L.mentioned(ahead, messages: old, me: "me", myName: "阿新", readSeq: 0, unread: 3))
        // 反过来手里比群列表新一条：列表里那条没读的 @ 不能漏
        let behind = chat("g", unread: 1, last: (14, "u3", "昵称", "@阿新"))
        #expect(L.mentioned(behind, messages: old + [msg(15, "u2", "后来的")], me: "me", myName: "阿新", readSeq: 0, unread: 1))
    }

    @Test func 没打开过的群看最新一条的摘要() {
        func g(_ who: String, _ text: String, seq: Int = 5) -> ChatGroup { chat("g", unread: 1, last: (seq, who == "我" ? "me" : "u2", who, text)) }
        func hit(_ x: ChatGroup, read: Int = 0) -> Bool { L.mentioned(x, messages: [], me: "me", myName: "阿新", readSeq: read, unread: 1) }
        #expect(hit(g("小明", "@阿新 明白了")))
        #expect(hit(g("小明", "大家看 @所有人")))
        #expect(!hit(g("小明", "@阿新2 你好")))            // 是在 @ 另一个人
        #expect(!hit(g("小明", "没有提到谁")))
        #expect(!hit(g("我", "@阿新 自己提自己")))
        #expect(!hit(g("小明", "@阿新 明白了"), read: 5))   // 最新一条已经读过
        #expect(L.mentions("你好 @阿新，在吗", name: "阿新") && L.mentions("@阿新", name: "阿新") && !L.mentions("@阿新", name: ""))
    }

    @Test func 预览拆成发的人和内容() {
        #expect(L.preview("小明：你好：在吗", direct: false) == ("小明", "你好：在吗"))
        #expect(L.preview("我：收到", direct: false) == ("我", "收到"))
        // 私聊不显示发的人
        #expect(L.preview("小明：你好", direct: true) == ("", "你好"))
        #expect(L.preview("（已撤回）", direct: false) == ("", "（已撤回）"))
        #expect(L.preview("：开头就是冒号", direct: false) == ("", "：开头就是冒号"))
        #expect(L.preview("", direct: false) == ("", ""))
        // 接口来的最新一条：自己发的写「我」
        #expect(chat("g", last: (3, "me", "阿新", "好")).lastText == "我：好")
    }

    @Test func 手动标的未读也算未读() {
        var x = L.Input(unread: ["a": 0, "b": 2]); x.data.unreadMarks = ["a"]
        #expect(x.isUnread("a") && x.isUnread("b") && !x.isUnread("c"))
    }
}

@Suite struct 会话列表搜索 {
    private let groups = [chat("g1", "示例群 · 活动"), chat("g2", "Sample Group"), chat("g3", "示例群 · 归档的")]
    private let people = [person("u1", "示例用户 甲", seen: 5), person("u2", "Demo Mia", seen: 9), person("me", "示例运营", seen: 99), person("u3", "示例用户 乙", seen: 7)]
    private var talks: [String: [ChatMessage]] {
        ["g1": [msg(1, "u1", "活动几点开始？", at: 100), msg(2, "me", "第一行\n北京时间 14:00 开始", at: 200), msg(3, "u2", nil, at: 300), msg(4, "u2", "开始了吗", at: 400)],
         "g2": [msg(7, "u3", "Start at 2pm", at: 350)],
         "不在列表里的群": [msg(1, "u1", "开始", at: 999)]]
    }
    private func run(_ q: String, hidden: [String: Set<Int>] = [:], name: @escaping (String, String) -> String = { _, n in n }) -> L.Results {
        L.search(q, groups: groups, people: people, conversations: talks, me: "me", name: name, hidden: hidden)
    }

    @Test func 分三段会话联系人消息() {
        let r = run("示例")
        #expect(r.chats.map(\.id) == ["g1", "g3"])
        // 不搜自己；最近见过的在前
        #expect(r.people.map(\.id) == ["u3", "u1"])
        #expect(r.messages.isEmpty)
        #expect(r.items == [.chat("g1"), .chat("g3"), .person("u3"), .person("u1")])
        #expect(run("  ").isEmpty && run("").items.isEmpty && run("找不到的词").isEmpty)
    }

    @Test func 消息只搜手里的并且新的在前() {
        let r = run("开始")
        #expect(r.messages.map(\.id) == ["g1#4", "g1#2", "g1#1"])
        // 命中的是第二行：只显示那一行；自己发的写「我」
        #expect(r.messages[1].line == "北京时间 14:00 开始" && r.messages[1].sender == "我" && r.messages[1].chatName == "示例群 · 活动")
        #expect(r.messages[0].sender == "昵称u2")
        // 不分大小写
        #expect(run("START").messages.map(\.id) == ["g2#7"] && run("sample").chats.map(\.id) == ["g2"])
        // 「仅本机删除」的不出现
        #expect(run("开始", hidden: ["g1": [4]]).messages.map(\.id) == ["g1#2", "g1#1"])
        #expect(L.search("开始", groups: groups, people: [], conversations: talks, me: "me", messageLimit: 1).messages.count == 1)
    }

    @Test func 按备注和账号也能找到人() {
        let remark: (String, String) -> String = { uid, n in uid == "u2" ? "米娅" : n }
        #expect(run("米娅", name: remark).people.map(\.id) == ["u2"])
        #expect(run("mia", name: remark).people.map(\.id) == ["u2"])
        #expect(run("u3").people.map(\.id) == ["u3"])
        // 消息里发的人也用备注
        #expect(run("开始了", name: remark).messages.first?.sender == "米娅")
    }

    @Test func 会话和联系人太多时先收起来() {
        var r = L.Results()
        r.chats = (1...9).map { chat("g\($0)") }; r.people = (1...4).map { person("u\($0)", "人\($0)") }
        let c = r.capped()
        #expect(c.chats.count == 5 && c.people.count == 4)      // 联系人只多出一个：不收
        #expect(r.capped(expanded: ["chats"]).chats.count == 9)
        r.people = (1...8).map { person("u\($0)", "人\($0)") }
        #expect(r.capped().people.count == 3 && r.capped(expanded: ["people"]).people.count == 8)
        #expect(r.capped().items.count == 8)
    }

    @Test func 关键词标出来太长的从关键词前面截() {
        #expect(L.highlight("Hello hello", "LL").map(\.text) == ["He", "ll", "o he", "ll", "o"])
        #expect(L.highlight("Hello hello", "LL").map(\.hit) == [false, true, false, true, false])
        #expect(L.highlight("没有", "x").map(\.hit) == [false] && L.highlight("整句", " ").map(\.text) == ["整句"])
        #expect(L.highlight("开始", "开始").map(\.hit) == [true])
        let long = String(repeating: "前", count: 40) + "关键词" + String(repeating: "后", count: 200)
        let s = L.snippet(long, "关键词")
        #expect(s.hasPrefix("…") && s.hasSuffix("…") && s.contains("关键词") && s.count <= 92)
        #expect((s.range(of: "关键词").map { s.distance(from: s.startIndex, to: $0.lowerBound) } ?? 99) <= 13)
        #expect(L.snippet("  短句里的关键词  ", "关键词") == "短句里的关键词")
    }
}

@Suite struct 自定义分组 {
    @Test func 新建改名增删会话调先后删除() {
        var f: [LocalData.Folder] = []
        #expect(L.newFolderName(f) == "新分组")
        f.append(.init(id: "1", name: "新分组")); #expect(L.newFolderName(f) == "新分组 2")
        f.append(.init(id: "2", name: "新分组 2")); #expect(L.newFolderName(f) == "新分组 3")
        L.toggle("a", in: "1", &f); L.toggle("b", in: "1", &f); L.toggle("a", in: "1", &f); L.toggle("a", in: "没有", &f)
        #expect(f[0].chats == ["b"] && f[1].chats.isEmpty)
        L.move("2", by: -1, &f); #expect(f.map(\.id) == ["2", "1"])
        L.move("2", by: -1, &f); L.move("1", by: 1, &f); #expect(f.map(\.id) == ["2", "1"])   // 到头不动
        f.append(.init(id: "3", name: "三"))
        #expect(L.remove("1", &f) == "3" && f.map(\.id) == ["2", "3"])
        #expect(L.remove("3", &f) == "2" && L.remove("2", &f) == nil && f.isEmpty)
        #expect(L.tidyName("  重点 ") == "重点" && L.tidyName("   ") == "未命名" && L.tidyName(String(repeating: "长", count: 30)).count == 12)
    }
}

@MainActor @Suite struct 会话列表键盘和搜索框 {
    final class Box { var text = ""; var moves: [Int] = []; var submits = 0; var escapes = 0 }
    private func make(_ b: Box) -> ChatListSearchField.Coordinator {
        ChatListSearchField.Coordinator(ChatListSearchField(text: Binding(get: { b.text }, set: { b.text = $0 }), onMove: { b.moves.append($0) }, onSubmit: { b.submits += 1 }, onEscape: { b.escapes += 1 }))
    }

    @Test func 拼到一半不算搜索词选好字才算() {
        let b = Box(), c = make(b)
        c.accept("ni", composing: true); c.accept("ni hao", composing: true)
        #expect(b.text == "")
        c.accept("你好", composing: false)
        #expect(b.text == "你好")
    }

    @Test func 真的输入框里拼字期间也不算() {
        let b = Box(), c = make(b)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 80), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        let f = ChatListSearchField.Field(frame: NSRect(x: 10, y: 10, width: 200, height: 22)); f.delegate = c
        w.contentView?.addSubview(f)
        #expect(w.makeFirstResponder(f))
        guard let editor = f.currentEditor() as? NSTextView else { Issue.record("没有拿到输入框的编辑器"); return }
        editor.setMarkedText("ni hao", selectedRange: NSRange(location: 6, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(c.composing(f) && b.text == "")
        // 拼字时上下键、回车是输入法在用
        #expect(!c.control(f, textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:))) && !c.control(f, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        #expect(b.moves.isEmpty && b.submits == 0)
        editor.insertText("你好", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(!c.composing(f) && b.text == "你好")
        #expect(c.control(f, textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:))) && c.control(f, textView: editor, doCommandBy: #selector(NSResponder.moveUp(_:))))
        #expect(c.control(f, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))) && c.control(f, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        #expect(!c.control(f, textView: editor, doCommandBy: #selector(NSResponder.moveLeft(_:))))
        #expect(b.moves == [1, -1] && b.submits == 1 && b.escapes == 1)
    }

    @Test func 上下键只在没在打字时接手() {
        #expect(ChatListKeys.free(nil) && ChatListKeys.free(NSView()))
        let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 30))
        #expect(ChatListKeys.free(tv))                      // 输入框是空的：上下键在里面没用，拿来换会话
        tv.string = "写了一半"; #expect(!ChatListKeys.free(tv))
        tv.string = ""; tv.setMarkedText("pin", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0)); #expect(!ChatListKeys.free(tv))
        let editor = NSTextView(frame: .zero); editor.isFieldEditor = true
        #expect(!ChatListKeys.free(editor))                 // 单行框（搜索框等）有自己的上下键
        #expect(!ChatListKeys.free(NSTableView()) && ChatListKeys.free(MessageTableView()) && !ChatListKeys.free(NSSlider()))
    }

    @Test func 搜索词变了光标回到第一个() {
        let s = ChatListState()
        s.query = "a"; s.move(1, count: 3); s.move(1, count: 3); s.move(1, count: 3); #expect(s.cursor == 2 && s.searching)
        s.move(-5, count: 3); #expect(s.cursor == 0)
        s.move(1, count: 0); #expect(s.cursor == 0)
        s.move(1, count: 3); s.expanded = ["chats"]; s.query = "ab"; #expect(s.cursor == 0 && s.expanded.isEmpty)
        s.query = "   "; #expect(!s.searching)
        s.query = "x"; s.clear(); #expect(s.query == "" && !s.searching)
    }

    /// 用「截图检查」那种模式建一套应用状态：演示数据，设置和本机状态只放内存。不启动，不碰进程里共用的演示服务器
    private func app() -> AppModel { setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1); return AppModel() }

    @Test func 上面盖着面板或正在多选时上下键不归列表() {
        let app = app(), panel = RowPanelState(), confirm = ConfirmCenter(), menu = MenuCenter()
        func quiet() -> Bool { ChatListKeys.quiet(app, panel: panel, confirm: confirm, menu: menu) }
        #expect(quiet())
        // 多选：切走会话，选中的消息就全丢了
        app.ui.toggle(110); #expect(!quiet()); app.ui.stopSelecting(); #expect(quiet())
        // 合并转发 / 刷屏折叠的面板
        panel.open(.repeats([], chat: "g")); #expect(!quiet()); panel.close(); #expect(quiet())
        // 确认框
        confirm.ask(ConfirmRequest(title: "t", detail: "d", ok: "好", danger: false, then: {})); #expect(!quiet()); confirm.cancel(); #expect(quiet())
        // 置顶消息的下拉列表
        menu.pinList = "g"; #expect(!quiet()); menu.pinList = nil; #expect(quiet())
        // 原来就有的：不在聊天页、开着面板 / 资料卡
        app.ui.tab = .contacts; #expect(!quiet()); app.ui.tab = .chats
        app.ui.sheet = .newChat; #expect(!quiet()); app.ui.sheet = nil
        app.ui.profile = "u1"; #expect(!quiet()); app.ui.profile = nil; #expect(quiet())
    }

    @Test func 换了数据源搜索词和滚动位置从头来() {
        let a = app(), b = app(), s = ChatListState()
        s.adopt(a.store)
        s.query = "空投"; s.move(1, count: 3); s.offset = 240
        // 还是这个数据源（换页回来）：都留着
        s.adopt(a.store); #expect(s.query == "空投" && s.cursor == 1 && s.offset == 240)
        // 换了一个（演示 ↔ 正式）：不把上一边的带过去。列表比 adopt 先建出来，那一下也不能用上一边滚到的位置
        #expect(s.start("all", a.store) == 240 && s.start("groups", a.store) == 0 && s.start("all", b.store) == 0)
        s.adopt(b.store); #expect(s.query == "" && s.cursor == 0 && s.offset == 0 && !s.searching)
    }
}

@Suite struct 会话列表的未读口径和配色 {
    @Test func 手动标了未读的会话也数进去() {
        let groups = [chat("a"), chat("b", unread: 3), chat("c"), chat("d", unread: 1)]
        func n(_ marks: Set<String>) -> Int { L.unreadChats(groups, unread: { $0.unread }, marks: marks) }
        #expect(n([]) == 2)
        #expect(n(["a"]) == 3)                               // 没有未读数、只有手动标的圆点
        #expect(n(["b"]) == 2)                               // 本来就有未读数：不重复数
        #expect(n(["不在列表里"]) == 2)                       // 已经退掉的群留下的标记不算
        // 正在看的会话未读数按 0 算（store.unread 的口径），手动标的还在就还算
        #expect(L.unreadChats(groups, unread: { $0.id == "b" ? 0 : $0.unread }, marks: []) == 1)
    }

    @Test func 分组栏的未读图标不自带角标() {
        // 上面还要叠我们自己画的数字角标：图标自己再带一个缺口，看着像两个
        #expect(!L.builtins.contains { $0.icon.contains("badge") })
    }

    @Test func 白字底下的主色实底对比度够() {
        // 靛蓝本来就够，用主色自己；别的四种换成深一档的
        #expect(ChatListStyle.solidHex("indigo") == nil && ChatListStyle.solidHex("没有这个") == nil)
        for name in Theme.accentNames where name != "indigo" {
            let hex = ChatListStyle.solidHex(name)
            #expect(hex != nil, "主色 \(name) 没有配实底色")
            if let hex { #expect(ChatListStyle.whiteContrast(hex) >= 4.45, "主色 \(name) 的实底上白字对比度不够") }
        }
        // 算法本身：白底上白字是 1，黑底上白字是 21
        #expect(abs(ChatListStyle.whiteContrast(0xffffff) - 1) < 0.01 && abs(ChatListStyle.whiteContrast(0x000000) - 21) < 0.01)
    }
}

@Suite struct 会话列表标题栏 {
    typealias H = ChatListHeaderLayout
    @Test func 标题居中_放不下才让开按钮() {
        // 短的：正中间
        #expect(H.titleX(total: 316, lead: 32, trail: 90, title: 30) == 143)
        // 长的：居中会压到右边的按钮，往左挪到刚好不压；再长也不压左边的按钮
        for w in stride(from: CGFloat(30), through: H.room(total: 316, lead: 32, trail: 90), by: 5) {
            let x = H.titleX(total: 316, lead: 32, trail: 90, title: w)
            #expect(x >= H.side + 32 + H.gap && x + w <= 316 - H.side - 90 - H.gap, "\(w)")
        }
        #expect(H.room(total: 316, lead: 32, trail: 90) == 166 && H.room(total: 60, lead: 32, trail: 90) == 0)
        // 分组放在上面时顶到窗口左上角：按钮和标题都让开红黄绿（占到 69）
        #expect(H.clear > 72)
        for w in stride(from: CGFloat(30), through: H.room(total: 316, lead: 32, trail: 90, start: H.clear), by: 5) {
            let x = H.titleX(total: 316, lead: 32, trail: 90, title: w, start: H.clear)
            #expect(x >= H.clear + 32 + H.gap && x + w <= 316 - H.side - 90 - H.gap + 0.01)
        }
    }
}

/// 会话列表滚到一半，整页重建（换页回来、换主色）以后还在原处。玻璃、毛玻璃各走一遍（毛玻璃那遍由 scripts/test.sh 另起一个进程跑）：头是浮在列表上还是排在上面，要让开的高度不一样
@MainActor @Suite(.serialized) struct 会话列表回到原处 {
    private struct Shell: View { let app: AppModel, turn: Int; var body: some View { AppShell().id(turn).environment(app).environment(\.imageLoader, app.loader).frame(width: 920, height: 560).ignoresSafeArea() } }
    private func scroll(_ v: NSView) -> NSScrollView? {
        if let s = v as? NSScrollView, let d = s.documentView, abs(s.frame.width - AppShell.listWidth) < 1, d.frame.height > 300 { return s }
        return v.subviews.lazy.compactMap { scroll($0) }.first
    }
    private func settle() async { for _ in 0..<16 { try? await Task.sleep(for: .milliseconds(25)) } }

    @Test func 重建以后还在原处() async throws {
        let old = !GlassLook.native
        setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1)
        let app = AppModel(), state = ChatListState.shared; await app.store.start(); defer { app.store.stop() }
        state.offset = 0; state.offsetFolder = "all"; defer { state.offset = 0 }
        let host = NSHostingView(rootView: Shell(app: app, turn: 0)), w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 920, height: 560), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = host; host.layoutSubtreeIfNeeded(); await settle()
        // 头浮在列表上面时，停在最上面是负数：让开头的那一截
        let top = try #require(scroll(host)).contentView.bounds.minY
        #expect(old ? top == 0 : top < -80)
        func at() -> CGFloat { (scroll(host)?.contentView.bounds.minY ?? -999) - top }
        // 打开底下的一个会话：列表自己滚过去，那一行要停在头和标签栏中间
        await app.store.open(try #require(app.store.groups.first { $0.name.contains("摸鱼") }).id); await settle()
        let here = at(); #expect(here > 100 && abs(state.offset - here) < 1, "记下滚过去多少：\(here)、\(state.offset)")
        for turn in 1...2 {
            host.rootView = Shell(app: app, turn: turn); host.layoutSubtreeIfNeeded(); await settle()
            #expect(abs(at() - here) < 1 && abs(state.offset - here) < 1, "第 \(turn) 次重建：\(at())、\(state.offset)")
        }
        app.ui.tab = .contacts; await settle(); app.ui.tab = .chats; await settle()
        #expect(abs(at() - here) < 1, "换页回来：\(at())")
        // 换了分组：从头看起
        app.ui.folder = "groups"; await settle(); #expect(abs(at()) < 1 && state.offset < 1)
    }

    /// 分组栏换到上面（见 RailSlide）：标签排淡入，列表（头浮着时是滚动区里的内容）从原来的位置往下让
    @Test func 分组换到上面时列表跟着让开_标签排淡入() async throws {
        setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1)
        let app = AppModel(), state = ChatListState.shared; await app.store.start(); defer { app.store.stop() }
        state.offset = 0; state.offsetFolder = "all"; defer { state.offset = 0 }
        let host = NSHostingView(rootView: Shell(app: app, turn: 0)), w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 920, height: 560), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.contentView = host; host.layoutSubtreeIfNeeded(); await settle()
        func layers(_ l: CALayer) -> [CALayer] { [l] + (l.sublayers ?? []).flatMap(layers) }
        func from(_ key: String) -> [(CGFloat, CGSize)] { host.layer.map(layers)?.compactMap { l in (l.animation(forKey: RailSlide.key + key) as? CABasicAnimation).map { ($0.fromValue as? CGFloat ?? -1, l.frame.size) } } ?? [] }
        RailSlide.run(in: w) { app.settings.foldersOnTop = true }
        let down = from(".y"); #expect(down.count == 1 && abs((down.first?.0 ?? 0) + 44) < 6, "\(down)")
        #expect(from(".fade").contains { abs($0.1.height - 36) < 12 && $0.1.width > 250 }, "\(from(".fade"))")
        #expect(from(".x").count > 3)
    }
}
