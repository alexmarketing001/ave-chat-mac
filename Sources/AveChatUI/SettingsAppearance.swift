import SwiftUI
import AppKit
import ChatCore

/// 设置 › 外观：上面是聊天的小预览，下面选浅色 / 深色、主色、聊天背景、字号
struct AppearancePage: View {
    @Environment(AppModel.self) private var app
    /// 拖滑杆时先只改预览，松手才写进设置：写进去整个窗口要重画一遍，边拖边写会把手里的滑杆打断
    @State private var size: Double?
    var body: some View {
        let set = app.settings, shown = size ?? set.textSize
        SettingsScaffold(title: "外观") {
            ChatPreview(wallpaper: set.wallpaper, textSize: shown)
            SettingsSection(title: "浅色和深色") {
                HStack(spacing: 14) {
                    ForEach(["light", "dark", "auto"], id: \.self) { m in
                        PickCard(name: SettingsLogic.appearanceName(m), on: set.appearance == m) { set.appearance = m } content: { WindowThumb(mode: m) }
                    }
                }.padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: .infinity)
            }
            SettingsSection(title: "主色") {
                HStack(spacing: 0) {
                    ForEach(Theme.accentNames, id: \.self) { n in
                        let on = set.accent == n
                        Button { set.accent = n } label: {
                            VStack(spacing: 7) {
                                Circle().fill(Theme.accentColor(n)).frame(width: 30, height: 30)
                                    .overlay { if on { Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(.white) } }
                                    .overlay(Circle().strokeBorder(on ? Theme.accentColor(n) : .clear, lineWidth: 2).padding(-4))
                                Text(SettingsLogic.accentTitles[n] ?? n).font(.system(size: 12, weight: on ? .medium : .regular)).foregroundStyle(on ? Theme.text : Theme.muted)
                            }.frame(maxWidth: .infinity).padding(.vertical, 12).contentShape(.rect)
                        }.buttonStyle(.plain).accessibilityLabel(SettingsLogic.accentTitles[n] ?? n).accessibilityAddTraits(on ? .isSelected : [])
                    }
                }.padding(.horizontal, 6)
            }
            SettingsSection(title: "聊天背景") {
                HStack(spacing: 14) {
                    ForEach(SettingsLogic.wallpapers, id: \.id) { w in
                        PickCard(name: w.name, on: set.wallpaper == w.id) { set.wallpaper = w.id } content: { WallpaperSample(kind: w.id, dense: true) }
                    }
                }.padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: .infinity)
            }
            SettingsSection(title: "消息字号") {
                HStack(spacing: 12) {
                    Text("A").font(.system(size: 12, weight: .regular)).foregroundStyle(Theme.muted)
                    StepSlider(value: shown, range: 13...18, moved: { size = $0 }) { v in size = v; if v != set.textSize { set.textSize = v } }
                    Text("A").font(.system(size: 18, weight: .regular)).foregroundStyle(Theme.muted)
                    Text("\(Int(shown)) 号").font(.system(size: 13).monospacedDigit()).foregroundStyle(Theme.text2).frame(width: 40, alignment: .trailing)
                    PushButton(title: "默认", height: 26, disabled: shown == 14) { size = nil; set.textSize = 14 }
                }.padding(.horizontal, 14).frame(minHeight: 50)
            }
        }
        .background(ScrollKeeper(key: "appearance"))
    }
}

/// 一格一格的滑杆。拖的时候只报 moved，松手才报 done。新系统用原生的（玻璃滑块），老系统自己画
private struct StepSlider: View {
    let value: Double, range: ClosedRange<Double>
    let moved: (Double) -> Void, done: (Double) -> Void
    /// 原生滑杆正拖着，拖到了哪。没在拖却变了，是键盘、辅助功能调的：直接算数
    @State private var held: Double?
    private let knob: CGFloat = 20
    var body: some View {
        if GlassLook.native {
            Slider(value: Binding(get: { held ?? value }, set: { v in if held == nil { done(v) } else { held = v; moved(v) } }), in: range, step: 1) { EmptyView() } onEditingChanged: { on in
                if on { held = value } else if let v = held { held = nil; done(v) }
            }
                .labelsHidden().tint(Theme.accent).accessibilityLabel("消息字号").accessibilityValue("\(Int(value)) 号")
        } else { old }
    }
    private var old: some View {
        GeometryReader { g in
            let span = range.upperBound - range.lowerBound, track = max(1, g.size.width - knob)
            let x = CGFloat((value - range.lowerBound) / span) * track
            let pick: (CGFloat) -> Double = { px in (range.lowerBound + Double(min(max(0, (px - knob / 2) / track), 1)) * span).rounded() }
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.line2).frame(height: 4).padding(.horizontal, knob / 2)
                Capsule().fill(Theme.accent).frame(width: x + 2, height: 4).padding(.leading, knob / 2)
                ForEach(0...Int(span), id: \.self) { i in
                    Circle().fill(Double(i) + range.lowerBound <= value ? Theme.accent : Theme.line2).frame(width: 6, height: 6).offset(x: knob / 2 - 3 + CGFloat(i) / CGFloat(span) * track)
                }
                Circle().fill(.white).frame(width: knob, height: knob).shadow(color: .black.opacity(0.22), radius: 2, y: 1).overlay(Circle().strokeBorder(Theme.line2, lineWidth: 0.5)).offset(x: x)
            }
            .frame(height: g.size.height).contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { moved(pick($0.location.x)) }.onEnded { done(pick($0.location.x)) })
        }
        .frame(height: 26)
        .accessibilityElement().accessibilityLabel("消息字号").accessibilityValue("\(Int(value)) 号")
        .accessibilityAdjustableAction { d in let v = min(range.upperBound, max(range.lowerBound, value + (d == .increment ? 1 : -1))); done(v) }
    }
}

/// 可以点选的一张小图：下面是名字，选中的描主色边
private struct PickCard<Content: View>: View {
    let name: String, on: Bool
    let action: () -> Void
    @ViewBuilder let content: () -> Content
    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                content().frame(maxWidth: .infinity).frame(height: 66).clipShape(.rect(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.line2, lineWidth: on ? 0 : 1))
                    .padding(3).overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(on ? Theme.accent : .clear, lineWidth: 2))
                HStack(spacing: 5) {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 12.5)).foregroundStyle(on ? Theme.accent : Theme.faint)
                    Text(name).font(.system(size: 12.5, weight: on ? .medium : .regular)).foregroundStyle(on ? Theme.text : Theme.text2)
                }
            }.contentShape(.rect)
        }.buttonStyle(.plain).accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// 窗口的小示意图：浅色、深色，或者一半一半（跟随系统）。颜色是写死的，不跟着现在的深浅色变
private struct WindowThumb: View {
    let mode: String
    var body: some View {
        // 跟随系统：左半浅色、右半深色
        if mode == "auto" { one(dark: false).overlay { one(dark: true).mask { HStack(spacing: 0) { Color.clear; Rectangle() } } } } else { one(dark: mode == "dark") }
    }
    private func hex(_ h: UInt32) -> Color { Color(red: Double(h >> 16 & 255) / 255, green: Double(h >> 8 & 255) / 255, blue: Double(h & 255) / 255) }
    private func one(dark: Bool) -> some View {
        let list = hex(dark ? 0x1a1b20 : 0xffffff), wall = hex(dark ? 0x16171d : 0xdfe3f1), ink = hex(dark ? 0x3f414c : 0xd0d4e0)
        // 浮着的玻璃：比底下亮一点，带一圈细边
        let glass = dark ? Color.white.opacity(0.15) : Color.white.opacity(0.78), edge = dark ? Color.white.opacity(0.14) : Color.black.opacity(0.09), bubble = hex(dark ? 0x2a2b34 : 0xffffff)
        func float<S: InsettableShape>(_ s: S) -> some View { s.fill(glass).overlay(s.strokeBorder(edge, lineWidth: 0.5)) }
        return HStack(spacing: 0) {
            HStack(alignment: .top, spacing: 3) {
                // 内缩的分组栏
                RoundedRectangle(cornerRadius: 5).fill(dark ? Color.white.opacity(0.07) : Color.black.opacity(0.045)).frame(width: 11)
                    .overlay(alignment: .top) { VStack(spacing: 4) { ForEach(0..<3, id: \.self) { i in Circle().fill(i == 0 ? Theme.accent : ink).frame(width: 5, height: 5) } }.padding(.top, 5) }.padding(.vertical, 4)
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(0..<4, id: \.self) { i in
                        HStack(spacing: 4) { Circle().fill(i == 1 ? Color.white.opacity(0.92) : ink).frame(width: 8, height: 8); Capsule().fill(i == 1 ? Color.white.opacity(0.92) : ink).frame(width: i % 2 == 0 ? 25 : 19, height: 4) }
                            .padding(.horizontal, 3).frame(width: 44, height: 13, alignment: .leading).background(i == 1 ? Theme.accent : .clear, in: .rect(cornerRadius: 4))
                    }
                }.padding(.top, 5)
            }
            .padding(.horizontal, 4).frame(maxHeight: .infinity, alignment: .top).background(list)
            // 左下角的标签胶囊浮在列表上面
            .overlay(alignment: .bottom) { float(Capsule()).background(list, in: .capsule).frame(width: 32, height: 11).overlay { HStack(spacing: 4) { ForEach(0..<3, id: \.self) { i in Circle().fill(i == 1 ? Theme.accent : ink).frame(width: 5, height: 5) } } }.offset(x: 7).padding(.bottom, 4) }
            VStack(spacing: 4) {
                HStack(spacing: 3) { float(Capsule()).frame(height: 10); float(Capsule()).frame(width: 17, height: 10) }
                RoundedRectangle(cornerRadius: 5).fill(bubble).frame(width: 38, height: 11).frame(maxWidth: .infinity, alignment: .leading)
                RoundedRectangle(cornerRadius: 5).fill(Theme.accent).frame(width: 32, height: 11).frame(maxWidth: .infinity, alignment: .trailing)
                Spacer(minLength: 0)
                HStack(spacing: 3) { float(Capsule()).frame(height: 10); Circle().fill(Theme.accent).frame(width: 10, height: 10) }
            }.padding(5).frame(maxWidth: .infinity, maxHeight: .infinity).background(wall)
        }
    }
}

/// 聊天背景的示意：图案 / 渐变 / 纯色。直接用聊天区画背景的那一个（ChatWallpaper），免得这里看到的和选完以后的不是同一个东西
struct WallpaperSample: View {
    let kind: String
    /// 小图：按两倍大小画再缩一半，图案密一点，一小格里也看得出是什么
    var dense = false
    var body: some View {
        if dense {
            GeometryReader { g in
                ChatWallpaper(style: kind).frame(width: g.size.width * 2, height: g.size.height * 2).scaleEffect(0.5, anchor: .topLeading)
                    .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
            }
        } else { ChatWallpaper(style: kind) }
    }
}

/// 外观页顶上的聊天预览：两三个写死的气泡，颜色、背景、字号跟着现在的设置变
struct ChatPreview: View {
    let wallpaper: String, textSize: Double
    var body: some View {
        VStack(spacing: 7) {
            // 日期小标签、自己的气泡都用聊天区的那一套（Pill、RowStyle.mineFill），预览才和实际一致
            Pill(text: "今天")
            HStack(alignment: .bottom, spacing: 8) {
                Avatar(name: "示例用户", key: "preview-other", path: nil, size: 34)
                VStack(alignment: .leading, spacing: 4) {
                    bubble("字号、主色、聊天背景改了以后，这里马上跟着变", time: "09:41", mine: false, name: "示例用户", tail: false)
                    bubble("看着顺眼就行", time: "09:41", mine: false, name: nil, tail: true)
                }
                Spacer(minLength: 40)
            }
            HStack { Spacer(minLength: 80); bubble("好，我调大一号试试", time: "09:42", mine: true, name: nil, tail: true) }
        }
        .padding(.horizontal, 16).padding(.vertical, 12).frame(maxWidth: .infinity)
        .background(WallpaperSample(kind: wallpaper)).clipShape(.rect(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.line, lineWidth: 0.5))
        .accessibilityElement(children: .ignore).accessibilityLabel("聊天预览")
    }
    private func bubble(_ text: String, time: String, mine: Bool, name: String?, tail: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let name { Text(name).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.accentInk) }
            HStack(alignment: .lastTextBaseline, spacing: 8) {
                Text(text).font(.system(size: textSize)).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
                Text(time).font(.system(size: 11).monospacedDigit()).foregroundStyle(mine ? Theme.accentInk.opacity(0.8) : Theme.faint)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background {
            let shape = UnevenRoundedRectangle(topLeadingRadius: mine || name != nil ? 16 : 6, bottomLeadingRadius: mine || tail ? 16 : 6, bottomTrailingRadius: mine ? 6 : 16, topTrailingRadius: 16)
            if mine { shape.fill(RowStyle.mineFill).overlay(shape.strokeBorder(Theme.accent.opacity(0.4), lineWidth: 0.5)) } else { shape.fill(Theme.card) }
        }
        .shadow(color: .black.opacity(0.05), radius: 1, y: 0.5)
    }
}

/// 记住一页滚到了哪儿。换主色、字号时整个窗口会重画，没有它这一页会跳回最上面
struct ScrollKeeper: NSViewRepresentable {
    let key: String
    @MainActor static var offsets: [String: CGFloat] = [:]
    @MainActor static weak var latest: Anchor?
    func makeNSView(context: Context) -> Anchor { let v = Anchor(); v.key = key; return v }
    func updateNSView(_ v: Anchor, context: Context) {}
    /// 垫在整页后面的一个空视图：靠它找到这一页的滚动区
    final class Anchor: NSView {
        var key = ""
        private var watching: NSObjectProtocol?
        /// 窗口里可能有好几个滚动区（中间一栏也有一个）：挑中心点落在这一页范围里的那个
        var scroll: NSScrollView? {
            guard let root = window?.contentView else { return nil }
            let mine = convert(bounds, to: nil)
            func all(_ v: NSView) -> [NSScrollView] { (v as? NSScrollView).map { [$0] } ?? v.subviews.flatMap(all) }
            return all(root).first { let r = $0.convert($0.bounds, to: nil); return mine.contains(CGPoint(x: r.midX, y: r.midY)) }
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let w = watching { NotificationCenter.default.removeObserver(w); watching = nil }
            guard window != nil else { return }
            ScrollKeeper.latest = self
            DispatchQueue.main.async { [weak self] in
                guard let self, let s = self.scroll else { return }
                let clip = s.contentView, key = self.key
                if let y = ScrollKeeper.offsets[key], y > 0 { s.layoutSubtreeIfNeeded(); self.scrollTo(min(y, max(0, (s.documentView?.frame.height ?? 0) - clip.bounds.height))) }
                clip.postsBoundsChangedNotifications = true
                self.watching = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { _ in MainActor.assumeIsolated { ScrollKeeper.offsets[key] = clip.bounds.minY } }
            }
        }
        func scrollTo(_ y: CGFloat) { guard let s = scroll else { return }; s.contentView.scroll(to: NSPoint(x: 0, y: y)); s.reflectScrolledClipView(s.contentView) }
    }
}
