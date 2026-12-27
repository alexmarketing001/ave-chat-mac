import AppKit
import AVFoundation
import Speech

/// 语音输入：说的话边听边写进输入框的光标处，不自动发。只用系统在本机上的识别，声音不出这台电脑；本机识别不了就不做，不改用联网的。
/// 权限在点了话筒以后才问。真的开麦克风的那部分在 LiveDictation，测试和截图检查换成假的，不碰麦克风、不弹权限框
@MainActor protocol DictationEngine: AnyObject {
    /// 能不能开始。没问过权限的在这里问。回 nil = 能，否则是为什么不能
    func ready() async -> Dictation.Block?
    /// 开始听。heard：到现在为止听到的一整段、这一段说完了没有；level：声音多大（0–1）；failed：半路听不下去了
    func start(heard: @escaping @MainActor (String, Bool) -> Void, level: @escaping @MainActor (Double) -> Void, failed: @escaping @MainActor (String) -> Void) throws
    func stop()
}

@MainActor @Observable final class Dictation {
    static let shared = Dictation()
    /// 不能用的原因。settings：能去系统设置哪一页改
    struct Block: Error, Equatable { var why: String, settings: String? = nil }
    enum State: Equatable { case off, asking, on }
    private(set) var state = State.off
    /// 哪个会话在听
    private(set) var chat: String?
    /// 声音多大。只有听写条上那几根小竖条看它
    private(set) var level = 0.0
    /// 真的那个要到点了话筒才建
    @ObservationIgnored var make: () -> DictationEngine = { LiveDictation() } { didSet { staged = true } }
    /// 换成假的了（测试、截图检查）：截图检查只准用假的
    @ObservationIgnored private(set) var staged = false
    @ObservationIgnored private var engine: DictationEngine?
    /// 第几次听：停了以后才回来的结果不要
    @ObservationIgnored private var round = 0
    @ObservationIgnored private var quiet: Task<Void, Never>?
    /// 这么久没有听到新的字就自己停（秒）
    @ObservationIgnored var patience = 20.0

    func hearing(_ id: String) -> Bool { chat == id && state != .off }
    /// 点话筒：没在听就开始，在听就停。into：把听到的写进输入框，回假 = 写不进去了（人自己动过了那段字）
    func toggle(_ id: String, _ app: AppModel, into: @escaping (String, Bool) -> Bool) async {
        if state != .off { stop(); return }
        guard MenuActions.canWrite(app) else { app.toast("现在不能写"); return }
        round += 1; let now = round, e = make()
        state = .asking; chat = id; level = 0; engine = e
        let block = await e.ready()
        // 问权限的时候人换了会话、又点了一下：不开始了
        guard now == round, state == .asking else { return }
        if let block { stop(); Self.tell(block, app); return }
        do {
            try e.start(heard: { [weak self] s, done in
                guard let self, self.round == now, self.state == .on else { return }
                if !s.isEmpty { self.wait(now) }
                if !into(s, done) { self.stop() }
            }, level: { [weak self] v in if let self, self.round == now, self.state == .on { self.level = v } },
            failed: { [weak self, weak app] why in guard let self, self.round == now, self.state == .on else { return }; self.stop(); app?.toast("语音输入停了：\(why)。已经写进去的都在") })
            state = .on; wait(now); hearWindow()
        } catch { stop(); Self.tell(error as? Block ?? Block(why: "麦克风没有打开：\(error.localizedDescription)"), app) }
    }
    func stop(_ id: String? = nil) {
        guard state != .off, id == nil || id == chat else { return }
        round += 1; quiet?.cancel(); quiet = nil; engine?.stop(); engine = nil; state = .off; chat = nil; level = 0
        heardWindow.forEach(NotificationCenter.default.removeObserver); heardWindow = []
        if let l = heardLock { DistributedNotificationCenter.default().removeObserver(l) }; heardLock = nil
    }
    /// 听着的时候才挂：窗口收进程序坞、整个应用藏起来，听写条就看不见了，不能还开着话筒往里写。
    /// 盖上整页、大图、换标签页见 AppShell，关窗口（其实是收起来）见 AppLifecycle.hideMainWindow
    @ObservationIgnored private var heardWindow: [NSObjectProtocol] = []
    /// 电脑锁屏了也停：人已经走开
    @ObservationIgnored private var heardLock: NSObjectProtocol?
    /// 测试里换成别的名字：这个通知全电脑的应用都听得到，不能真发
    @ObservationIgnored var screenLocked = Notification.Name("com.apple.screenIsLocked")
    private func hearWindow() {
        heardWindow = [NSWindow.didMiniaturizeNotification, NSApplication.didHideNotification].map {
            NotificationCenter.default.addObserver(forName: $0, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.stop() } }
        }
        heardLock = DistributedNotificationCenter.default().addObserver(forName: screenLocked, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.stop() } }
    }
    private func wait(_ now: Int) {
        quiet?.cancel(); let s = patience
        quiet = Task { [weak self] in try? await Task.sleep(for: .seconds(s)); if !Task.isCancelled, let self, self.round == now { self.stop() } }
    }
    static func tell(_ b: Block, _ app: AppModel) {
        guard let page = b.settings, let url = URL(string: "x-apple.systempreferences:" + page) else { app.toast(b.why); return }
        app.toast(b.why, button: "打开系统设置") { [weak app] in app?.openExternal(url) }
    }
}

/// 听到的话在输入框里占哪一段：同一段话识别会改来改去，每次整段换掉；说完一句就定下来，后面的接着往下写。
/// 人自己改了这一段、挪去别处打字时回 nil：不再替他改
struct DictationSpot: Equatable {
    private(set) var at: Int, text = ""
    /// 这一轮里已经定下来的字：有的系统后面再报的一整段里还带着它们，要去掉
    private(set) var settled = ""
    init(at: Int) { self.at = at }
    /// 回：把哪一段换成什么
    mutating func hear(_ all: String, done: Bool, in field: String) -> (range: NSRange, text: String)? {
        let whole = field as NSString, r = NSRange(location: at, length: (text as NSString).length)
        guard NSMaxRange(r) <= whole.length, whole.substring(with: r) == text else { return nil }
        // 空的一段 = 识别重新开了一轮：写好的都算定下来，前面的不会再报
        if all.isEmpty { if done { at = NSMaxRange(r); text = ""; settled = "" }; return (NSRange(location: at, length: 0), "") }
        let new = !settled.isEmpty && all.hasPrefix(settled) ? String(all.dropFirst(settled.count)) : all
        if done { at += (new as NSString).length; text = ""; settled = all.hasPrefix(settled) ? all : settled + new } else { text = new }
        return (r, new)
    }
}

/// 系统的识别加麦克风
@MainActor final class LiveDictation: DictationEngine {
    private var engine: AVAudioEngine?, request: SFSpeechAudioBufferRecognitionRequest?, task: SFSpeechRecognitionTask?
    private var recognizer: SFSpeechRecognizer?, watch: NSObjectProtocol?
    private var heard: @MainActor (String, Bool) -> Void = { _, _ in }, failed: @MainActor (String) -> Void = { _ in }
    private var turn = 0, fails = 0
    private static let mic = "com.apple.preference.security?Privacy_Microphone", speech = "com.apple.preference.security?Privacy_SpeechRecognition"

    /// 照系统的语言先后找一个能在本机识别的；都不行再试中文
    static func pick(_ languages: [String], supports: (String) -> Bool) -> String? { (languages + ["zh-CN"]).first(where: supports) }
    /// 权限的说明没有打进包里时去问权限，系统会直接把应用关掉：先看一眼
    static func explained(_ b: Bundle = .main) -> Bool { ["NSMicrophoneUsageDescription", "NSSpeechRecognitionUsageDescription"].allSatisfy { b.object(forInfoDictionaryKey: $0) != nil } }

    func ready() async -> Dictation.Block? {
        guard Self.explained() else { return .init(why: "这个安装包里没有语音输入的权限说明，用不了") }
        // 先看能不能做，再问权限：做不了还去要麦克风，没有道理
        guard let id = Self.pick(Locale.preferredLanguages, supports: { SFSpeechRecognizer(locale: Locale(identifier: $0))?.supportsOnDeviceRecognition == true }) else {
            return .init(why: "这台电脑上还没有本机的语音识别。到「系统设置 › 键盘」打开听写、等语言下载好再试", settings: "com.apple.Keyboard-Settings.extension")
        }
        recognizer = SFSpeechRecognizer(locale: Locale(identifier: id))
        guard await Self.askMic() else { return .init(why: "没有麦克风权限，语音输入用不了", settings: Self.mic) }
        guard await Self.askSpeech() else { return .init(why: "没有语音识别权限，语音输入用不了", settings: Self.speech) }
        return recognizer?.isAvailable == true ? nil : .init(why: "系统的语音识别现在用不了，过一会儿再试")
    }
    private nonisolated static func askMic() async -> Bool { await AVCaptureDevice.requestAccess(for: .audio) }
    private nonisolated static func askSpeech() async -> Bool { await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) } } }

    func start(heard: @escaping @MainActor (String, Bool) -> Void, level: @escaping @MainActor (Double) -> Void, failed: @escaping @MainActor (String) -> Void) throws {
        self.heard = heard; self.failed = failed
        let e = AVAudioEngine(), format = e.inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw Dictation.Block(why: "没有找到能用的麦克风") }
        engine = e; listen()
        Self.tap(e.inputNode, format, box: box, level: level)
        e.prepare(); try e.start()
        watch = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: e, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.failed("麦克风换了") } }
    }
    /// 正在用的那个识别请求：声音在另一条线程上来，隔着锁拿
    private final class Box: @unchecked Sendable {
        private let lock = NSLock(); private var r: SFSpeechAudioBufferRecognitionRequest?
        func set(_ n: SFSpeechAudioBufferRecognitionRequest?) { lock.withLock { r = n } }
        func add(_ b: AVAudioPCMBuffer) { lock.withLock { r?.append(b) } }
    }
    private let box = Box()
    private nonisolated static func tap(_ node: AVAudioInputNode, _ format: AVAudioFormat, box: Box, level: @escaping @MainActor (Double) -> Void) {
        node.installTap(onBus: 0, bufferSize: 4096, format: format) { b, _ in
            box.add(b)
            let v = loudness(b); Task { @MainActor in level(v) }
        }
    }
    /// 声音多大：-50 分贝以下算没声音，-10 以上算满
    private nonisolated static func loudness(_ b: AVAudioPCMBuffer) -> Double {
        guard let p = b.floatChannelData?[0], b.frameLength > 0 else { return 0 }
        var sum: Float = 0; for i in 0..<Int(b.frameLength) { sum += p[i] * p[i] }
        let db = 10 * log10(Double(sum) / Double(b.frameLength) + 1e-9); return min(1, max(0, (db + 50) / 40))
    }
    /// 开一轮识别。系统说完一句会自己收尾：麦克风不停，接着开下一轮
    private func listen() {
        turn += 1; let now = turn, r = SFSpeechAudioBufferRecognitionRequest()
        r.requiresOnDeviceRecognition = true; r.shouldReportPartialResults = true; r.addsPunctuation = true
        request = r; box.set(r); task = recognizer.flatMap { Self.run($0, r) { [weak self] s, done, bad in self?.got(s, done, bad, now) } }
    }
    private nonisolated static func run(_ z: SFSpeechRecognizer, _ r: SFSpeechAudioBufferRecognitionRequest, _ back: @escaping @MainActor (String?, Bool, Bool) -> Void) -> SFSpeechRecognitionTask {
        z.recognitionTask(with: r) { got, err in
            let s = got?.bestTranscription.formattedString, done = got.map { $0.isFinal || $0.speechRecognitionMetadata != nil } ?? false, end = err != nil || got?.isFinal == true
            Task { @MainActor in back(s, done, end) }
        }
    }
    private func got(_ s: String?, _ done: Bool, _ end: Bool, _ now: Int) {
        guard now == turn, engine != nil else { return }
        if let s, !s.isEmpty { fails = 0; heard(s, done) }
        guard end else { return }
        // 停了一会儿没说话也会报一次错：接着听。连着好几次一个字都没有，就不听了
        fails += 1; if fails > 4 { failed("好一会儿没有听到说话"); return }
        heard("", true); listen()
    }
    func stop() {
        turn += 1; if let watch { NotificationCenter.default.removeObserver(watch) }; watch = nil
        engine?.inputNode.removeTap(onBus: 0); engine?.stop(); engine = nil
        box.set(nil); request?.endAudio(); task?.cancel(); request = nil; task = nil
    }
}
