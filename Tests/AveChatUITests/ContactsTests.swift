import Foundation
import Testing
@testable import ChatCore
@testable import AveChatUI

/// 通讯录、资料页、群资料背后的纯逻辑。名字、账号全是编的
@Suite struct 通讯录 {
    private func person(_ id: String, _ name: String, _ roles: [String: String] = ["g1": "Member"], seen: Int = 0) -> Person { Person(id: id, name: name, avatarURL: "", roles: roles, lastSeenAt: seen) }
    private func people(_ list: [Person]) -> [String: Person] { Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) }) }
    private func group(_ id: String, role: String = "Member", direct: String? = nil, at: Int = 0) -> ChatGroup {
        var o: [String: Any] = ["group_id": id, "name": "示例群 \(id)", "member_count": 10, "role": role, "last_message_at": at]
        if let direct { o["type"] = "direct"; o["peer_id"] = direct }
        return ChatGroup(try! JSONValue(data: JSONSerialization.data(withJSONObject: o)), me: "me")
    }
    private func message(_ seq: Int, _ body: [[String: Any]]?, from: String = "u1", recalled: Bool = false) -> ChatMessage {
        let o: [String: Any] = ["msg_seq": seq, "sender_user_id": from, "sender_nickname": "示例 \(from)", "sent_at": 1000 + seq, "recalled": recalled, "body": body as Any? ?? NSNull()]
        return ChatMessage(try! JSONValue(data: JSONSerialization.data(withJSONObject: o)))
    }
    private func text(_ s: String) -> [String: Any] { ["MsgType": "TIMTextElem", "MsgContent": ["Text": s]] }
    private func image(_ name: String) -> [String: Any] { ["MsgType": "TIMImageElem", "MsgContent": ["ImageInfoArray": [["URL": "https://media.example/\(name)_big.png", "Type": 1, "Width": 800, "Height": 600], ["URL": "https://media.example/\(name)_mid.png", "Type": 2, "Width": 400, "Height": 300]]]] }
    private let video: [String: Any] = ["MsgType": "TIMVideoFileElem", "MsgContent": ["ThumbUrl": "https://media.example/cover.png", "VideoUrl": "https://media.example/clip.mp4", "ThumbWidth": 360, "ThumbHeight": 640, "VideoSecond": 16]]
    private let file: [String: Any] = ["MsgType": "TIMFileElem", "MsgContent": ["Url": "https://media.example/a.pdf", "FileSize": 2048, "FileName": "示例说明.pdf"]]

    // ---- 拼音 ----
    @Test func 汉字转成不带声调的拼音() {
        #expect(Contacts.pinyin("示例群主") == "shi li qun zhu")
        #expect(Contacts.pinyin("Sample Leo") == "sample leo")
        #expect(Contacts.initials("shi li qun zhu") == "slqz")
    }
    @Test func 首字母分到哪一组() {
        #expect(Contacts.initial("阿凯 Kai") == "A")
        #expect(Contacts.initial("交易员小周") == "J")
        #expect(Contacts.initial("zed") == "Z")
        #expect(Contacts.initial("Éclair") == "E")
        // 前面的表情、符号、空格跳过，按后面第一个字算
        #expect(Contacts.initial("🔥 老王说链") == "L")
        #expect(Contacts.initial("_nova_") == "N")
        // 数字开头、全是符号、空名字都归「#」
        for s in ["2049 号", "😀😀", "***", "", "   "] { #expect(Contacts.initial(s) == "#", "\(s)") }
        #expect(Contacts.letters.count == 27 && Contacts.letters.first == "A" && Contacts.letters.last == "#")
    }

    @Test func 通讯录只有好友群里见过的人不算() {
        let seen = people([person("u1", "周一"), person("u2", "Bob")])
        #expect(Contacts.friends(seen, [group("g1"), group("g2")]).isEmpty, "没有私聊就没有好友，哪怕在群里见过")
        let f = Contacts.friends(seen, [group("g1"), group("d1", direct: "u2"), group("d2", direct: "u9")])
        #expect(Set(f.keys) == ["u2", "u9"] && f["u2"]?.name == "Bob")
        #expect(f["u9"]?.name == "示例群 d2", "还没见过 TA 的消息：先用会话的名字")
    }

    // ---- 列表 ----
    @Test func 列表不含自己按拼音排备注优先() {
        let all = people([person("me", "我自己"), person("u1", "周一"), person("u2", "Bob"), person("u3", "阿甲"), person("u4", "9527"), person("u5", "")])
        let l = Contacts.entries(people: all, remarks: ["u2": "张三", "u1": "  "], me: "me", groups: ["g1"])
        // 阿甲(A) 张三(Z, zhang) 周一(Z, zhou) 然后「#」：9527、u5（没昵称用账号，u 开头 → U，排在 Z 前）
        #expect(l.map(\.id) == ["u3", "u5", "u2", "u1", "u4"])
        #expect(l.map(\.initial) == ["A", "U", "Z", "Z", "#"])
        let bob = l.first { $0.id == "u2" }!
        #expect(bob.name == "张三" && bob.nick == "Bob" && bob.remark == "张三")
        // 备注全是空格等于没备注
        #expect(l.first { $0.id == "u1" }!.name == "周一")
        #expect(l.first { $0.id == "u5" }!.name == "u5")
    }
    @Test func 名字里的数字按大小排() {
        let l = Contacts.entries(people: people([person("a", "示例成员 10"), person("b", "示例成员 2"), person("c", "示例成员 1"), person("d", "示例成员")]), remarks: [:], me: "", groups: [])
        #expect(l.map(\.name) == ["示例成员", "示例成员 1", "示例成员 2", "示例成员 10"])
    }
    @Test func 共同的群只算我现在在的群角色取最高的() {
        let p = person("u1", "示例", ["g1": "Member", "g2": "Admin", "gone": "Owner"])
        let e = Contacts.entries(people: people([p]), remarks: [:], me: "me", groups: ["g1", "g2"])[0]
        #expect(e.shared == 2 && e.role == "Admin")
        let none = Contacts.entries(people: people([person("u9", "路人", ["gone": "Owner"])]), remarks: [:], me: "me", groups: ["g1"])[0]
        #expect(none.shared == 0 && none.role == "Member")
        #expect(Contacts.topRole(["Member", "Owner", "Admin"]) == "Owner")
        #expect(Contacts.roleName("Owner") == "群主" && Contacts.roleName("Admin") == "管理员" && Contacts.roleName("") == "成员")
    }
    @Test func 分组按字母井号在最后() {
        let l = Contacts.entries(people: people([person("a", "007"), person("b", "李四"), person("c", "Leo"), person("d", "安安"), person("e", "老六")]), remarks: [:], me: "", groups: [])
        let s = Contacts.sections(l)
        #expect(s.map(\.letter) == ["A", "L", "#"])
        #expect(s[1].items.map(\.name) == ["老六", "Leo", "李四"])
        #expect(Contacts.sections([]).isEmpty)
    }
    @Test func 符号表情开头的名字落在读音那一组每个字母只有一段() {
        let l = Contacts.entries(people: people([person("a", "· 七七 ·"), person("b", "🌙Dora"), person("c", "秋秋"), person("d", "追风"), person("e", "Dan"), person("f", "邓一"), person("g", "*** "), person("h", "_钱多多"), person("i", "强哥")]), remarks: [:], me: "", groups: [])
        let s = Contacts.sections(l)
        // 以前「· 七七 ·」按「·」排到 Z 后面，又冒出一个 Q 组
        #expect(s.map(\.letter) == ["D", "Q", "Z", "#"])
        #expect(Set(s.map(\.id)).count == s.count)
        // 组里也按读音排，不垫底：dan < deng < dora；qi qi < qian < qiang < qiu
        #expect(s[0].items.map(\.name) == ["Dan", "邓一", "🌙Dora"])
        #expect(s[1].items.map(\.name) == ["· 七七 ·", "_钱多多", "强哥", "秋秋"])
        #expect(s[3].items.map(\.id) == ["g"])
        #expect(Contacts.sortKey("· 七七 ·") == "qi qi ·" && Contacts.sortKey("🌙Dora") == "dora" && Contacts.sortKey("***") == "")
        // 拼音那串和字母对不上的（这里硬造一个）也不会把分组拆开
        var odd = l[0]; odd.id = "z"; odd.initial = "D"; odd.key = "~~~"
        #expect(Contacts.sections((l + [odd]).sorted(by: Contacts.before)).map(\.letter) == ["D", "Q", "Z", "#"])
        // 搜拼音照样认
        #expect(Contacts.filter(l, "qiqi").map(\.id) == ["a"] && Contacts.filter(l, "dora").map(\.id) == ["b"])
    }
    @Test func 搜索认名字备注昵称账号和拼音() {
        let l = Contacts.entries(people: people([person("demo-2004", "示例群主"), person("demo-2005", "Sample Leo"), person("demo-2011", "老王说链")]), remarks: ["demo-2005": "小李"], me: "", groups: [])
        func ids(_ q: String) -> [String] { Contacts.filter(l, q).map(\.id).sorted() }
        #expect(ids("") == ["demo-2004", "demo-2005", "demo-2011"])
        #expect(ids("  群主 ") == ["demo-2004"])
        #expect(ids("小李") == ["demo-2005"])        // 备注
        #expect(ids("sample") == ["demo-2005"])      // 有备注时昵称照样能搜
        #expect(ids("2011") == ["demo-2011"])        // 账号
        #expect(ids("laowang") == ["demo-2011"])     // 全拼
        #expect(ids("LWSL") == ["demo-2011"])        // 首字母，不分大小写
        #expect(ids("slqz") == ["demo-2004"])
        #expect(ids("不存在") == [])
        // 数字、符号不去比拼音：不会因为拼音里有空格之类把所有人都搜出来
        #expect(ids("7") == [])
        #expect(ids("-") == ["demo-2004", "demo-2005", "demo-2011"])   // 账号里本来就有「-」
    }

    // ---- 一个人和群 ----
    @Test func 共同的群和艾特去哪个群() {
        let gs = [group("g3", at: 30), group("d1", direct: "u1", at: 25), group("g1", at: 20), group("g2", role: "Owner", at: 10)]
        let p = person("u1", "示例", ["g1": "Admin", "g2": "Member", "d1": "Member"])
        #expect(Contacts.shared(p, gs).map(\.group.id) == ["g1", "g2"])
        #expect(Contacts.shared(p, gs).map(\.role) == ["Admin", "Member"])
        #expect(Contacts.shared(nil, gs).isEmpty)
        #expect(Contacts.mentionChat(p, gs, current: "g2") == "g2")     // 正看着的群里有 TA
        #expect(Contacts.mentionChat(p, gs, current: "g3") == "g1")     // 没有就用最近的共同的群
        #expect(Contacts.mentionChat(p, gs, current: "d1") == "g1")     // 私聊里不 @
        #expect(Contacts.mentionChat(person("u9", "路人", [:]), gs, current: nil) == nil)
        // 私聊不算共同的群
        #expect(Contacts.groupIDs(gs) == ["g1", "g2", "g3"])
        #expect(Contacts.entries(people: people([p]), remarks: [:], me: "me", groups: Contacts.groupIDs(gs))[0].shared == 2)
        #expect(Contacts.direct(with: "u1", gs)?.id == "d1")
        #expect(Contacts.direct(with: "u2", gs) == nil)
    }
    @Test func 艾特接在草稿后面不重复() {
        #expect(Contacts.mentionDraft("", nick: "小周") == "@小周 ")
        #expect(Contacts.mentionDraft("等一下", nick: "小周") == "等一下 @小周 ")
        #expect(Contacts.mentionDraft("等一下 ", nick: "小周") == "等一下 @小周 ")
        #expect(Contacts.mentionDraft("@小周 ", nick: "小周") == "@小周 ")
        #expect(Contacts.mentionDraft("@小周 ", nick: "Leo") == "@小周 @Leo ")
    }
    @MainActor @Test func 艾特TA发出去真的带上账号() {
        // 自己的一份演示数据，不发任何请求：只看草稿和输入区的 @ 名单
        let box = DemoBackend.sandbox(), store = ChatStore(api: ChatAPI(base: box.base, protocols: [DemoBackend.self]), vault: MemoryVault("demo"))
        func at(_ gid: String) -> [String] { ComposerMemory.draft(gid, store: store).mentions.resolve(store.drafts[gid] ?? "").ids }
        PersonActions.fillMention("u1", nick: "小周 Zhou", in: "g1", store: store)
        #expect(store.drafts["g1"] == "@小周 Zhou " && at("g1") == ["u1"])
        // 已经写了的字留着；再点一次不重复；再 @ 一个人两个都带上，按正文里的先后
        store.drafts["g1"] = "等一下"
        PersonActions.fillMention("u1", nick: "小周 Zhou", in: "g1", store: store)
        PersonActions.fillMention("u1", nick: "小周 Zhou", in: "g1", store: store)
        PersonActions.fillMention("u2", nick: "🌙Dora", in: "g1", store: store)
        #expect(store.drafts["g1"] == "等一下 @小周 Zhou @🌙Dora " && at("g1") == ["u1", "u2"])
        // 没有昵称的人填的是账号，也对得上
        PersonActions.fillMention("demo-9", nick: "demo-9", in: "g2", store: store)
        #expect(at("g2") == ["demo-9"] && at("g1") == ["u1", "u2"])
        // 用户把那段字删了，就不算 @
        store.drafts["g1"] = "等一下 @🌙Dora "
        #expect(at("g1") == ["u2"])
        store.drafts["g1"] = "等一下"
        #expect(at("g1").isEmpty)
    }
    @Test func 收藏的消息在本机删除或撤回后回不去() {
        let ms = [message(1, [text("还在")]), message(2, [text("撤回了")], recalled: true), message(3, [text("本机删了")])]
        #expect(Contacts.gone(1, in: ms, hidden: [3]) == nil)
        #expect(Contacts.gone(2, in: ms, hidden: [3])?.contains("撤回") == true)
        #expect(Contacts.gone(3, in: ms, hidden: [3])?.contains("本机删除") == true)
        // 又撤回又在本机删了：先说本机删除（那是用户自己做的）
        #expect(Contacts.gone(2, in: ms, hidden: [2])?.contains("本机删除") == true)
        // 手里没有这条：不知道，照常去取
        #expect(Contacts.gone(99, in: ms, hidden: []) == nil && Contacts.gone(1, in: [], hidden: []) == nil)
    }
    @Test func 我的群分成管理的和加入的() {
        let gs = [group("g1", role: "Owner"), group("g2", role: "Admin"), group("g3"), group("d1", direct: "u1"), group("g4", role: "")]
        #expect(Contacts.groups(gs, .all).map(\.id) == ["g1", "g2", "g3", "g4"])
        #expect(Contacts.groups(gs, .managed).map(\.id) == ["g1", "g2"])
        #expect(Contacts.groups(gs, .joined).map(\.id) == ["g3", "g4"])
    }
    @Test func 成员里群主管理员排前面其余顺序不变() {
        let ms = [Member(id: "a", nickname: "甲"), Member(id: "b", nickname: "乙", role: "Admin"), Member(id: "c", nickname: "丙"), Member(id: "d", nickname: "丁", role: "Owner"), Member(id: "e", nickname: "戊", role: "Admin")]
        #expect(Contacts.ordered(ms).map(\.id) == ["d", "b", "e", "a", "c"])
    }

    // ---- 从消息里找东西 ----
    @Test func 图片视频文件从手里的消息里找新的在前() {
        let ms = [message(1, [image("a")]), message(2, [text("只有字")]), message(3, [video]), message(4, [file], from: "u2"), message(5, nil, recalled: true), message(6, [image("b"), image("c")]), message(7, [image("d")])]
        let media = Contacts.media(ms, hidden: [7])
        #expect(media.map(\.seq) == [6, 6, 3, 1])                    // 撤回的、本机删掉的不算
        #expect(Set(media.map(\.id)).count == 4)                     // 一条消息里两张图，id 不能重
        #expect(media[2].video && media[2].seconds == 16 && media[2].thumb.hasSuffix("cover.png"))
        #expect(!media[3].video && media[3].thumb.hasSuffix("a_mid.png") && media[3].full.hasSuffix("a_big.png"))
        let files = Contacts.files(ms)
        #expect(files.count == 1 && files[0].name == "示例说明.pdf" && files[0].size == 2048 && files[0].sender == "u2" && files[0].seq == 4)
        #expect(Contacts.files(ms, hidden: [4]).isEmpty)
        #expect(Contacts.media([]).isEmpty)
    }
    @Test func 链接只认网址去掉句尾标点同一个只留最新() {
        #expect(Contacts.urls(in: "看这里 https://example.com/demo/rules。还有 http://example.org/a?b=1&c=2, 以及 https://example.com/x).").map(\.absoluteString) == ["https://example.com/demo/rules", "http://example.org/a?b=1&c=2", "https://example.com/x"])
        // 主机带 @ 的（看着像 A 站其实去 B 站）、别的协议、没有主机的都不要
        #expect(Contacts.urls(in: "https://a.example@evil.example/x ftp://example.com/f javascript:alert(1) https:// www.example.com").isEmpty)
        #expect(Contacts.urls(in: "中文紧跟着https://example.com/路径 后面").map(\.absoluteString) == ["https://example.com/"])
        let ms = [message(1, [text("https://example.com/a 和 https://example.com/b")]), message(2, [text("没有链接")]), message(3, [text("再发一次 https://example.com/a")], from: "u2"), message(4, [text("https://example.com/c")], recalled: true)]
        let links = Contacts.links(ms)
        #expect(links.map(\.url.absoluteString) == ["https://example.com/a", "https://example.com/b"])
        #expect(links.map(\.seq) == [3, 1] && links[0].sender == "u2")
    }

    // ---- 文字 ----
    @Test func 取不到的写横线() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 15))!, t = Timeline(calendar: cal, now: now)
        func at(_ d: Int, _ h: Int, _ m: Int) -> Int { Int(cal.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: m))!.timeIntervalSince1970) }
        #expect(Contacts.when(0, t) == "—")
        #expect(Contacts.when(at(25, 14, 2), t) == "今天 14:02")
        #expect(Contacts.when(at(24, 9, 30), t) == "昨天 09:30")
        #expect(Contacts.when(at(3, 10, 0), t) == "12/3 周四 10:00")
        #expect(Contacts.memberCount(0) == "— 位成员" && Contacts.memberCount(12) == "12 位成员")
        #expect(Contacts.size(0) == "—" && Contacts.size(2_000_000).contains("MB"))
    }
}
