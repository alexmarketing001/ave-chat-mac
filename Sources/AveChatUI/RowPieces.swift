import SwiftUI
import AppKit
import ChatCore

/// 不套气泡的内容：图片、视频、贴纸。stamp：压在右下角的时间
struct MediaPiece: View {
    let piece: Piece, ctx: PieceContext
    var stamp: Stamp? = nil
    var corner: CGFloat = 14
    /// 拼在相册里的一格（见 AlbumGrid）：四个角各多圆由外面定，多大也由外面给（给多大就填多大）
    struct Cell { var corners: RectangleCornerRadii }
    var cell: Cell? = nil
    @Environment(AppModel.self) private var app
    private var store: ChatStore { app.store }

    var body: some View {
        switch piece {
        case let .image(thumb, full, w, h, small):
            picture(thumb, RowStyle.fit(w, h, maxWidth: ctx.inPanel ? 240 : 300, maxHeight: ctx.inPanel ? 260 : 340), help: "点开看大图", label: "图片", small: small) {
                if let f = store.mediaPath(full) { app.ui.viewer = MediaGallery.viewing(ctx, thumb: store.mediaPath(thumb), full: f, app) } else { app.toast("这张图片的地址不在允许的范围里，打不开") }
            }
        case let .video(cover, url, w, h, seconds, bytes):
            let own = RowStyle.fit(w, h, maxWidth: ctx.inPanel ? 240 : 300, maxHeight: ctx.inPanel ? 260 : 340, fallback: CGSize(width: 220, height: 140)), tag = Self.videoTag(seconds, bytes, roomy: cell == nil && own.width >= 150)
            picture(cover, own, help: "播放视频", label: "视频") {
                if let f = store.mediaPath(url, kind: .video) { app.ui.viewer = MediaGallery.viewing(ctx, thumb: store.mediaPath(cover), full: f, app) } else { app.toast("这个视频的地址不在允许的范围里，打不开") }
            }
            .overlay { Image(systemName: "play.fill").font(.system(size: 20)).foregroundStyle(.white).offset(x: 1.5).frame(width: 48, height: 48).background(.black.opacity(0.46), in: .circle).overlay { if let p = store.mediaPath(cover) { MediaRing(path: p, side: 48, around: true).id(p) } }.scaleEffect(cell == nil ? 1 : 0.75).allowsHitTesting(false) }
            .overlay(alignment: .topLeading) { if !tag.isEmpty { Text(tag).font(.system(size: 11).monospacedDigit()).foregroundStyle(.white).padding(.horizontal, 6).frame(height: 18).background(RowStyle.onMedia, in: .capsule).padding(7).allowsHitTesting(false) } }
        case let .sticker(url, w, h):
            let size = RowStyle.fit(w, h, maxWidth: 128, maxHeight: 128, fallback: CGSize(width: 120, height: 120))
            RemoteImage(path: store.mediaPath(url), fill: false, animated: true, ringed: true) { StickerWait(path: store.mediaPath(url)) }
                .frame(width: size.width, height: size.height)
                .overlay(alignment: .bottomTrailing) { stamp }.accessibilityLabel("表情包")
        default: EmptyView()
        }
    }
    /// 视频左上角的字：多长、多大。整段取完才能放，点之前先知道要等多少；地方小就只写多长
    static func videoTag(_ seconds: Int, _ bytes: Int, roomy: Bool) -> String {
        [seconds > 0 ? PieceFormat.clock(seconds) : "", roomy && bytes > 0 ? PieceFormat.size(bytes) : ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }
    /// 点开的大图从这里飞出来、关掉飞回来
    private var spot: String? {
        if ctx.seq > 0 { return Viewing.spot(chat: ctx.chat, seq: ctx.seq, piece: ctx.index) }
        switch piece {
        case let .image(_, full, _, _, _): return store.mediaPath(full).map(Viewing.spot(full:))
        case let .video(_, url, _, _, _, _): return store.mediaPath(url, kind: .video).map(Viewing.spot(full:))
        default: return nil
        }
    }
    private func placeholder(_ icon: String, _ text: String) -> some View {
        ZStack { Theme.chip; VStack(spacing: 4) { Image(systemName: icon).font(.system(size: 20, weight: .light)); Text(text).font(.system(size: 11)) }.foregroundStyle(Theme.faint) }
    }
    /// 按消息里带的宽高先占好位置，图片晚到时列表不跳
    private func picture(_ url: String, _ own: CGSize, help: String, label: String, small: String = "", _ tap: @escaping () -> Void) -> some View {
        let shape = UnevenRoundedRectangle(cornerRadii: cell?.corners ?? .init(topLeading: corner, bottomLeading: corner, bottomTrailing: corner, topTrailing: corner))
        let path = store.mediaPath(url), video = label == "视频"
        let face = Button(action: tap) {
            // 图没到之前：有小图就垫糊的，没有就是一块底色；地址不能取的才写上是什么
            RemoteImage(path: path, ringed: true) { SoftBase(path: store.mediaPath(small), main: path) { if path == nil { placeholder(video ? "film" : "photo", label) } else { Theme.chip } } }
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity).clipShape(shape).flies(spot, corner: cell == nil ? corner : AlbumGrid.inner)
                .overlay(shape.strokeBorder(Color.black.opacity(0.06), lineWidth: 0.5))
                .overlay(alignment: .bottomTrailing) { stamp.padding(6) }
                .contentShape(shape)
        }.buttonStyle(.plain).help(help).accessibilityLabel(label)
            .overlay { if let path, !video { MediaRing(path: path, side: cell == nil ? LoadRing.big : LoadRing.small).id(path) } }
        return Group { if cell == nil { FitCells(size: own, frames: [CGRect(origin: .zero, size: own)]) { face } } else { face } }
    }
}

/// 气泡里的一段。trailing：接在文字最后、给时间留位置的那段看不见的字
struct PieceView: View {
    let piece: Piece, ctx: PieceContext
    var trailing: Text? = nil
    @Environment(AppModel.self) private var app

    var body: some View {
        switch piece {
        case let .text(s): RichTextView(text: s, trailing: trailing)
        case .image, .video, .sticker: MediaPiece(piece: piece, ctx: ctx, corner: 10)
        case let .voice(url, seconds): VoiceBar(url: url, seconds: seconds, mine: ctx.mine)
        case let .file(name, size, _): FileCard(name: name, size: size)
        case let .location(title, la, lo): LocationCard(title: title, latitude: la, longitude: lo)
        case let .token(c): TokenCardView(card: c)
        case let .redPacket(c): RedPacketView(card: c, boxed: !ctx.onRed)
        case let .live(c): LiveCardView(card: c)
        case let .group(c): GroupCardView(card: c)
        case let .dapp(c): DappCardView(card: c)
        case let .template(c): TemplateCardView(card: c)
        case let .relay(c): RelayCardView(card: c, ctx: ctx)
        case let .card(kind, title, detail):
            CardFrame {
                CardHead(title: title.isEmpty ? kind : title, kind: kind) { EmptyView() }
                if !detail.isEmpty { Text(detail).font(.system(size: 12.5).monospacedDigit()).foregroundStyle(Theme.text2) }
            }
        case let .tip(s): Text(s).font(.system(size: 12)).foregroundStyle(Theme.muted)
        case .unknown: (trailing.map { Text("\(Text(piece.summary))\($0)") } ?? Text(piece.summary)).font(TextFace.font(Theme.textSize)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// ---- 卡片共用的小部件 ----

/// 卡片在气泡里固定宽，不跟着别的内容变
struct CardFrame<Content: View>: View {
    var width: CGFloat = 244
    @ViewBuilder let content: () -> Content
    var body: some View { VStack(alignment: .leading, spacing: 7, content: content).frame(width: width, alignment: .leading).padding(.vertical, 2) }
}

/// 卡片头：图标（取不到图就是名字的第一个字）+ 名字 + 名字下面一行小字 + 右上角的种类
struct CardHead<Sub: View>: View {
    let title: String
    var kind = ""
    var logo: String? = nil
    var logoKey = ""
    @ViewBuilder let sub: () -> Sub
    @Environment(AppModel.self) private var app
    var body: some View {
        HStack(alignment: .center, spacing: 9) {
            if let logo { Avatar(name: title, key: logoKey.isEmpty ? title : logoKey, path: app.store.mediaPath(logo), size: 34) }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 14.5, weight: .medium)).foregroundStyle(Theme.text).lineLimit(2)
                sub()
            }
            Spacer(minLength: 6)
            if !kind.isEmpty { Text(kind).font(.system(size: 11)).foregroundStyle(Theme.faint).fixedSize() }
        }
    }
}

struct ToneTag: View {
    let text: String
    var tone = Tone.plain
    var body: some View { let c = RowStyle.tone(tone); Tag(text: text, tone: c.ink, fill: c.fill) }
}

private func small(_ s: String) -> Text { Text(s).font(.system(size: 12)).foregroundStyle(Theme.muted) }

/// 文件：图标 + 名字 + 大小。中转只管图片、视频、语音，文件还取不下来
struct FileCard: View {
    let name: String, size: Int
    @Environment(AppModel.self) private var app
    var body: some View {
        Button { app.demoOnly("下载文件") } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 18, weight: .medium)).foregroundStyle(.white).frame(width: 40, height: 40).background(Theme.accent, in: .rect(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 2) {
                    Text(name.isEmpty ? "文件" : name).font(.system(size: 13.5, weight: .medium)).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.middle)
                    HStack(spacing: 5) { small(PieceFormat.size(size)); Tag.demo }
                }
            }.frame(maxWidth: 236, alignment: .leading).contentShape(.rect)
        }.buttonStyle(.plain).help("文件还不能在这里打开（演示）")
    }
    private var icon: String {
        switch (name as NSString).pathExtension.lowercased() {
        case "pdf": return "doc.richtext.fill"
        case "zip", "rar", "7z": return "doc.zipper"
        case "xls", "xlsx", "csv": return "tablecells.fill"
        case "png", "jpg", "jpeg", "gif", "webp": return "photo.fill"
        default: return "doc.fill"
        }
    }
}

struct LocationCard: View {
    let title: String, latitude: Double?, longitude: Double?
    @Environment(AppModel.self) private var app
    var body: some View {
        Button { app.demoOnly("看地图") } label: {
            HStack(spacing: 10) {
                Image(systemName: "mappin.and.ellipse").font(.system(size: 17, weight: .medium)).foregroundStyle(.white).frame(width: 40, height: 40).background(Theme.good, in: .rect(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title.isEmpty ? "位置" : title).font(.system(size: 13.5, weight: .regular)).foregroundStyle(Theme.text).lineLimit(2)
                    if let latitude, let longitude { Text(String(format: "%.5f, %.5f", latitude, longitude)).font(.system(size: 11.5).monospacedDigit()).foregroundStyle(Theme.muted) }
                }
            }.frame(maxWidth: 236, alignment: .leading).contentShape(.rect)
        }.buttonStyle(.plain).help("位置（演示：还不能打开地图）")
    }
}

/// 代币 / 股票：符号、链、价格、24 小时涨跌（涨绿跌红）、市值、风险。点一下复制合约
struct TokenCardView: View {
    let card: TokenCard
    @Environment(AppModel.self) private var app
    var body: some View {
        Button {
            if card.address.isEmpty { app.toast("这张卡片没有带合约地址") } else { app.copy(card.address); app.toast("已复制合约地址") }
        } label: {
            CardFrame {
                CardHead(title: card.name.isEmpty ? (card.stock ? "股票" : "代币") : card.name, kind: card.stock ? "股票" : "代币", logo: card.logo, logoKey: card.address + card.name) { if !card.chain.isEmpty { small(card.chain) } }
                if !card.price.isEmpty || card.change != nil {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        if !card.price.isEmpty { Text(card.price).font(.system(size: 18, weight: .medium).monospacedDigit()).foregroundStyle(Theme.text).lineLimit(1).minimumScaleFactor(0.7).layoutPriority(1) }
                        if let ch = card.change {
                            let c = ch > 0 ? Theme.good : ch < 0 ? Theme.crit : Theme.muted
                            Text(card.changeText).font(.system(size: 12.5, weight: .medium).monospacedDigit()).foregroundStyle(c).fixedSize().padding(.horizontal, 5).frame(height: 19).background(c.opacity(0.13), in: .rect(cornerRadius: 5))
                            small("24 小时").lineLimit(1).fixedSize()
                        }
                    }
                }
                if !card.marketCap.isEmpty || !card.risk.isEmpty {
                    HStack(spacing: 6) {
                        if !card.marketCap.isEmpty { small("市值"); Text(card.marketCap).font(.system(size: 12.5, weight: .regular).monospacedDigit()).foregroundStyle(Theme.text2) }
                        Spacer(minLength: 4)
                        if !card.risk.isEmpty { ToneTag(text: card.risk, tone: card.riskTone) }
                    }
                }
            }.contentShape(.rect)
        }.buttonStyle(.plain).help(card.address.isEmpty ? "" : "点一下复制合约地址")
    }
}

/// 红包：整个气泡是红的（底色在 MessageBody 里画），这里是里面的字。领红包没有接口，点了说明是演示
struct RedPacketView: View {
    let card: RedPacketCard
    /// 不在红色气泡里（合并转发的面板、和别的内容混在一条里）：自己带红底
    var boxed = false
    @Environment(AppModel.self) private var app
    var body: some View {
        Button { app.demoOnly("领红包") } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    // 红包的样子：金色的封口，不用表情符号
                    ZStack { RoundedRectangle(cornerRadius: 6).fill(RowStyle.gold); Circle().fill(RowStyle.packetDeep).frame(width: 13, height: 13); Circle().fill(RowStyle.gold).frame(width: 6, height: 6) }.frame(width: 32, height: 40)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(card.greeting.isEmpty ? "红包" : card.greeting).font(.system(size: 15, weight: .medium)).foregroundStyle(.white).lineLimit(2)
                        Text([card.symbol, card.chain].filter { !$0.isEmpty }.joined(separator: " · ")).font(.system(size: 12).monospacedDigit()).foregroundStyle(.white.opacity(0.85))
                    }
                }
                Rectangle().fill(.white.opacity(0.22)).frame(height: 0.5)
                HStack(spacing: 6) {
                    Text(card.kind).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.85))
                    Text("演示").font(.system(size: 10.5, weight: .regular)).foregroundStyle(.white).padding(.horizontal, 5).frame(height: 16).background(.white.opacity(0.2), in: .rect(cornerRadius: 4))
                }
            }.frame(width: 220, alignment: .leading).padding(.vertical, 2)
            .padding(boxed ? 10 : 0).background(boxed ? AnyShapeStyle(LinearGradient(colors: [RowStyle.packet, RowStyle.packetDeep], startPoint: .top, endPoint: .bottom)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 12))
            .contentShape(.rect)
        }.buttonStyle(.plain).help("领红包要在 App 里（演示）")
    }
}

struct LiveCardView: View {
    let card: LiveCard
    @Environment(AppModel.self) private var app
    var body: some View {
        Button { app.demoOnly(card.voice ? "进语聊房" : "进直播间") } label: {
            CardFrame {
                CardHead(title: card.title.isEmpty ? (card.voice ? "语聊房" : "直播") : card.title, kind: card.voice ? "语聊房" : "直播", logo: card.hostAvatar, logoKey: card.host) { if !card.host.isEmpty { small("主播 \(card.host)") } }
                HStack(spacing: 6) {
                    switch card.status {
                    case "live": HStack(spacing: 4) { Circle().fill(Theme.crit).frame(width: 7, height: 7); Text("直播中").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.crit) }
                    case "scheduled": ToneTag(text: "预约", tone: .accent); if card.startAt > 0 { small("开播 " + RowTime.full(card.startAt / 1000) + " " + RowTime.zone) }
                    case "": EmptyView()
                    default: ToneTag(text: card.status)
                    }
                    Spacer(minLength: 0)
                }
                if card.hasPassword || !card.hold.isEmpty {
                    HStack(spacing: 8) {
                        if card.hasPassword { Label("需要密码", systemImage: "lock.fill").font(.system(size: 11.5)).foregroundStyle(Theme.muted) }
                        if !card.hold.isEmpty { small("持币门槛 \(card.hold)") }
                    }
                }
            }.contentShape(.rect)
        }.buttonStyle(.plain).help("直播要在 App 里看（演示）")
    }
}

struct GroupCardView: View {
    let card: GroupCard
    @Environment(AppModel.self) private var app
    var body: some View {
        Button { app.demoOnly("加入社群") } label: {
            CardFrame {
                CardHead(title: card.name, kind: "社群名片", logo: card.avatar, logoKey: card.name) { if card.official { ToneTag(text: "官方", tone: .accent) } }
                if !card.intro.isEmpty { Text(card.intro).font(.system(size: 12.5)).foregroundStyle(Theme.text2).lineLimit(3) }
                HStack(spacing: 8) {
                    if let n = card.members { small("\(n) 位群成员") }
                    if !card.join.isEmpty { small(card.join) }
                }
            }.contentShape(.rect)
        }.buttonStyle(.plain).help("加入社群要在 App 里（演示）")
    }
}

struct DappCardView: View {
    let card: DappCard
    @Environment(AppModel.self) private var app
    var body: some View {
        Button { if let u = URL(string: card.url), !card.url.isEmpty { app.openExternal(u) } else { app.toast("这张卡片没有带网址") } } label: {
            CardFrame {
                CardHead(title: card.name, kind: "DApp", logo: card.logo, logoKey: card.name) { if !card.domain.isEmpty, card.domain != card.name { small(card.domain) } }
                if !card.intro.isEmpty { Text(card.intro).font(.system(size: 12.5)).foregroundStyle(Theme.text2).lineLimit(3) }
                if !card.category.isEmpty || !card.chains.isEmpty {
                    HStack(spacing: 6) { if !card.category.isEmpty { ToneTag(text: card.category) }; if !card.chains.isEmpty { small("支持 " + card.chains.joined(separator: " / ")).lineLimit(1) } }
                }
            }.contentShape(.rect)
        }.buttonStyle(.plain).help(card.url.isEmpty ? "" : "在浏览器里打开 \(card.url)")
    }
}

/// 模板卡片（交易信号等）：横幅图、徽标、标题、正文、明细行、标签、按钮
struct TemplateCardView: View {
    let card: TemplateCard
    @Environment(AppModel.self) private var app
    /// 过没过期是画的时候现看的：过期那一刻这个数会变，靠它重算（见 rowExtra）
    @Environment(\.rowExtra) private var extra
    var body: some View {
        let _ = extra
        CardFrame(width: 260) {
            if let path = app.store.mediaPath(card.banner) {
                let size = RowStyle.fit(card.bannerWidth, card.bannerHeight, maxWidth: 260, maxHeight: 150, fallback: CGSize(width: 260, height: 110))
                RemoteImage(path: path) { Theme.chip }.frame(width: 260, height: size.height).clipShape(.rect(cornerRadius: 8))
            }
            if !card.badges.isEmpty || !card.title.isEmpty {
                Flow(spacing: 5) {
                    ForEach(Array(card.badges.enumerated()), id: \.offset) { ToneTag(text: $0.element.text, tone: $0.element.tone) }
                    if !card.title.isEmpty { Text(card.title).font(.system(size: 14.5, weight: .medium)).foregroundStyle(Theme.text).lineLimit(2) }
                }
            }
            if !card.body.isEmpty { Text(card.body).font(.system(size: 13)).foregroundStyle(Theme.text2).lineLimit(12).fixedSize(horizontal: false, vertical: true) }
            if !card.rows.isEmpty {
                VStack(spacing: 4) {
                    ForEach(Array(card.rows.prefix(12).enumerated()), id: \.offset) { r in
                        HStack(alignment: .firstTextBaseline) { small(r.element.label).lineLimit(1); Spacer(minLength: 8); Text(r.element.value).font(.system(size: 12.5, weight: .regular).monospacedDigit()).foregroundStyle(Theme.text).lineLimit(1) }
                    }
                }.padding(8).background(Theme.chip.opacity(0.6), in: .rect(cornerRadius: 8))
            }
            if !card.tags.isEmpty { Flow(spacing: 5) { ForEach(Array(card.tags.prefix(8).enumerated()), id: \.offset) { ToneTag(text: $0.element) } } }
            if !card.buttons.isEmpty || expired {
                Flow(spacing: 6) {
                    ForEach(Array(card.buttons.prefix(4).enumerated()), id: \.offset) { b in
                        let live = !b.element.url.isEmpty
                        Button { if let u = URL(string: b.element.url), live { app.openExternal(u) } else { app.toast("这个按钮要在 App 里点") } } label: {
                            Text(b.element.text).font(.system(size: 12, weight: .regular)).foregroundStyle(live ? Theme.accentInk : Theme.muted).padding(.horizontal, 9).frame(height: 24).background(live ? Theme.accentSoft : Theme.chip, in: .capsule)
                        }.buttonStyle(.plain).help(live ? "在浏览器里打开" : "要在 App 里点")
                    }
                    if expired { small("已失效") }
                }
            }
        }
    }
    private var expired: Bool { card.expiresAt > 0 && card.expiresAt < Date().timeIntervalSince1970 * 1000 }
}

/// 合并转发：标题 + 前几行摘要，点了在面板里看全部
struct RelayCardView: View {
    let card: RelayCard, ctx: PieceContext
    @Environment(AppModel.self) private var app
    var body: some View {
        Button { let page = RowPanelState.Page.relay(card, chat: ctx.chat); if ctx.inPanel { RowPanelState.shared.push(page) } else { RowPanelState.shared.open(page) } } label: {
            VStack(alignment: .leading, spacing: 5) {
                Text(card.title.isEmpty ? "聊天记录" : card.title).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.text).lineLimit(2)
                let lines = card.preview(3)
                if lines.isEmpty { small(card.truncated ? "套得太深了，里面的不再展开" : "没有内容") }
                ForEach(Array(lines.enumerated()), id: \.offset) { Text($0.element).font(.system(size: 12.5)).foregroundStyle(Theme.text2).lineLimit(1) }
                Rectangle().fill(Theme.line2).frame(height: 0.5).padding(.top, 2)
                HStack(spacing: 4) { small("合并转发" + (card.count > 0 ? " · \(card.count) 条" : "")); Spacer(minLength: 4); Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.faint) }
            }.frame(width: 236, alignment: .leading).padding(.vertical, 2).contentShape(.rect)
        }.buttonStyle(.plain).help("点开看里面的消息")
    }
}

/// 卡片、面板里要写的完整时间（按这台电脑的时区）
enum RowTime {
    private static let f: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "zh_CN"); f.dateFormat = "M/d HH:mm"; return f }()
    static func full(_ seconds: Double) -> String { seconds > 0 ? f.string(from: Date(timeIntervalSince1970: seconds)) : "" }
    /// 这台电脑的时区：UTC+8、UTC-3:30
    static var zone: String { let m = TimeZone.current.secondsFromGMT() / 60, a = abs(m); return "UTC\(m < 0 ? "-" : "+")\(a / 60)" + (a % 60 == 0 ? "" : String(format: ":%02d", a % 60)) }
}
