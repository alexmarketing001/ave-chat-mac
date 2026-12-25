import SwiftUI
import AppKit
import ChatCore

/// 同一个群里手里已有的图片、视频（旧到新）：看大图时左右翻的就是这一串
@MainActor enum MediaGallery {
    /// 视频的中转地址带着 t=video：靠它分图片和视频，不用给 Viewing 加字段
    static func isVideo(_ v: Viewing) -> Bool { v.full.contains("&t=video") }
    static func items(_ app: AppModel) -> [Viewing] {
        let store = app.store
        guard let chat = store.selected, let c = store.conversations[chat] else { return [] }
        let line = Timeline(), hidden = app.local.data.hiddenMessages[chat] ?? []
        var out: [Viewing] = []
        for m in c.messages where !m.recalled && !hidden.contains(m.seq) {
            for p in m.pieces {
                switch p {
                case let .image(thumb, full, _, _): if let f = store.mediaPath(full) { out.append(Viewing(thumb: store.mediaPath(thumb), full: f, title: "\(m.name) · \(line.clock(m.sentAt))")) }
                case let .video(cover, url, _, _, _): if let f = store.mediaPath(url, kind: .video) { out.append(Viewing(thumb: store.mediaPath(cover), full: f, title: "\(m.name) · \(line.clock(m.sentAt))")) }
                default: break
                }
            }
        }
        return out
    }
    /// 现在看的是第几张（从 0 数）、一共几张。不在这一串里（比如合并转发里的图）回 nil
    static func place(_ app: AppModel) -> (index: Int, all: [Viewing])? {
        guard let cur = app.ui.viewer else { return nil }
        let all = items(app)
        return all.firstIndex { $0.full == cur.full }.map { ($0, all) }
    }
    /// 往前（-1）、往后（+1）翻一张。到头了回 false
    @discardableResult static func move(_ app: AppModel, by step: Int) -> Bool {
        guard let (i, all) = place(app), all.indices.contains(i + step) else { return false }
        app.ui.viewer = all[i + step]; return true
    }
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
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
}

/// 盖住整个窗口看大图、看视频。方向键和两侧按钮左右翻，双击放大、放大后能拖，Esc 关掉
struct MediaViewer: View {
    let item: Viewing, close: () -> Void
    @Environment(AppModel.self) private var app
    @Environment(\.imageLoader) private var loader
    @State private var image: NSImage?
    @State private var failed = false
    @State private var zoom: CGFloat = 1
    @State private var offset = CGSize.zero
    @State private var dragFrom: CGSize?
    @State private var pinchFrom: CGFloat?
    @State private var index = 0
    @State private var total = 0
    @State private var video = VideoSession()
    @State private var saving = false
    /// 点了几次「再试一次」：变了就重新取
    @State private var tries = 0
    private var isVideo: Bool { MediaGallery.isVideo(item) }

    var body: some View {
        ZStack {
            // 点空白处关掉
            Button(action: close) { Color(white: 0.05).opacity(0.94).contentShape(.rect) }.buttonStyle(.plain).accessibilityLabel("关闭")
            GeometryReader { g in
                let box = CGSize(width: max(100, g.size.width - 150), height: max(100, g.size.height - 132))
                Group {
                    if isVideo { VideoStage(path: item.full, thumb: item.thumb, session: video).frame(width: box.width, height: box.height) }
                    else { picture.frame(width: box.width, height: box.height).scaleEffect(zoom).offset(offset).gesture(pan).gesture(pinch).onTapGesture(count: 2, perform: flip).onTapGesture {} }
                }.frame(width: g.size.width, height: g.size.height).padding(.top, 8)
            }.clipped()
            VStack(spacing: 0) { bar; Spacer(); if total > 1 { Text("方向键左右翻 · 双击放大 · Esc 关闭").font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.45)).padding(.bottom, 14) } }
            HStack {
                side("chevron.left", "上一张（←）", show: index > 0) { MediaGallery.move(app, by: -1) }
                Spacer()
                side("chevron.right", "下一张（→）", show: index < total - 1) { MediaGallery.move(app, by: 1) }
            }.padding(.horizontal, 18)
        }
        .task(id: "\(tries) \(item.full)") {
            zoom = 1; offset = .zero; failed = false
            if let p = MediaGallery.place(app) { index = p.index; total = p.all.count } else { index = 0; total = 0 }
            guard !isVideo else { image = nil; return }
            image = loader?.cached(item.full)
            guard image == nil else { return }
            // 快速来回翻：上一张的任务被取消了，它晚回来也不能改这一张的画面
            let img = await loader?.load(item.full)
            guard !Task.isCancelled else { return }
            image = img; failed = img == nil
        }
        .background(KeyCatcher(handle: key)).onDisappear { video.close() }
        .accessibilityAddTraits(.isModal)
    }

    @ViewBuilder private var picture: some View {
        // 小图不硬拉大（会糊）：最多画到原图那么大
        if let image { Image(nsImage: image).resizable().aspectRatio(contentMode: .fit).frame(maxWidth: max(120, image.size.width), maxHeight: max(120, image.size.height)) }
        else {
            ZStack {
                // 原图没到之前先垫着小图
                RemoteImage(path: item.thumb, fill: false) { Color.clear }.opacity(failed ? 0.3 : 0.6)
                if failed {
                    VStack(spacing: 8) {
                        Image(systemName: "photo.badge.exclamationmark").font(.system(size: 30, weight: .light)); Text("原图没有取到").font(.system(size: 14, weight: .regular))
                        // 和视频的失败页一样给一个重试
                        Button { loader?.forget(item.full); tries += 1 } label: { Text("再试一次").font(.system(size: 13, weight: .regular)).foregroundStyle(.white).padding(.horizontal, 14).frame(height: 30).background(.white.opacity(0.16), in: .capsule).contentShape(.capsule) }.buttonStyle(.plain).padding(.top, 4)
                    }.foregroundStyle(.white.opacity(0.85))
                }
                else { ProgressView().controlSize(.large).colorScheme(.dark) }
            }
        }
    }
    private var pan: some Gesture {
        DragGesture().onChanged { v in guard zoom > 1 else { return }; let from = dragFrom ?? offset; dragFrom = from; offset = CGSize(width: from.width + v.translation.width, height: from.height + v.translation.height) }.onEnded { _ in dragFrom = nil }
    }
    private var pinch: some Gesture {
        MagnifyGesture().onChanged { v in let from = pinchFrom ?? zoom; pinchFrom = from; zoom = min(6, max(1, from * v.magnification)); if zoom == 1 { offset = .zero } }.onEnded { _ in pinchFrom = nil }
    }

    private var bar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).font(.system(size: 13.5, weight: .regular)).foregroundStyle(.white.opacity(0.92)).lineLimit(1)
                if total > 1 { Text("第 \(index + 1) 张，共 \(total) 张").font(.system(size: 11.5).monospacedDigit()).foregroundStyle(.white.opacity(0.6)) }
            }
            Spacer()
            if !isVideo { tool(zoom > 1 ? "minus.magnifyingglass" : "plus.magnifyingglass", zoom > 1 ? "还原大小" : "放大（也可以双击图片）", off: image == nil, flip) }
            if !isVideo { tool("doc.on.doc", "复制图片", off: image == nil, copy) }
            tool("arrow.down.to.line", isVideo ? "把视频存到「下载」" : "存到「下载」", off: saving || (!isVideo && failed), save)
            tool("xmark", "关闭（Esc）", off: false, close)
        }
        // 左上角是红黄绿三个钮，字从它们右边开始
        .padding(.leading, 88).padding(.trailing, 16).frame(height: 56)
    }
    private func tool(_ icon: String, _ help: String, off: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white.opacity(off ? 0.35 : 1)).frame(width: 34, height: 34).background(.white.opacity(0.14), in: .circle).contentShape(.circle) }
            .buttonStyle(.plain).disabled(off).help(help).accessibilityLabel(help)
    }
    @ViewBuilder private func side(_ icon: String, _ help: String, show: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: icon).font(.system(size: 17, weight: .semibold)).foregroundStyle(.white).frame(width: 42, height: 42).background(.white.opacity(0.14), in: .circle).contentShape(.circle) }
            .buttonStyle(.plain).help(help).accessibilityLabel(help).opacity(show ? 1 : 0).disabled(!show)
    }

    /// 键盘：左右翻、Esc 关、空格播放 / 暂停视频
    private func key(_ e: NSEvent) -> Bool {
        guard app.ui.viewer != nil, !e.modifierFlags.contains(.command), !(e.keyCode == 53 && ConfirmCenter.shared.current != nil) else { return false }
        switch e.keyCode {
        case 123: MediaGallery.move(app, by: -1); return true
        case 124: MediaGallery.move(app, by: 1); return true
        case 53: close(); return true
        case 49: if isVideo { NotificationCenter.default.post(name: .mediaViewerSpace, object: nil); return true }; return false
        default: return false
        }
    }
    /// 放大 / 还原
    private func flip() { withAnimation(.easeOut(duration: 0.18)) { if zoom > 1 { zoom = 1; offset = .zero } else { zoom = 2.5 } } }
    private func copy() {
        guard let image else { return }
        // 截图检查时不动用户的剪贴板
        if !app.probing { NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects([image]) }
        app.toast("图片已复制")
    }
    private func save() {
        let dir = MediaSave.folder(app), path = item.full, api = app.store.api, where_ = app.probing ? "临时文件夹（截图检查中）" : "「下载」"
        if isVideo {
            // 视频都是整段取成文件再播的：手里没有文件就是还没取完或者没取到
            guard let f = video.file else { app.toast(video.phase == .loading ? "视频还没取完，等一下再存" : "视频没有取到，存不了"); return }
            let to = MediaSave.free(MediaSave.name(path: path, ext: f.pathExtension.isEmpty ? "mp4" : f.pathExtension, kind: "视频"), in: dir)
            do { try FileManager.default.copyItem(at: f, to: to); app.toast("已存到\(where_)：\(to.lastPathComponent)") } catch { app.toast("没有存上：\(error.localizedDescription)") }
            return
        }
        saving = true
        Task {
            defer { saving = false }
            do {
                // 存原样的文件，不是解码以后再压一遍的
                let data = try await api.media(path: path)
                let to = MediaSave.free(MediaSave.name(path: path, ext: MediaSave.kind(of: data) ?? "jpg"), in: dir)
                try data.write(to: to, options: .atomic)
                app.toast("已存到\(where_)：\(to.lastPathComponent)")
            } catch let e as ChatError { app.toast("没有存上：\(e.text)") } catch { app.toast("没有存上：\(error.localizedDescription)") }
        }
    }
}
