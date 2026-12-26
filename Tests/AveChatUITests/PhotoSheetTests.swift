import Testing
import AppKit
import SwiftUI
@testable import AveChatUI

@MainActor @Suite(.serialized) struct 发图前的预览窗 {
    /// 左红右蓝的一张图。clear：带透明
    private func png(_ w: Int, _ h: Int) -> Data {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w / 2, height: h))
        c.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)); c.fill(CGRect(x: w / 2, y: 0, width: w - w / 2, height: h))
        return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
    }
    /// 左上角为原点的一点是什么颜色
    private func at(_ i: CGImage, _ x: Int, _ y: Int) -> (r: Int, g: Int, b: Int) { let c = NSBitmapImageRep(cgImage: i).colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!; return (Int(c.redComponent * 255 + 0.5), Int(c.greenComponent * 255 + 0.5), Int(c.blueComponent * 255 + 0.5)) }
    private func red(_ c: (r: Int, g: Int, b: Int)) -> Bool { c.r > 200 && c.b < 60 && c.g < 60 }
    private func blue(_ c: (r: Int, g: Int, b: Int)) -> Bool { c.b > 200 && c.r < 60 && c.g < 60 }

    // ---- 改图 ----
    @Test func 往左转_左边到了下面() {
        let i = PhotoEdit.turned(PhotoEdit.open(png(200, 100))!, 1)!
        #expect(i.width == 100 && i.height == 200 && blue(at(i, 50, 20)) && red(at(i, 50, 180)))
        #expect(PhotoEdit.turned(i, 4)! === i && PhotoEdit.turned(i, -1)!.width == 200)
    }
    @Test func 裁出来的就是框里那一块() {
        let i = PhotoEdit.cropped(PhotoEdit.open(png(200, 100))!, CGRect(x: 0.5, y: 0.2, width: 0.4, height: 0.5))!
        #expect(i.width == 80 && i.height == 50 && blue(at(i, 2, 2)))
        #expect(PhotoEdit.cropped(i, CGRect(x: 2, y: 2, width: 1, height: 1)) == nil)
    }
    @Test func 画的一笔落在对的位置_上下不颠倒() {
        let i = PhotoEdit.painted(PhotoEdit.open(png(200, 100))!, [.init(color: 0x00ff00, width: 0.05, points: [CGPoint(x: 0.1, y: 0.2), CGPoint(x: 0.9, y: 0.2)])])!
        let on = at(i, 100, 20), off = at(i, 40, 80); #expect(on.g > 200 && on.r < 60 && red(off))
        // 点一下也有一个点
        let dot = PhotoEdit.painted(PhotoEdit.open(png(200, 100))!, [.init(color: 0x00ff00, width: 0.05, points: [CGPoint(x: 0.25, y: 0.5)])])!; #expect(at(dot, 50, 50).g > 200)
    }
    @Test func 什么都没改就不存新的_改了带着原来那张() throws {
        let d = png(200, 100); #expect(PhotoEdit.apply(d) == nil && PhotoEdit.apply(d, turns: 4, crop: CropBox.whole) == nil)
        let old = try #require(PendingImage.make(d, name: "示例.png")), a = try #require(PhotoEdit.apply(d, turns: 1)), one = try #require(old.edited(a))
        let b = try #require(PhotoEdit.apply(one.data, crop: CGRect(x: 0, y: 0, width: 1, height: 0.5))), two = try #require(one.edited(b))
        #expect(old.restored == nil && one.restored == old && two.restored == old && one.id != old.id && one.name == "示例.png", "改几次都能回到最初那张")
        #expect(one.aspect == 0.5 && old.edited(Data([1, 2, 3])) == nil)
        #expect(!PhotoEdit.moving(d))
    }

    // ---- 裁剪框 ----
    @Test func 抓着角_边_中间() {
        let b = CGRect(x: 100, y: 100, width: 200, height: 100)
        #expect(CropBox.grip(CGPoint(x: 104, y: 96), b) == .init(left: true, top: true) && CropBox.grip(CGPoint(x: 300, y: 150), b) == .init(right: true))
        #expect(CropBox.grip(CGPoint(x: 200, y: 150), b)?.move == true && CropBox.grip(CGPoint(x: 50, y: 150), b) == nil)
    }
    @Test func 拖不出图外_也缩不没() {
        let r = CGRect(x: 0.2, y: 0.2, width: 0.5, height: 0.5)
        #expect(CropBox.drag(r, .init(), CGSize(width: 5, height: -5)) == CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5))
        let s = CropBox.drag(r, .init(right: true, bottom: true), CGSize(width: -3, height: 3)); #expect(abs(s.width - CropBox.least) < 1e-9 && abs(s.maxY - 1) < 1e-9 && s.minX == 0.2)
    }
    @Test func 定了比例_一直是这个比例_对角不动() {
        let r = CropBox.fit(0.5); #expect(r == CGRect(x: 0.25, y: 0, width: 0.5, height: 1))
        for d in [CGSize(width: 0.1, height: 0), CGSize(width: -0.3, height: 0.2), CGSize(width: 2, height: 2)] {
            let s = CropBox.drag(CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.4), .init(right: true, bottom: true), d, ratio: 0.5)
            #expect(abs(s.width / s.height - 0.5) < 1e-6 && abs(s.minX - 0.1) < 1e-9 && abs(s.minY - 0.1) < 1e-9 && s.maxX <= 1.0001 && s.maxY <= 1.0001)
        }
        // 转四次回到原处
        var t = CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4); let first = t; for _ in 0..<4 { t = CropBox.turned(t) }
        #expect(abs(t.minX - first.minX) < 1e-9 && abs(t.minY - first.minY) < 1e-9 && abs(t.width - first.width) < 1e-9)
    }

    // ---- 拼图和排序 ----
    @Test func 拼图_每行铺满_不重叠_放得下工具条() {
        let shapes: [CGFloat] = [1.5, 0.6, 1, 3, 0.2, 1, 1.3, 0.9, 1.7]
        for n in 1...9 {
            #expect(PhotoMosaic.rows(n).reduce(0, +) == n && PhotoMosaic.rows(n).allSatisfy { (1...3).contains($0) })
            let l = PhotoMosaic.layout(Array(shapes.prefix(n)), width: PhotoGrid.room)
            #expect(l.frames.count == n && l.frames.allSatisfy { $0.width >= 90 && $0.height >= 46 && $0.minX >= 0 && $0.maxX <= PhotoGrid.room + 0.01 })
            for i in 0..<n { for j in 0..<i { #expect(!l.frames[i].insetBy(dx: 0.5, dy: 0.5).intersects(l.frames[j])) } }
            #expect(abs(l.frames.map(\.maxY).max()! - l.height) < 0.01)
        }
        #expect(PhotoMosaic.layout([], width: 296).height == 0)
    }
    @Test func 拖到谁上面就排到谁那里_没离开之前不来回换() {
        let a = UUID(), b = UUID(), c = UUID(), f = [CGRect(x: 0, y: 0, width: 100, height: 100), CGRect(x: 100, y: 0, width: 100, height: 100), CGRect(x: 200, y: 0, width: 100, height: 100)]
        let one = PhotoGrid.moved([a, b, c], a, frames: f, p: CGPoint(x: 250, y: 50), passed: nil); #expect(one.order == [b, c, a])
        // 换完以后鼠标底下是自己
        let two = PhotoGrid.moved(one.order, a, frames: f, p: CGPoint(x: 250, y: 50), passed: one.over); #expect(two.order == one.order && two.over == nil)
        // 大小不一样，换完鼠标还压着刚换过的那张：不换回去
        let still = PhotoGrid.moved([b, a, c], a, frames: f, p: CGPoint(x: 50, y: 50), passed: b); #expect(still.order == [b, a, c] && still.over == b)
        #expect(PhotoGrid.moved([a, b, c], a, frames: f, p: CGPoint(x: 900, y: 50), passed: b).over == nil)
        #expect(PhotoGrid.small(CGSize(width: 296, height: 148)) == CGSize(width: 150, height: 75) && PhotoGrid.small(CGSize(width: 90, height: 60)) == CGSize(width: 90, height: 60))
    }

    // ---- 和输入框是同一份 ----
    @Test func 打开_不抢别的面板_关掉不丢图() async throws {
        let app = await ComposerStand.ready(), id = try #require(app.store.selected), d = ComposerMemory.draft(id, store: app.store)
        PhotoDesk.show(app); #expect(app.ui.sheet == nil, "没有图不开")
        d.images = [try #require(PendingImage.make(png(20, 20), name: "a.png"))]
        app.ui.sheet = .about; PhotoDesk.show(app); #expect(app.ui.sheet == .about); app.ui.sheet = nil
        PhotoDesk.show(app); #expect(app.ui.sheet == .photos(chat: id)); app.ui.sheet = nil; #expect(d.images.count == 1, "关掉不丢图")
    }
    @Test func 发送_空的和超字数的不发_草稿还在() async throws {
        let app = await ComposerStand.ready(), id = try #require(app.store.selected), d = ComposerMemory.draft(id, store: app.store)
        app.store.drafts[id] = "  \n"; #expect(!ComposerSend.go(id, d, app))
        let long = String(repeating: "字", count: 3000 + 9000); app.store.drafts[id] = long
        #expect(!ComposerSend.go(id, d, app) && app.store.drafts[id] == long && app.ui.toast?.contains("超了") == true)
        app.store.drafts[id] = "你好"; #expect(!ComposerSend.go("不是这个群", d, app) && app.store.drafts[id] == "你好")
        #expect(ComposerSend.go(id, d, app)); #expect(await ComposerStand.until { app.store.drafts[id] == "" })
    }
    @Test func 正在改图时_Esc先回拼图() {
        let desk = PhotoDesk(); desk.editing = .init(id: UUID(), tool: .crop)
        #expect(desk.back() && desk.editing == nil && !desk.back(), "再按一次才轮到关窗")
    }
    @Test func 说明框外面给多高都只占字的高度_字多了封顶() {
        func high(_ h: CGFloat) -> CGFloat {
            let v = NSHostingView(rootView: VStack(spacing: 0) { FieldCap { Color.clear.frame(minHeight: h, maxHeight: h) }; Spacer(minLength: 0) }.frame(width: 200))
            return v.fittingSize.height
        }
        #expect(high(24) == 24)
        let r = NSHostingController(rootView: FieldCap { Color.clear.frame(minHeight: 10, idealHeight: 24, maxHeight: 900) })
        #expect(r.sizeThatFits(in: CGSize(width: 200, height: 700)).height == FieldCap.most)
    }
}
