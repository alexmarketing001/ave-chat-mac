import AppKit
import SwiftUI
import Testing
import WebKit
@testable import ChatCore
@testable import AveChatUI

@MainActor @Suite(.serialized) struct 烟花和红包雨 {
    private func party(_ t: @escaping () -> TimeInterval) -> Party { let p = Party(); p.clock = t; return p }
    @Test func 连着点八下下红包雨_隔久了重新数() {
        Motion.forced = false; defer { Motion.forced = nil }
        var t = 0.0; let p = party { t }
        for i in 1..<Party.lucky { #expect(!p.tap(at: .zero)); #expect(p.shows.count == i); t += 0.2 }
        #expect(p.tap(at: .zero) && p.cheer == "恭喜发财" && p.shows.last?.kind == .rain)
        p.clear(); #expect(p.shows.isEmpty && p.cheer == nil)
        for _ in 0..<20 { #expect(!p.tap(at: .zero)); t += Party.gap + 0.1 }
        #expect(p.shows.count == Party.most, "一直点也不会越堆越多")
    }
    @Test func 放完自己收走() async {
        Motion.forced = false; defer { Motion.forced = nil }
        let p = Party(); p.fire(at: .zero); #expect(p.shows.count == 1)
        #expect(await ComposerStand.until { p.shows.isEmpty })
    }
    @Test func 减弱动态效果时一粒不放_话照样说() async {
        Motion.forced = true; defer { Motion.forced = nil }
        let p = Party(); p.fire(at: .zero); #expect(p.shows.isEmpty); p.rain("恭喜发财"); #expect(p.shows.isEmpty && p.cheer == "恭喜发财")
        p.tap(at: .zero); p.fire(at: .zero) // 牌子出来以后手没停：照样要收
        #expect(await ComposerStand.until { p.cheer == nil })
    }
    @Test func 每一粒都按时散完() {
        for i in 0..<Festive.sparks {
            #expect(Festive.spark(3, i, -0.1) == nil && Festive.spark(3, i, Festive.life) == nil); let a = Festive.spark(3, i, 0.01), b = Festive.spark(3, i, 0.4)
            #expect(a != nil && b != nil && hypot(b!.at.x, b!.at.y) > hypot(a!.at.x, a!.at.y), "往外飞")
        }
        let s = CGSize(width: 600, height: 700); var seen = 0
        for i in 0..<Festive.drops { #expect(Festive.drop(1, i, 0, in: s) == nil && Festive.drop(1, i, Festive.pour, in: s) == nil, "收走之前都落完了"); seen += Festive.drop(1, i, 2, in: s) == nil ? 0 : 1 }
        #expect(seen > Festive.drops / 2)
    }
    @Test func 哪几天算过节() throws {
        let z = try #require(TimeZone(identifier: "Asia/Shanghai")), f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = z; f.dateFormat = "yyyy-MM-dd HH:mm"
        func on(_ d: String) -> String? { f.date(from: d + " 12:00").flatMap { Festive.holiday($0, zone: z) } }
        #expect(on("2026-12-24") == nil && on("2026-12-27") == "2027 新年快乐" && on("2027-01-01") == "2027 新年快乐" && on("2027-01-04") == nil)
        // 2027 年春节是 2 月 6 日
        #expect(on("2027-01-29") == nil && on("2027-02-05") == "恭贺新春" && on("2027-02-06") == "恭贺新春" && on("2027-02-20") == "恭贺新春" && on("2027-02-21") == nil)
        // 2027 年中秋是 9 月 15 日
        #expect(on("2027-09-15") == "中秋快乐" && on("2027-10-01") == "国庆快乐" && on("2027-10-08") == nil && on("2027-07-01") == nil)
    }
}

@MainActor @Suite(.serialized) struct 关于 {
    @Test func 谁做的_在哪_图标都在() {
        #expect(AboutText.author == "@Alex" && AboutText.model == "Claude Fable 5.2" && AboutText.link.absoluteString == "https://github.com/alexmarketing001/ave-chat-mac")
        #expect(BrandMark.image(.github) != nil && BrandMark.image(.claude) != nil)
        let l = AboutText.features; #expect(Set(l.map(\.name)).count == l.count && Set(l.map(\.icon)).count == l.count)
        for f in l { #expect(NSImage(systemSymbolName: f.icon, accessibilityDescription: nil) != nil, "\(f.icon)") }
    }
}

@MainActor @Suite(.serialized) struct 默认就能发 {
    @Test func 旧设置里关着的不再管用_截图时仍锁死() {
        setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1); setenv("AVE_CHAT_BASE", "http://127.0.0.1:9", 1); defer { unsetenv("AVE_CHAT_BASE"); unsetenv("AVE_CHAT_REAL") }
        let app = AppModel(); app.switchMode(demo: false); #expect(app.store.allowSend && app.store.allowRead); app.store.stop()
        unsetenv("AVE_CHAT_BASE"); let slip = AppModel(); slip.switchMode(demo: false); #expect(!slip.store.api.base.isLocal && !slip.store.allowSend && !slip.store.allowRead, "检查时切到了正式站，也锁着"); slip.store.stop()
        setenv("AVE_CHAT_BASE", "http://127.0.0.1:9", 1); setenv("AVE_CHAT_REAL", "1", 1)
        let shot = AppModel(); shot.switchMode(demo: false); #expect(!shot.store.allowSend && !shot.store.allowRead, "用真实账号出截图时，发送、已读都锁着"); shot.store.stop()
    }
}

@MainActor @Suite(.serialized) struct 登录网页不碰钥匙串 {
    @Test func 主密钥自己给_同一次登录是同一把() throws {
        let c = LoginWeb.Coordinator(LoginWeb(base: .production, start: URL(string: "about:blank")!, host: .constant(""), done: { _ in })), w = WKWebView()
        for n in ["_webCryptoMasterKeyForWebView:", "_webCryptoMasterKeyForWebView:completionHandler:"] { #expect(c.responds(to: Selector((n))), "系统照着这个名字来要：\(n)") }
        let a = try #require(c.masterKey(w)); #expect(a.length == 16 && c.masterKey(w) == a)
        var b: NSData?; c.masterKey(w) { b = $0 }; #expect(b == a)
        #expect(LoginWeb.Coordinator(c.parent).masterKey(w) != a, "换一次登录换一把")
    }
}
