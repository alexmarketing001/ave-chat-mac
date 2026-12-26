// 画安装窗口的背景：swift packaging/dmg-art.swift 输出.tiff [预览.png 应用.app]
// 尺寸和图标位置要和 dmg-layout.swift 一致。图标下面那块底色是中间调：访达在浅色、深色模式下把名字写成黑的或白的，都看得清
import AppKit
import SwiftUI

let W: CGFloat = 680, H: CGFloat = 520, ink = Color(red: 0.13, green: 0.14, blue: 0.24), soft = Color(red: 0.36, green: 0.38, blue: 0.5), brand = Color(red: 0.27, green: 0.30, blue: 0.87)
struct Step: View {
    let n: Int, title: String, text: String
    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Text("\(n)").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white).frame(width: 20, height: 20).background(brand, in: .circle)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(ink)
                Text(text).font(.system(size: 11.5)).foregroundStyle(soft).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }.frame(width: 194)
    }
}
struct Arrow: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path(); p.move(to: CGPoint(x: r.minX, y: r.midY)); p.addLine(to: CGPoint(x: r.maxX, y: r.midY))
        p.move(to: CGPoint(x: r.maxX - r.height / 2, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.midY)); p.addLine(to: CGPoint(x: r.maxX - r.height / 2, y: r.maxY)); return p
    }
}
struct Art: View {
    var body: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [Color(red: 0.965, green: 0.968, blue: 0.995), Color(red: 0.925, green: 0.932, blue: 0.985)], startPoint: .top, endPoint: .bottom)
            Text("把左边的图标拖到右边的文件夹，就装好了").font(.system(size: 17, weight: .medium)).foregroundStyle(ink).frame(width: W).offset(y: 24)
            RoundedRectangle(cornerRadius: 26, style: .continuous).fill(LinearGradient(colors: [Color(red: 0.56, green: 0.61, blue: 0.94), Color(red: 0.49, green: 0.54, blue: 0.91)], startPoint: .top, endPoint: .bottom))
                .frame(width: W - 56, height: 222).offset(x: 28, y: 64)
            Arrow().stroke(.white, style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round)).frame(width: 84, height: 40).offset(x: W / 2 - 42, y: 146)
            Text("第一次打开时系统会拦一下，放行一次就好").font(.system(size: 13.5, weight: .medium)).foregroundStyle(ink).frame(width: W).offset(y: 306)
            HStack(alignment: .top, spacing: 14) {
                Step(n: 1, title: "先打开一次", text: "系统说无法验证，\n点「完成」，别点移到废纸篓")
                Step(n: 2, title: "去系统设置", text: "打开「隐私与安全性」，\n拉到最下面")
                Step(n: 3, title: "点「仍要打开」", text: "输入电脑密码。\n以后双击就能开")
            }.frame(width: W).offset(y: 340)
        }.frame(width: W, height: H, alignment: .topLeading)
    }
}
/// 预览用：访达会画在上面的那几样
struct Mock: View {
    let app: NSImage, dir: NSImage, label: Color
    func item(_ i: NSImage, _ s: String, _ x: CGFloat) -> some View { VStack(spacing: 4) { Image(nsImage: i).resizable().frame(width: 120, height: 120); Text(s).font(.system(size: 13)).foregroundStyle(label) }.frame(width: 160).position(x: x, y: 180) }
    var body: some View { ZStack(alignment: .topLeading) { Art(); item(app, "Ave 群聊", 180); item(dir, "Applications", 500) }.frame(width: W, height: 452, alignment: .top).clipped() }
}
MainActor.assumeIsolated {
    let a = CommandLine.arguments
    @MainActor func rep(_ v: some View, _ k: CGFloat) -> NSBitmapImageRep { let r = ImageRenderer(content: v.environment(\.colorScheme, .light)); r.scale = k; let b = NSBitmapImageRep(cgImage: r.cgImage!); b.size = NSSize(width: CGFloat(b.pixelsWide) / k, height: CGFloat(b.pixelsHigh) / k); return b }
    // 一份里带普通屏和高清屏两张
    try! NSBitmapImageRep.representationOfImageReps(in: [rep(Art(), 1), rep(Art(), 2)], using: .tiff, properties: [.compressionMethod: NSBitmapImageRep.TIFFCompression.lzw.rawValue])!.write(to: URL(fileURLWithPath: a[1]))
    if a.count > 3 {
        let app = NSWorkspace.shared.icon(forFile: a[3]), dir = NSWorkspace.shared.icon(forFile: "/Applications"); for i in [app, dir] { i.size = NSSize(width: 256, height: 256) }
        try! rep(HStack(spacing: 8) { Mock(app: app, dir: dir, label: .black); Mock(app: app, dir: dir, label: .white) }, 2).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: a[2]))
    }
}
