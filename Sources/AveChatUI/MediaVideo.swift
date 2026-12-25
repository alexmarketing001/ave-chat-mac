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
    @ObservationIgnored let player = AVPlayer()
    @ObservationIgnored private(set) var file: URL?
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var watch: NSKeyValueObservation?

    func open(path: String, api: ChatAPI, muted: Bool = false) {
        close(); phase = .loading; player.isMuted = muted
        job = Task {
            do {
                let got = try await api.mediaFile(path: path)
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
        player.replaceCurrentItem(with: item); player.play()
    }
    func toggle() { if player.timeControlStatus == .paused { player.play() } else { player.pause() } }
    func close() {
        job?.cancel(); job = nil; watch = nil
        player.pause(); player.replaceCurrentItem(with: nil)
        MediaFile.remove(file); file = nil
    }
}

/// 系统自带的播放画面和控制条
private struct VideoSurface: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> AVPlayerView { let v = AVPlayerView(); v.controlsStyle = .floating; v.videoGravity = .resizeAspect; v.player = player; return v }
    func updateNSView(_ v: AVPlayerView, context: Context) { if v.player !== player { v.player = player } }
}

/// 看大图那一层里放视频的地方：取的时候先垫着封面，播不了写清原因、不卡住界面
struct VideoStage: View {
    let path: String, thumb: String?
    /// 外面拿着：另存视频时要它手里那份文件
    let session: VideoSession
    @Environment(AppModel.self) private var app
    var body: some View {
        ZStack {
            VideoSurface(player: session.player).opacity(session.phase == .ready ? 1 : 0)
            switch session.phase {
            case .ready: EmptyView()
            case .loading:
                RemoteImage(path: thumb, fill: false) { Color.clear }.opacity(0.55)
                VStack(spacing: 10) { ProgressView().controlSize(.large).colorScheme(.dark); Text("正在取视频…").font(.system(size: 13)).foregroundStyle(.white.opacity(0.85)) }
            case let .failed(why):
                RemoteImage(path: thumb, fill: false) { Color.clear }.opacity(0.25)
                VStack(spacing: 10) {
                    Image(systemName: "play.slash").font(.system(size: 34, weight: .light)).foregroundStyle(.white.opacity(0.8))
                    Text("视频没有播出来").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                    Text(why).font(.system(size: 13)).foregroundStyle(.white.opacity(0.75)).multilineTextAlignment(.center).frame(maxWidth: 360)
                    Button { session.open(path: path, api: app.store.api, muted: app.probing) } label: { Text("再试一次").font(.system(size: 13, weight: .medium)).foregroundStyle(.white).padding(.horizontal, 14).frame(height: 30).background(.white.opacity(0.16), in: .capsule) }.buttonStyle(.plain)
                }
            }
        }
        .task(id: path) { session.open(path: path, api: app.store.api, muted: app.probing) }
        .onDisappear { session.close() }
        .onReceive(NotificationCenter.default.publisher(for: .mediaViewerSpace)) { _ in session.toggle() }
    }
}

extension Notification.Name { static let mediaViewerSpace = Notification.Name("AveChat.mediaViewerSpace") }
