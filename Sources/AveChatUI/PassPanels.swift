import SwiftUI
import AppKit
import ChatCore

/// 密码锁看得见的几样：锁屏、设 / 改 / 关密码的面板、「隐私与安全」里的那一段。怎么锁、怎么验见 PassLock.swift

/// 面板在做哪一样
public enum PassStep: String, Sendable { case set, change, off }

// ---- 密码框 ----
/// 输密码的一格。圆点由系统画，输入法、剪贴板拿不到里面的字
struct PassField: View {
    let hint: String
    @Binding var text: String
    var height: CGFloat = 38
    var disabled = false
    var submit: () -> Void = {}
    @FocusState.Binding var focus: PassField.Spot?
    let spot: Spot
    enum Spot: Hashable { case old, new, again }
    var body: some View {
        let on = focus == spot
        SecureField("", text: $text, prompt: Text(hint).foregroundStyle(Theme.faint)).textFieldStyle(.plain).font(.system(size: 14)).foregroundStyle(Theme.text)
            .focused($focus, equals: spot).onSubmit(submit).disabled(disabled).accessibilityLabel(hint)
            .padding(.horizontal, 14).frame(height: height)
            .background(Theme.card.opacity(GlassLook.native ? 0.72 : 1), in: .rect(cornerRadius: height / 2, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: height / 2, style: .continuous).strokeBorder(on ? Theme.accent.opacity(0.75) : Theme.line2, lineWidth: on ? 1.5 : 1).allowsHitTesting(false) }
            .contentShape(.rect(cornerRadius: height / 2)).onTapGesture { focus = spot }
            .animation(Motion.small, value: on)
    }
}

/// 输错了左右抖一下：±5 点、0.3 秒。开了「减弱动态效果」不抖，只看下面那句话
struct PassShake: ViewModifier {
    let count: Int
    static let reach: CGFloat = 5, time = 0.3
    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: CGFloat(0), trigger: count) { v, x in v.offset(x: x) } keyframes: { _ in
            KeyframeTrack(\.self) {
                let r = Motion.shift(Self.reach), t = Self.time / 6
                LinearKeyframe(-r, duration: t); LinearKeyframe(r, duration: t); LinearKeyframe(-r, duration: t); LinearKeyframe(r, duration: t); LinearKeyframe(-r / 2, duration: t); LinearKeyframe(0, duration: t)
            }
        }
    }
}

/// 密码框下面那句：哪里不对，或者还要等几秒。只有在等的时候才一秒走一下
struct PassNote: View {
    let lock: PassLock
    var extra = ""
    /// 从要等变成不用等的那一刻
    var ready: () -> Void = {}
    var body: some View {
        Group {
            if lock.wait() > 0 {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    let n = lock.wait()
                    Text(n > 0 ? "连着输错 \(PassLock.most) 次，\(n) 秒后再试" : "可以再试了").monospacedDigit().onChange(of: n == 0) { _, z in if z { ready() } }
                }
            } else { Text(extra.isEmpty ? lock.note : extra) }
        }
        .font(.system(size: 12.5)).foregroundStyle(Theme.crit).multilineTextAlignment(.center).lineLimit(2).frame(minHeight: 18)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

// ---- 锁屏 ----
/// 锁着时里面的主界面整个拆掉，不是盖住：窗口里、读屏里都没有群名和消息
struct LockGate<Content: View>: View {
    let lock: PassLock
    @ViewBuilder let content: () -> Content
    var body: some View {
        FillLayout {
            if !lock.locked { content().transition(.identity) }
            // 锁上要立刻盖住，不带动画；打开时淡掉
            if lock.locked { LockScreen().transition(.asymmetric(insertion: .identity, removal: .opacity)).zIndex(1) }
        }
    }
}
/// 给多大就填多大，几层叠着。和 ZStack 的差别是不去问里面要多大：窗口每排一次版都会从最外面问起，
/// 用 ZStack 的话，敲一个字也要把整个界面的大小、对齐多量两遍
struct FillLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions(by: CGSize(width: 1180, height: 780)) }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) { for v in subviews { v.place(at: CGPoint(x: b.midX, y: b.midY), anchor: .center, proposal: ProposedViewSize(b.size)) } }
    func explicitAlignment(of guide: HorizontalAlignment, in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGFloat? { nil }
    func explicitAlignment(of guide: VerticalAlignment, in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGFloat? { nil }
}

struct LockScreen: View {
    @Environment(AppModel.self) private var app
    @State private var word = ""
    /// 等完了 30 秒，把框重新点亮
    @State private var turn = 0
    @FocusState private var focus: PassField.Spot?
    var body: some View {
        let lock = app.lock, _ = turn, waiting = lock.wait() > 0, off = waiting || lock.leaving
        ZStack {
            LoginWall()
            VStack(spacing: 0) {
                LogoTile(size: 68)
                Text("已锁定").font(.system(size: 21, weight: .medium)).foregroundStyle(Theme.text).padding(.top, 16).accessibilityAddTraits(.isHeader)
                Text(lock.leaving ? "正在退出登录、清掉本机数据…" : "输入密码，接着用 Ave 群聊").font(.system(size: 13)).foregroundStyle(Theme.muted).padding(.top, 6)
                HStack(spacing: 8) {
                    PassField(hint: "密码", text: $word, height: 40, disabled: off, submit: go, focus: $focus, spot: .old)
                    Button(action: go) {
                        ZStack {
                            if lock.busy || lock.leaving { ProgressView().controlSize(.small) } else { Image(systemName: "arrow.right").font(.system(size: 15, weight: .semibold)).foregroundStyle(word.isEmpty || off ? Theme.faint : .white) }
                        }
                        .frame(width: 40, height: 40).background(word.isEmpty || off || lock.busy ? Theme.chip : Theme.accentSolid, in: .circle).contentShape(.circle)
                    }
                    .buttonStyle(.press(0.92)).disabled(word.isEmpty || off || lock.busy).help("解锁").accessibilityLabel("解锁").animation(Motion.small, value: word.isEmpty)
                }.modifier(PassShake(count: lock.shakes)).padding(.top, 22)
                PassNote(lock: lock) { turn += 1; focus = .old }.padding(.top, 8)
                if lock.touch, lock.hasFinger {
                    PushButton(title: "用触控 ID 解锁", icon: "touchid", height: 34, wide: true, disabled: lock.leaving) { Task { await lock.press() } }.padding(.top, 8)
                }
                Button("忘记密码？") { app.forgetPass() }.buttonStyle(.press).font(.system(size: 12.5)).foregroundStyle(Theme.accentInk).disabled(lock.leaving).padding(.top, 14)
            }
            .padding(.horizontal, 34).padding(.top, 34).padding(.bottom, 24).frame(maxWidth: 344).loginCard()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay { ConfirmLayer() }
        .onAppear { lock.look(); DispatchQueue.main.async { focus = .old } }
        .onChange(of: word) { _, w in if !w.isEmpty { lock.hush() } }
        // 切回这个窗口：光标直接在密码框里；开了触控 ID 就问一次
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in focus = .old; Task { await lock.press(auto: true) } }
    }
    private func go() {
        let w = word; guard !w.isEmpty, !app.lock.busy else { return }
        Task { await app.lock.unlock(w); if app.lock.locked { word = ""; turn += 1; focus = .old } }
    }
}

// ---- 设、改、关 ----
struct PassPanel: View {
    let step: PassStep
    @Environment(AppModel.self) private var app
    @Environment(\.closeSheet) private var close
    @State private var old = ""
    @State private var new = ""
    @State private var again = ""
    @State private var wrong = ""
    /// 等完了 30 秒，把框重新点亮；没过关的次数，跟着抖
    @State private var turn = 0
    @State private var slips = 0
    @FocusState private var focus: PassField.Spot?
    private var title: String { switch step { case .set: "设置密码锁"; case .change: "修改密码"; case .off: "关闭密码锁" } }
    var body: some View {
        let lock = app.lock, _ = turn, waiting = step != .set && lock.wait() > 0
        VStack(spacing: 0) {
            SheetHead(title: title, local: true)
            VStack(spacing: 10) {
                if step != .set { PassField(hint: "现在的密码", text: $old, disabled: waiting, submit: { step == .off ? go() : (focus = .new) }, focus: $focus, spot: .old) }
                if step != .off {
                    PassField(hint: step == .set ? "密码（至少 \(PassLock.least) 位）" : "新密码（至少 \(PassLock.least) 位）", text: $new, submit: { focus = .again }, focus: $focus, spot: .new)
                    PassField(hint: "再输一次", text: $again, submit: go, focus: $focus, spot: .again)
                }
            }.modifier(PassShake(count: lock.shakes + slips))
            PassNote(lock: lock, extra: wrong) { turn += 1 }.padding(.vertical, 6)
            if step != .off {
                Text("密码只存在这台电脑的钥匙串里，而且存的不是密码本身，忘了没法找回：只能退出登录、清掉这台电脑上的数据，再重新登录。")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted).lineSpacing(3).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 14)
            }
            PushButton(title: step == .set ? "打开密码锁" : step == .change ? "改成新密码" : "关闭", kind: step == .off ? .danger : .main, height: 36, wide: true, disabled: lock.busy || waiting, action: go)
        }
        .padding(.horizontal, 24).padding(.bottom, 22).sheetWidth(360).sheetBase()
        .onAppear { lock.hush(); DispatchQueue.main.async { focus = step == .set ? .new : .old } }
        .onChange(of: old + "\n" + new + "\n" + again) { wrong = ""; lock.hush() }
    }
    private func go() {
        let lock = app.lock
        guard !lock.busy else { return }
        if step != .off, let f = PassLock.flaw(new, again: again) { fail(f, new.count < PassLock.least ? .new : .again); return }
        if step != .set, old.isEmpty { fail("先输入现在的密码", .old); return }
        Task {
            if step != .set {
                guard await lock.check(old) else { old = ""; focus = .old; return }
            }
            if step == .off {
                guard lock.remove() else { wrong = "没能从钥匙串里删掉，密码锁还开着，请再试一次"; return }
                close(); app.toast("密码锁已关闭")
            } else {
                guard await lock.put(new) else { wrong = "没能存进钥匙串，请再试一次"; return }
                close(); app.toast(step == .set ? "密码锁已打开，按 ⌃⌘L 马上锁上" : "密码已改好")
            }
        }
    }
    private func fail(_ s: String, _ at: PassField.Spot) { wrong = s; slips += 1; focus = at }
}

// ---- 设置里的那一段 ----
struct PassLockSection: View {
    @Environment(AppModel.self) private var app
    static let about = "锁上以后窗口里看不到任何群名和消息，提示条、菜单栏图标里也没有，也不会把消息标成已读；重新打开应用时先锁着。默认不开，只管这台电脑。忘了密码只能退出登录、清掉这台电脑上的数据再重新登录。"
    var body: some View {
        let lock = app.lock
        SettingsSection(title: "密码锁", tag: .local, footer: Self.about) {
            if lock.on {
                SettingsAction(title: "现在锁上", icon: "lock.fill") { AppCommands.run("lock", app) }
                VStack(alignment: .leading, spacing: 0) {
                    SettingsRow(title: "自动锁上", detail: "切到别的应用，或者不动键盘鼠标，过了这么久就锁上。电脑锁屏时不管选什么都马上锁。")
                    GlassSegments(options: PassLock.spans, selection: Binding(get: { lock.after }, set: { lock.after = $0 }), height: 30, even: true).padding(.horizontal, 14).padding(.bottom, 12)
                }
                if lock.hasFinger { SettingsToggle(title: "用触控 ID 解锁", detail: "指纹由系统认，应用只知道认没认出来。密码照样能用。", isOn: Binding(get: { lock.touch }, set: { lock.touch = $0 })) }
                SettingsValue(title: "修改密码", chevron: true) { app.ui.sheet = .passcode(.change) }
                SettingsAction(title: "关闭密码锁", icon: "lock.open", danger: true) { app.ui.sheet = .passcode(.off) }
            } else {
                SettingsAction(title: "设置密码锁…", icon: "lock", detail: "离开电脑时，别人打不开这里的群聊。") { app.ui.sheet = .passcode(.set) }
            }
        }.onAppear { lock.look() }
    }
}
