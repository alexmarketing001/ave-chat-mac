import SwiftUI
import ChatCore

/// 断线时说的话。顶栏第二行、左下角的小圆钮写的是同一句
extension ChatStore.LinkState {
    var words: String? {
        switch self {
        case .fine: nil
        case .waiting: "等待网络…"
        case .connecting: "正在连接…"
        case .updating: "正在更新…"
        }
    }
    /// 鼠标停上去时的完整说明
    var note: String? {
        switch self {
        case .fine: nil
        case .waiting: "这台电脑没有连上网：新消息暂时取不到，连上以后自动继续"
        case .connecting: "连不上服务器：新消息暂时取不到，恢复后自动继续"
        case .updating: "刚连上，正在补取断开期间的消息"
        }
    }
}
extension AppModel {
    /// 截图检查时可以摆出断线的样子（setting:probe.offline=1，probe.offline.as = wait / update，见 ProbeList 的 offline:）
    var linkState: ChatStore.LinkState {
        guard probing, settings.flag("probe.offline") else { return store.linkState }
        switch settings.extra["probe.offline.as"] { case "wait": return .waiting; case "update": return .updating; default: return .connecting }
    }
}

/// 连不上时列表左下角的一个小圆钮：里面一圈在转，鼠标移上去展开写一句，连上了马上收。
/// 断了满 1 秒才算断，那 1 秒在 LinkWatch 里等过了，这里不再等
struct LinkKnob: View {
    @Environment(AppModel.self) private var app
    @State private var open = false
    var body: some View {
        let link = app.linkState, down = link == .waiting || link == .connecting, words = link.words ?? ""
        ZStack(alignment: .leading) {
            if down {
                HStack(spacing: 0) {
                    Spinner(tone: Theme.accent, wait: 0).frame(width: 40, height: 40)
                    if open || app.probing && app.settings.flag("probe.offline.open") { Text(words).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.text2).lineLimit(1).fixedSize().padding(.trailing, 12).transition(.opacity) }
                }
                .contentShape(.capsule).floorPlate(Capsule())
                .onHover { on in withAnimation(Motion.small) { open = on } }
                .onDisappear { open = false }
                .help(link.note ?? "").accessibilityElement(children: .ignore).accessibilityLabel("连接中断：\(words)")
                .transition(Motion.appear(.scale(scale: Motion.scale(0.6), anchor: .leading)))
            }
        }
        .animation(.easeOut(duration: Motion.reduced ? Motion.Time.fade : 0.2), value: down)
    }
}
