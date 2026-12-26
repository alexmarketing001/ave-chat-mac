import Testing
import SwiftUI
import AppKit
import ChatCore
@testable import AveChatUI

/// 为了快改过的几处：省掉的是白做的活，结果得和原来一样
@MainActor @Suite(.serialized) struct 省下来的活不改结果 {
    @Test func 记住停在哪个会话_照样存_但不让界面重画() {
        let name = "ave.perf.\(UUID().uuidString)", d = UserDefaults(suiteName: name)!; defer { d.removePersistentDomain(forName: name) }
        let s = AppSettings(d); s.setFlag("dockBadge", false)
        final class Hits { var n = 0 }
        let hits = Hits()
        withObservationTracking { _ = s.flag("dockBadge") } onChange: { MainActor.assumeIsolated { hits.n += 1 } }
        s.jot("lastChat", "g1"); #expect(hits.n == 0, "没有界面照着它画，不该通知")
        #expect(s.extra["lastChat"] == "g1")
        let again = AppSettings(d); #expect(again.extra["lastChat"] == "g1" && again.flag("dockBadge", true) == false, "重开还在，别的开关没被冲掉")
        s.setFlag("dockBadge", true); #expect(hits.n == 1, "真的开关照样通知")
    }
    /// 上下两头那两条只画自己那一段，要和整块背景上同一段一模一样，不然边上看得出接缝
    @Test func 只画一段的背景和整块的对得上() throws {
        let size = CGSize(width: 620, height: 700)
        func draw(_ rows: ClosedRange<CGFloat>?, _ style: String) throws -> NSBitmapImageRep {
            let r = ImageRenderer(content: ChatWallpaper(style: style, rows: rows).frame(width: size.width, height: size.height)); r.scale = 1
            return NSBitmapImageRep(cgImage: try #require(r.cgImage))
        }
        for style in ["pattern", "gradient", "plain"] {
            let whole = try draw(nil, style)
            for rows: ClosedRange<CGFloat> in [0...96, 560...700] {
                let part = try draw(rows, style); var worst = 0.0
                for y in stride(from: Int(rows.lowerBound), to: Int(rows.upperBound), by: 1) { for x in stride(from: 0, to: Int(size.width), by: 3) {
                    guard let a = whole.colorAt(x: x, y: y), let b = part.colorAt(x: x, y: y) else { continue }
                    worst = max(worst, abs(a.redComponent - b.redComponent), abs(a.greenComponent - b.greenComponent), abs(a.blueComponent - b.blueComponent))
                } }
                // 渐变里系统自己会抖一两级颜色，同一张画两遍也有这么多；一根线条差几十级
                #expect(worst * 255 <= 2.5, "\(style) \(rows) 最多差 \(worst * 255) 级")
            }
        }
    }
}
