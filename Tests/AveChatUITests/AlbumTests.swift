import AppKit
import SwiftUI
import Testing
@testable import ChatCore
@testable import AveChatUI

private func pic(_ w: Double, _ h: Double) -> Piece { .image(thumb: "https://demo.rich.my-imcloud.com/fake/a.png", full: "https://demo.rich.my-imcloud.com/fake/a.png", width: w, height: h) }

@Suite struct 相册怎么拼 {
    private let sets: [[CGFloat]] = [[1.5, 1.5], [0.6, 0.6], [2.2, 0.5], [1.6, 0.67, 1], [0.6, 1.5, 1.5], [1, 1, 1], [1.6, 0.67, 1, 1.5], [0.56, 1.5, 1.2, 1], [1.7, 1.7, 1.7, 1.7, 1.7], Array(repeating: 0.7, count: 6), Array(repeating: 1.5, count: 10), [1, 2, 0.5, 1.3, 0.8, 1, 1.9], [4, 0.1, 1]]
    @Test func 不重叠_不出界_缝都是四点_不会特别小() {
        for r in sets {
            let g = AlbumGrid(r); #expect(g.cells.count == r.count)
            #expect(g.size.width == AlbumGrid.side && g.size.height <= AlbumGrid.side + 1, "\(r)：\(g.size)")
            for (i, c) in g.cells.enumerated() {
                #expect(c.frame.width >= AlbumGrid.least - 1 && c.frame.height >= 50, "\(r) 第 \(i) 张 \(c.frame)")
                #expect(CGRect(origin: .zero, size: g.size).contains(c.frame))
                for d in g.cells[(i + 1)...] { #expect(c.frame.insetBy(dx: -1.9, dy: -1.9).intersection(d.frame.insetBy(dx: -1.9, dy: -1.9)).isEmpty, "\(r)：两张挨得太近") }
            }
            // 缝以外都盖住了
            let area = g.cells.reduce(0) { $0 + $1.frame.width * $1.frame.height }
            #expect(area > g.size.width * g.size.height * 0.9, "\(r)：中间空了一块")
        }
    }
    @Test func 整块的四个角圆_里面的小() {
        for r in sets {
            let c = AlbumGrid(r).cells
            for k in [\AlbumGrid.Cell.tl, \.tr, \.bl, \.br] { #expect(c.filter { $0[keyPath: k] }.count == 1, "\(r)：每个角正好归一张") }
        }
        let k = AlbumGrid([1.5, 1.5]).cells[0].corners(14); #expect(k.topLeading == 14 && k.bottomTrailing == AlbumGrid.inner || k.bottomLeading == AlbumGrid.inner)
    }
    @Test func 两张横的上下放_两张竖的左右放_头一张竖的放左边() {
        let a = AlbumGrid([1.7, 1.7]).cells.map(\.frame); #expect(a[0].minX == a[1].minX && a[1].minY > a[0].maxY)
        let b = AlbumGrid([0.6, 0.6]).cells.map(\.frame); #expect(b[0].minY == b[1].minY && b[1].minX > b[0].maxX)
        let c = AlbumGrid([0.6, 1.5, 1.5]); #expect(c.cells[0].frame.height == c.size.height && c.cells[1].frame.minX == c.cells[2].frame.minX)
        let d = AlbumGrid([1.6, 1, 1]).cells.map(\.frame); #expect(d[0].width == AlbumGrid.side && d[1].minY == d[2].minY, "头一张横的占满上面一行")
    }
    @Test func 没带宽高也排得出来() {
        let g = AlbumGrid([.nan, 0, -3]); #expect(g.cells.count == 3 && g.cells.allSatisfy { $0.frame.width > 0 && $0.frame.height > 0 && $0.frame.width.isFinite })
        #expect(AlbumGrid([]).cells.isEmpty)
    }
    @Test func 哪几段拼到一起() {
        let p = pic(4, 3), t = Piece.text("好")
        #expect(AlbumRun.make([p]) == [.one(0)])
        #expect(AlbumRun.make([p, p, p]) == [.album(0..<3)])
        #expect(AlbumRun.make([t, p, p, t, p]) == [.one(0), .album(1..<3), .one(3), .one(4)])
        #expect(AlbumRun.make(Array(repeating: p, count: 12)) == [.album(0..<10), .album(10..<12)])
        #expect(AlbumRun.make(Array(repeating: p, count: 11)) == [.album(0..<9), .album(9..<11)], "不剩一张孤零零的")
    }
}

@MainActor @Suite struct 相册画出来 {
    @Test func 好几张图的消息只有一块高_不是一张接一张() throws {
        setenv("AVE_CHAT_DO", "", 1); setenv("AVE_CHAT_LIVE", "0", 1)
        let app = AppModel()
        func tall(_ n: Int) throws -> CGFloat {
            let one = #"{"MsgType":"TIMImageElem","MsgContent":{"ImageInfoArray":[{"URL":"https://demo.rich.my-imcloud.com/fake/a_1200x800.png","Type":1,"Width":1200,"Height":800}]}}"#
            let m = ChatMessage(try JSONValue(data: Data(#"{"msg_seq":1,"sender_user_id":"b","sender_nickname":"甲","sent_at":5,"body":[\#(Array(repeating: one, count: n).joined(separator: ","))]}"#.utf8)))
            let h = NSHostingView(rootView: RowView(row: .message(m, mine: false, joined: false, time: "12:00", atMe: false), chat: "g").environment(app).environment(\.imageLoader, app.loader).frame(width: 560))
            return h.fittingSize.height
        }
        let one = try tall(1), four = try tall(4)
        #expect(one > 150 && four < AlbumGrid.side + 80 && four > one, "一张 \(one)，四张 \(four)")
    }
}
