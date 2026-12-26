// 画应用图标：swift packaging/icon.swift 标志.svg 输出.icns
// 和应用运行时画的那个（SettingsKit.swift 的 AppIcon）是同一个样子；这里按系统的图标网格留边：1024 里面占 824
import AppKit
import SwiftUI

let logo = NSImage(contentsOfFile: CommandLine.arguments[1])!, out = CommandLine.arguments[2]
let set = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon-\(UUID().uuidString).iconset")
try! FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!.retagging(with: .sRGB)!
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep); NSGraphicsContext.current!.imageInterpolation = .high
    let c = NSGraphicsContext.current!.cgContext, k = CGFloat(px) / 1024
    c.scaleBy(x: k, y: k)
    let box = CGRect(x: 100, y: 100, width: 824, height: 824), shape = RoundedRectangle(cornerRadius: 185, style: .continuous).path(in: box).cgPath
    c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: -10 * k), blur: 22 * k, color: CGColor(gray: 0, alpha: 0.28)); c.addPath(shape); c.setFillColor(CGColor(srgbRed: 0.3, green: 0.33, blue: 0.9, alpha: 1)); c.fillPath(); c.restoreGState()
    c.saveGState(); c.addPath(shape); c.clip()
    let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [CGColor(srgbRed: 0.36, green: 0.39, blue: 0.95, alpha: 1), CGColor(srgbRed: 0.24, green: 0.27, blue: 0.84, alpha: 1)] as CFArray, locations: nil)!
    c.drawLinearGradient(g, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: []); c.restoreGState()
    let h: CGFloat = 824 * 0.46, w = h * logo.size.width / logo.size.height, at = CGRect(x: 512 - w / 2, y: 512 - h / 2, width: w, height: h)
    c.beginTransparencyLayer(auxiliaryInfo: nil); logo.draw(in: at); c.setBlendMode(.sourceIn); c.setFillColor(.white); c.fill(at); c.endTransparencyLayer()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}
for s in [16, 32, 128, 256, 512] { try! draw(s).write(to: set.appendingPathComponent("icon_\(s)x\(s).png")); try! draw(s * 2).write(to: set.appendingPathComponent("icon_\(s)x\(s)@2x.png")) }
let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil"); p.arguments = ["-c", "icns", set.path, "-o", out]; try! p.run(); p.waitUntilExit()
try? FileManager.default.removeItem(at: set)
exit(p.terminationStatus)
