import AppKit
import SwiftUI
import ImageIO
import Testing
@testable import ChatCore
@testable import AveChatUI

private func message(_ seq: Int, _ text: String, recalled: Bool = false) -> ChatMessage {
    let body = recalled ? "null" : #"[{"MsgType":"TIMTextElem","MsgContent":{"Text":"\#(text)"}}]"#
    return ChatMessage(try! JSONValue(data: Data(#"{"msg_seq":\#(seq),"sender_user_id":"u\#(seq % 3)","sender_nickname":"示例用户","sent_at":\#(seq * 60),"recalled":\#(recalled),"body":\#(body)}"#.utf8)))
}

@Suite struct 选人记账 {
    @Test func 光标前正在打的那个艾特() {
        #expect(MentionQuery.find(in: "@", caret: 1) == MentionQuery(range: NSRange(location: 0, length: 1), keyword: ""))
        #expect(MentionQuery.find(in: "你好 @示例", caret: 6) == MentionQuery(range: NSRange(location: 3, length: 3), keyword: "示例"))
        // 光标在中间：只算到光标为止
        #expect(MentionQuery.find(in: "@示例用户 后面", caret: 3)?.keyword == "示例")
        // 全角的 ＠ 也认
        #expect(MentionQuery.find(in: "＠le", caret: 3)?.keyword == "le")
    }
    @Test func 不该弹出来的情况() {
        #expect(MentionQuery.find(in: "", caret: 0) == nil)
        #expect(MentionQuery.find(in: "没有艾特", caret: 4) == nil)
        // 邮箱
        #expect(MentionQuery.find(in: "mail a@b", caret: 8) == nil)
        // @ 后面已经有空格：这个人选完了
        #expect(MentionQuery.find(in: "@示例用户 甲", caret: 7) == nil)
        #expect(MentionQuery.find(in: "@a\nb", caret: 4) == nil)
        // 光标位置越界、关键词太长
        #expect(MentionQuery.find(in: "@a", caret: 9) == nil)
        #expect(MentionQuery.find(in: "@" + String(repeating: "长", count: 40), caret: 41) == nil)
    }
    @Test func 表情后面的艾特位置按系统的算法() {
        // 😀 在 NSString 里占两格：位置要跟 NSTextView 的光标对得上
        let q = MentionQuery.find(in: "😀@ab", caret: 5)
        #expect(q == MentionQuery(range: NSRange(location: 2, length: 3), keyword: "ab"))
        #expect(MentionQuery.insertion("阿凯 Kai") == "@阿凯 Kai ")
    }
    @Test func 只算还留在正文里的() {
        var b = MentionBook()
        b.add(name: "示例用户 甲", id: "u1"); b.add(name: "Demo Mia", id: "u2"); b.add(name: "Zed", id: "u3")
        // u3 那段被删掉了；顺序按正文里出现的先后
        let r = b.resolve("@Demo Mia 你看下，@示例用户 甲 也看下")
        #expect(r.ids == ["u2", "u1"]); #expect(!r.atAll)
        #expect(b.resolve("都删了").ids.isEmpty)
        // 同一个人 @ 了两次只算一个
        #expect(b.resolve("@Zed @Zed 在吗").ids == ["u3"])
    }
    @Test func 名字是另一个名字的开头时不重复算() {
        var b = MentionBook()
        b.add(name: "小周", id: "short"); b.add(name: "小周同学", id: "long")
        #expect(b.resolve("@小周同学 来一下").ids == ["long"])
        #expect(b.resolve("@小周 和 @小周同学 都来").ids == ["short", "long"])
    }
    @Test func 同一个人重选以新名字为准_所有人要选过才算() {
        var b = MentionBook()
        b.add(name: "旧名字", id: "u1"); b.add(name: "新名字", id: "u1")
        #expect(b.picks.count == 1)
        #expect(b.resolve("@旧名字 @新名字").ids == ["u1"])
        // 正文里手打的「@所有人」不算数，得从面板里选并确认过
        #expect(!b.resolve("@所有人 开会").atAll)
        b.addAll()
        #expect(b.resolve("@所有人 开会").atAll)
        #expect(!b.resolve("开会").atAll)
        #expect(!b.isEmpty); #expect(MentionBook().isEmpty)
    }
    @Test func 最多三十个() {
        var b = MentionBook()
        for i in 0..<40 { b.add(name: "成员\(String(format: "%02d", i))号", id: "id\(i)") }
        let text = (0..<40).map { "@成员\(String(format: "%02d", $0))号 " }.joined()
        let r = b.resolve(text)
        #expect(r.ids.count == MentionBook.limit); #expect(r.ids.first == "id0"); #expect(r.ids.last == "id29")
    }
    @Test func 面板里放谁() {
        let loaded = [Member(id: "me", nickname: "我自己"), Member(id: "a", nickname: "Demo Mia", role: "Admin"), Member(id: "b", nickname: "示例用户 甲")]
        let found = [Member(id: "b", nickname: "示例用户 甲"), Member(id: "c", nickname: "示例成员 9")]
        // 没打字：手里的都放（不放自己）；群主、管理员最前面多一行「所有人」
        #expect(MentionOption.list(loaded: loaded, found: [], keyword: "", me: "me", canAtAll: true).map(\.id) == ["@all", "a", "b"])
        #expect(MentionOption.list(loaded: loaded, found: [], keyword: "", me: "me", canAtAll: false).map(\.id) == ["a", "b"])
        // 打了字：手里的先筛，再接上搜到的，不重复
        #expect(MentionOption.list(loaded: loaded, found: found, keyword: "示例", me: "me", canAtAll: true).map(\.id) == ["b", "c"])
        #expect(MentionOption.list(loaded: loaded, found: [], keyword: "MIA", me: "me", canAtAll: false).map(\.id) == ["a"])
        #expect(MentionOption.list(loaded: loaded, found: [], keyword: "所有", me: "me", canAtAll: true).map(\.id) == ["@all"])
        #expect(MentionOption.list(loaded: (0..<80).map { Member(id: "m\($0)", nickname: "成员 \($0)") }, found: [], keyword: "", me: "me", canAtAll: false).count == 50)
    }
}

@Suite struct 发送键 {
    private let enter = #selector(NSResponder.insertNewline(_:))
    @Test func 回车发送的设置() {
        #expect(ComposerKeys.action(for: enter, sendWithEnter: true) == .send)
        #expect(ComposerKeys.action(for: enter, shift: true, sendWithEnter: true) == .newline)
        #expect(ComposerKeys.action(for: enter, option: true, sendWithEnter: true) == .newline)
        #expect(ComposerKeys.action(for: #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)), sendWithEnter: true) == .newline)
    }
    @Test func 命令加回车发送的设置() {
        #expect(ComposerKeys.action(for: enter, sendWithEnter: false) == .newline)
        #expect(ComposerKeys.action(for: enter, shift: true, sendWithEnter: false) == .newline)
        #expect(ComposerKeys.action(for: ComposerKeys.noop, commandReturn: true, sendWithEnter: false) == .send)
        #expect(ComposerKeys.action(for: enter, commandReturn: true, sendWithEnter: false) == .send)
        // 别的没有对应动作的键不管
        #expect(ComposerKeys.action(for: ComposerKeys.noop, sendWithEnter: false) == .pass)
    }
    @Test func 选人面板要用的键() {
        #expect(ComposerKeys.action(for: #selector(NSResponder.moveUp(_:))) == .key(.up))
        #expect(ComposerKeys.action(for: #selector(NSResponder.moveDown(_:))) == .key(.down))
        #expect(ComposerKeys.action(for: #selector(NSResponder.insertTab(_:))) == .key(.tab))
        #expect(ComposerKeys.action(for: #selector(NSResponder.cancelOperation(_:))) == .key(.escape))
        #expect(ComposerKeys.action(for: #selector(NSResponder.deleteBackward(_:))) == .pass)
    }
}

@MainActor @Suite struct 输入框接键 {
    final class Box { var text = ""; var sent = 0; var escaped = 0; var keys: [ComposerKey] = []; var take = false; var caret = -1 }
    private func make(_ b: Box, sendWithEnter: Bool = true) -> (ComposerTextView, ComposerField.Coordinator, ComposerProxy) {
        let proxy = ComposerProxy()
        let f = ComposerField(text: Binding(get: { b.text }, set: { b.text = $0 }), height: .constant(24), focusTick: 0, onSend: { b.sent += 1 }, onEscape: { b.escaped += 1 },
                              sendWithEnter: sendWithEnter, proxy: proxy, onCaret: { b.caret = $0 }, onKey: { b.keys.append($0); return b.take })
        let c = ComposerField.Coordinator(f); let tv = ComposerTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 40)); tv.delegate = c; proxy.view = tv
        return (tv, c, proxy)
    }
    @Test func 面板开着时回车归面板_关着才发送() {
        let b = Box(); let (tv, _, _) = make(b)
        tv.insertText("你好", replacementRange: NSRange(location: NSNotFound, length: 0))
        b.take = true
        tv.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(b.sent == 0); #expect(b.keys == [.confirm])
        b.take = false
        tv.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(b.sent == 1)
    }
    @Test func 回车换行的设置下回车不发送() {
        let b = Box(); let (tv, _, _) = make(b, sendWithEnter: false)
        tv.insertText("第一行", replacementRange: NSRange(location: NSNotFound, length: 0))
        tv.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(b.sent == 0); #expect(b.text == "第一行\n")
    }
    @Test func 退出键先给面板再取消引用() {
        let b = Box(); let (tv, _, _) = make(b)
        b.take = true; tv.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        #expect(b.escaped == 0)
        b.take = false; tv.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        #expect(b.escaped == 1)
    }
    @Test func 往光标处插字_把艾特那一段换成名字() {
        let b = Box(); let (tv, _, proxy) = make(b)
        tv.insertText("你好 @示 再见", replacementRange: NSRange(location: NSNotFound, length: 0))
        tv.setSelectedRange(NSRange(location: 5, length: 0))
        let q = MentionQuery.find(in: b.text, caret: 5)
        #expect(q?.keyword == "示")
        #expect(proxy.replace(q!.range, with: MentionQuery.insertion("示例用户 甲")))
        #expect(b.text == "你好 @示例用户 甲  再见")
        // 光标停在插进去的字后面，接着插表情
        #expect(b.caret == 11)
        #expect(proxy.insert("👍"))
        #expect(b.text == "你好 @示例用户 甲 👍 再见")
        // 范围不对的不动
        #expect(!proxy.replace(NSRange(location: 90, length: 2), with: "x"))
    }
    @Test func 拼字的时候不往里插() {
        let b = Box(); let (tv, _, proxy) = make(b)
        tv.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(!proxy.insert("👍")); #expect(tv.hasMarkedText())
    }
}

@Suite struct 发图前压缩 {
    /// 一张全是杂色的图：最难压的那种
    private func noise(_ w: Int, _ h: Int, alpha: Bool = false) -> CGImage {
        var g = SystemRandomNumberGenerator(); var bytes = [UInt8](repeating: 0, count: w * h * 4)
        for i in bytes.indices { bytes[i] = i % 4 == 3 ? (alpha ? 0 : 255) : UInt8.random(in: 0...255, using: &g) }
        let info = alpha ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue
        if alpha { for i in stride(from: 0, to: bytes.count, by: 4) { bytes[i] = 0; bytes[i + 1] = 0; bytes[i + 2] = 0 } }
        return bytes.withUnsafeMutableBytes { CGContext(data: $0.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info)!.makeImage()! }
    }
    private func encode(_ img: CGImage, _ type: String, frames: Int = 1) -> Data {
        let out = NSMutableData(); let d = CGImageDestinationCreateWithData(out, type as CFString, frames, nil)!
        for _ in 0..<frames { CGImageDestinationAddImage(d, img, nil) }
        CGImageDestinationFinalize(d); return out as Data
    }
    private func info(_ d: Data) -> (type: String, w: Int, h: Int, frames: Int) {
        let s = CGImageSourceCreateWithData(d as CFData, nil)!, p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as! [CFString: Any]
        return (CGImageSourceGetType(s)! as String, p[kCGImagePropertyPixelWidth] as! Int, p[kCGImagePropertyPixelHeight] as! Int, CGImageSourceGetCount(s))
    }

    @Test func 大图压到上限以内_比例不变() throws {
        let big = encode(noise(2000, 1200), "public.png")
        #expect(big.count > 368_640)
        let out = try #require(ImageSqueeze.fit(big, limit: 368_640))
        #expect(out.count <= 368_640)
        let i = info(out)
        #expect(i.type == "public.jpeg")
        #expect(abs(Double(i.w) / Double(i.h) - 2000.0 / 1200.0) < 0.02)
        // 上限更小就压得更狠
        let tiny = try #require(ImageSqueeze.fit(big, limit: 40_000))
        #expect(tiny.count <= 40_000); #expect(info(tiny).w < i.w)
    }
    @Test func 不超限的截图和动图原样发() {
        let png = encode(noise(60, 40), "public.png")
        #expect(ImageSqueeze.fit(png, limit: 368_640) == png)
        let gif = encode(noise(40, 40), "com.compuserve.gif", frames: 3)
        #expect(info(gif).frames == 3)
        #expect(ImageSqueeze.fit(gif, limit: 368_640) == gif)
    }
    @Test func 照片一律重新存一遍() throws {
        // 重存是为了不把照片里附带的信息（拍摄地点等）发出去
        let jpg = encode(noise(300, 200), "public.jpeg")
        let out = try #require(ImageSqueeze.fit(jpg, limit: 368_640))
        #expect(info(out).type == "public.jpeg"); #expect(info(out).w == 300); #expect(out.count <= 368_640)
    }
    @Test func 超限的动图取第一帧转成普通图() throws {
        let gif = encode(noise(400, 400), "com.compuserve.gif", frames: 2)
        let out = try #require(ImageSqueeze.fit(gif, limit: 30_000))
        #expect(out.count <= 30_000); #expect(info(out).type == "public.jpeg"); #expect(info(out).frames == 1)
    }
    @Test func 透明的地方垫成白色() throws {
        let flat = try #require(ImageSqueeze.opaque(noise(8, 8, alpha: true)))
        let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.draw(flat, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let p = ctx.data!.assumingMemoryBound(to: UInt8.self)
        #expect(p[0] > 250 && p[1] > 250 && p[2] > 250)
    }
    @Test func 不是图片或者压不下去回空() {
        #expect(ImageSqueeze.fit(Data("这不是图片".utf8), limit: 368_640) == nil)
        #expect(ImageSqueeze.fit(Data(), limit: 368_640) == nil)
        #expect(ImageSqueeze.fit(encode(noise(900, 900), "public.png"), limit: 200) == nil)
        #expect(ImageSqueeze.fit(encode(noise(20, 20), "public.png"), limit: 0) == nil)
    }
    @Test func 待发的图最多九张() throws {
        let one = try #require(PendingImage.make(encode(noise(30, 20), "public.png"), name: "a"))
        #expect(PendingImage.make(Data("x".utf8), name: "b") == nil)
        let many = (0..<7).map { _ in PendingImage.make(one.data, name: "c")! }
        let first = PendingImage.merge([], many)
        #expect(first.list.count == 7); #expect(first.dropped == 0)
        let second = PendingImage.merge(first.list, Array(many.prefix(5)))
        #expect(second.list.count == PendingImage.maxCount); #expect(second.dropped == 3)
        #expect(PendingImage.merge(second.list, [one]).dropped == 1)
    }
}

@Suite struct 群内搜索 {
    private let ms = [message(1, "大家好，这里是示例群"), message(2, "Hello World"), message(3, "这条撤回了", recalled: true), message(4, "示例规则在置顶里"), message(5, "ＡＢＣ全角"), message(6, "hello again")]
    @Test func 新的在前_不分大小写和全角半角() {
        #expect(ChatSearch.hits(ms, keyword: "示例") == [4, 1])
        #expect(ChatSearch.hits(ms, keyword: "HELLO") == [6, 2])
        #expect(ChatSearch.hits(ms, keyword: "abc") == [5])
        #expect(ChatSearch.hits(ms, keyword: "  示例  ") == [4, 1])
    }
    @Test func 空的关键词_撤回的_本机删掉的不算() {
        #expect(ChatSearch.hits(ms, keyword: "").isEmpty)
        #expect(ChatSearch.hits(ms, keyword: "   ").isEmpty)
        #expect(ChatSearch.hits(ms, keyword: "撤回").isEmpty)
        #expect(ChatSearch.hits(ms, keyword: "示例") { $0 == 4 } == [1])
        #expect(ChatSearch.hits(ms, keyword: "找不到的词").isEmpty)
    }
    @Test func 上一条下一条() {
        let hits = [9, 6, 2]
        #expect(ChatSearch.move(hits, current: nil, step: 1) == 9)
        #expect(ChatSearch.move(hits, current: 9, step: 1) == 6)
        #expect(ChatSearch.move(hits, current: 6, step: 1) == 2)
        // 到头了停住
        #expect(ChatSearch.move(hits, current: 2, step: 1) == 2)
        #expect(ChatSearch.move(hits, current: 9, step: -1) == 9)
        #expect(ChatSearch.move(hits, current: 2, step: -1) == 6)
        // 停着的那条不在结果里了（比如被撤回）：回到最新一条
        #expect(ChatSearch.move(hits, current: 7, step: 1) == 9)
        #expect(ChatSearch.move([], current: 3, step: 1) == nil)
    }
    @Test @MainActor func 条上一直写着只搜已加载的() {
        #expect(ConversationSearchBar.status(blank: true, at: nil, count: 0, compact: false) == "只搜已加载的消息")
        #expect(ConversationSearchBar.status(blank: false, at: nil, count: 0, compact: false) == "没有找到 · 只搜已加载的消息")
        #expect(ConversationSearchBar.status(blank: false, at: 1, count: 6, compact: false) == "第 2 / 共 6 条 · 只搜已加载的消息")
        // 窄的时候：没打字时这句话在输入框的占位字里，打了字以后跟在数字后面
        #expect(ConversationSearchBar.status(blank: true, at: nil, count: 0, compact: true) == "")
        #expect(ConversationSearchBar.status(blank: false, at: nil, count: 6, compact: true) == "1/6 · 仅已加载")
        #expect(ConversationSearchBar.status(blank: false, at: nil, count: 0, compact: true) == "没找到 · 仅已加载")
    }
}

@MainActor @Suite struct 聊天区零碎 {
    @Test func 垫的空白行认得出来_不和真的日期行混() {
        let top = ConversationLayout.gap(.top, 43.6), bottom = ConversationLayout.gap(.bottom, 58)
        #expect(ConversationLayout.gapHeight(top) == 44); #expect(ConversationLayout.gapHeight(bottom) == 58)
        #expect(top.id != bottom.id)
        #expect(ConversationLayout.gapHeight(.day(key: 20261225, label: "今天")) == nil)
        #expect(ConversationLayout.gapHeight(.unread) == nil)
        // 高度变了就是不一样的行：列表会重新量
        #expect(ConversationLayout.gap(.bottom, 58) != ConversationLayout.gap(.bottom, 90))
    }
    @Test func 常用话术增删() {
        var list = QuickReplies.add("  你好，欢迎进群  ", to: []).list ?? []
        #expect(list == ["你好，欢迎进群"])
        list = QuickReplies.add("规则在置顶里", to: list).list ?? []
        #expect(list == ["规则在置顶里", "你好，欢迎进群"])
        // 一样的不重复存，挪到最前
        list = QuickReplies.add("你好，欢迎进群", to: list).list ?? []
        #expect(list == ["你好，欢迎进群", "规则在置顶里"])
        #expect(QuickReplies.add("   ", to: list).list == nil)
        #expect(QuickReplies.add(String(repeating: "长", count: ChatStore.maxText + 1), to: list).list == nil)
        #expect(QuickReplies.add("第 51 条", to: (0..<QuickReplies.maxCount).map { "话术 \($0)" }).list == nil)
        #expect(QuickReplies.remove("规则在置顶里", from: list) == ["你好，欢迎进群"])
    }
    @Test func 常用表情() {
        #expect(EmojiCatalog.recent([]) == EmojiCatalog.starter)
        let r = EmojiCatalog.recent(["🚀", "👍"])
        #expect(r.prefix(2) == ["🚀", "👍"]); #expect(r.filter { $0 == "👍" }.count == 1)
        #expect(EmojiCatalog.remember("🔥", in: ["👍", "🔥", "🚀"]) == ["🔥", "👍", "🚀"])
        #expect(EmojiCatalog.remember("😀", in: (0..<16).map { "e\($0)" }).count == 16)
        // 每一类里不该有重复的（重复的会让格子的 id 撞车）
        for g in EmojiCatalog.groups { #expect(Set(g.items).count == g.items.count, "\(g.name)") }
    }
    @Test func 顶栏第二行怎么写() throws {
        // ChatGroup 只能从接口的数据建
        func group(_ json: String) throws -> ChatGroup { ChatGroup(try JSONValue(data: Data(json.utf8)), me: "me") }
        #expect(ConversationHeader.subtitle(try group(#"{"group_id":"g1","name":"示例群","member_count":860}"#)) == "860 位成员")
        #expect(ConversationHeader.subtitle(try group(#"{"group_id":"g2","name":"示例群","member_count":0}"#)) == "— 位成员")
        #expect(ConversationHeader.subtitle(try group(#"{"group_id":"g3","name":"示例用户","type":"direct","peer_id":"u1"}"#)) == "私聊 · 演示")
    }
}
