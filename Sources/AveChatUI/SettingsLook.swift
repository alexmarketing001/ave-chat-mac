import SwiftUI
import AppKit

/// 外观页里带「自己挑」的几块：定时深色的起止、自选主色、自选背景图、字体的样子

/// 定时深色从几点到几点
struct NightRow: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let set = app.settings, h = NightHours.hours(set.extra)
        SettingsRow(title: "深色的时间", detail: "这段时间用深色，其余时间用浅色，不管系统设的是什么。") {
            HStack(spacing: 6) {
                hour("从几点", h.from, not: h.to) { set.extra[NightHours.fromKey] = "\($0)" }
                Text("到").font(.system(size: 13)).foregroundStyle(Theme.muted)
                hour("到几点", h.to, not: h.from) { set.extra[NightHours.toKey] = "\($0)" }
            }
        }
    }
    /// 两头不能选同一个点：那样就没有这一段了
    private func hour(_ name: String, _ now: Int, not other: Int, _ pick: @escaping (Int) -> Void) -> some View {
        Picker(name, selection: Binding(get: { now }, set: { pick($0) })) { ForEach((0...23).filter { $0 != other }, id: \.self) { Text(NightHours.clock($0)).tag($0) } }
            .pickerStyle(.menu).labelsHidden().fixedSize()
    }
}

/// 主色：五个现成的，加一个自选
struct AccentSection: View {
    @Environment(AppModel.self) private var app
    static let lastKey = "look.accent"
    var body: some View {
        let set = app.settings, picked = AccentTone.isPicked(set.accent)
        // 上次自选的那个颜色：换回现成的再点自选，还是它
        let mine = picked ? set.accent : set.extra[Self.lastKey].flatMap { AccentTone.isPicked($0) ? $0 : nil }
        SettingsSection(title: "主色") {
            HStack(spacing: 0) {
                ForEach(Theme.accentNames, id: \.self) { n in
                    dot(SettingsLogic.accentTitles[n] ?? n, on: set.accent == n, ring: Theme.accentColor(n)) { set.accent = n } face: { Circle().fill(Theme.accentColor(n)) }
                }
                dot("自选", on: picked, ring: mine.map(Theme.accentColor) ?? Theme.accent) { Self.use(mine.flatMap(AccentTone.parse) ?? AccentTone.starter, set) } face: {
                    // 外面一圈彩色，中间是上次挑的那个：看得出这一个点了是自己调
                    Circle().fill(AngularGradient(colors: (0...6).map { Color(hue: Double($0 % 6) / 6, saturation: 0.72, brightness: 0.95) }, center: .center))
                        .overlay { if let mine { Circle().fill(Theme.accentColor(mine)).padding(picked ? 0 : 5) } }
                }
            }.padding(.horizontal, 6)
            if picked { AccentPicker(hex: AccentTone.parse(set.accent) ?? AccentTone.starter) { Self.use($0, set) } }
        }
    }
    static func use(_ hex: UInt32, _ set: AppSettings) { let n = AccentTone.name(hex); set.extra[lastKey] = n; if set.accent != n { set.accent = n } }
    private func dot<F: View>(_ name: String, on: Bool, ring: Color, _ pick: @escaping () -> Void, @ViewBuilder face: () -> F) -> some View {
        Button(action: pick) {
            VStack(spacing: 7) {
                face().frame(width: 30, height: 30)
                    .overlay { if on { Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(.white) } }
                    .overlay(Circle().strokeBorder(on ? ring : .clear, lineWidth: 2).padding(-4))
                Text(name).font(.system(size: 12, weight: on ? .medium : .regular)).foregroundStyle(on ? Theme.text : Theme.muted)
            }.frame(maxWidth: .infinity).padding(.vertical, 12).contentShape(.rect)
        }.buttonStyle(.plain).accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// 取色板 + 色号 + 收过以后在浅色、深色里各是什么样。拖着时只改这里的小样，松手才写进设置（写进去整个窗口要重画）
struct AccentPicker: View {
    let hex: UInt32
    let done: (UInt32) -> Void
    @State private var held: UInt32?
    @State private var spot: CGPoint?
    @State private var typed: String?
    @FocusState private var typing: Bool
    private static let height: CGFloat = 116
    var body: some View {
        let now = held ?? hex, t = AccentTone.tones(now)
        VStack(alignment: .leading, spacing: 12) {
            GeometryReader { g in
                let at = spot ?? AccentTone.place(now), size = g.size
                ZStack {
                    LinearGradient(colors: (0...6).map { Color(hue: Double($0) / 6, saturation: 1, brightness: 1) }, startPoint: .leading, endPoint: .trailing)
                    LinearGradient(stops: [.init(color: .white.opacity(0.7), location: 0), .init(color: .white.opacity(0), location: 0.5)], startPoint: .top, endPoint: .bottom)
                    LinearGradient(stops: [.init(color: .black.opacity(0), location: 0.5), .init(color: .black.opacity(0.7), location: 1)], startPoint: .top, endPoint: .bottom)
                }
                .clipShape(.rect(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.line2, lineWidth: 0.5))
                .overlay {
                    Circle().fill(AccentTone.color(now)).frame(width: 22, height: 22).overlay(Circle().strokeBorder(.white, lineWidth: 3)).shadow(color: .black.opacity(0.3), radius: 2.5, y: 1)
                        .position(x: min(max(at.x * size.width, 11), size.width - 11), y: min(max(at.y * size.height, 11), size.height - 11)).allowsHitTesting(false)
                }
                .contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0).onChanged { d in let p = Self.at(d.location, size); typed = nil; typing = false; spot = p; held = AccentTone.pick(at: p) }.onEnded { d in let v = AccentTone.pick(at: Self.at(d.location, size)); held = v; done(v) }).firstMouse()
            }
            .frame(height: Self.height)
            .accessibilityElement().accessibilityLabel("取色板").accessibilityValue(AccentTone.name(now))
            .accessibilityAdjustableAction { d in let p = AccentTone.place(now); done(AccentTone.pick(at: CGPoint(x: (p.x + (d == .increment ? 0.03 : 0.97)).truncatingRemainder(dividingBy: 1), y: p.y))) }
            HStack(spacing: 10) {
                Circle().fill(AccentTone.color(now)).frame(width: 18, height: 18).overlay(Circle().strokeBorder(Theme.line2, lineWidth: 0.5))
                TextField("色号", text: Binding(get: { typed ?? AccentTone.name(now).uppercased() }, set: { typed = $0 })).textFieldStyle(.plain).font(.system(size: 13, design: .monospaced)).focused($typing).onSubmit(enter)
                    .padding(.horizontal, 9).frame(width: 96, height: 28).background(Theme.chip, in: .rect(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(wrong ? Theme.crit : .clear, lineWidth: 1)).help("填六位色号，回车换上")
                Spacer(minLength: 0)
                sample("浅色里", card: 0xffffff, line: 0xe9ebf0, solid: t.solid, ink: t.ink)
                sample("深色里", card: 0x1a1b20, line: 0x34353e, solid: t.solidDark, ink: t.inkDark)
            }
            if let n = AccentTone.note(now) { Text(n).font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(.horizontal, 14).padding(.vertical, 14)
        .onChange(of: typing) { _, on in if !on { enter() } }
    }
    private static func at(_ p: CGPoint, _ s: CGSize) -> CGPoint { CGPoint(x: min(max(p.x / max(s.width, 1), 0), 1), y: min(max(p.y / max(s.height, 1), 0), 1)) }
    private var wrong: Bool { typed.map { AccentTone.parse($0) == nil } ?? false }
    /// 填的不是色号：不换，框里回到现在的
    private func enter() {
        guard let t = typed else { return }
        typed = nil
        if let v = AccentTone.parse(t), v != hex { held = v; spot = nil; done(v) }
    }
    /// 固定按浅色、深色画的小样，不跟着现在的外观变
    private func sample(_ name: String, card: UInt32, line: UInt32, solid: UInt32, ink: UInt32) -> some View {
        HStack(spacing: 7) {
            Text("按钮").font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white).padding(.horizontal, 9).frame(height: 20).background(AccentTone.color(solid), in: .capsule)
            Text(name).font(.system(size: 11.5)).foregroundStyle(AccentTone.color(ink))
        }.fixedSize().padding(.horizontal, 8).frame(height: 32).background(AccentTone.color(card), in: .rect(cornerRadius: 9)).overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(AccentTone.color(line), lineWidth: 1))
            .accessibilityElement(children: .ignore).accessibilityLabel("\(name)的样子")
    }
}

/// 聊天背景：三种自带的，加一张自己选的图
struct WallpaperSection: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        let set = app.settings, now = WallpaperPhoto.parts(set.wallpaper)
        // 换回自带的以后，选过的那张还在，点一下就回来
        let kept = now?.id ?? set.extra[WallpaperPhoto.idKey].flatMap { WallpaperPhoto.shared.has($0) ? $0 : nil }
        SettingsSection(title: "聊天背景", footer: now == nil ? "" : "图只存在这台电脑上，别人看不到。深色外观里会压暗一点。") {
            HStack(spacing: 14) {
                ForEach(SettingsLogic.wallpapers, id: \.id) { w in
                    PickCard(name: w.name, on: set.wallpaper == w.id) { set.wallpaper = w.id } content: { WallpaperSample(kind: w.id, dense: true) }
                }
                PickCard(name: "自选图", on: now != nil) {
                    // 已经选着它了再点，就是想换一张
                    if now == nil, let kept { set.wallpaper = WallpaperPhoto.style(kept, soft: false) } else { WallpaperPhoto.choose(app) }
                } content: {
                    if let kept { WallpaperSample(kind: now == nil ? WallpaperPhoto.style(kept, soft: false) : set.wallpaper) }
                    else { ZStack { Theme.chip; Image(systemName: "photo.badge.plus").font(.system(size: 20)).foregroundStyle(Theme.muted) } }
                }
            }.padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: .infinity)
            if let now {
                SettingsToggle(title: "虚化", detail: "图抹成一片柔和的颜色，字更好认。", isOn: Binding(get: { now.soft }, set: { set.wallpaper = WallpaperPhoto.style(now.id, soft: $0) }))
                SettingsAction(title: "换一张图…", icon: "photo") { WallpaperPhoto.choose(app) }
            }
        }
    }
}

/// 一种字体的样子：两行，汉字、英文、数字都有
struct FaceSample: View {
    let face: String
    var body: some View {
        VStack(spacing: 2) {
            Text("今天也要早睡").font(TextFace.font(15, face))
            Text(verbatim: "Good 0123").font(TextFace.font(13, face)).foregroundStyle(Theme.muted)
        }.foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 4).frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.canvas)
    }
}
