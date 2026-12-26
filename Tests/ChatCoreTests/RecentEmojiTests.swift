import Testing
@testable import ChatCore

@MainActor @Suite struct 常用表情记多少 {
    @Test func 最多三十五个新用的在前() {
        let s = LocalState(file: nil), all = (0..<40).map { String(UnicodeScalar(0x1F600 + $0)!) }
        for (i, e) in all.enumerated() { s.toggleReaction("g1", i + 1, e) }
        #expect(LocalState.recentEmojiMax == 35)
        #expect(s.data.recentEmoji == Array(all.reversed().prefix(35)), "最早的几个挤掉")
        // 再用一次排到最前，不会多出一个
        s.toggleReaction("g1", 99, all[20])
        #expect(s.data.recentEmoji.first == all[20] && s.data.recentEmoji.count == 35 && Set(s.data.recentEmoji).count == 35)
    }
}
