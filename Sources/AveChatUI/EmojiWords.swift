import SwiftUI
import AppKit

/// 按字找表情：中文词是自己写的，英文用系统给每个字符的正式名字（👍 = THUMBS UP SIGN），再补几个大家常打的。
/// 表情面板的搜索框、打冒号联想都查这一份。第一次用到时才建，之后都在内存里
enum EmojiWords {
    /// 表情 + 中文说法（空格隔开，前面的更贴切）+ 常打的英文。一行一类，用分号隔开
    private static let table = """
    😀 笑 开心 哈哈;😃 笑 开心 大笑;😄 笑 高兴 开心;😁 嘻嘻 露齿笑 得意;😆 大笑 哈哈 笑死;🥹 感动 忍住眼泪 想哭;😅 尴尬 汗 苦笑;😂 笑哭 笑死 哈哈 lol;🤣 笑翻 打滚 笑死 lol rofl;🥲 含泪笑 心酸 感动;😊 微笑 害羞 开心;😇 天使 乖 无辜;🙂 微笑 呵呵;🙃 倒脸 无语 反话;😉 眨眼 懂的;😌 安心 放松 满足;😍 喜欢 花痴 爱 好看;🥰 喜爱 幸福 爱你;😘 亲亲 飞吻 么么 kiss;😗 亲 嘟嘴 kiss;😋 好吃 馋 美味;😛 吐舌头 调皮;😜 吐舌头 搞怪 调皮;🤪 疯 搞怪 傻;😝 吐舌头 略略;🤑 发财 钱 财迷 money;🤗 抱抱 拥抱 hug;🤭 捂嘴 偷笑 哎呀;🤫 嘘 安静 保密;🤔 思考 想想 疑问 think;🫡 敬礼 收到 遵命 salute;🤐 闭嘴 不说 保密;🤨 怀疑 质疑 挑眉;😐 无语 面无表情;😑 无语 无奈;😶 沉默 无言;😏 坏笑 得意 哼;😒 不爽 嫌弃 无语;🙄 白眼 翻白眼 无语;😬 尴尬 龇牙;😮‍💨 叹气 松口气 唉 sigh;🤥 说谎 撒谎 骗人 lie;😔 失落 难过 沮丧;😪 困 瞌睡;😴 睡觉 睡 困 晚安 sleep;😷 口罩 生病;🤒 发烧 生病;🤕 受伤 头疼;🤢 恶心 想吐;🤮 吐 呕吐 恶心;🥵 热 好热 出汗;🥶 冷 好冷 冻;🥴 晕 醉 迷糊;😵 晕 头晕;🤯 震惊 炸裂 脑袋炸了;🤠 牛仔 帽子;🥳 庆祝 派对 生日 party;😎 酷 墨镜 帅 cool;🤓 书呆子 学霸 眼镜;🧐 研究 观察 仔细看;😕 困惑 疑惑;😟 担心 忧虑;🙁 不开心 难过 sad;😮 惊讶 哇 wow;😯 惊讶 吃惊;😲 震惊 吃惊 wow;😳 脸红 害羞 尴尬;🥺 求求 可怜 拜托 please;😦 惊讶 担心;😧 痛苦 惊恐;😨 害怕 恐惧;😰 冷汗 紧张 焦虑;😥 难过 失望 汗;😢 哭 难过 流泪 sad;😭 大哭 哭 痛哭 cry;😱 吓死 尖叫 恐怖;😖 难受 纠结;😣 难受 忍耐;😞 失望 难过 sad;😓 汗 冷汗 累;😩 累 崩溃 疲惫;😫 累 疲惫 受不了;🥱 哈欠 困 无聊;😤 哼 生气 不服;😡 生气 愤怒 怒 angry;😠 生气 不高兴 angry;🤬 骂人 爆粗 愤怒;😈 坏 恶魔 坏笑;💀 骷髅 死 笑死 dead;💩 便便 屎 大便 shit;🤡 小丑 joker;👻 鬼 幽灵;👽 外星人 alien;🤖 机器人 bot
    👍 赞 点赞 好 棒 同意 ok like yes good +1;👎 踩 差 不好 反对 bad no -1;👌 好的 没问题 可以 ok;🤌 意大利手势 精致;🤏 一点点 小;✌️ 耶 胜利 剪刀手 yeah peace;🤞 祈祷 好运 但愿 luck;🫰 比心 爱心 小心心;🤟 爱你 摇滚;🤘 摇滚 rock;🤙 打电话 联系;👈 左 左边 指;👉 右 右边 指;👆 上 上面 指 顶;👇 下 下面 指;☝️ 一 上面 注意;✋ 停 举手 五 stop;🤚 手背 停;🖐️ 手 五 张开;🖖 瓦肯 长寿;👋 你好 再见 拜拜 挥手 嗨 hi hello bye;🤝 握手 合作 成交 deal;🙏 谢谢 感谢 拜托 祈祷 求 thanks please pray;👏 鼓掌 拍手 棒 clap;🙌 万岁 举手 欢呼 太好了;🫶 比心 爱心 love;👐 张开手 抱;🤲 捧 双手;✍️ 写 记下 写字;💪 加油 肌肉 强壮 厉害 strong;🫵 你 指你;🫱 右手 伸手;🫲 左手 伸手;👀 看 眼睛 围观 瞧瞧 look;🧠 大脑 脑子 聪明;🫂 拥抱 抱抱 安慰 hug;🙋 举手 我 提问;🙆 可以 没问题 ok;🙅 不行 不要 拒绝 no;🤷 不知道 无所谓 摊手 shrug;🤦 捂脸 无语 服了 facepalm;🙇 鞠躬 抱歉 对不起 sorry;💁 介绍 前台 这边;🧑‍💻 程序员 开发 写代码 电脑 developer coder;🧑‍🚀 宇航员 登月 太空;🦸 超级英雄 英雄
    ❤️ 爱心 红心 爱 喜欢 love;🧡 橙心 爱心 love;💛 黄心 爱心 love;💚 绿心 爱心 love;💙 蓝心 爱心 love;💜 紫心 爱心 love;🖤 黑心 爱心;🤍 白心 爱心;🤎 棕心 爱心;💔 心碎 伤心 分手;❤️‍🔥 热爱 火热 爱心;💕 爱心 恋爱 love;💞 爱心 旋转的心;💓 心跳 爱心;💗 爱心 心动;💖 爱心 闪亮的心;💘 一见钟情 丘比特 爱心;💝 礼物 爱心;💯 满分 一百 完美 100;💢 生气 怒;💥 爆炸 爆 砰 boom;💫 头晕 星星;💦 汗 水 水滴;💤 睡觉 困 zzz sleep;✨ 闪亮 星星 亮晶晶;⭐ 星星 收藏 星;🌟 星星 闪亮;⚡ 闪电 快 电 fast;🔥 火 热门 厉害 燃 hot lit;🎯 目标 靶心 命中 精准 target;✅ 完成 对 可以 已办 done ok yes;❌ 错 不 取消 叉 no wrong;❓ 问号 疑问 什么 question;❗ 感叹号 注意 重要;⚠️ 警告 注意 小心 warning;🚫 禁止 不行 no ban;🔔 铃铛 提醒 通知;🔕 静音 免打扰 mute;➕ 加 加上 add;➖ 减 减去;♻️ 回收 循环 环保;🆗 好的 可以;🆕 新 新的;🔝 顶 置顶 最高
    🐶 狗 小狗 dog;🐱 猫 小猫 cat;🐭 老鼠 鼠;🐹 仓鼠;🐰 兔子 兔;🦊 狐狸;🐻 熊 跌 熊市 bear;🐼 熊猫;🐨 考拉;🐯 老虎 虎;🦁 狮子;🐮 牛 奶牛 牛市;🐷 猪;🐸 青蛙 pepe;🐵 猴子;🙈 不看 害羞 猴子;🙉 不听 猴子;🙊 不说 猴子;🐔 鸡;🐧 企鹅;🐦 鸟 小鸟;🦆 鸭子;🦅 老鹰 鹰;🦉 猫头鹰;🐺 狼;🐴 马;🦄 独角兽;🐝 蜜蜂;🦋 蝴蝶;🐢 乌龟 慢;🐍 蛇;🐙 章鱼;🐬 海豚;🐳 鲸鱼 巨鲸 大户 whale;🦈 鲨鱼;🐂 公牛 牛 牛市 涨 bull;🐻‍❄️ 北极熊;🌵 仙人掌;🌲 树 松树;🌴 椰子树 度假;🍀 四叶草 幸运 好运 luck;🌸 樱花 花;🌹 玫瑰 花;🌻 向日葵 花;🌙 月亮 晚安 晚上;☀️ 太阳 早安 晴天;🌈 彩虹;☁️ 云 多云;❄️ 雪 雪花 冷;🌊 海浪 浪 海
    🍎 苹果;🍊 橙子 橘子;🍋 柠檬 酸;🍌 香蕉;🍉 西瓜 吃瓜;🍇 葡萄;🍓 草莓;🍑 桃子;🍍 菠萝;🥝 猕猴桃 奇异果;🍅 番茄 西红柿;🥑 牛油果;🌽 玉米;🥕 胡萝卜;🍞 面包;🧀 奶酪 芝士;🍳 煎蛋 鸡蛋 早餐;🍔 汉堡;🍟 薯条;🍕 披萨;🌭 热狗;🌮 塔可 卷饼;🍜 面 拉面 面条;🍝 意面;🍣 寿司;🍱 便当 盒饭;🍙 饭团;🍚 米饭 饭;🥟 饺子;🍤 炸虾 虾;🍦 冰淇淋 甜筒;🍰 蛋糕 甜点;🎂 生日 蛋糕 生日快乐 birthday;🍪 饼干;🍫 巧克力;🍬 糖 糖果;🍿 爆米花 看戏 吃瓜;☕ 咖啡 早安 coffee;🍵 茶 喝茶;🧋 奶茶 珍珠奶茶;🥤 饮料 可乐;🍺 啤酒 喝酒 beer;🍻 干杯 啤酒 喝酒 cheers;🥂 干杯 香槟 庆祝 cheers;🍷 红酒 葡萄酒;🍾 香槟 庆祝 开香槟
    🎉 庆祝 恭喜 撒花 party congrats tada;🎊 庆祝 恭喜 彩球;🎁 礼物 礼品 gift;🎈 气球;🏆 奖杯 冠军 第一 winner;🥇 金牌 第一 冠军;🥈 银牌 第二;🥉 铜牌 第三;🏅 奖牌 奖章;🎮 游戏 手柄 game;🎲 骰子 运气;🎨 画画 设计 艺术 design;🎬 电影 开拍 视频;🎤 话筒 唱歌 麦克风;🎧 耳机 听歌 音乐;🎵 音乐 音符 歌;⚽ 足球;🏀 篮球;🎾 网球;🏓 乒乓球;🚀 火箭 起飞 拉升 冲 moon;✈️ 飞机 出差 旅行;🚗 车 汽车 开车;🚲 自行车 单车;⏰ 闹钟 时间 提醒;⏳ 沙漏 等待 等等 wait;📱 手机 电话;💻 电脑 笔记本;⌨️ 键盘;📷 相机 拍照;💡 灯泡 想法 点子 主意 idea;🔑 钥匙 密钥;🔒 锁 安全 锁仓;🔨 锤子 干活;📌 图钉 置顶 重点 pin;📎 回形针 附件;✂️ 剪刀 剪;📝 记录 笔记 备忘 写 note;📅 日历 日期 日程;📈 上涨 涨 走势 k线 up pump;📉 下跌 跌 暴跌 k线 down dump;📊 数据 图表 统计 chart;💰 钱 发财 钱袋 money;💵 美元 钞票 钱 现金 money;💎 钻石 宝石 拿住 diamond;🪙 硬币 币 代币 coin token;💳 银行卡 信用卡 付款;🧧 红包 恭喜发财 利是;📢 喇叭 公告 通知;📣 喇叭 宣传 喊话
    """

    struct Entry { let emoji: String, chinese: [String], english: [String] }
    /// 面板里有的全都能搜到，次序也和面板一样
    static let all: [Entry] = {
        var own: [String: [String]] = [:]
        for part in table.split(whereSeparator: { $0 == ";" || $0 == "\n" }) {
            let w = part.split(separator: " ").map(String.init)
            if w.count > 1 { own[w[0]] = Array(w.dropFirst()) }
        }
        var seen = Set<String>()
        return EmojiCatalog.groups.flatMap(\.items).filter { seen.insert($0).inserted }.map { e in
            let words = own[e] ?? EmojiFlags.words(e)
            return Entry(emoji: e, chinese: words.filter { !$0.allSatisfy(\.isASCII) }.map { $0.lowercased() }, english: words.filter { $0.allSatisfy(\.isASCII) }.map { $0.lowercased() } + official(e))
        }
    }()
    /// 系统里的正式英文名拆成词。国旗的正式名是一个个字母，没有用
    private static func official(_ e: String) -> [String] {
        if EmojiFlags.code(e) != nil { return [] }
        let skip: Set<String> = ["with", "and", "sign", "of", "the", "face", "black", "symbol", "selector", "variation", "zero", "width", "joiner", "for", "in"]
        return e.unicodeScalars.filter { $0.value > 0x2000 && $0.value != 0x200D && $0.value != 0xFE0F }.compactMap(\.properties.name).flatMap { $0.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init) }.filter { !skip.contains($0) }
    }

    /// 找表情。几个词用空格隔开时每个都要对上；整个词一样的排最前，再是开头一样，再是中文里含着的
    static func find(_ text: String, limit: Int = 200) -> [String] {
        let keys = text.lowercased().split(whereSeparator: { $0.isWhitespace || $0 == "_" }).map(String.init)
        guard !keys.isEmpty else { return [] }
        func score(_ e: Entry, _ k: String) -> Int? {
            if let i = e.chinese.firstIndex(of: k) { return min(i, 3) }
            // 几个字符拼成的（宇航员 = 人 + 火箭）排在单个的后面
            if e.english.contains(k) { return e.emoji.unicodeScalars.contains { $0.value == 0x200D } ? 4 : 1 }
            if e.chinese.contains(where: { $0.hasPrefix(k) }) || e.english.contains(where: { $0.hasPrefix(k) }) { return 5 }
            return e.chinese.contains { $0.contains(k) } ? 8 : nil
        }
        var hits: [(at: Int, score: Int, emoji: String)] = []
        for (i, e) in all.enumerated() {
            var sum = 0, ok = true
            for k in keys { if let s = score(e, k) { sum += s } else { ok = false; break } }
            if ok { hits.append((i, sum, e.emoji)) }
        }
        return hits.sorted { ($0.score, $0.at) < ($1.score, $1.at) }.prefix(limit).map(\.emoji)
    }
}

/// 国旗：两个字母的地区代码拼出来的，名字由系统给（中文、英文都有）
enum EmojiFlags {
    /// 常见的排前面
    private static let codes = """
    CN HK MO TW US GB JP KR SG MY TH VN ID PH IN AE TR RU UA DE FR IT ES PT NL CH SE NO DK FI PL CA AU NZ BR AR MX NG ZA EG SA IR IL PK BD KZ \
    AT BE BG BO BY CL CO CR CU CY CZ DO DZ EC EE ET GE GH GR GT HN HR HU IE IQ IS JM JO KE KG KH KW LA LB LK LT LU LV LY MA MC MD ME MG MK MM MN MT MU MV NI NP OM PA PE PR PY QA RO RS RW SD SI SK SN SV SY TJ TM TN TZ UG UY UZ VE YE ZM ZW
    """
    static let all: [String] = codes.split(whereSeparator: \.isWhitespace).map { flag(String($0)) }
    static func flag(_ code: String) -> String { String(String.UnicodeScalarView(code.unicodeScalars.compactMap { Unicode.Scalar(0x1F1E6 + $0.value - 65) })) }
    static func code(_ e: String) -> String? {
        let u = Array(e.unicodeScalars)
        guard u.count == 2, u.allSatisfy({ (0x1F1E6...0x1F1FF).contains($0.value) }) else { return nil }
        return String(String.UnicodeScalarView(u.compactMap { Unicode.Scalar($0.value - 0x1F1E6 + 65) }))
    }
    static func words(_ e: String) -> [String] {
        guard let c = code(e) else { return [] }
        let zh = Locale(identifier: "zh_CN").localizedString(forRegionCode: c) ?? "", en = Locale(identifier: "en_US").localizedString(forRegionCode: c) ?? ""
        return [zh.replacingOccurrences(of: " ", with: ""), "国旗", "旗"].filter { !$0.isEmpty } + en.split(whereSeparator: { !$0.isLetter }).map(String.init) + [c, "flag"]
    }
}

/// 肤色：手势和人可以换。换过一次就记住，以后在面板里、联想里点它都是换过的样子
enum EmojiTone {
    static let names = ["默认", "浅", "偏浅", "中等", "偏深", "深"]
    private static func isTone(_ s: Unicode.Scalar) -> Bool { (0x1F3FB...0x1F3FF).contains(s.value) }
    static func can(_ e: String) -> Bool { e.unicodeScalars.contains { $0.properties.isEmojiModifierBase } }
    /// 去掉肤色
    static func plain(_ e: String) -> String {
        guard e.unicodeScalars.contains(where: isTone) else { return e }
        let bare = String(String.UnicodeScalarView(e.unicodeScalars.filter { !isTone($0) }))
        // 加肤色时顺手去掉的「画成彩色」记号还回来：✌🏻 → ✌️
        return EmojiCatalog.groups.lazy.flatMap(\.items).first { $0 == bare || $0.replacingOccurrences(of: "\u{FE0F}", with: "") == bare } ?? bare
    }
    /// tone 1...5；0 = 默认。只给第一个能换的加
    static func apply(_ tone: Int, to e: String) -> String {
        let bare = plain(e)
        guard (1...5).contains(tone), can(bare), let mark = Unicode.Scalar(UInt32(0x1F3FA + tone)) else { return bare }
        var out = String.UnicodeScalarView(), done = false, skip = false
        for s in bare.unicodeScalars {
            if skip { skip = false; if s.value == 0xFE0F { continue } }
            out.append(s)
            if !done, s.properties.isEmojiModifierBase { out.append(mark); done = true; skip = true }
        }
        return String(out)
    }
    private static func key(_ e: String) -> String { "emoji.tone." + plain(e) }
    @MainActor static func saved(_ e: String, _ set: AppSettings) -> Int { can(e) ? set.extra[key(e)].flatMap(Int.init) ?? 0 : 0 }
    @MainActor static func save(_ tone: Int, for e: String, _ set: AppSettings) { set.extra[key(e)] = tone == 0 ? nil : String(tone) }
    /// 点了它，真的插进去的是哪个
    @MainActor static func dressed(_ e: String, _ set: AppSettings) -> String { let t = saved(e, set); return t == 0 ? e : apply(t, to: e) }
}
