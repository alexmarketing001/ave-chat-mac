import SwiftUI
import AppKit
import AVFoundation
import ChatCore

/// 语音、视频先整段取下来放成临时文件再播。
/// 为什么不让播放器直接连：演示数据是进程里的假服务器，播放器连不上；真站的中转要带会话，播放器自己发的请求不带。
/// 临时文件放在这次运行自己的目录里，用完就删；退出时整个目录删掉
enum MediaFile {
    private static let root = FileManager.default.temporaryDirectory.appendingPathComponent("AveChatMedia", isDirectory: true)
    static let dir: URL = {
        let d = root.appendingPathComponent("\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        // 上次没来得及删的（闪退）：那个进程已经不在了才删，不碰同时开着的另一个
        for old in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] where old.lastPathComponent != d.lastPathComponent {
            if let pid = Int32(old.lastPathComponent), kill(pid, 0) == 0 { continue }
            try? FileManager.default.removeItem(at: old)
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { _ in try? FileManager.default.removeItem(at: d) }
        return d
    }()
    private static let byMime = ["audio/mpeg": "mp3", "audio/mp3": "mp3", "audio/mp4": "m4a", "audio/x-m4a": "m4a", "audio/m4a": "m4a", "audio/aac": "aac", "audio/wav": "wav", "audio/x-wav": "wav", "audio/wave": "wav",
                                 "audio/amr": "amr", "audio/x-caf": "caf", "video/mp4": "mp4", "video/quicktime": "mov", "video/x-m4v": "m4v"]
    /// 文件后缀：先看服务器说的类型，再看原地址的后缀，都没有用 fallback。播放器靠后缀认格式
    static func ext(mime: String, path: String, fallback: String) -> String {
        if let e = byMime[mime.lowercased().split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""] { return e }
        let raw = URLComponents(string: path)?.queryItems?.first { $0.name == "u" }?.value ?? ""
        let e = (URL(string: raw)?.pathExtension ?? "").lowercased()
        return (1...4).contains(e.count) && e.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) } ? e : fallback
    }
    static func fetch(api: ChatAPI, path: String, fallback: String, progress: (@Sendable (Double) -> Void)? = nil) async throws -> URL {
        let got = try await api.mediaData(path: path, progress: progress)
        guard !got.data.isEmpty else { throw ChatError.failed("内容是空的") }
        let url = dir.appendingPathComponent(UUID().uuidString + "." + ext(mime: got.mime, path: path, fallback: fallback))
        try got.data.write(to: url, options: .atomic)
        return url
    }
    static func remove(_ url: URL?) { if let url { try? FileManager.default.removeItem(at: url) } }
    /// 出错时给人看的一句话
    static func reason(_ e: Error) -> String {
        if let c = e as? ChatError { return c.text }
        if e is URLError { return "网络不通，没有取到" }
        return "这种格式播不了"
    }
}

/// 语音条的波形。没解出真波形前用地址当种子编一排「像波形」的（和网页版 chatVoiceShape 同一个算法，两边看着一样）
enum VoiceShape {
    static func count(_ seconds: Int) -> Int { max(18, min(46, Int((16 + Double(seconds) * 1.1).rounded()))) }
    /// 语音条下面那一行最少要多宽，才放得下「0:02 / 0:07」加倍速按钮
    static let roomy: CGFloat = 112
    /// 播放中的时间：够宽写「已播 / 总长」；短语音那一行窄（7 秒只有 94.5 点），只写已播的，免得被截成「0:02 / 0:…」。
    /// 总长播放前已经显示过，波形的进度上也看得出
    static func clock(elapsed: Double, duration: Double, width: CGFloat) -> String {
        let done = PieceFormat.clock(Int(elapsed.rounded()))
        return width < roomy ? done : done + " / " + PieceFormat.clock(Int(duration.rounded()))
    }
    static func make(seed: String, count n: Int) -> [CGFloat] {
        var x: UInt32 = 2_166_136_261
        for u in (seed.isEmpty ? "voice" : seed).unicodeScalars { x ^= u.value; x = x &* 16_777_619 }
        func rnd() -> Double { x ^= x << 13; x ^= x >> 17; x ^= x << 5; return Double(x % 1000) / 1000 }
        let r = (0..<(n + 2)).map { _ in rnd() }
        return (0..<n).map { i in
            // 和左右两边平均一下（不会忽高忽低），两头收一点
            let v = (r[i] + 2 * r[i + 1] + r[i + 2]) / 4, edge = min(1, Double(min(i, n - 1 - i) + 1) / 3), k = max(0, min(1, (v - 0.26) / 0.48))
            return CGFloat(max(0.14, min(1, (0.16 + 0.84 * pow(k, 1.15)) * (0.5 + 0.5 * edge))))
        }
    }
    /// 真波形（64 段）摊到 n 条上：每条取它盖住的那几段里最响的
    static func fit(_ peaks: [Float], count n: Int) -> [CGFloat] {
        guard !peaks.isEmpty, n > 0 else { return [] }
        return (0..<n).map { i in
            let from = i * peaks.count / n, to = max(from + 1, (i + 1) * peaks.count / n)
            return max(0.12, min(1, CGFloat(peaks[from..<min(to, peaks.count)].max() ?? 0)))
        }
    }
    /// 把语音解出来分成 64 段各取音量（均方根），按最响的那段归一。太长的不解
    static func peaks(of url: URL, segments: Int = 64) -> [Float]? {
        guard let f = try? AVAudioFile(forReading: url), f.length > 0, Double(f.length) / f.processingFormat.sampleRate <= 600,
              let buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)), (try? f.read(into: buf)) != nil,
              let ch = buf.floatChannelData?[0], buf.frameLength > 0 else { return nil }
        let n = Int(buf.frameLength), per = max(1, n / segments)
        var out = (0..<segments).map { s -> Float in
            let from = s * per, to = min(n, from + per)
            guard from < to else { return 0 }
            var sum: Float = 0; for i in from..<to { sum += ch[i] * ch[i] }
            return (sum / Float(to - from)).squareRoot()
        }
        guard let top = out.max(), top > 0 else { return nil }
        out = out.map { $0 / top }
        return out
    }
}

/// 全应用只有一个语音播放器：同一时间只播一条，点另一条前一条就停；换了群也停
@MainActor @Observable final class VoicePlayer: NSObject, AVAudioPlayerDelegate {
    static let shared = VoicePlayer()
    enum Phase: Equatable { case idle, loading, playing, paused, failed(String) }
    /// 正在播（或刚播失败）的那一条：用语音的地址认
    private(set) var key: String?
    private(set) var phase = Phase.idle
    private(set) var elapsed = 0.0
    private(set) var duration = 0.0
    private(set) var rate: Float = 1
    /// 正在取的那条走了多少
    private(set) var share = 0.0
    /// 解出来的真波形：地址 → 64 段
    private(set) var peaks: [String: [Float]] = [:]
    /// 测试里调成 0：不出声
    @ObservationIgnored var volume: Float = 1
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private(set) var file: URL?
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    /// 每开始、每停一次加一：晚到的结果对不上号就丢掉
    @ObservationIgnored private var turn = 0

    /// 点语音条：没在播就取下来播，在播就暂停，暂停着就接着播。path 为 nil = 地址不在中转白名单里
    func toggle(key k: String, path: String?, api: ChatAPI, store: ChatStore? = nil) {
        if k == key {
            switch phase {
            case .playing: player?.pause(); phase = .paused; ticker?.cancel(); return
            case .paused: if player?.play() == true { phase = .playing; tick() } else { fail("播放中断了") }; return
            case .loading: stop(); return
            case .idle, .failed: break
            }
        }
        stop()
        key = k
        guard let path else { phase = .failed("地址不在允许的范围里，播不了"); return }
        phase = .loading; share = 0
        let mine = turn
        if let store, let chat = store.selected { watch(store, chat: chat, turn: mine) }
        job = Task {
            do {
                let url = try await MediaFile.fetch(api: api, path: path, fallback: "m4a") { [weak self] p in Task { @MainActor in if let self, self.turn == mine, p > self.share { self.share = p } } }
                guard mine == turn else { MediaFile.remove(url); return }
                file = url
                let p = try AVAudioPlayer(contentsOf: url)
                p.enableRate = true; p.rate = rate; p.volume = volume; p.delegate = self
                guard p.prepareToPlay(), p.play() else { throw CocoaError(.fileReadCorruptFile) }
                player = p; duration = p.duration; elapsed = 0; phase = .playing; tick()
                if peaks[k] == nil, let got = await Task.detached(priority: .utility, operation: { VoiceShape.peaks(of: url) }).value, mine == turn || peaks[k] == nil { peaks[k] = got }
            } catch is CancellationError {} catch { if mine == turn { fail(MediaFile.reason(error)) } }
        }
    }
    /// 跳到哪里（0–1）。只对正在播、暂停着的那条有用
    func seek(_ fraction: Double) {
        guard let player, duration > 0 else { return }
        player.currentTime = max(0, min(1, fraction)) * duration; elapsed = player.currentTime
    }
    func nextRate() { rate = rate >= 2 ? 1 : rate + 0.5; player?.rate = rate; if let prefs { PlayMemory.save(rate, PlayMemory.voiceKey, prefs) } }
    /// 倍速记在哪份设置里。换上就照它记着的来
    @ObservationIgnored private weak var prefs: AppSettings?
    func remember(in s: AppSettings) { prefs = s; rate = PlayMemory.voiceRate(s); player?.rate = rate }
    func stop() {
        turn += 1; job?.cancel(); job = nil; ticker?.cancel(); ticker = nil
        player?.stop(); player = nil
        MediaFile.remove(file); file = nil
        key = nil; phase = .idle; elapsed = 0; duration = 0
    }
    /// 失败了留着是哪一条、为什么：语音条上要写出来
    private func fail(_ why: String) {
        ticker?.cancel(); player?.stop(); player = nil
        MediaFile.remove(file); file = nil
        phase = .failed(why); elapsed = 0; duration = 0
    }
    private func tick() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled, let self, self.phase == .playing, let p = self.player {
                self.elapsed = p.currentTime
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }
    /// 换到别的群就停。只盯到这一次播放结束
    private func watch(_ store: ChatStore, chat: String, turn t: Int) {
        withObservationTracking { _ = store.selected } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, self.turn == t else { return }
                if store.selected != chat { self.stop() } else { self.watch(store, chat: chat, turn: t) }
            }
        }
    }
    nonisolated func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully ok: Bool) { Task { @MainActor in if self.player === p { self.stop() } } }
    nonisolated func audioPlayerDecodeErrorDidOccur(_ p: AVAudioPlayer, error: Error?) { Task { @MainActor in if self.player === p { self.fail("这种格式播不了") } } }
}

/// 波形的那一排竖条。高度能渐变：真波形解出来时从编的那副长过去
struct WaveBars: Shape {
    var heights: [CGFloat]
    var animatableData: Heights { get { Heights(v: heights) } set { heights = newValue.v } }
    struct Heights: VectorArithmetic {
        var v: [CGFloat]
        static let zero = Heights(v: [])
        private static func mix(_ a: Heights, _ b: Heights, _ f: (CGFloat, CGFloat) -> CGFloat) -> Heights { Heights(v: (0..<max(a.v.count, b.v.count)).map { f($0 < a.v.count ? a.v[$0] : 0, $0 < b.v.count ? b.v[$0] : 0) }) }
        static func + (a: Heights, b: Heights) -> Heights { mix(a, b, +) }
        static func - (a: Heights, b: Heights) -> Heights { mix(a, b, -) }
        mutating func scale(by k: Double) { v = v.map { $0 * k } }
        var magnitudeSquared: Double { v.reduce(0) { $0 + Double($1 * $1) } }
    }
    func path(in r: CGRect) -> Path {
        var p = Path(); let step = r.width / CGFloat(max(1, heights.count))
        for (i, h) in heights.enumerated() { let bar = max(3, h * r.height); p.addRoundedRect(in: CGRect(x: CGFloat(i) * step, y: (r.height - bar) / 2, width: 2.5, height: bar), cornerSize: CGSize(width: 1.25, height: 1.25)) }
        return p
    }
}

/// 语音条：圆形播放钮 + 波形 + 时长 + 倍速。点了才去取内容；大小固定，播放、出错都不会让行高变
struct VoiceBar: View {
    let url: String, seconds: Int, mine: Bool
    @Environment(AppModel.self) private var app
    var body: some View {
        let p = VoicePlayer.shared, on = p.key == url, phase = on ? p.phase : .idle
        let n = VoiceShape.count(seconds), width = CGFloat(n) * 4 - 1.5
        let heights = p.peaks[url].map { VoiceShape.fit($0, count: n) } ?? VoiceShape.make(seed: url, count: n)
        let progress = on && p.duration > 0 ? min(1, p.elapsed / p.duration) : 0
        HStack(spacing: 10) {
            Button(action: toggle) {
                ZStack {
                    Circle().fill(Theme.accent)
                    switch phase {
                    case .loading: ButtonRing(share: p.share, side: 36)
                    case .playing: Image(systemName: "pause.fill").font(.system(size: 14))
                    case .failed: Image(systemName: "arrow.clockwise").font(.system(size: 14, weight: .semibold))
                    default: Image(systemName: "play.fill").font(.system(size: 14)).offset(x: 1)
                    }
                }.foregroundStyle(.white).frame(width: 36, height: 36).contentShape(.circle)
            }.buttonStyle(.plain).help(phase == .playing ? "暂停" : phase == .loading ? "取消" : "播放语音").accessibilityLabel(phase == .playing ? "暂停语音" : phase == .loading ? "取消播放" : "播放语音，\(seconds) 秒")
            VStack(alignment: .leading, spacing: 4) {
                // 播过的是同一副竖条的深色版，按进度从左往右露出来，不一格一格跳
                WaveBars(heights: heights).fill(Theme.accent.opacity(0.32))
                    .overlay(alignment: .leading) { if progress > 0 { WaveBars(heights: heights).fill(Theme.accent).frame(width: width, height: 22).frame(width: width * progress, alignment: .leading).clipped() } }
                    .animation(Motion.row, value: heights)
                .frame(width: width, height: 22)
                // 点波形：正在播的跳到那一段，没在播的开始播。分成十二段各盖一个看不见的按钮（按钮比手势稳，不抢表格的滚动）
                .overlay { HStack(spacing: 0) { ForEach(0..<12, id: \.self) { k in Button { if on, p.duration > 0 { p.seek((Double(k) + 0.02) / 12) } else { toggle() } } label: { Color.clear.contentShape(.rect) }.buttonStyle(.plain) } }.accessibilityHidden(true) }
                HStack(spacing: 6) {
                    if case let .failed(why) = phase { Text(why).font(.system(size: 11.5)).foregroundStyle(Theme.crit).lineLimit(1).help(why) }
                    else {
                        Text(on && phase != .loading && p.duration > 0 ? VoiceShape.clock(elapsed: p.elapsed, duration: p.duration, width: width) : phase == .loading ? "正在取…" : PieceFormat.clock(seconds))
                            .font(.system(size: 11.5).monospacedDigit()).foregroundStyle(Theme.muted).lineLimit(1).fixedSize()
                    }
                    Spacer(minLength: 0)
                    Button { p.nextRate() } label: {
                        Text(p.rate == 1 ? "1×" : p.rate == 1.5 ? "1.5×" : "2×").font(.system(size: 10.5, weight: .medium).monospacedDigit()).foregroundStyle(Theme.accentInk).padding(.horizontal, 5).frame(height: 16).background(Theme.accent.opacity(0.13), in: .rect(cornerRadius: 4))
                    }.buttonStyle(.plain).help("播放速度")
                }.frame(width: width, height: 16)
            }
        }
    }
    private func toggle() { Self.toggle(url, app) }
    /// 资料页的语音那一栏也走这里。截图检查时不出声
    static func toggle(_ url: String, _ app: AppModel) { VoicePlayer.shared.volume = app.probing ? 0 : 1; VoicePlayer.shared.toggle(key: url, path: app.store.mediaPath(url, kind: .audio), api: app.store.api, store: app.store) }
}
