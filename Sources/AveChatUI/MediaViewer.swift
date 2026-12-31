import SwiftUI
import AppKit
import ChatCore

/// 同一个群里手里已有的图片、视频（旧到新）：看大图时左右翻的就是这一串
@MainActor enum MediaGallery {
    /// 视频的中转地址带着 t=video：靠它分图片和视频，不用给 Viewing 加字段
    nonisolated static func isVideo(_ v: Viewing) -> Bool { v.full.contains("&t=video") }
    static func items(_ app: AppModel, chat: String? = nil) -> [Viewing] {
        let store = app.store
        guard let chat = chat ?? store.selected, let c = store.conversations[chat] else { return [] }
        let line = Timeline(), hidden = app.local.data.hiddenMessages[chat] ?? []
        var out: [Viewing] = []
        for m in c.held where !m.recalled && !hidden.contains(m.seq) {
            for (i, p) in m.pieces.enumerated() {
                func add(_ thumb: String, _ full: String?, _ w: Double, _ h: Double, _ small: String = "") {
                    guard let full else { return }
                    let from = ViewSource(uid: m.senderID, name: app.name(of: m.senderID, fallback: m.name), avatar: store.mediaPath(m.avatarURL), chat: chat, seq: m.seq, piece: i, at: m.sentAt, width: w, height: h)
                    out.append(Viewing(thumb: store.mediaPath(thumb), full: full, title: "\(m.name) · \(line.clock(m.sentAt))", from: from, small: small.isEmpty ? nil : store.mediaPath(small)))
                }
                switch p {
                case let .image(thumb, full, w, h, small): add(thumb, store.mediaPath(full), w, h, small)
                case let .video(cover, url, w, h, _, _): add(cover, store.mediaPath(url, kind: .video), w, h)
                default: break
                }
            }
        }
        return out
    }
    /// 是这一串里的第几张。知道是哪条消息的第几段就照着找（同一张图发了两遍也分得清），不知道的按地址找
    static func index(_ v: Viewing, in all: [Viewing]) -> Int? {
        if v.from.face { return nil }
        if v.from.seq > 0 { return all.firstIndex { $0.spot == v.spot } }
        return v.from == ViewSource() ? all.firstIndex { $0.full == v.full } : nil
    }
    /// 现在看的是第几张（从 0 数）、一共几张。不在这一串里（头像、合并转发里的图）回 nil
    static func place(_ app: AppModel) -> (index: Int, all: [Viewing])? {
        guard let cur = app.ui.viewer, !cur.from.face else { return nil }
        let all = items(app, chat: cur.from.chat.isEmpty ? nil : cur.from.chat)
        return index(cur, in: all).map { ($0, all) }
    }
    /// 往前（-1）、往后（+1）翻一张。到头了回 false
    @discardableResult static func move(_ app: AppModel, by step: Int) -> Bool {
        guard let (i, all) = place(app), all.indices.contains(i + step) else { return false }
        app.ui.viewer = all[i + step]; return true
    }
    /// 点了消息里的一张图
    static func viewing(_ c: PieceContext, thumb: String?, full: String, _ app: AppModel) -> Viewing {
        if c.seq > 0, let v = items(app, chat: c.chat).first(where: { $0.from.seq == c.seq && $0.from.piece == c.index }) { return v }
        return Viewing(thumb: thumb, full: full, title: c.title, from: ViewSource(uid: c.sender, name: c.title, avatar: app.store.people[c.sender].flatMap { app.store.mediaPath($0.avatarURL) }, at: c.at))
    }
    /// 资料页「图片和视频」里点了一格；nil = 地址不在允许的范围里
    static func viewing(_ m: Contacts.Media, in chat: String, _ app: AppModel) -> Viewing? { items(app, chat: chat).first { $0.from.seq == m.seq && "\($0.from.seq)-\($0.from.piece)" == m.id } }
    /// 同一格在登记表里的名字，给 .flies 用
    static func spot(_ m: Contacts.Media, in chat: String) -> String { Viewing.spot(chat: chat, seq: m.seq, piece: Int(m.id.split(separator: "-").last ?? "") ?? 0) }
}

/// 把图片、视频存到「下载」文件夹
enum MediaSave {
    /// 按文件开头的几个字节认图片格式
    static func kind(of d: Data) -> String? {
        let b = [UInt8](d.prefix(12))
        if b.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "png" }
        if b.starts(with: [0xFF, 0xD8, 0xFF]) { return "jpg" }
        if b.starts(with: [0x47, 0x49, 0x46, 0x38]) { return "gif" }
        if b.count >= 12, b[0...3] == [0x52, 0x49, 0x46, 0x46], b[8...11] == [0x57, 0x45, 0x42, 0x50] { return "webp" }
        return nil
    }
    /// 文件名：用原地址最后一段（去掉不能当文件名的字符），后缀按内容定；原地址里没有像样的名字就用「Ave 图片 时间」
    static func name(path: String, ext: String, kind: String = "图片", now: Date = Date()) -> String {
        let raw = URLComponents(string: path)?.queryItems?.first { $0.name == "u" }?.value ?? ""
        var base = ((URL(string: raw)?.lastPathComponent ?? "") as NSString).deletingPathExtension
        base = String(base.unicodeScalars.filter { !CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t").contains($0) && $0.value >= 32 }.prefix(80)).trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        if base.isEmpty { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd-HHmmss"; base = "Ave \(kind) \(f.string(from: now))" }
        return base + "." + ext
    }
    /// 同名的不盖掉：后面加「 2」「 3」
    static func free(_ name: String, in dir: URL) -> URL {
        let stem = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var url = dir.appendingPathComponent(name), n = 2
        while FileManager.default.fileExists(atPath: url.path) { url = dir.appendingPathComponent("\(stem) \(n)" + (ext.isEmpty ? "" : ".\(ext)")); n += 1 }
        return url
    }
    /// 存到哪：平时是「下载」；截图检查时放临时目录，不往用户的文件夹里写东西
    @MainActor static func folder(_ app: AppModel) -> URL {
        let d = app.probing ? FileManager.default.temporaryDirectory.appendingPathComponent("AveChatProbe-下载", isDirectory: true) : FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        if app.probing { try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
        return d
    }
    /// 提示里怎么说这个地方
    @MainActor static func place(_ app: AppModel) -> String { app.probing ? "临时文件夹（截图检查中）" : "「下载」" }
    /// 现取一张图、一段视频放进 dir。聊天里的菜单、多选、资料页的图片墙都走这里
    @MainActor static func keep(_ path: String, video: Bool, in dir: URL, _ api: ChatAPI) async throws -> URL {
        if video {
            let got = try await api.mediaFile(path: path)
            let to = free(name(path: path, ext: MediaFile.ext(mime: got.mime, path: path, fallback: "mp4"), kind: "视频"), in: dir)
            do { try await Task.detached { try FileManager.default.moveItem(at: got.file, to: to) }.value } catch { MediaFile.remove(got.file); throw error }
            return to
        }
        // 取原样的内容，不是解码以后再压一遍的
        let data = try await api.media(path: path), to = free(name(path: path, ext: kind(of: data) ?? "jpg"), in: dir)
        try await Task.detached { try data.write(to: to, options: .atomic) }.value
        return to
    }
}

/// 看大图时能对这一张做的事：按钮、菜单、快捷键都走这里
@MainActor enum ViewerActions {
    static func run(_ a: ViewerAction, _ v: Viewing, _ app: AppModel, video: VideoSession?, window: NSWindow?, qr: QRCode? = nil) {
        switch a {
        case .locate:
            ViewerStage.shared.closePlainly(app)
            RowPanelState.shared.close(); app.ui.tab = .chats; app.ui.closePages(); app.jump(to: v.from.seq, in: v.from.chat)
        case .forward:
            // 选会话的面板画在主窗口里；能不能发由它那边的只读检查管
            ViewerStage.shared.closePlainly(app)
            RowPanelState.shared.close(); MenuActions.forward(v.from.chat, v.from.seq, app)
        case .copy: copy(v, app)
        case .openQR: if let qr { QRActions.open(qr, app) }
        case .copyQR: if let qr { QRActions.copy(qr, app) }
        case .save: save(v, app, video: video)
        case .saveAs: saveAs(v, app, video: video, window: window)
        case .hide:
            // 回到聊天里：那里有几秒钟的「撤销」
            ViewerStage.shared.closePlainly(app)
            RowPanelState.shared.close(); app.ui.closePages(); MenuActions.hide(v.from.chat, [v.from.seq], app)
        }
    }
    /// 点左下角的名字：去这个人、这个会话的资料页。没有来历的回 false
    static func canOpenSource(_ v: Viewing) -> Bool { !v.from.uid.isEmpty || !v.from.group.isEmpty }
    static func openSource(_ v: Viewing, _ app: AppModel) {
        guard canOpenSource(v) else { return }
        app.ui.viewer = nil
        if !v.from.uid.isEmpty { if app.ui.profile != v.from.uid { RowPanelState.shared.close(); app.ui.profile = v.from.uid } }
        else { openGroup(v.from.group, app) }
    }
    /// 打开一个会话的资料页。先切到那个会话：资料页是盖在它上面的
    private static func openGroup(_ chat: String, _ app: AppModel) {
        if app.store.selected != chat { app.open(chat) } else { app.ui.tab = .chats }
        app.ui.openInfo(chat)
    }

    static func copy(_ v: Viewing, _ app: AppModel) {
        guard !MediaGallery.isVideo(v) else { return }
        // 截图检查时不动用户的剪贴板：写进一块用完就丢的
        let scratch = app.probing ? NSPasteboard.withUniqueName() : nil, loader = app.loader
        Task {
            app.toast(await MenuActions.copyImage(at: v.full, loader: loader, to: scratch ?? .general) ? "图片已复制" : "图片没有取到，没有复制")
            scratch?.releaseGlobally()
        }
    }
    /// 取到要存的内容：视频是手里那份文件，图片取原样的内容（不是解码以后再压一遍的）
    private static func fetch(_ v: Viewing, _ app: AppModel, _ video: VideoSession?) async throws -> (name: String, write: @Sendable (URL) throws -> Void) {
        if MediaGallery.isVideo(v) {
            // 视频都是整段取成文件再播的：手里没有文件就是还没取完或者没取到
            guard let f = video?.file else { throw ChatError.failed(video?.phase == .loading ? "视频还没取完，等一下再存" : "视频没有取到") }
            return (MediaSave.name(path: v.full, ext: f.pathExtension.isEmpty ? "mp4" : f.pathExtension, kind: "视频"), { to in
                if FileManager.default.fileExists(atPath: to.path) { try FileManager.default.removeItem(at: to) }
                try FileManager.default.copyItem(at: f, to: to)
            })
        }
        let data = try await app.store.api.media(path: v.full)
        return (MediaSave.name(path: v.full, ext: MediaSave.kind(of: data) ?? "jpg", kind: v.from.face ? "头像" : "图片"), { try data.write(to: $0, options: .atomic) })
    }
    private static func why(_ e: Error) -> String { "没有存上：" + ((e as? ChatError)?.text ?? e.localizedDescription) }
    private static var saving = false
    static func save(_ v: Viewing, _ app: AppModel, video: VideoSession?) {
        // 连点几下只存一份
        guard !saving else { return }
        saving = true
        let dir = MediaSave.folder(app), place = MediaSave.place(app)
        Task {
            defer { saving = false }
            do { let f = try await fetch(v, app, video), to = try await ViewerStage.shared.aside { let to = MediaSave.free(f.name, in: dir); try f.write(to); return to }; app.toast("已存到\(place)：\(to.lastPathComponent)", saved: [to]) } catch { app.toast(why(error)) }
        }
    }
    static func saveAs(_ v: Viewing, _ app: AppModel, video: VideoSession?, window: NSWindow?) {
        Task {
            do {
                let f = try await fetch(v, app, video)
                // 截图检查时不弹系统面板：它会露到用户眼前
                guard !app.probing, !Backstage.on, let window, window.isVisible, window.attachedSheet == nil else { app.toast("另存为：\(f.name)（截图检查中，不弹保存面板）"); return }
                let p = NSSavePanel(); p.nameFieldStringValue = f.name; p.canCreateDirectories = true
                // 挂在大图窗口上：它比普通窗口高，单独弹出来会被压在后面
                guard await p.beginSheetModal(for: window) == .OK, let to = p.url else { return }
                try await ViewerStage.shared.aside { try f.write(to) }; app.toast("已存为：\(to.lastPathComponent)", saved: [to])
            } catch { app.toast(why(error)) }
        }
    }
}
