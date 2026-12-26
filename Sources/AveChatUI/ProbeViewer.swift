import SwiftUI
import AppKit
import ChatCore

/// 截图检查里和看大图有关的命令，都写成 viewer:名字=参数
///   find=地址里的几个字    打开手里地址带这几个字的最近一张（点缩略图一样的路）
///   face=640               当前会话的头像，当它有这么大来看（演示头像本来都只有 96）
///   zoom=2 / zoom=2,x,y    放大到几倍，x、y 是不动的那一点
///   press=rotate           按一个键：back forward close zoomIn zoomOut actualSize rotate
///   swipe=-300             双指左右滑到一半不松手（负数往左）；swipe=end 松手
///   drag=dx,dy             按住图拖这么多再松手
///   menu=x,y / menu        在图上点右键；不给位置就是点「更多」
///   choose=copy            点菜单里的一项（ViewerAction 的名字）
///   go=3                   翻到这一串里的第 3 张；mouse=x,y 鼠标到了大图的哪一点（看那段字露不露）
///   hold=0.4 / hold=       飞到四成就停住，等着拍；空的 = 放开
///   state                  打印窗口、图、焦点现在什么样
extension Probe {
    static func viewer(_ arg: String, _ app: AppModel) async {
        let kv = arg.split(separator: "=", maxSplits: 1).map(String.init), v = kv.count > 1 ? kv[1] : "", n = v.split(separator: ",").compactMap { Double($0) }
        let stage = ViewerStage.shared, ui = app.ui
        switch kv.first ?? "" {
        case "find":
            if let x = MediaGallery.items(app).last(where: { $0.full.contains(v) }) { ui.viewer = x; try? await Task.sleep(for: .seconds(1.2)) } else { print("PROBE viewer：手里没有地址带「\(v)」的") }
        case "face":
            guard let g = app.store.group(app.store.selected), let p = app.store.mediaPath(g.avatarURL.replacingOccurrences(of: "96x96", with: "\(v)x\(v)")) else { return }
            ui.viewer = FacePeek.viewing(p, ViewSource(group: g.id, name: g.name)); try? await Task.sleep(for: .seconds(1.2))
        case "zoom": if let z = n.first { stage.canvas?.setZoom(z, at: n.count == 3 ? CGPoint(x: n[1], y: n[2]) : nil, ViewerMath.press) }
        case "press":
            let keys: [String: ViewerKey] = ["back": .back, "forward": .forward, "close": .close, "zoomIn": .zoomIn, "zoomOut": .zoomOut, "actualSize": .actualSize, "rotate": .rotate]
            if let k = keys[v] { stage.press(k, app) }
        case "swipe":
            let now = ProcessInfo.processInfo.systemUptime
            if v == "end" { stage.canvas?.scroll(.zero, phase: .ended, at: now + 1) } else if let x = n.first { stage.canvas?.scroll(.zero, phase: .began, at: now); for i in 1...10 { stage.canvas?.scroll(CGSize(width: x / 10, height: 0), phase: .changed, at: now + Double(i) * 0.016) } }
        case "drag":
            guard n.count == 2, let c = stage.canvas else { return }
            let a = CGPoint(x: c.box.midX, y: c.box.midY), b = CGPoint(x: a.x + n[0], y: a.y + n[1])
            mouse(.leftMouseDown, a); mouse(.leftMouseDragged, CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)); mouse(.leftMouseDragged, b); mouse(.leftMouseUp, b)
        case "menu":
            guard let c = stage.canvas else { return }
            if n.count == 2 { mouse(.rightMouseDown, CGPoint(x: n[0], y: n[1])); mouse(.rightMouseUp, CGPoint(x: n[0], y: n[1])) }
            else { let p = CGPoint(x: c.bounds.width - MediaViewer.margin - MediaViewer.cell / 2, y: c.bounds.height - MediaViewer.bottom - MediaViewer.cell / 2); mouse(.leftMouseDown, p); mouse(.leftMouseUp, p) }
        case "choose": if let a = ViewerAction(rawValue: v) { stage.choose(a) }
        case "go": if let m = stage.model, let i = n.first.map({ Int($0) - 1 }), m.around.indices.contains(i) { ui.viewer = m.around[i] }
        case "mouse": if n.count == 2, let c = stage.canvas { stage.model?.clock.moved(CaptionClock.spot(CGPoint(x: n[0], y: n[1]), picture: c.rest.rect, height: c.bounds.height)) }
        case "hold": ViewerCanvas.hold = Double(v)
        case "state":
            let w = stage.window, c = stage.canvas, m = stage.model
            print("PROBE 大图 开着=\(stage.open) 窗口=\(w.map { "\(Int($0.frame.width))x\(Int($0.frame.height))@\(Int($0.frame.minX)),\(Int($0.frame.minY)) 层级\($0.level.rawValue)" } ?? "无") 倍数=\(c?.zoom ?? 0) 转=\(c?.turns ?? 0) 图=\(c.map { "\($0.rest.rect.integral)" } ?? "-") 第\((m?.index ?? -1) + 1)/\(m?.total ?? 0) 来源=\(m?.item.from.name ?? "-") 菜单=\(m?.menu != nil) 视频=\(m.map { "\($0.video.phase)" } ?? "-") 登记=\(FlightBook.shared.count) 应用在最前=\(NSApp.isActive) 提示=\(ui.toast ?? "-")"); fflush(stdout)
        default: print("PROBE viewer 不认识：\(arg)")
        }
        try? await Task.sleep(for: .seconds(0.4))
    }
}
