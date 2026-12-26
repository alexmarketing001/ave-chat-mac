import SwiftUI
import AppKit

/// 聊天背景：图案 / 渐变 / 纯色 / 自己选的一张图（设置里选）。
/// 图案是自己画的几样小符号（K 线、气泡、折线、纸飞机……），只有线条、很淡，不抢消息的风头。
/// 整个视图只跟「哪一种」和深浅色有关：消息滚动、输入框打字都不会让它重画。
struct ChatWallpaper: View, Equatable {
    /// pattern / gradient / plain / photo:编号（见 WallpaperPhoto）
    let style: String
    /// 只要这一段高度里的图案（上下两头那两条用，见 ChatEdges）；不给就是全部
    var rows: ClosedRange<CGFloat>? = nil
    @Environment(\.colorScheme) private var scheme
    nonisolated static func == (a: ChatWallpaper, b: ChatWallpaper) -> Bool { a.style == b.style && a.rows == b.rows }

    var body: some View {
        let dark = scheme == .dark
        ZStack {
            if let photo = WallpaperPhoto.shared.image(style) {
                // 铺满、多的裁掉；深色里压暗，不然一屏深色中间亮着一片。
                // 只画这一层：底下再垫一层底色的话，盖在顶栏、输入框边上淡出的那一截（ChatEdges）会透出底色，看着是一道白
                Color.clear.overlay { Image(decorative: photo, scale: 1).resizable().interpolation(.medium).scaledToFill().colorMultiply(Color(white: dark ? 0.58 : 1)) }.clipped()
            } else { Theme.wall; switch style {
            case "plain": EmptyView()
            case "gradient":
                LinearGradient(stops: WallpaperArt.gradient(dark: dark), startPoint: .topLeading, endPoint: .bottomTrailing)
                // 再压一层跟着主色走的光晕，换主色时背景也跟着偏一点
                RadialGradient(colors: [Theme.accent.opacity(dark ? 0.16 : 0.12), .clear], center: .topTrailing, startRadius: 0, endRadius: 620)
            default:
                LinearGradient(colors: [Theme.wallInk.opacity(dark ? 0.10 : 0.09), .clear, Theme.good.opacity(dark ? 0.05 : 0.06)], startPoint: .topLeading, endPoint: .bottomTrailing)
                Canvas(rendersAsynchronously: false) { ctx, size in WallpaperArt.draw(&ctx, size, rows: rows, ink: Theme.wallInk.opacity(dark ? 0.20 : 0.17)) }
                    // 画成一张图贴上去：上面的消息怎么滚都不用重算线条
                    .drawingGroup()
            } }
        }
        .accessibilityHidden(true)
    }
}

enum WallpaperArt {
    static let tile: CGFloat = 240

    static func gradient(dark: Bool) -> [Gradient.Stop] {
        func c(_ h: UInt32) -> Color { Color(.sRGB, red: Double(h >> 16 & 255) / 255, green: Double(h >> 8 & 255) / 255, blue: Double(h & 255) / 255) }
        return dark ? [.init(color: c(0x1b1d3d), location: 0), .init(color: c(0x15151d), location: 0.52), .init(color: c(0x10211f), location: 1)]
                    : [.init(color: c(0xdcdffa), location: 0), .init(color: c(0xe9e3f6), location: 0.5), .init(color: c(0xdaeeea), location: 1)]
    }

    /// 每个符号都画在 24×24 的格子里
    static let shapes: [Path] = {
        var out: [Path] = []
        // K 线：一根影线 + 一个实体
        out.append(Path { p in p.move(to: CGPoint(x: 12, y: 2)); p.addLine(to: CGPoint(x: 12, y: 22)); p.addRoundedRect(in: CGRect(x: 8, y: 7, width: 8, height: 10), cornerSize: CGSize(width: 2, height: 2)) })
        // 聊天气泡
        out.append(Path { p in
            p.addRoundedRect(in: CGRect(x: 3, y: 4, width: 18, height: 12.5), cornerSize: CGSize(width: 5, height: 5))
            p.move(to: CGPoint(x: 8, y: 16.5)); p.addLine(to: CGPoint(x: 6.5, y: 21)); p.addLine(to: CGPoint(x: 12.5, y: 16.5))
            p.move(to: CGPoint(x: 8, y: 10.2)); p.addLine(to: CGPoint(x: 16, y: 10.2))
        })
        // 山形：往上走的一个尖
        out.append(Path { p in p.move(to: CGPoint(x: 3, y: 19)); p.addLine(to: CGPoint(x: 12, y: 5)); p.addLine(to: CGPoint(x: 21, y: 19)); p.move(to: CGPoint(x: 8.2, y: 14.5)); p.addLine(to: CGPoint(x: 15.8, y: 14.5)) })
        // 四角星
        out.append(Path { p in
            p.move(to: CGPoint(x: 12, y: 3)); p.addQuadCurve(to: CGPoint(x: 21, y: 12), control: CGPoint(x: 13, y: 11)); p.addQuadCurve(to: CGPoint(x: 12, y: 21), control: CGPoint(x: 13, y: 13))
            p.addQuadCurve(to: CGPoint(x: 3, y: 12), control: CGPoint(x: 11, y: 13)); p.addQuadCurve(to: CGPoint(x: 12, y: 3), control: CGPoint(x: 11, y: 11))
        })
        // 折线：涨上去
        out.append(Path { p in
            p.move(to: CGPoint(x: 2, y: 18)); p.addLine(to: CGPoint(x: 8, y: 11)); p.addLine(to: CGPoint(x: 13, y: 15)); p.addLine(to: CGPoint(x: 21.5, y: 5.5))
            p.move(to: CGPoint(x: 16, y: 5)); p.addLine(to: CGPoint(x: 21.5, y: 5.5)); p.addLine(to: CGPoint(x: 21, y: 11))
        })
        // 币：两个圈
        out.append(Path { p in p.addEllipse(in: CGRect(x: 3.5, y: 3.5, width: 17, height: 17)); p.addEllipse(in: CGRect(x: 9, y: 9, width: 6, height: 6)) })
        // 纸飞机
        out.append(Path { p in
            p.move(to: CGPoint(x: 3, y: 11)); p.addLine(to: CGPoint(x: 21, y: 4)); p.addLine(to: CGPoint(x: 14, y: 21)); p.addLine(to: CGPoint(x: 11, y: 14)); p.closeSubpath()
            p.move(to: CGPoint(x: 11, y: 14)); p.addLine(to: CGPoint(x: 21, y: 4))
        })
        // 井号
        out.append(Path { p in
            p.move(to: CGPoint(x: 9, y: 4)); p.addLine(to: CGPoint(x: 7, y: 20)); p.move(to: CGPoint(x: 17, y: 4)); p.addLine(to: CGPoint(x: 15, y: 20))
            p.move(to: CGPoint(x: 4, y: 9)); p.addLine(to: CGPoint(x: 20.5, y: 9)); p.move(to: CGPoint(x: 3.5, y: 15)); p.addLine(to: CGPoint(x: 20, y: 15))
        })
        // 小圆点、小加号：填空用
        out.append(Path { p in p.addEllipse(in: CGRect(x: 10, y: 10, width: 4, height: 4)) })
        out.append(Path { p in p.move(to: CGPoint(x: 12, y: 8)); p.addLine(to: CGPoint(x: 12, y: 16)); p.move(to: CGPoint(x: 8, y: 12)); p.addLine(to: CGPoint(x: 16, y: 12)) })
        return out
    }()

    /// 一块 240×240 里每个符号放哪：哪一个、中心、转多少度、放多大。位置是手排的，不用随机数，每次画出来都一样
    static let marks: [(shape: Int, x: CGFloat, y: CGFloat, turn: Double, scale: CGFloat)] = [
        (0, 28, 30, -12, 1.0), (1, 92, 24, 8, 1.1), (4, 152, 36, -6, 1.05), (5, 212, 26, 0, 0.9),
        (6, 22, 92, 14, 1.0), (2, 80, 86, -8, 1.1), (3, 136, 96, 20, 0.8), (7, 196, 88, -14, 0.95),
        (5, 42, 152, 0, 0.75), (4, 102, 146, 10, 1.0), (0, 160, 154, 16, 1.1), (1, 218, 148, -10, 1.0),
        (3, 26, 210, 0, 0.85), (6, 88, 206, -18, 1.05), (2, 146, 212, 6, 1.0), (7, 204, 208, 12, 0.9),
        (8, 58, 58, 0, 1), (9, 122, 58, 0, 0.8), (8, 176, 120, 0, 1), (9, 54, 122, 20, 0.8), (8, 118, 180, 0, 1), (9, 184, 182, 0, 0.8), (8, 236, 60, 0, 1), (9, 2, 176, 0, 0.8),
    ]

    static func draw(_ ctx: inout GraphicsContext, _ size: CGSize, rows: ClosedRange<CGFloat>? = nil, ink: Color) {
        let shade = GraphicsContext.Shading.color(ink)
        var y: CGFloat = 0
        while y < size.height + 24 {
            var x: CGFloat = 0
            while x < size.width + 24 {
                for m in marks {
                    // 一个符号连线宽、转角最远到中心外 20 点
                    if let rows, y + m.y + 20 < rows.lowerBound || y + m.y - 20 > rows.upperBound { continue }
                    var c = ctx
                    c.translateBy(x: x + m.x, y: y + m.y); c.rotate(by: .degrees(m.turn)); c.scaleBy(x: m.scale, y: m.scale); c.translateBy(x: -12, y: -12)
                    c.stroke(shapes[m.shape], with: shade, style: StrokeStyle(lineWidth: 1.35 / m.scale, lineCap: .round, lineJoin: .round))
                }
                x += tile
            }
            y += tile
        }
    }
}
