import AppKit
import AVKit
import AVFoundation
import ChatCore

/// 播放时记住的几样：视频倍速、音量、语音倍速存在这台电脑的设置里；每个视频播到哪只在这次运行里记着
@MainActor enum PlayMemory {
    /// 按键每次调多少、最慢最快；系统控制条的倍速菜单里是 0.5 / 1 / 1.25 / 1.5 / 2
    static let step: Float = 0.25, slow: Float = 0.5, fast: Float = 2
    /// 退进多少秒、一帧多长
    static let skip = 15.0, frame = 1.0 / 30
    static let rateKey = "player.rate", volumeKey = "player.volume", voiceKey = "player.voiceRate"

    static func stepped(_ r: Float, by n: Int) -> Float { min(fast, max(slow, ((r / step).rounded() + Float(n)) * step)) }
    static func number(_ s: AppSettings, _ k: String, _ range: ClosedRange<Float>) -> Float { s.extra[k].flatMap(Float.init).flatMap { range.contains($0) ? $0 : nil } ?? 1 }
    static func rate(_ s: AppSettings) -> Float { number(s, rateKey, slow...fast) }
    static func volume(_ s: AppSettings) -> Float { number(s, volumeKey, 0...1) }
    /// 语音条上只有 1 / 1.5 / 2 三档
    static func voiceRate(_ s: AppSettings) -> Float { number(s, voiceKey, 1...2) }
    /// 没变就不写：设置一写，看着它的地方都要重画
    static func save(_ v: Float, _ k: String, _ s: AppSettings) { guard number(s, k, 0...fast) != v else { return }; s.extra[k] = text(v) }
    static func text(_ v: Float) -> String { v == v.rounded() ? "\(Int(v))" : String(format: "%g", (Double(v) * 100).rounded() / 100) }

    /// 视频地址 → 播到第几秒
    private(set) static var spots: [String: Double] = [:]
    /// 值得记的位置：过了 10 秒、还没到尾。快播完的下次从头来
    static func worth(_ at: Double, of total: Double) -> Double? { at.isFinite && total.isFinite && at > 10 && at < total - 3 ? at : nil }
    static func note(_ path: String, at: Double, of total: Double) { if spots.count > 500 { spots = [:] }; spots[path] = worth(at, of: total) }
}

/// 画中画：小窗开着的时候，播放器、画面、临时文件都交给它拿着。大图窗口一关，里面的东西全都拆掉，不换人拿的话小窗也跟着断。
/// 小窗自己关掉就收干净；点小窗里的「回到原处」重新开大图，从同一个位置接着放
@MainActor final class FloatingVideo: NSObject, @preconcurrency AVPlayerViewPictureInPictureDelegate {
    static let shared = FloatingVideo()
    struct Held { var view: VideoSurfaceView, player: AVPlayer, file: URL?, path: String, item: Viewing?, app: AppModel? }
    private(set) var held: Held?
    /// 画面离开大图窗口以后停在这里：一个从不露面的窗口
    private var berth: NSWindow?

    /// 小窗开了：从大图那边接过来
    func take(_ v: VideoSurfaceView) {
        guard held?.view !== v, let s = v.session, let path = s.path else { return }
        end()
        let got = s.release()
        held = Held(view: v, player: got.player, file: got.file, path: path, item: v.item, app: v.app)
        v.session = nil
        let w = berth ?? NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 180), styleMask: [.borderless], backing: .buffered, defer: true)
        w.isReleasedWhenClosed = false; w.isExcludedFromWindowsMenu = true; berth = w
        v.removeFromSuperview(); v.frame = w.contentView?.bounds ?? .zero; w.contentView?.addSubview(v)
        if let app = v.app { ViewerStage.shared.closePlainly(app) }
    }
    /// 收掉：停下、记住播到哪、删临时文件
    func end() { if let f = yield("") { MediaFile.remove(f) } }
    /// 收掉，但要放的还是同一个视频时把手里的文件交出去，不用再取一遍
    func yield(_ path: String) -> URL? {
        guard let h = held else { return nil }
        held = nil
        if let i = h.player.currentItem { PlayMemory.note(h.path, at: h.player.currentTime().seconds, of: i.duration.seconds) }
        h.player.pause(); h.view.player = nil; h.player.replaceCurrentItem(with: nil); h.view.removeFromSuperview()
        if h.path == path || path.isEmpty { return h.file }
        MediaFile.remove(h.file); return nil
    }
    func playerViewDidStartPicture(inPicture v: AVPlayerView) { if let v = v as? VideoSurfaceView { take(v) } }
    func playerView(_ v: AVPlayerView, failedToStartPictureInPictureWithError e: any Error) { (v as? VideoSurfaceView)?.app?.toast("小窗没有打开：\(e.localizedDescription)") }
    func playerViewDidStopPicture(inPicture v: AVPlayerView) { if held?.view === v { end() } }
    func playerView(_ v: AVPlayerView, restoreUserInterfaceForPictureInPictureStopWithCompletionHandler done: @escaping (Bool) -> Void) {
        // 重新开大图时会来要文件（见 VideoSession.open），那时才算收完
        if let h = held, h.view === v, let app = h.app, let item = h.item, app.store.phase == .ready { app.ui.viewer = item; done(true) } else { done(false) }
    }
    /// 自己关大图窗口，不要系统替它最小化
    func playerViewShouldAutomaticallyDismissAtPicture(inPictureStart v: AVPlayerView) -> Bool { false }
}

/// 放视频的那块画面。记着自己在放什么：开小窗时要带走
final class VideoSurfaceView: AVPlayerView {
    weak var session: VideoSession?
    weak var app: AppModel?
    var item: Viewing?
}
