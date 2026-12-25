import SwiftUI
import ChatCore

/// 表情面板里有哪些表情。都是系统自带的表情字符，发出去就是普通文字
enum EmojiCatalog {
    struct Group: Identifiable { let id: String, name: String, icon: String, items: [String] }
    /// 还没用过表情时，「常用」里先放这几个
    static let starter = ["👍", "❤️", "😂", "🔥", "🙏", "🎉", "👀", "💪"]
    static let groups: [Group] = [
        Group(id: "face", name: "表情", icon: "face.smiling", items: split("😀 😃 😄 😁 😆 🥹 😅 😂 🤣 🥲 😊 😇 🙂 🙃 😉 😌 😍 🥰 😘 😗 😋 😛 😜 🤪 😝 🤑 🤗 🤭 🤫 🤔 🫡 🤐 🤨 😐 😑 😶 😏 😒 🙄 😬 😮‍💨 🤥 😔 😪 😴 😷 🤒 🤕 🤢 🤮 🥵 🥶 🥴 😵 🤯 🤠 🥳 😎 🤓 🧐 😕 😟 🙁 😮 😯 😲 😳 🥺 😦 😧 😨 😰 😥 😢 😭 😱 😖 😣 😞 😓 😩 😫 🥱 😤 😡 😠 🤬 😈 💀 💩 🤡 👻 👽 🤖")),
        Group(id: "hand", name: "手势和人", icon: "hand.thumbsup", items: split("👍 👎 👌 🤌 🤏 ✌️ 🤞 🫰 🤟 🤘 🤙 👈 👉 👆 👇 ☝️ ✋ 🤚 🖐️ 🖖 👋 🤝 🙏 👏 🙌 🫶 👐 🤲 ✍️ 💪 🫵 🫱 🫲 👀 🧠 🫂 🙋 🙆 🙅 🤷 🤦 🙇 💁 🧑‍💻 🧑‍🚀 🦸")),
        Group(id: "heart", name: "心和符号", icon: "heart", items: split("❤️ 🧡 💛 💚 💙 💜 🖤 🤍 🤎 💔 ❤️‍🔥 💕 💞 💓 💗 💖 💘 💝 💯 💢 💥 💫 💦 💤 ✨ ⭐ 🌟 ⚡ 🔥 🎯 ✅ ❌ ❓ ❗ ⚠️ 🚫 🔔 🔕 ➕ ➖ ♻️ 🆗 🆕 🔝")),
        Group(id: "nature", name: "动物和自然", icon: "leaf", items: split("🐶 🐱 🐭 🐹 🐰 🦊 🐻 🐼 🐨 🐯 🦁 🐮 🐷 🐸 🐵 🙈 🙉 🙊 🐔 🐧 🐦 🦆 🦅 🦉 🐺 🐴 🦄 🐝 🦋 🐢 🐍 🐙 🐬 🐳 🦈 🐂 🐻‍❄️ 🌵 🌲 🌴 🍀 🌸 🌹 🌻 🌙 ☀️ 🌈 ☁️ ❄️ 🌊")),
        Group(id: "food", name: "吃的喝的", icon: "cup.and.saucer", items: split("🍎 🍊 🍋 🍌 🍉 🍇 🍓 🍑 🍍 🥝 🍅 🥑 🌽 🥕 🍞 🧀 🍳 🍔 🍟 🍕 🌭 🌮 🍜 🍝 🍣 🍱 🍙 🍚 🥟 🍤 🍦 🍰 🎂 🍪 🍫 🍬 🍿 ☕ 🍵 🧋 🥤 🍺 🍻 🥂 🍷 🍾")),
        Group(id: "thing", name: "活动和东西", icon: "gift", items: split("🎉 🎊 🎁 🎈 🏆 🥇 🥈 🥉 🏅 🎮 🎲 🎨 🎬 🎤 🎧 🎵 ⚽ 🏀 🎾 🏓 🚀 ✈️ 🚗 🚲 ⏰ ⏳ 📱 💻 ⌨️ 📷 💡 🔑 🔒 🔨 📌 📎 ✂️ 📝 📅 📈 📉 📊 💰 💵 💎 🪙 💳 🧧 📢 📣")),
    ]
    private static func split(_ s: String) -> [String] { s.split(separator: " ").map(String.init) }

    /// 「常用」那一排：用过的排前面，不够就拿默认的几个补上，不重复
    static func recent(_ used: [String], count: Int = 16) -> [String] {
        var out: [String] = []
        for e in used + starter where !e.isEmpty && !out.contains(e) { out.append(e) }
        return Array(out.prefix(count))
    }
    /// 用了一个以后「常用」怎么排：最新用的在最前，最多留 16 个
    static func remember(_ e: String, in used: [String], keep: Int = 16) -> [String] { Array(([e] + used.filter { $0 != e }).prefix(keep)) }
}

/// 表情面板：浮在输入框上面（在窗口里画，不另开系统窗口），点一个就插到光标那里，面板不收起，可以连着点
struct EmojiPicker: View {
    @Environment(AppModel.self) private var app
    let onPick: (String) -> Void
    @State private var jump: String?
    /// 「常用」那一排在面板打开时定下来：边点边重排的话，下面的表情会跟着挪位置，连着点容易点错
    @State private var recent: [String] = []
    private let columns = Array(repeating: GridItem(.fixed(36), spacing: 2), count: 8)

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        section("recent", "常用", recent, local: true)
                        ForEach(EmojiCatalog.groups) { g in section(g.id, g.name, g.items, local: false) }
                    }.padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 10)
                }
                .scrollIndicators(.never)
                .onChange(of: jump) { _, id in if let id { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id, anchor: .top) }; jump = nil } }
            }
            Rectangle().fill(Theme.line2.opacity(0.7)).frame(height: 0.5)
            HStack(spacing: 2) {
                tab("recent", "clock", "常用")
                ForEach(EmojiCatalog.groups) { g in tab(g.id, g.icon, g.name) }
            }.padding(.horizontal, 8).frame(height: 40)
        }
        .frame(width: 324).frame(maxHeight: 320).glass(RoundedRectangle(cornerRadius: 16))
        .onAppear { recent = EmojiCatalog.recent(app.local.data.recentEmoji) }
    }

    private func section(_ id: String, _ name: String, _ items: [String], local: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) { Text(name).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.muted); if local { Tag.local } }.frame(height: 22).padding(.leading, 4)
            LazyVGrid(columns: columns, alignment: .leading, spacing: 2) { ForEach(items, id: \.self) { e in EmojiCell(emoji: e) { pick(e) } } }
        }.id(id)
    }
    private func tab(_ id: String, _ icon: String, _ name: String) -> some View {
        IconButton(icon: icon, help: name, size: 30) { jump = id }.frame(maxWidth: .infinity)
    }
    private func pick(_ e: String) {
        onPick(e)
        app.local.data.recentEmoji = EmojiCatalog.remember(e, in: app.local.data.recentEmoji)
    }
}

private struct EmojiCell: View {
    let emoji: String
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) { Text(emoji).font(.system(size: 23)).frame(width: 36, height: 36).background(hover ? Theme.hover : .clear, in: .rect(cornerRadius: 8)).contentShape(.rect) }
            .buttonStyle(.plain).onHover { hover = $0 }.accessibilityLabel(emoji)
    }
}
