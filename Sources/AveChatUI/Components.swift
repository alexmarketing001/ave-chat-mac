import SwiftUI
import AppKit
import ChatCore

/// 各页共用的小部件。样子统一在这里改
extension View {
    /// 浮在聊天背景上的半透明底（顶栏、输入框、菜单、标签栏都用它）
    func glass<S: InsettableShape>(_ shape: S, shadow: Bool = true) -> some View {
        background(.regularMaterial, in: shape).overlay(shape.strokeBorder(Theme.line2.opacity(0.7), lineWidth: 0.5).allowsHitTesting(false)).shadow(color: .black.opacity(shadow ? 0.10 : 0), radius: 10, y: 3)
    }
    /// 设置页、资料页里一组一组的白卡
    func card() -> some View { background(Theme.card, in: .rect(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.line, lineWidth: 0.5)) }
}

/// 圆形图标按钮
struct IconButton: View {
    let icon: String, help: String
    var size: CGFloat = 32, active = false
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) { Image(systemName: icon).font(.system(size: size * 0.47, weight: .medium)).foregroundStyle(active ? Theme.accent : Theme.text2).frame(width: size, height: size).background(hover ? Theme.hover : .clear, in: .circle).contentShape(.circle) }
            .buttonStyle(.plain).onHover { hover = $0 }.help(help).accessibilityLabel(help)
    }
}

/// 小标签：「仅本机」「演示」「群主」这些
struct Tag: View {
    let text: String
    var tone: Color = Theme.muted, fill: Color = Theme.chip
    var body: some View { Text(text).font(.system(size: 10.5, weight: .medium)).foregroundStyle(tone).padding(.horizontal, 5).frame(height: 16).background(fill, in: .rect(cornerRadius: 4)) }
    static var local: Tag { Tag(text: "仅本机") }
    static var demo: Tag { Tag(text: "演示", tone: Theme.warn, fill: Theme.warnSoft) }
    static func role(_ r: String) -> Tag? { r == "Owner" ? Tag(text: "群主", tone: Theme.warn, fill: Theme.warnSoft) : r == "Admin" ? Tag(text: "管理员", tone: Theme.accentInk, fill: Theme.accentSoft) : nil }
}

/// 未读数
struct Badge: View {
    let count: Int
    var muted = false, onAccent = false
    var body: some View {
        Text(count > 99 ? "99+" : "\(count)").font(.system(size: 11, weight: .semibold).monospacedDigit()).foregroundStyle(onAccent ? Theme.accentSolid : .white)
            .padding(.horizontal, 5.5).frame(minWidth: 19, minHeight: 19).background(onAccent ? .white : muted ? Theme.faint : Theme.accentSolid, in: .capsule).accessibilityLabel("\(count) 条未读")
    }
}

/// 没内容时中间的一句话
struct EmptyNote: View {
    let icon: String, title: String
    var detail = ""
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 30, weight: .light)).foregroundStyle(Theme.faint)
            Text(title).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.text2)
            if !detail.isEmpty { Text(detail).font(.system(size: 12.5)).foregroundStyle(Theme.muted).multilineTextAlignment(.center) }
        }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 一个人的头像：按账号取昵称、头像地址
struct PersonAvatar: View {
    @Environment(AppModel.self) private var app
    let uid: String
    var name = "", url = "", size: CGFloat = 36
    var body: some View {
        let p = app.store.people[uid]
        Avatar(name: app.name(of: uid, fallback: name), key: uid, path: app.store.mediaPath(url.isEmpty ? (p?.avatarURL ?? "") : url), size: size)
    }
}
