import SwiftUI
import AppKit
import ChatCore

/// 各页共用的小部件。样子统一在这里改；玻璃、图标按钮、带字的按钮、分段切换在 Glass.swift
extension View {
    /// 设置页、资料页里一组一组的白卡
    func card(_ radius: CGFloat = 14) -> some View { background(Theme.card, in: .rect(cornerRadius: radius)).overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(Theme.line, lineWidth: 0.5)) }
}

/// 小标签：「仅本机」「演示」「群主」这些
struct Tag: View {
    let text: String
    var tone: Color = Theme.muted, fill: Color = Theme.chip
    var body: some View { Text(text).font(.system(size: 10.5, weight: .regular)).foregroundStyle(tone).padding(.horizontal, 5).frame(height: 16).background(fill, in: .rect(cornerRadius: 4)) }
    static var local: Tag { Tag(text: "仅本机") }
    static var demo: Tag { Tag(text: "演示", tone: Theme.warn, fill: Theme.warnSoft) }
    static func role(_ r: String) -> Tag? { r == "Owner" ? Tag(text: "群主", tone: Theme.warn, fill: Theme.warnSoft) : r == "Admin" ? Tag(text: "管理员", tone: Theme.accentInk, fill: Theme.accentSoft) : nil }
}

extension View {
    /// 浮在会话列表上面的小块（撤销条、断线圆钮）：玻璃里垫半层底色，后面的头像、字滚过去时上面的字还看得清
    @ViewBuilder func floorPlate<S: InsettableShape>(_ shape: S) -> some View {
        if GlassLook.native { glass(shape, tint: Theme.card.opacity(0.5), rim: true).glassFollowsLook() } else { glass(shape, rim: true) }
    }
    /// 角标里的数变了：一位一位滚过去，框跟着变宽变窄。
    /// 外面套 drawingGroup：不套的话滚的每一帧，系统都把那一帧大小的字各存一份，要攒到二三十 MB 才清。先留 4 点再画，滚出上下边的那一点不被切掉
    func rolls(_ n: Int) -> some View {
        contentTransition(Motion.reduced ? .opacity : .numericText(value: Double(min(n, 100)))).animation(Motion.reduced ? .easeOut(duration: Motion.Time.fade) : .spring(duration: 0.4, bounce: 0), value: min(n, 100))
            .padding(4).drawingGroup().padding(-4)
    }
    /// 角标出来、没了：从一半大小长出来，缩回一半再没
    @MainActor func badgePops() -> some View { transition(.asymmetric(insertion: Motion.appear(.scale(scale: Motion.scale(0.5))), removal: Motion.appear(.scale(scale: Motion.scale(0.5))).animation(.easeOut(duration: Motion.reduced ? Motion.Time.fade : 0.2)))) }
}

/// 未读数
struct Badge: View {
    let count: Int
    var muted = false, onAccent = false
    var body: some View {
        Text(count > 99 ? "99+" : "\(count)").font(.system(size: 11, weight: .medium).monospacedDigit()).foregroundStyle(onAccent ? Theme.accentSolid : .white).rolls(count)
            .padding(.horizontal, 5.5).frame(minWidth: 19, minHeight: 19).background(onAccent ? .white : muted ? Theme.faint : Theme.accentSolid, in: .capsule).accessibilityLabel("\(count) 条未读")
    }
}

/// 没内容时中间的一句话
struct EmptyNote: View {
    let icon: String, title: String
    var detail = ""
    /// 只剩一列头像时放不下字：留一个图标，字在鼠标停上去的提示里
    @Environment(\.listSlim) private var slim
    var body: some View {
        if slim { Image(systemName: icon).font(.system(size: 24, weight: .light)).foregroundStyle(Theme.faint).help(title).accessibilityLabel(title).frame(maxWidth: .infinity, maxHeight: .infinity) } else { full }
    }
    private var full: some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 30, weight: .light)).foregroundStyle(Theme.faint)
            Text(title).font(.system(size: 14, weight: .regular)).foregroundStyle(Theme.text2)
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
