import SwiftUI
import AppKit
import ChatCore

/// 设置页自己的小部件：一页的骨架、一组白卡、各种行、开关、键帽。
/// 不用系统的 Form：行高、分隔线、组名的位置要和参考的版面一致，Form 调不到

/// 右边一页：顶上居中的标题 + 能滚动的一列内容
struct SettingsScaffold<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(spacing: 0) {
            Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text).frame(maxWidth: .infinity).frame(height: 52)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) { content() }
                    .frame(maxWidth: 640).padding(.horizontal, 28).padding(.top, 4).padding(.bottom, 36).frame(maxWidth: .infinity)
            }
            // 不留系统滚动条的位置：接着鼠标时它会占掉右边一条，内容溢出的页会整体偏左，和上面居中的标题对不上
            .scrollIndicators(.never)
        }.background(Theme.canvas)
    }
}

/// 一组设置：小号灰字的组名 + 白卡（行与行之间细线）+ 卡片下面的说明
struct SettingsSection<Content: View>: View {
    var title = ""
    var tag: Tag? = nil
    var footer = ""
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if !title.isEmpty || tag != nil {
                HStack(spacing: 6) { Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.muted); if let tag { tag } }.padding(.leading, 14)
            }
            VStack(spacing: 0) { _VariadicView.Tree(DividedRows()) { content() } }.clipShape(.rect(cornerRadius: 14)).card()
            if !footer.isEmpty { Text(footer).font(.system(size: 12)).foregroundStyle(Theme.muted).lineSpacing(2).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 14) }
        }
    }
}
/// 在一组的每两行之间画一条细线（左边缩进，和文字对齐）
private struct DividedRows: _VariadicView_MultiViewRoot {
    func body(children: _VariadicView.Children) -> some View {
        let last = children.last?.id
        ForEach(children) { c in
            c
            if c.id != last { Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, 14) }
        }
    }
}

/// 一行：左边名字（可带小标签和一两句说明），右边放开关、当前值、按钮
struct SettingsRow<Trailing: View>: View {
    let title: String
    var detail = ""
    var tag: Tag? = nil
    var tone: Color = Theme.text
    @ViewBuilder var trailing: () -> Trailing
    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) { Text(title).font(.system(size: 13.5)).foregroundStyle(tone); if let tag { tag } }
                if !detail.isEmpty { Text(detail).font(.system(size: 12)).foregroundStyle(Theme.muted).lineSpacing(2).fixedSize(horizontal: false, vertical: true) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            trailing()
        }.padding(.horizontal, 14).padding(.vertical, detail.isEmpty ? 0 : 10).frame(minHeight: 44)
    }
}
extension SettingsRow where Trailing == EmptyView {
    init(title: String, detail: String = "", tag: Tag? = nil, tone: Color = Theme.text) { self.init(title: title, detail: detail, tag: tag, tone: tone) { EmptyView() } }
}

/// 带开关的一行
struct SettingsToggle: View {
    let title: String
    var detail = ""
    var tag: Tag? = nil
    @Binding var isOn: Bool
    var disabled = false
    var body: some View {
        SettingsRow(title: title, detail: detail, tag: tag, tone: disabled ? Theme.muted : Theme.text) {
            Toggle(title, isOn: $isOn).toggleStyle(AveSwitch()).labelsHidden().disabled(disabled)
        }
    }
}

/// 右边是当前值（和箭头）的一行；给了 action 整行能点
struct SettingsValue: View {
    let title: String
    var detail = ""
    var tag: Tag? = nil
    var value = ""
    var chevron = false
    var action: (() -> Void)? = nil
    @State private var hover = false
    var body: some View {
        let row = SettingsRow(title: title, detail: detail, tag: tag) {
            HStack(spacing: 6) {
                if !value.isEmpty { Text(value).font(.system(size: 13)).foregroundStyle(Theme.muted).lineLimit(1) }
                if chevron { Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.faint) }
            }
        }
        if let action {
            Button(action: action) { row.background(hover ? Theme.hover : .clear).contentShape(.rect) }.buttonStyle(.plain).onHover { hover = $0 }
        } else { row }
    }
}

/// 整行是一个动作：字用主色，危险的用红色
struct SettingsAction: View {
    let title: String
    var icon: String? = nil
    var detail = ""
    var danger = false
    var disabled = false
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                if let icon { Image(systemName: icon).font(.system(size: 13, weight: .medium)).frame(width: 18) }
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 13.5))
                    if !detail.isEmpty { Text(detail).font(.system(size: 12)).foregroundStyle(Theme.muted).lineSpacing(2).fixedSize(horizontal: false, vertical: true) }
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(disabled ? Theme.faint : danger ? Theme.crit : Theme.accentInk)
            .padding(.horizontal, 14).padding(.vertical, detail.isEmpty ? 0 : 10).frame(minHeight: 44)
            .background(hover && !disabled ? Theme.hover : .clear).contentShape(.rect)
        }.buttonStyle(.plain).disabled(disabled).onHover { hover = $0 }
    }
}

/// 卡片里的小按钮（「清空」「显示」这类）
struct SmallButton: View {
    let title: String
    var danger = false
    var disabled = false
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 12.5, weight: .medium)).foregroundStyle(disabled ? Theme.faint : danger ? Theme.crit : Theme.accentInk)
                .padding(.horizontal, 11).frame(height: 26).background(hover && !disabled ? Theme.line2 : Theme.chip, in: .capsule).contentShape(.capsule)
        }.buttonStyle(.plain).disabled(disabled).onHover { hover = $0 }
    }
}

/// 两三个选项里选一个（发送键、语言这类）
struct ChoicePills: View {
    let options: [(id: String, name: String)]
    @Binding var selection: String
    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.id) { o in
                let on = o.id == selection
                Button { selection = o.id } label: {
                    Text(o.name).font(.system(size: 12.5, weight: on ? .semibold : .regular)).foregroundStyle(on ? Theme.text : Theme.text2)
                        .padding(.horizontal, 11).frame(height: 24)
                        .background(on ? Theme.card : .clear, in: .rect(cornerRadius: 7)).shadow(color: .black.opacity(on ? 0.10 : 0), radius: 1.5, y: 0.5).contentShape(.rect)
                }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
            }
        }.padding(2).background(Theme.chip, in: .rect(cornerRadius: 9))
    }
}

/// 开关：胶囊形，开着是主色。自己画是为了深浅色、各种主色下都一个样
struct AveSwitch: ToggleStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var still
    func makeBody(configuration c: Configuration) -> some View {
        Button { c.isOn.toggle() } label: {
            Capsule().fill(c.isOn ? Theme.accent : Theme.line2).frame(width: 38, height: 22)
                .overlay(alignment: c.isOn ? .trailing : .leading) { Circle().fill(.white).shadow(color: .black.opacity(0.18), radius: 1.5, y: 0.5).padding(2) }
                .opacity(enabled ? 1 : 0.45)
                .animation(still ? nil : .easeOut(duration: 0.14), value: c.isOn).contentShape(.capsule)
        }
        .buttonStyle(.plain).accessibilityRepresentation { Toggle(isOn: c.$isOn) { c.label } }
    }
}

/// 设置入口左边的圆角彩色小方块
struct IconTile: View {
    let icon: String, color: Color
    var size: CGFloat = 24
    var body: some View {
        Image(systemName: icon).font(.system(size: size * 0.52, weight: .semibold)).foregroundStyle(.white)
            .frame(width: size, height: size).background(color, in: .rect(cornerRadius: size * 0.27))
    }
}

/// 主色圆角方块上的白色 Ave 标志：登录页、关于页用
struct LogoTile: View {
    var size: CGFloat = 72
    var body: some View {
        AveLogo(size: size * 0.42).foregroundStyle(.white).frame(width: size, height: size)
            .background(LinearGradient(colors: [Theme.accent.opacity(0.86), Theme.accent], startPoint: .top, endPoint: .bottom), in: .rect(cornerRadius: size * 0.25))
            .shadow(color: Theme.accent.opacity(0.28), radius: size * 0.14, y: size * 0.07)
            .accessibilityLabel("Ave")
    }
}

/// 键帽
struct KeyCap: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: text.count > 1 ? 11 : 12.5, weight: .medium, design: .rounded)).foregroundStyle(Theme.text2)
            .padding(.horizontal, text.count > 1 ? 6 : 0).frame(minWidth: 24, minHeight: 23)
            .background(Theme.card, in: .rect(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.line2, lineWidth: 1))
            .shadow(color: .black.opacity(0.07), radius: 0, y: 1)
    }
}
/// 一种按法：几个键帽排一排；并列的按法之间写「或」
struct KeyCombo: View {
    let combos: [[String]]
    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(combos.enumerated()), id: \.offset) { i, keys in
                if i > 0 { Text("或").font(.system(size: 11.5)).foregroundStyle(Theme.faint) }
                HStack(spacing: 3) { ForEach(Array(keys.enumerated()), id: \.offset) { _, k in KeyCap(text: k) } }
            }
        }
    }
}

/// 一段说明：带图标的浅色底
struct SettingsNote: View {
    let icon: String, text: String
    var tone: Color = Theme.accentInk, fill: Color = Theme.accentSoft
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).font(.system(size: 14, weight: .medium)).foregroundStyle(tone).frame(width: 18).padding(.top, 1)
            Text(text).font(.system(size: 12.5)).foregroundStyle(Theme.text2).lineSpacing(2.5).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }.padding(.horizontal, 14).padding(.vertical, 11).background(fill, in: .rect(cornerRadius: 12))
    }
}

/// 确认框：画在窗口里的一层（和右键菜单、资料卡一样，不另开系统窗口）。菜单、设置页、登录页都用这一个
struct ConfirmRequest: Identifiable {
    let id = UUID()
    var title: String, detail: String, ok: String, danger: Bool
    var then: () -> Void
}
@MainActor @Observable final class ConfirmCenter {
    static let shared = ConfirmCenter()
    private(set) var current: ConfirmRequest?
    func ask(_ r: ConfirmRequest) { current = r }
    func cancel() { current = nil }
    func accept() { let r = current; current = nil; r?.then() }
}
@MainActor enum Confirm {
    static func ask(_ title: String, _ detail: String, ok: String, danger: Bool = false, then: @escaping () -> Void) {
        ConfirmCenter.shared.ask(ConfirmRequest(title: title, detail: detail, ok: ok, danger: danger, then: then))
    }
}
/// 确认框那一层：压暗整个窗口，中间一张卡片。回车确认，Esc 或点外面取消
struct ConfirmLayer: View {
    private let center = ConfirmCenter.shared
    @Environment(\.accessibilityReduceMotion) private var still
    var body: some View {
        ZStack {
            if let r = center.current {
                Color.black.opacity(0.32).ignoresSafeArea().onTapGesture { center.cancel() }.transition(.opacity)
                VStack(spacing: 0) {
                    Image(systemName: r.danger ? "exclamationmark.triangle.fill" : "questionmark.circle.fill").font(.system(size: 30)).foregroundStyle(r.danger ? Theme.crit : Theme.accent).padding(.bottom, 12)
                    Text(r.title).font(.system(size: 15.5, weight: .semibold)).foregroundStyle(Theme.text).multilineTextAlignment(.center)
                    // 短的一句居中；长的、分段的左对齐，免得最后一行只剩一两个字悬在中间
                    Text(r.detail).font(.system(size: 13)).foregroundStyle(Theme.text2).lineSpacing(3).multilineTextAlignment(r.detail.count > 34 ? .leading : .center).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: r.detail.count > 34 ? .leading : .center).padding(.top, 8)
                    HStack(spacing: 10) {
                        Button { center.cancel() } label: { Text("取消").font(.system(size: 13.5, weight: .medium)).foregroundStyle(Theme.text).frame(maxWidth: .infinity).frame(height: 36).background(Theme.chip, in: .rect(cornerRadius: 10)).contentShape(.rect) }
                            .buttonStyle(.plain).keyboardShortcut(.cancelAction)
                        Button { center.accept() } label: { Text(r.ok).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(.white).frame(maxWidth: .infinity).frame(height: 36).background(r.danger ? Color(red: 0.83, green: 0.26, blue: 0.22) : Theme.accent, in: .rect(cornerRadius: 10)).contentShape(.rect) }
                            .buttonStyle(.plain).keyboardShortcut(.defaultAction)
                    }.padding(.top, 20)
                }
                .padding(.horizontal, 24).padding(.top, 24).padding(.bottom, 20).frame(width: 372)
                .background(Theme.card, in: .rect(cornerRadius: 18)).overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Theme.line2.opacity(0.7), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.25), radius: 30, y: 10)
                .transition(still ? .opacity : .opacity.combined(with: .scale(scale: 0.96)))
                .accessibilityElement(children: .contain).accessibilityAddTraits(.isModal)
            }
        }.animation(.easeOut(duration: 0.14), value: center.current?.id)
    }
}

/// 应用图标：圆角方块上的白色 Ave 标志。只给程序坞用（没有另外的图标文件）
@MainActor enum AppIcon {
    static func image(_ side: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: side, height: side), flipped: false) { r in
            let box = r.insetBy(dx: side * 0.08, dy: side * 0.08)
            let path = NSBezierPath(roundedRect: box, xRadius: box.width * 0.225, yRadius: box.width * 0.225)
            NSGradient(starting: NSColor(srgbRed: 0.36, green: 0.39, blue: 0.95, alpha: 1), ending: NSColor(srgbRed: 0.24, green: 0.27, blue: 0.84, alpha: 1))?.draw(in: path, angle: -90)
            guard let logo = AveLogo.image, logo.size.height > 0 else { return true }
            let h = box.height * 0.46, w = h * logo.size.width / logo.size.height
            let at = NSRect(x: box.midX - w / 2, y: box.midY - h / 2, width: w, height: h)
            // 标志是单色模板图：先画上去，再只在它的形状里填白
            let white = NSImage(size: at.size, flipped: false) { rr in logo.draw(in: rr); NSColor.white.set(); rr.fill(using: .sourceIn); return true }
            white.draw(in: at)
            return true
        }
    }
}
