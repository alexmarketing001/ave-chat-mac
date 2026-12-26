import SwiftUI
import AppKit
import AVKit
import AVFoundation
import ChatCore

/// 播一个视频：演示数据和正式站都先取成临时文件再播（边收边写，不占内存）。
/// 为什么不把带会话的地址直接交给播放器边下边播：播放器自己发请求、会跟跳转，会话可能被带到本站以外；演示数据的假服务器它也连不上。
/// 代价是大视频要等取完才开始播
@MainActor @Observable final class VideoSession {
    enum Phase: Equatable { case loading, ready, failed(String) }
    private(set) var phase = Phase.loading
    /// 取了多少、一共多大（字节）。对方没报大小就一直是 0
    let state = LoadState()
    private(set) var total: Int64 = 0
    /// 开了画中画以后这一个归小窗，这里换一个新的（见 release）
    @ObservationIgnored private(set) var player = AVPlayer()
    @ObservationIgnored private(set) var file: URL?
    /// 现在放的是哪一个
    @ObservationIgnored private(set) var path: String?
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var watch: NSKeyValueObservation?
    /// 给了就照记住的倍速、音量放，关的时候再记回去。截图检查时不出声，音量不记
    @ObservationIgnored var prefs: AppSettings?

    func open(path: String, api: ChatAPI, muted: Bool = false) {
        close(); self.path = path; phase = .loading; total = 0; state.share = 0; state.phase = .loading; player.isMuted = muted
        if let prefs { player.defaultRate = PlayMemory.rate(prefs); player.volume = PlayMemory.volume(prefs) }
        // 小窗里还放着别的：换这一个响。放的就是这一个，直接用它手里那份文件
        if let f = FloatingVideo.shared.yield(path) { file = f; start(AVPlayerItem(url: f)); return }
        let state = state
        job = Task {
            do {
                // 翻走又翻回来：上一次晚到的数字不能写进这一次
                let mine = path
                let got = try await api.mediaFile(path: path, size: { [weak self] n in Task { @MainActor in if let self, self.path == mine { self.total = n } } },
                                                  progress: { [weak self] p in Task { @MainActor in if let self, self.path == mine, self.phase == .loading, p > state.share { state.share = p } } })
                // 挪进这次运行自己的目录（退出时整个删）；播放器靠后缀认格式
                let url = MediaFile.dir.appendingPathComponent(UUID().uuidString + "." + MediaFile.ext(mime: got.mime, path: path, fallback: "mp4"))
                do { try FileManager.default.moveItem(at: got.file, to: url) } catch { MediaFile.remove(got.file); throw ChatError.failed("视频存不下来，看看磁盘是不是满了") }
                if Task.isCancelled { MediaFile.remove(url); return }
                file = url; start(AVPlayerItem(url: url))
            } catch { if !Task.isCancelled { phase = .failed(MediaFile.reason(error)) } }
        }
    }
    private func start(_ item: AVPlayerItem) {
        watch = item.observe(\.status, options: [.initial, .new]) { [weak self] it, _ in
            let status = it.status
            Task { @MainActor in
                guard let self, self.player.currentItem === it else { return }
                if status == .readyToPlay { self.phase = .ready } else if status == .failed { self.phase = .failed("这个视频播不了：格式不支持，或者内容没有取全") }
            }
        }
        player.replaceCurrentItem(with: item)
        // 这次运行里放过、放到一半的：接着上次的地方
        if let path, let at = PlayMemory.spots[path] { player.seek(to: CMTime(seconds: at, preferredTimescale: 600)) }
        player.play()
    }
    /// 正停在的那一帧：关掉、翻走时用它接着飞，不会突然跳回封面
    func still() -> CGImage? {
        guard phase == .ready, let a = player.currentItem?.asset else { return nil }
        let g = AVAssetImageGenerator(asset: a); g.appliesPreferredTrackTransform = true; g.maximumSize = CGSize(width: 1600, height: 1600)
        return try? g.copyCGImage(at: player.currentTime(), actualTime: nil)
    }
    func toggle() { if player.timeControlStatus == .paused { player.play() } else { player.pause() } }
    /// 往前、往后挪几秒，不出头尾
    func skip(_ s: Double) {
        guard phase == .ready, let d = player.currentItem?.duration.seconds, d.isFinite else { return }
        player.seek(to: CMTime(seconds: min(d, max(0, player.currentTime().seconds + s)), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }
    /// 停着的时候走一帧；放着的时候不理
    func frame(_ n: Int) { if player.timeControlStatus == .paused { skip(Double(n) * PlayMemory.frame) } }
    /// 快一档、慢一档。回现在的倍速。停着的时候只改倍速，不开始放
    @discardableResult func faster(_ n: Int) -> Float {
        let r = PlayMemory.stepped(player.defaultRate, by: n)
        player.defaultRate = r; if player.rate > 0 { player.rate = r }
        if let prefs { PlayMemory.save(r, PlayMemory.rateKey, prefs) }
        return r
    }
    /// 倍速、音量、播到哪。系统控制条上改的也在这时一起记
    private func remember() {
        guard phase == .ready, let path, let i = player.currentItem else { return }
        PlayMemory.note(path, at: player.currentTime().seconds, of: i.duration.seconds)
        if let prefs { PlayMemory.save(player.defaultRate, PlayMemory.rateKey, prefs); if !player.isMuted { PlayMemory.save(player.volume, PlayMemory.volumeKey, prefs) } }
    }
    /// 播放器和文件交出去（开了画中画），自己换成空的：接着关大图也碰不到它们
    func release() -> (player: AVPlayer, file: URL?) {
        remember(); job?.cancel(); job = nil; watch = nil
        let got = (player, file)
        player = AVPlayer(); file = nil; path = nil; phase = .loading
        return got
    }
    func close() {
        remember(); job?.cancel(); job = nil; watch = nil
        player.pause(); player.replaceCurrentItem(with: nil)
        MediaFile.remove(file); file = nil; path = nil
        // 接着翻到下一个视频时，不先闪一下这一个的样子
        phase = .loading; total = 0; state.share = 0
    }
}

/// 系统自带的播放画面和控制条（macOS 26 上控制条自己就是玻璃），倍速菜单、画中画按钮也是它的
private struct VideoSurface: NSViewRepresentable {
    let session: VideoSession, item: Viewing?, app: AppModel
    func makeNSView(context: Context) -> VideoSurfaceView {
        let v = VideoSurfaceView(); v.controlsStyle = .floating; v.videoGravity = .resizeAspect; v.player = session.player
        v.session = session; v.app = app; v.item = item
        // 截图检查时不给开：小窗会露到用户眼前
        v.allowsPictureInPicturePlayback = !app.probing && AVPictureInPictureController.isPictureInPictureSupported(); v.pictureInPictureDelegate = FloatingVideo.shared
        return v
    }
    /// session 是空的：画面已经归小窗了，不要再动它
    func updateNSView(_ v: VideoSurfaceView, context: Context) { guard v.session != nil else { return }; v.item = item; if v.player !== session.player { v.player = session.player } }
}

/// 看大图的窗口里放视频的地方：取的时候先垫着封面，播不了写清原因、不卡住界面
struct VideoStage: View {
    /// 环底下那行字：「12.3 MB / 45 MB」。不知道多大时只说在取
    static func line(_ share: Double, _ total: Int64) -> String { total > 0 ? "\(PieceFormat.size(Int(Double(total) * share))) / \(PieceFormat.size(Int(total)))" : "正在取视频…" }
    let path: String, thumb: String?
    /// 外面拿着：另存视频时要它手里那份文件
    let session: VideoSession
    /// 放的是哪一张：从画中画回来时照它重新打开
    var item: Viewing?
    @Environment(AppModel.self) private var app
    var body: some View {
        ZStack {
            VideoSurface(session: session, item: item, app: app).opacity(session.phase == .ready ? 1 : 0)
            switch session.phase {
            case .ready: EmptyView()
            case .loading:
                // 封面在底下的画布上，这里只放环。点叉不等了，直接关掉
                VStack(spacing: 10) {
                    Button { app.ui.viewer = nil } label: { LoadRing(share: session.state.share, side: LoadRing.stage).contentShape(.circle) }.buttonStyle(.plain).help("不看了").accessibilityLabel("正在取视频，按下关掉")
                    Text(Self.line(session.state.share, session.total)).font(.system(size: 12).monospacedDigit()).foregroundStyle(.white).padding(.horizontal, 9).frame(height: 22).background(RowStyle.onMedia, in: .capsule)
                }.transition(.opacity)
            case let .failed(why):
                VStack(spacing: 10) {
                    Image(systemName: "play.slash").font(.system(size: 34, weight: .light)).foregroundStyle(.white.opacity(0.8))
                    Text("视频没有播出来").font(.system(size: 15, weight: .medium)).foregroundStyle(.white)
                    Text(why).font(.system(size: 13)).foregroundStyle(.white.opacity(0.75)).multilineTextAlignment(.center).frame(maxWidth: 360)
                    PushButton(title: "再试一次") { session.prefs = app.settings; session.open(path: path, api: app.store.api, muted: app.probing) }.environment(\.colorScheme, .dark)
                }.padding(24).background(.black.opacity(0.45), in: .rect(cornerRadius: 20)).transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.25), value: session.phase)
        .task(id: path) { session.prefs = app.settings; session.open(path: path, api: app.store.api, muted: app.probing) }
        // 两个视频挨着翻：上一个收场可能比下一个开场还晚，别把新的关了
        .onDisappear { if session.path == path { session.close() } }
        .onReceive(NotificationCenter.default.publisher(for: .mediaViewerSpace)) { _ in session.toggle() }
    }
}

extension Notification.Name { static let mediaViewerSpace = Notification.Name("AveChat.mediaViewerSpace") }
