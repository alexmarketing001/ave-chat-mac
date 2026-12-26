import SwiftUI
import AppKit

/// 消息正文用哪种字：系统（苹方）、圆体、宋体。只换消息里的字，按钮、列表、标题还是系统的
enum TextFace {
    static let key = "look.font"
    static let all: [(id: String, name: String)] = [("system", "系统"), ("round", "圆体"), ("song", "宋体")]
    @MainActor static func current(_ s: AppSettings) -> String { let f = s.extra[key] ?? "system"; return all.contains { $0.id == f } ? f : "system" }
    /// 现在用的是哪种。和主色、字号一样是全局的：AppShell 在设置变了以后整页重画
    nonisolated(unsafe) static var now = "system"

    static func font(_ size: CGFloat, _ face: String = now) -> Font { face == "song" ? Font(nsFont(size, face: face) as CTFont) : .system(size: size, design: face == "round" ? .rounded : .default) }
    nonisolated(unsafe) private static var made: [String: NSFont] = [:]   // 只在主线程上用
    /// 同一种字的 AppKit 写法：老系统上量每一行在哪用
    static func nsFont(_ size: CGFloat, weight: NSFont.Weight = .regular, face: String = now) -> NSFont {
        let plain = NSFont.systemFont(ofSize: size, weight: weight)
        guard face != "system" else { return plain }
        let k = "\(face)|\(size)|\(weight.rawValue)"
        if let f = made[k] { return f }
        // 整个用宋体，英文也是它自己的：拿系统的衬线体打头、汉字再指到宋体的话，全角标点会各宽出半个字
        let named = face == "song" ? NSFont(name: weight.rawValue > NSFont.Weight.regular.rawValue ? "STSongti-SC-Bold" : "STSongti-SC-Regular", size: size) : nil
        let f = named ?? plain.fontDescriptor.withDesign(face == "round" ? .rounded : .serif).flatMap { NSFont(descriptor: $0, size: size) } ?? plain
        made[k] = f; return f
    }
}
