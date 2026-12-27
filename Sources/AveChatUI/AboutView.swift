import SwiftUI
import AppKit
import ChatCore

/// 「设置 › 关于」和「关于」面板：最上面一块招牌，下面是都能做什么、谁做的、代码在哪。
/// 彩蛋：点标志放烟花，连着点八下下红包雨；点 Claude 的标志它会转；逢年过节换成红底、挂灯笼、一打开自己放几发
struct AboutPage: View {
    @State private var party = Party()
    var body: some View {
        SettingsScaffold(title: "关于") { AboutBody(compact: false, party: party) }.partyStage(party)
    }
}
extension View {
    /// 这一页能放烟花：坐标、盖在上面那一层都在这里
    func partyStage(_ p: Party) -> some View { overlay { PartyLayer(party: p) }.coordinateSpace(.named(PartyLayer.space)).onAppear { PartyProbe.last = p }.onDisappear { p.clear() } }
}

/// 品牌图标：都是包里自带的矢量图
struct BrandMark: View {
    enum Name: String { case github = "github-mark", claude = "claude-mark" }
    let name: Name
    var size: CGFloat = 20
    @MainActor private static var kept: [Name: NSImage] = [:]
    @MainActor static func image(_ n: Name) -> NSImage? {
        if let i = kept[n] { return i }
        let i = AppResources.bundle.url(forResource: n.rawValue, withExtension: "svg").flatMap { NSImage(contentsOf: $0) }; i?.isTemplate = true; kept[n] = i; return i
    }
    var body: some View { if let i = Self.image(name) { Image(nsImage: i).resizable().aspectRatio(contentMode: .fit).frame(width: size, height: size) } }
}

enum AboutText {
    static let repo = "alexmarketing001/ave-chat-mac", author = "@Alex", model = "Claude Fable 5.2"
    static var link: URL { URL(string: "https://github.com/\(repo)")! }
    struct Feature: Identifiable { let icon: String, tint: UInt32, name: String, note: String; var id: String { name } }
    /// 只写真的能用的
    static let features: [Feature] = [
        .init(icon: "bubble.left.and.bubble.right.fill", tint: 0x5b63ee, name: "在群里说话", note: "文字、图片、引用、@ 人、表情"),
        .init(icon: "bitcoinsign.circle.fill", tint: 0xf09a37, name: "代币卡片", note: "合约地址下面直接看价格、市值、流动性"),
        .init(icon: "link", tint: 0x2f9e8f, name: "链接预览", note: "推文和网页不用点开就能看"),
        .init(icon: "photo.fill", tint: 0xe0568a, name: "图片和视频", note: "先糊后清、带进度，能放大、能小窗播"),
        .init(icon: "person.badge.shield.checkmark.fill", tint: 0x3478f6, name: "群管理", note: "撤回、禁言、解除禁言"),
        .init(icon: "arrowshape.turn.up.right.fill", tint: 0x34a853, name: "转发", note: "合并或逐条，三秒内能反悔"),
        .init(icon: "folder.fill", tint: 0x8b5fe0, name: "聊天分组", note: "自己排，侧边一点就换"),
        .init(icon: "at", tint: 0xe5533d, name: "不漏 @ 我的", note: "单独一栏，一键已读"),
        .init(icon: "magnifyingglass", tint: 0x6b7280, name: "搜索", note: "群、消息、图片、链接"),
        .init(icon: "mic.fill", tint: 0xd9730d, name: "语音输入", note: "说话变成字，在本机识别"),
        .init(icon: "sparkles", tint: 0x0ea5b7, name: "液态玻璃", note: "macOS 26 的新样子，深浅色都有"),
        .init(icon: "command", tint: 0x475569, name: "全键盘操作", note: "⌘K 找人找群，⌘ / 看全部快捷键")
    ]
}

/// 关于的内容：设置里的「关于」页和「关于」面板共用
struct AboutBody: View {
    @Environment(AppModel.self) private var app
    let compact: Bool, party: Party
    /// 截图检查里换成别的日子
    private var day: Date { app.probing ? app.settings.extra["probe.day"].flatMap { ISO8601DateFormatter().date(from: $0) } ?? .now : .now }
    var body: some View {
        AboutHero(party: party, holiday: Festive.holiday(day), height: compact ? 216 : 248)
        VStack(alignment: .leading, spacing: 9) {
            Text("都能做什么").font(.system(size: 12)).foregroundStyle(Theme.muted).padding(.leading, 14)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: compact ? 200 : 180), spacing: 10)], spacing: 10) { ForEach(AboutText.features) { FeatureTile(f: $0) } }
        }
        SettingsSection(title: "谁做的") { MakerRow(party: party); RepoRow() }
        SettingsSection(title: "界面上的小标签") {
            legend(.local, "接口里没有的功能，只存在这台电脑上，别人看不到：置顶、免打扰、分组、表情回应、收藏、备注名、常用话术。")
            legend(.demo, "只展示样子，还没有接口：私聊、通话、举报、退群、系统通知、多语言。")
        }
        if !compact { SettingsSection { SettingsValue(title: "数据来源", value: ConnectionText.short(app), chevron: true) { app.ui.settingsPage = "data" } } }
    }
    private func legend(_ tag: Tag, _ what: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            tag.fixedSize().frame(width: 44, alignment: .leading)
            Text(what).font(.system(size: 12.5)).foregroundStyle(Theme.text2).lineSpacing(2.5).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.vertical, 11)
    }
}

/// 招牌：夜空底，标志浮在中间。深浅色下都是深的，烟花才看得清
private struct AboutHero: View {
    @Environment(AppModel.self) private var app
    let party: Party, holiday: String?, height: CGFloat
    @State private var logo = CGRect.zero
    @State private var sky = CGRect.zero
    @State private var shown = false
    @State private var bump = 0
    var body: some View {
        let red = holiday != nil, side: CGFloat = 78
        VStack(spacing: 0) {
            Button { party.tap(at: CGPoint(x: logo.midX, y: logo.midY)); bump += 1 } label: {
                AveLogo(size: side * 0.42).foregroundStyle(red ? Color(hex: 0xd1252b) : Color(hex: 0x424adf)).frame(width: side, height: side)
                    .background(LinearGradient(colors: [.white, Color(hex: red ? 0xffe9c7 : 0xe3e6ff)], startPoint: .top, endPoint: .bottom), in: .rect(cornerRadius: side * 0.25, style: .continuous))
                    .shadow(color: Color(hex: red ? 0xffc94d : 0x8f97ff).opacity(0.55), radius: 22)
                    .contentShape(.rect)
            }
            .buttonStyle(.press(0.9)).keyframeAnimator(initialValue: 1.0, trigger: bump) { v, k in v.scaleEffect(Motion.scale(k)) } keyframes: { _ in SpringKeyframe(1.12, duration: 0.12); SpringKeyframe(1, duration: 0.4, spring: .bouncy) }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(PartyLayer.space)) } action: { logo = $0 }
            .help("点一下试试").accessibilityLabel("Ave 标志").accessibilityHint("点一下放烟花")
            Text("Ave 群聊").font(.system(size: 25, weight: .semibold)).foregroundStyle(.white).padding(.top, 15)
            Text(holiday ?? "把 Ave 的群，搬到 Mac 上").font(.system(size: holiday == nil ? 13.5 : 16, weight: holiday == nil ? .regular : .medium)).foregroundStyle(red ? Color(hex: 0xffdf94) : .white.opacity(0.82)).padding(.top, 5)
            Text("内部试用版 · 版本 \(SettingsLogic.version(Bundle.main.infoDictionary))").font(.system(size: 11.5)).foregroundStyle(.white)
                .padding(.horizontal, 10).frame(height: 22).background(.black.opacity(0.24), in: .capsule).padding(.top, 11)
        }
        .scaleEffect(shown ? 1 : Motion.scale(0.94)).opacity(shown ? 1 : 0)
        .frame(maxWidth: .infinity).frame(height: height)
        .background { NightSky(red: red) }
        .overlay(alignment: .top) { if red { HStack { Lantern(late: 0); Spacer(); Lantern(late: 0.25) }.padding(.horizontal, 34) } }
        .clipShape(.rect(cornerRadius: 22, style: .continuous))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(PartyLayer.space)) } action: { sky = $0 }
        .task {
            withAnimation(Motion.reduced ? .easeOut(duration: Motion.Time.fade) : .spring(duration: 0.55, bounce: 0.3)) { shown = true }
            // 截图检查时自己不放：要看用 party: 命令
            guard !app.probing else { return }
            // 刚进来放两三发，过节多几发；放完就静下来
            for (i, p) in Self.opening(red).enumerated() {
                do { try await Task.sleep(for: .seconds(i == 0 ? 0.35 : 0.42)) } catch { return }
                party.fire(at: CGPoint(x: sky.minX + sky.width * p.x, y: sky.minY + sky.height * p.y))
            }
        }
    }
    static func opening(_ holiday: Bool) -> [CGPoint] {
        let few = [CGPoint(x: 0.22, y: 0.34), CGPoint(x: 0.79, y: 0.28)]
        return holiday ? few + [CGPoint(x: 0.5, y: 0.2), CGPoint(x: 0.14, y: 0.6), CGPoint(x: 0.87, y: 0.58)] : few
    }
}

/// 夜空和星星。只画一次，不动
private struct NightSky: View {
    let red: Bool
    var body: some View {
        Canvas { g, s in
            let c: [UInt32] = red ? [0x7a0f17, 0xb91c24, 0xdc4a2f] : [0x14153a, 0x2e2f86, 0x6a4bd0]
            g.fill(Path(CGRect(origin: .zero, size: s)), with: .linearGradient(Gradient(colors: c.map { Color(hex: $0) }), startPoint: .zero, endPoint: CGPoint(x: s.width * 0.75, y: s.height)))
            for i in 0..<70 {
                let r = 0.5 + 1.0 * Festive.roll(7, i, 2), p = CGPoint(x: Festive.roll(7, i) * s.width, y: Festive.roll(7, i, 1) * s.height)
                g.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)), with: .color((red ? Color(hex: 0xffdf94) : .white).opacity(0.18 + 0.5 * Festive.roll(7, i, 3))))
            }
        }
    }
}

/// 灯笼：进来时晃几下，慢慢停住
private struct Lantern: View {
    let late: Double
    @State private var swing = 0
    var body: some View {
        Canvas { g, s in
            let x = s.width / 2, gold = Color(hex: 0xffd166); var rope = Path(); rope.move(to: CGPoint(x: x, y: 0)); rope.addLine(to: CGPoint(x: x, y: 26)); g.stroke(rope, with: .color(gold), lineWidth: 1.4)
            g.fill(Path(ellipseIn: CGRect(x: x - 34, y: 14, width: 68, height: 66)), with: .radialGradient(Gradient(colors: [Color(hex: 0xffb347).opacity(0.45), .clear]), center: CGPoint(x: x, y: 47), startRadius: 4, endRadius: 34))
            let body = CGRect(x: x - 20, y: 29, width: 40, height: 34)
            g.fill(Path(ellipseIn: body), with: .linearGradient(Gradient(colors: [Color(hex: 0xff6a4d), Color(hex: 0xe0282c)]), startPoint: CGPoint(x: x, y: 29), endPoint: CGPoint(x: x, y: 63)))
            for k in [0.36, 0.72] { g.stroke(Path(ellipseIn: body.insetBy(dx: 20 * (1 - k), dy: 0)), with: .color(gold.opacity(0.65)), lineWidth: 1) }
            for y in [26.0, 61.0] { g.fill(Path(roundedRect: CGRect(x: x - 9, y: y, width: 18, height: 5), cornerRadius: 1.5), with: .color(gold)) }
            for d in [-4.0, 0, 4] { var t = Path(); t.move(to: CGPoint(x: x + d, y: 66)); t.addLine(to: CGPoint(x: x + d, y: 82)); g.stroke(t, with: .color(gold), lineWidth: 1.2) }
        }
        .frame(width: 70, height: 86)
        .keyframeAnimator(initialValue: 0.0, trigger: swing) { v, a in v.rotationEffect(.degrees(Motion.reduced ? 0 : a), anchor: .top) } keyframes: { _ in
            LinearKeyframe(0, duration: late + 0.01); CubicKeyframe(9, duration: 0.5); CubicKeyframe(-7, duration: 0.8); CubicKeyframe(5, duration: 0.8); CubicKeyframe(-3, duration: 0.8); CubicKeyframe(0, duration: 0.8)
        }
        .onAppear { swing += 1 }.accessibilityHidden(true)
    }
}

/// 一格功能：鼠标放上去浮起来一点
private struct FeatureTile: View {
    let f: AboutText.Feature
    @State private var hover = false
    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            IconTile(icon: f.icon, color: Color(hex: f.tint), size: 32).scaleEffect(hover ? Motion.scale(1.1) : 1).rotationEffect(.degrees(hover && !Motion.reduced ? -5 : 0))
            VStack(alignment: .leading, spacing: 3) {
                Text(f.name).font(.system(size: 13.5, weight: .medium)).foregroundStyle(Theme.text)
                Text(f.note).font(.system(size: 11.5)).foregroundStyle(Theme.muted).lineSpacing(1.5).lineLimit(2)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        // 一行两行都一样高：格子上下对得齐
        .padding(12).frame(height: 74, alignment: .top).background(Theme.card, in: .rect(cornerRadius: 14)).overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(hover ? Color(hex: f.tint).opacity(0.45) : Theme.line, lineWidth: 1) }
        .shadow(color: .black.opacity(hover ? 0.10 : 0), radius: 10, y: 4).offset(y: hover ? Motion.shift(-2) : 0)
        .animation(Motion.small, value: hover).onHover { hover = $0 }.accessibilityElement(children: .combine)
    }
}

private struct MakerRow: View {
    let party: Party
    @State private var turns = 0.0
    @State private var spot = CGRect.zero
    static let clay = Color(hex: 0xd97757)
    /// 写字用的：浅色下要深一点才看得清
    @Environment(\.colorScheme) private var scheme
    private var ink: Color { scheme == .dark ? Self.clay : Color(hex: 0xb4532f) }
    var body: some View {
        HStack(spacing: 13) {
            Button {
                withAnimation(Motion.reduced ? nil : .spring(duration: 0.9, bounce: 0.35)) { turns += 1 }
                party.fire(at: CGPoint(x: spot.midX, y: spot.midY))
            } label: {
                BrandMark(name: .claude, size: 24).foregroundStyle(Self.clay).rotationEffect(.degrees(turns * 180)).frame(width: 42, height: 42).background(Self.clay.opacity(0.13), in: .rect(cornerRadius: 12)).contentShape(.rect)
            }
            .buttonStyle(.press(0.92)).onGeometryChange(for: CGRect.self) { $0.frame(in: .named(PartyLayer.space)) } action: { spot = $0 }.accessibilityLabel("Claude 标志")
            VStack(alignment: .leading, spacing: 3) {
                (Text("由 ") + Text(AboutText.author).fontWeight(.semibold).foregroundStyle(Theme.accentInk) + Text(" 使用 ") + Text(AboutText.model).fontWeight(.semibold).foregroundStyle(ink) + Text(" 开发")).font(.system(size: 14)).foregroundStyle(Theme.text)
                Text("原生 Mac 应用：SwiftUI 画界面，AppKit 管滚动").font(.system(size: 12)).foregroundStyle(Theme.muted)
            }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }.padding(.horizontal, 14).padding(.vertical, 12)
    }
}

private struct RepoRow: View {
    @Environment(AppModel.self) private var app
    @State private var hover = false
    var body: some View {
        HStack(spacing: 13) {
            BrandMark(name: .github, size: 24).foregroundStyle(Theme.text).frame(width: 42, height: 42).background(Theme.chip, in: .rect(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 3) {
                Button { app.openExternal(AboutText.link) } label: { Text(AboutText.repo).font(.system(size: 14, weight: .medium)).underline(hover).foregroundStyle(Theme.accentInk).lineLimit(1).truncationMode(.middle) }.buttonStyle(.plain).onHover { hover = $0 }
                Text("代码、安装包、更新说明都在这里。现在只对团队开放，打不开就是还没有权限。").font(.system(size: 12)).foregroundStyle(Theme.muted).lineSpacing(1.5)
            }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            PushButton(title: "复制地址", height: 28) { app.copy(AboutText.link.absoluteString); app.toast("仓库地址已复制") }
            PushButton(title: "打开", kind: .main, height: 28, flat: true) { app.openExternal(AboutText.link) }
        }.padding(.horizontal, 14).padding(.vertical, 12)
    }
}
