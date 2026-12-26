// 写安装窗口的布局（访达认的 .DS_Store）：窗口多大、图标摆哪、用哪张背景
//   swift packaging/dmg-layout.swift /Volumes/Ave\ 群聊 "Ave 群聊.app"      写
//   swift packaging/dmg-layout.swift --check /Volumes/Ave\ 群聊             读回来核对
// 自己写这个文件，不让访达去摆：不用在屏幕上弹窗口，也不用给自动化权限
import Foundation

let W = 680, H = 458, icon = 120.0, spots = [(180, 180), (500, 180)]   // 和 dmg-art.swift 对得上
func be(_ n: Int) -> Data { withUnsafeBytes(of: UInt32(n).bigEndian) { Data($0) } }
func num(_ d: Data, _ at: Int) -> Int { d[(d.startIndex + at)..<(d.startIndex + at + 4)].reduce(0) { $0 << 8 | Int($1) } }
func plist(_ o: [String: Any]) -> Data { try! PropertyListSerialization.data(fromPropertyList: o, format: .binary, options: 0) }

/// 老式的「替身」记录：访达靠它找背景图。系统还留着这个函数，只是头文件里标了弃用
typealias NewAlias = @convention(c) (UnsafePointer<CChar>?, UnsafePointer<CChar>, UInt32, UnsafeMutablePointer<UnsafeMutablePointer<UnsafeMutablePointer<UInt8>>?>, UnsafeMutablePointer<UInt8>?) -> Int32
typealias AliasSize = @convention(c) (UnsafeMutablePointer<UnsafeMutablePointer<UInt8>>) -> Int
let core = dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_NOW)
func alias(_ path: String) -> Data {
    let make = unsafeBitCast(dlsym(core, "FSNewAliasFromPath")!, to: NewAlias.self), size = unsafeBitCast(dlsym(core, "GetAliasSize")!, to: AliasSize.self)
    var h: UnsafeMutablePointer<UnsafeMutablePointer<UInt8>>?
    let e = make(nil, path, 0, &h, nil); guard e == 0, let h else { fatalError("做不出替身：\(e)") }
    return Data(bytes: h.pointee, count: size(h))
}

struct Record { var name: String, id: String, type: String, value: Data }
func store(_ list: [Record]) -> Data {
    var leaf = be(0) + be(list.count)
    for r in list.sorted(by: { ($0.name.lowercased(), $0.id) < ($1.name.lowercased(), $1.id) }) {
        let n = r.name.data(using: .utf16BigEndian)!
        leaf += be(n.count / 2) + n + Data(r.id.utf8) + Data(r.type.utf8) + (r.type == "blob" ? be(r.value.count) : Data()) + r.value
    }
    precondition(leaf.count <= 4096, "一页放不下：\(leaf.count)")
    // 整个文件是一块一块分的（伙伴分配）：0 文件头、32 目录、2048 分配表、4096 那一页记录。位置都从第 4 个字节算起
    var root = be(3) + be(0) + be(2048 | 11) + be(32 | 5) + be(4096 | 12) + Data(count: 253 * 4)
    root += be(1) + Data([4]) + Data("DSDB".utf8) + be(1)
    for p in 0..<32 { let free = (6...10).contains(p) || (13...30).contains(p) ? [1 << p] : []; root += be(free.count); for f in free { root += be(f) } }
    var out = Data(count: 8192)
    func put(_ d: Data, _ at: Int) { out.replaceSubrange(at..<(at + d.count), with: d) }
    put(Data("Bud1".utf8) + be(2048) + be(2048) + be(2048) + be(0x100c) + be(0x87) + be(0x200b) + be(0), 0)
    put(be(2) + be(0) + be(list.count) + be(1) + be(4096), 32)
    put(root, 2048); put(leaf, 4096)
    return be(1) + out
}
func read(_ f: Data) -> [Record] {
    let d = Data(f.dropFirst(4)); precondition(String(decoding: d.prefix(4), as: UTF8.self) == "Bud1")
    let root = num(d, 4), n = num(d, root); func block(_ i: Int) -> Int { num(d, root + 8 + i * 4) & ~31 }
    var p = root + 8 + (n + 255) / 256 * 1024 + 4; p += 1 + Int(d[p]); let dir = block(num(d, p)); precondition(num(d, dir + 4) == 0, "不止一页")
    p = block(num(d, dir)); let count = num(d, p + 4); p += 8
    func take(_ k: Int) -> Data { defer { p += k }; return Data(d[p..<(p + k)]) }
    return (0..<count).map { _ in
        let name = String(data: take(num(take(4), 0) * 2), encoding: .utf16BigEndian)!, id = String(decoding: take(4), as: UTF8.self), type = String(decoding: take(4), as: UTF8.self)
        return Record(name: name, id: id, type: type, value: type == "blob" ? take(num(take(4), 0)) : type == "bool" ? take(1) : ["comp", "dutc"].contains(type) ? take(8) : take(4))
    }
}

let a = CommandLine.arguments
if a[1] == "--check" {
    let l = read(try! Data(contentsOf: URL(fileURLWithPath: a[2] + "/.DS_Store")))
    for r in l where r.id == "Iloc" { print("图标", r.name, num(r.value, 0), num(r.value, 4), FileManager.default.fileExists(atPath: a[2] + "/" + r.name) ? "" : "（没有这个文件）") }
    for r in l where ["bwsp", "icvp"].contains(r.id) {
        let o = try! PropertyListSerialization.propertyList(from: r.value, format: nil) as! [String: Any]
        print(r.id, o["WindowBounds"] ?? "图标大小 \(o["iconSize"] ?? "?") 背景 \(o["backgroundType"] ?? "?") 替身 \((o["backgroundImageAlias"] as? Data)?.count ?? 0) 字节")
        if let b = o["backgroundImageAlias"] as? Data {
            let old = CFURLCreateBookmarkDataFromAliasRecord(nil, b as CFData).takeRetainedValue() as Data; var stale = false
            print("替身指向", (try? URL(resolvingBookmarkData: old, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &stale).path) ?? "找不到")
        }
    }
    for r in l where r.id == "pBBk" { var stale = false; print("书签指向", (try? URL(resolvingBookmarkData: r.value, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &stale).path) ?? "找不到") }
} else {
    let v = a[1], bg = v + "/.background/bg.tiff"
    let bwsp: [String: Any] = ["WindowBounds": "{{240, 160}, {\(W), \(H)}}", "ShowSidebar": false, "ContainerShowSidebar": false, "ShowToolbar": false, "ShowStatusBar": false, "ShowPathbar": false, "ShowTabView": false, "PreviewPaneVisibility": false, "SidebarWidth": 180]
    let icvp: [String: Any] = ["viewOptionsVersion": 1, "backgroundType": 2, "backgroundColorRed": 1.0, "backgroundColorGreen": 1.0, "backgroundColorBlue": 1.0, "backgroundImageAlias": alias(bg), "arrangeBy": "none", "iconSize": icon, "textSize": 13.0, "labelOnBottom": true,
                               "showIconPreview": true, "showItemInfo": false, "gridSpacing": 100.0, "gridOffsetX": 0.0, "gridOffsetY": 0.0, "scrollPositionX": 0.0, "scrollPositionY": 0.0]
    func at(_ p: (Int, Int)) -> Data { be(p.0) + be(p.1) + be(0xffff_ffff) + be(0xffff_0000) }
    let mark = try! URL(fileURLWithPath: bg).bookmarkData()
    try! store([Record(name: ".", id: "bwsp", type: "blob", value: plist(bwsp)), Record(name: ".", id: "icvl", type: "type", value: Data("icnv".utf8)), Record(name: ".", id: "icvp", type: "blob", value: plist(icvp)),
                Record(name: ".", id: "pBBk", type: "blob", value: mark), Record(name: ".", id: "vSrn", type: "long", value: be(1)),
                Record(name: a[2], id: "Iloc", type: "blob", value: at(spots[0])), Record(name: "Applications", id: "Iloc", type: "blob", value: at(spots[1]))]).write(to: URL(fileURLWithPath: v + "/.DS_Store"))
}
