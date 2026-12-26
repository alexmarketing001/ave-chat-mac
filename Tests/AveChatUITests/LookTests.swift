import AppKit
import SwiftUI
import Testing
import ChatCore
@testable import AveChatUI

// 外观里能自己挑的几样：主色收到看得清、定时深色、消息字体、自选背景图

@MainActor private func plain() -> AppModel { _ = NSApplication.shared; setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1); return AppModel() }

@MainActor @Suite struct 自选主色 {
    /// 各种色相、深浅都过一遍，连纯黑、纯白、荧光黄也在里面
    private static let samples: [UInt32] = {
        var all: [UInt32] = [0x000000, 0xffffff, 0xffff00, 0x00ff00, 0x0000ff, 0xff0000, 0x00ffff, 0xff00ff, 0x808080, 0x010101, 0xfefefe, 0x0a0a2a]
        for x in 0..<12 { for y in 0...8 { all.append(AccentTone.pick(at: CGPoint(x: Double(x) / 12, y: Double(y) / 8))) } }
        return all
    }()
    @Test func 压白字和当字用都看得清() {
        for h in Self.samples {
            let t = AccentTone.tones(h), n = AccentTone.name(h)
            #expect(AccentTone.contrast(t.solid, 0xffffff) >= 4.5 && AccentTone.contrast(t.solidDark, 0xffffff) >= 4.5, "\(n) 压白字")
            #expect(AccentTone.contrast(t.ink, 0xffffff) >= 4.5 && AccentTone.contrast(t.inkDark, 0x1a1b20) >= 4.5, "\(n) 当字用")
            let k = (Double(RowStyle.mineMix(dark: false).k), Double(RowStyle.mineMix(dark: true).k))
            #expect(AccentTone.contrast(t.ink, AccentTone.mix(t.main, over: 0xffffff, k.0)) >= 4.5, "\(n) 自己的浅色气泡里")
            #expect(AccentTone.contrast(t.inkDark, AccentTone.mix(t.mainDark, over: 0x1a1b20, k.1)) >= 4.5, "\(n) 自己的深色气泡里")
        }
    }
    @Test func 收过以后还是那个颜色() {
        for h in Self.samples {
            let a = NSColor(AccentTone.color(h)), t = AccentTone.tones(h)
            guard a.saturationComponent > 0.35, a.brightnessComponent > 0.3 else { continue }
            for s in [t.main, t.solid, t.mainDark] {
                let b = NSColor(AccentTone.color(s)), d = abs(a.hueComponent - b.hueComponent)
                #expect(min(d, 1 - d) < 0.05, "\(AccentTone.name(h)) → \(AccentTone.name(s))")
            }
        }
        #expect(AccentTone.tones(0x5b5bd6).solid == 0x5b5bd6, "本来就合适的不动它")
    }
    @Test func 色号认得出来() {
        #expect(AccentTone.parse("#3A7bff") == 0x3a7bff && AccentTone.parse(" 3a7bff ") == 0x3a7bff && AccentTone.parse("#fff") == 0xffffff)
        for bad in ["", "#", "#12345", "zzzzzz", "#1234567", "red"] { #expect(AccentTone.parse(bad) == nil, "\(bad)") }
        #expect(AccentTone.name(0x00a0ff) == "#00a0ff" && AccentTone.isPicked("#00a0ff") && !AccentTone.isPicked("violet"))
        #expect(AccentTone.note(0xffee88) != nil && AccentTone.note(0x050510) != nil && AccentTone.note(0x5b5bd6) == nil)
    }
    @Test func 取色板上的点和颜色对得上() {
        for x in stride(from: 0.02, to: 1, by: 0.13) { for y in stride(from: 0.05, through: 1, by: 0.19) {
            let p = AccentTone.place(AccentTone.pick(at: CGPoint(x: x, y: y)))
            #expect(abs(p.x - x) < 0.02 && abs(p.y - y) < 0.02, "\(x), \(y) → \(p)")
        } }
    }
    @Test func 写进设置整个界面都认() {
        let app = plain(), was = Theme.accentName; defer { Theme.accentName = was }
        AccentSection.use(0xff8800, app.settings)
        #expect(app.settings.accent == "#ff8800" && app.settings.extra[AccentSection.lastKey] == "#ff8800")
        app.settings.accent = "teal"; #expect(app.settings.extra[AccentSection.lastKey] == "#ff8800", "换回现成的，自选的那个还记着")
        let t = AccentTone.tones(0xff8800)
        func hex(_ c: Color, _ n: NSAppearance.Name) -> UInt32 { var v: UInt32 = 0; NSAppearance(named: n)!.performAsCurrentDrawingAppearance { let c = NSColor(c).usingColorSpace(.sRGB)!; func b(_ f: CGFloat) -> UInt32 { UInt32((f * 255).rounded()) }; v = b(c.redComponent) << 16 | b(c.greenComponent) << 8 | b(c.blueComponent) }; return v }
        Theme.accentName = "#ff8800"
        #expect(hex(Theme.accentSolid, .aqua) == t.solid && hex(Theme.accentSolid, .darkAqua) == t.solidDark && hex(Theme.accentInk, .aqua) == t.ink && hex(Theme.accentInk, .darkAqua) == t.inkDark)
    }
}

@MainActor @Suite(.serialized) struct 定时深色 {
    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Shanghai")!; return c }
    private func at(_ h: Int, _ m: Int = 0, day: Int = 10) -> Date { cal.date(from: DateComponents(year: 2026, month: 3, day: day, hour: h, minute: m))! }
    @Test func 跨夜不跨夜都算得对() {
        let night = (from: 22, to: 7), noon = (from: 9, to: 18)
        #expect((0...23).filter { NightHours.isDark($0, night) } == [0, 1, 2, 3, 4, 5, 6, 22, 23])
        #expect((0...23).filter { NightHours.isDark($0, noon) } == Array(9..<18) && !(0...23).contains { NightHours.isDark($0, (5, 5)) })
        #expect(NightHours.next(after: at(12), night, cal) == at(22) && NightHours.next(after: at(23), night, cal) == at(7, day: 11) && NightHours.next(after: at(22), night, cal) == at(7, day: 11))
        #expect(NightHours.hours([:]) == (22, 7) && NightHours.hours([NightHours.fromKey: "20", NightHours.toKey: "99"]) == (20, 7), "存坏了的用默认的")
        #expect(NightHours.text(night) == "22:00–次日 07:00" && NightHours.text(noon) == "09:00–18:00")
    }
    @Test func 到点换过去换别的就什么都不留() {
        let app = plain(), c = LookClock(); var seen: [String] = [], now = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        c.now = { now }; c.apply = { seen.append($0) }
        app.settings.appearance = "auto"; c.follow(app.settings)
        #expect(seen == ["auto"] && c.timer == nil && !c.listening, "平时不留定时器和通知")
        app.settings.appearance = NightHours.mode; c.follow(app.settings)
        #expect(seen.last == "light" && c.listening && c.timer.map { !$0.isValid || $0.fireDate > Date() } == true)
        #expect(abs((c.timer?.fireDate.timeIntervalSinceNow ?? 0) - (10 * 3600 + 1)) < 5, "下一次在晚上 10 点")
        now = Calendar.current.date(bySettingHour: 22, minute: 0, second: 1, of: now)!
        c.timer?.fire(); #expect(seen.last == "dark")
        app.settings.extra[NightHours.fromKey] = "23"; c.follow(app.settings); #expect(seen.last == "light", "改了钟点马上算数")
        app.settings.appearance = "dark"; c.follow(app.settings); #expect(seen.last == "dark" && c.timer == nil && !c.listening)
    }
    @Test func 名字和菜单命令() {
        #expect(SettingsLogic.appearanceName(NightHours.mode).contains("定时"))
        let app = plain(); #expect(AppCommands.allowed("appearance:night", ready: true, sheet: nil)); AppCommands.run("appearance:night", app); #expect(app.settings.appearance == NightHours.mode)
    }
}

@MainActor @Suite(.serialized) struct 消息字体 {
    @Test func 三种确实不一样() {
        let a = TextFace.nsFont(14, face: "system"), b = TextFace.nsFont(14, face: "round"), c = TextFace.nsFont(14, face: "song")
        #expect(Set([a.fontName, b.fontName, c.fontName]).count == 3)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "早上好，早。", attributes: [.font: c]))
        let runs = CTLineGetGlyphRuns(line) as! [CTRun], used = runs.map { (CTRunGetAttributes($0) as NSDictionary)[kCTFontAttributeName] as! CTFont }.map { CTFontCopyPostScriptName($0) as String }
        #expect(used.allSatisfy { $0.contains("Songti") }, "汉字真的是宋体：\(used)")
        #expect(abs(CTLineGetTypographicBounds(line, nil, nil, nil) - 14 * 6) < 0.5, "标点也是一个字宽，后面不空一截")
        #expect(TextFace.nsFont(14, weight: .semibold, face: "song").fontName != c.fontName)
    }
    @Test func 存坏了的当系统的() {
        let app = plain(); #expect(TextFace.current(app.settings) == "system")
        app.settings.extra[TextFace.key] = "song"; #expect(TextFace.current(app.settings) == "song")
        app.settings.extra[TextFace.key] = "什么"; #expect(TextFace.current(app.settings) == "system")
    }
}

@MainActor @Suite(.serialized) struct 自选背景图 {
    private func png(_ w: Int, _ h: Int, _ c: NSColor = .systemTeal) -> Data {
        let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: r); c.setFill(); NSRect(x: 0, y: 0, width: w / 2, height: h).fill(); NSColor.black.setFill(); NSRect(x: w / 2, y: 0, width: w / 2, height: h).fill(); NSGraphicsContext.restoreGraphicsState()
        return r.representation(using: .png, properties: [:])!
    }
    @Test func 样式这个字符串来回一样() {
        #expect(WallpaperPhoto.parts(WallpaperPhoto.style("ab12", soft: true)).map { $0.id == "ab12" && $0.soft } == true)
        #expect(WallpaperPhoto.parts(WallpaperPhoto.style("ab12", soft: false))?.soft == false && WallpaperPhoto.parts("pattern") == nil)
    }
    @Test func 太小的不是图的都不收() async {
        let p = WallpaperPhoto(folder: .some(nil))
        await #expect(throws: WallpaperPhoto.Refusal.tooSmall(900, 499)) { try await p.take(png(900, 499)) }
        await #expect(throws: WallpaperPhoto.Refusal.notImage) { try await p.take(Data("不是图".utf8)) }
        #expect(WallpaperPhoto.Refusal.tooSmall(900, 499).text.contains("900 × 499"))
    }
    @Test func 存下来重开还在只留一张() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("wall-\(UUID().uuidString)"); defer { try? FileManager.default.removeItem(at: dir) }
        let p = WallpaperPhoto(folder: .some(dir)), a = try await p.take(png(3000, 600)), b = try await p.take(png(700, 500))
        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        #expect(a != b && files == ["wallpaper-\(b).jpg"], "前一张的文件删掉")
        let again = WallpaperPhoto(folder: .some(dir))
        #expect(again.has(b) && !again.has(a) && again.image(WallpaperPhoto.style(b, soft: false))?.width == 700 && again.image(WallpaperPhoto.style(a, soft: false)) == nil)
        #expect(again.image("photo:../../x") == nil, "编号不是自己起的那种：不拿去拼路径")
    }
    @Test func 大图缩小虚化后边界是糊的() async throws {
        let p = WallpaperPhoto(folder: .some(nil)), id = try await p.take(png(3000, 1000))
        #expect(p.image(WallpaperPhoto.style(id, soft: false))?.width == WallpaperPhoto.most)
        let soft = try #require(p.image(WallpaperPhoto.style(id, soft: true))); #expect(soft.width == WallpaperPhoto.softSide)
        let r = NSBitmapImageRep(cgImage: soft), y = soft.height / 2, m = soft.width / 2
        let edge = r.colorAt(x: m, y: y)!.brightnessComponent, left = r.colorAt(x: 20, y: y)!.brightnessComponent, right = r.colorAt(x: soft.width - 20, y: y)!.brightnessComponent
        #expect(right < edge && edge < left, "中间那条硬边抹开了：\(left) \(edge) \(right)")
    }
    @Test func 选了就换上虚化跟着留() async {
        let app = plain(); app.settings.wallpaper = "photo:old:soft"
        await WallpaperPhoto.use(png(800, 600), app)
        let now = WallpaperPhoto.parts(app.settings.wallpaper); #expect(now?.soft == true && now?.id == app.settings.extra[WallpaperPhoto.idKey] && now?.id != "old")
        let was = app.settings.wallpaper; await WallpaperPhoto.use(png(100, 100), app); #expect(app.settings.wallpaper == was && app.ui.toast?.contains("太小") == true)
    }
}
