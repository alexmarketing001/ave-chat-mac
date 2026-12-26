import SwiftUI
import AppKit
import ChatCore

/// 几样小的：程序坞角标怎么算、带箭头的气泡提示、打字符脸换成表情、省电

/// 程序坞图标上的数。默认和以前一样：数有未读的会话，免打扰的也算
enum DockBadge {
    static let messages = "notify.badgeMessages", muted = "notify.badgeMuted"
    /// messages：数消息条数，不是会话数；muted：免打扰的也算进去。手动标的「未读」没有条数，算 1
    static func count(_ groups: [ChatGroup], marks: Set<String>, quiet: Set<String>, messages: Bool, muted: Bool, unread: (ChatGroup) -> Int) -> Int {
        groups.reduce(0) { sum, g in
            if !muted, quiet.contains(g.id) { return sum }
            let n = unread(g); return sum + (n > 0 ? (messages ? n : 1) : marks.contains(g.id) ? 1 : 0)
        }
    }
    @MainActor static func count(_ app: AppModel) -> Int {
        let s = app.settings
        return count(app.store.groups, marks: app.local.data.unreadMarks, quiet: app.local.data.mutedChats, messages: s.flag(messages), muted: s.flag(muted, true)) { app.store.unread($0) }
    }
    /// 图标上写的字；关着、没有未读时是 nil
    @MainActor static func text(_ app: AppModel) -> String? { app.settings.flag("dockBadge", true) ? text(count(app)) : nil }
    static func text(_ n: Int) -> String? { n <= 0 ? nil : n > 9999 ? "9999+" : "\(n)" }
}

/// 省电：平时会自己动的都停下来。动图停在第一帧、滑动和弹簧换成直接到位；功能一样不少
@MainActor enum PowerSave {
    static let key = "power.save"
    static let changed = Notification.Name("ave.powerSave")
    private(set) static var on = false
    static func follow(_ s: AppSettings) {
        let v = s.flag(key)
        guard v != on else { return }
        on = v; NotificationCenter.default.post(name: changed, object: nil)
    }
}
/// 挂在窗口最外面：设置一变就跟着变。走系统「减弱动态效果」那条路，各处原来怎么变现在就怎么变
struct PowerSaveHook: ViewModifier {
    let settings: AppSettings
    func body(content: Content) -> some View {
        let on = settings.flag(PowerSave.key)
        content.transformEnvironment(\._accessibilityReduceMotion) { if on { $0 = true } }
            .onChange(of: on, initial: true) { PowerSave.follow(settings) }
    }
}

/// 打 :) 换成表情：前面是开头或空白，后面打了空格、换行，或者直接发出去时才换。换完马上 ⌘Z 能换回来
enum Emoticon {
    static let key = "emoji.fromText"
    static let table: [String: String] = [
        ":)": "🙂", ":-)": "🙂", ":D": "😃", ":-D": "😃", ";)": "😉", ";-)": "😉", ":(": "🙁", ":-(": "🙁", ":'(": "😢", ":P": "😛", ":-P": "😛", ":p": "😛", ":-p": "😛",
        ":O": "😮", ":-O": "😮", ":o": "😮", ":-o": "😮", ":*": "😘", ":-*": "😘", "B)": "😎", "B-)": "😎", ":|": "😐", ":-|": "😐", ":/": "😕", ":-/": "😕", ">:(": "😠", "<3": "❤️", "</3": "💔", "XD": "😆",
    ]
    private static let longest = table.keys.map(\.utf16.count).max() ?? 0
    /// 到 end 为止的最后一个词是不是字符脸。回它的位置和换成什么
    static func find(in s: String, before end: Int) -> (range: NSRange, emoji: String)? {
        let ns = s as NSString
        guard end > 0, end <= ns.length else { return nil }
        var i = end
        while i > 0, end - i <= longest {
            if let c = Unicode.Scalar(ns.character(at: i - 1)), CharacterSet.whitespacesAndNewlines.contains(c) { break }
            i -= 1
        }
        guard end > i, end - i <= longest, let e = table[ns.substring(with: NSRange(location: i, length: end - i))] else { return nil }
        return (NSRange(location: i, length: end - i), e)
    }
    /// 发出去之前：最后那个后面没有空格，也换
    static func finish(_ s: String) -> String { find(in: s, before: (s as NSString).length).map { (s as NSString).replacingCharacters(in: $0.range, with: $0.emoji) } ?? s }
}

/// 带箭头的气泡提示：指着一个按钮说一句话，过 3 秒自己收，点一下马上收
struct TipBubble: View {
    let text: String
    static let corner: CGFloat = 10, arrow: CGFloat = 8, stay = 3.0, time = 0.2, wide: CGFloat = 260
    /// 尖角离右边多远
    var tail: CGFloat = 20
    var body: some View {
        Text(text).font(.system(size: 12.5)).foregroundStyle(.white).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12).padding(.vertical, 8).padding(.bottom, Self.arrow)
            .background { TipShape(corner: Self.corner, arrow: Self.arrow, tail: tail).fill(Color(white: 0.13).opacity(0.94)) }
            .shadow(color: .black.opacity(0.18), radius: 8, y: 2)
    }
}
struct TipShape: Shape {
    let corner: CGFloat, arrow: CGFloat, tail: CGFloat
    func path(in r: CGRect) -> Path {
        let box = CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height - arrow), x = min(max(r.maxX - tail, box.minX + corner + arrow), box.maxX - corner - arrow)
        var t = Path()
        // 两边稍微往里收、尖上磨圆一点
        t.move(to: CGPoint(x: x - arrow, y: box.maxY - 1)); t.addLine(to: CGPoint(x: x - arrow, y: box.maxY))
        t.addLine(to: CGPoint(x: x - 1.6, y: r.maxY - 1.4)); t.addQuadCurve(to: CGPoint(x: x + 1.6, y: r.maxY - 1.4), control: CGPoint(x: x, y: r.maxY + 0.6))
        t.addLine(to: CGPoint(x: x + arrow, y: box.maxY)); t.addLine(to: CGPoint(x: x + arrow, y: box.maxY - 1)); t.closeSubpath()
        return Path(roundedRect: box, cornerRadius: corner, style: .continuous).union(t)
    }
}
extension View {
    /// 在这个东西的上方指着它说一句。text 设成 nil 就收；同一句再设一次从头计时要先换掉
    /// stale：说的事已经不成立了（比如字删够了），马上收，不等三秒
    func tip(_ text: Binding<String?>, tail: CGFloat = 20, stale: Bool = false) -> some View { modifier(TipHost(text: text, tail: tail)).onChange(of: stale) { _, s in if s { text.wrappedValue = nil } } }
}
private struct TipHost: ViewModifier {
    @Binding var text: String?
    let tail: CGFloat
    func body(content: Content) -> some View {
        content.overlay(alignment: .topTrailing) {
            ZStack(alignment: .bottomTrailing) {
                if let t = text {
                    // 宽按字来，最宽 260；不占按钮自己的地方
                    TipBubble(text: t, tail: tail).frame(maxWidth: TipBubble.wide, alignment: .trailing).fixedSize(horizontal: t.count < 20, vertical: true).onTapGesture { text = nil }
                        .task(id: t) { try? await Task.sleep(for: .seconds(TipBubble.stay)); if !Task.isCancelled { text = nil } }
                        .transition(Motion.reduced ? .opacity : .scale(scale: 0.8, anchor: UnitPoint(x: 0.9, y: 1)).combined(with: .opacity))
                        .accessibilityAddTraits(.isStaticText)
                }
            }.frame(width: TipBubble.wide, height: 0, alignment: .bottomTrailing).offset(y: -4).animation(.easeOut(duration: TipBubble.time), value: text)
        }
        .onChange(of: text) { _, t in if let t { NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [.announcement: t, .priority: NSAccessibilityPriorityLevel.high.rawValue]) } }
    }
}
