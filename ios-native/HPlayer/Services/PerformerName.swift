import Foundation

/// 演员名的整理与匹配。
/// 同一个人在不同来源、不同影片或用户搜索里的写法可能差空格、中点、全半角、简繁/日文新字体，
/// 或者是中文俗称/常见错别字（如「八卦海」「八挂海」→「八掛うみ」）。
enum PerformerName {
    private static let hantToHans = StringTransform("Hant-Hans")
    private static let hansToHant = StringTransform("Hans-Hant")

    /// ICU `Hant-Hans` 不会折叠的常见日文新字体 / 异体字（仅保留人名常用字）。
    private static let shinjitaiToSimplified: [Character: Character] = [
        "亜": "亚", "桜": "樱", "沢": "泽", "瀬": "濑", "戸": "户", "嶋": "岛",
        "児": "儿", "釈": "释", "歩": "步", "絵": "绘", "黒": "黑", "浜": "滨",
        "栄": "荣", "斎": "斋", "実": "实", "広": "广", "恵": "惠", "穂": "穗",
        "姫": "姬", "篠": "筱", "凜": "凛", "紬": "䌷", "眞": "真", "髙": "高",
        "﨑": "崎", "辺": "边", "滝": "泷", "稲": "稻", "竜": "龙", "暁": "晓",
        "渕": "渊", "葉": "叶", "彌": "弥", "條": "条", "國": "国", "學": "学",
        "蛍": "萤", "関": "关", "豊": "丰", "仮": "假", "芸": "艺", "仏": "佛",
        "気": "气", "円": "圆", "剣": "剑", "楽": "乐", "満": "满", "鉄": "铁",
        "薬": "药", "観": "观", "読": "读", "転": "转", "変": "变", "発": "发",
        "緑": "绿", "続": "续", "総": "总", "縄": "绳", "聴": "听", "蔵": "藏",
        "薫": "薰", "酔": "醉", "響": "响", "黙": "默", "齢": "龄",
    ]

    /// 常见官方日文艺名及其常用中文译名、常见错别字与罗马字写法。
    /// 键匹配会经过 `basicKey`（简繁/日文新字体/全半角/去空白），因此繁体写法也会自动命中。
    static let canonicalEntries: [(canonical: String, aliases: [String])] = [
        // Prestige 等常见专属
        ("八掛うみ", ["八挂海", "八卦海", "八掛海", "Umi Yatsugake", "Yatsugake Umi"]),
        ("涼森れむ", ["凉森玲梦", "凉森铃梦", "Remu Suzumori", "Suzumori Remu"]),
        ("鈴村あいり", ["铃村爱里", "铃村爱理", "Airi Suzumura", "Suzumura Airi"]),
        ("野々浦暖", ["野野浦暖", "Non Nonoura", "Nonoura Non"]),
        ("七嶋舞", ["七岛舞", "Mai Nanashima", "Nanashima Mai"]),
        ("中森ななみ", ["中森七海", "Nanami Nakamori", "Nakamori Nanami", "Nakamorinanami"]),
        ("釈アリス", ["释爱丽丝", "Alice Shaku", "Shaku Alice"]),
        ("流川夕", ["Yu Rukawa", "Rukawa Yu"]),
        ("河合あすな", ["河合明日菜", "Asuna Kawai", "Kawai Asuna"]),
        // 其他常见含假名或日文新字体艺名
        ("三上悠亜", ["三上悠亚", "Yua Mikami", "Mikami Yua"]),
        ("橋本ありな", ["桥本有菜", "Arina Hashimoto", "Hashimoto Arina"]),
        ("新ありな", ["新有菜", "Arina Arata", "Arata Arina"]),
        ("河北彩花", ["Saika Kawakita", "Kawakita Saika"]),
        ("瀬戸環奈", ["濑户环奈", "Kanna Seto", "Seto Kanna"]),
        ("桜空もも", ["樱空桃", "Momo Sakura", "Sakura Momo"]),
        ("楓カレン", ["枫花恋", "枫可怜", "Karen Kaede", "Kaede Karen"]),
        ("楓ふうあ", ["枫富爱", "Fua Kaede", "Kaede Fua"]),
        ("深田えいみ", ["深田咏美", "Eimi Fukada", "Fukada Eimi"]),
        ("七沢みあ", ["七泽米亚", "七泽美亚", "Mia Nanasawa", "Nanasawa Mia"]),
        ("相沢みなみ", ["相泽南", "Minami Aizawa", "Aizawa Minami"]),
        ("天使もえ", ["天使萌", "Moe Amatsuka", "Amatsuka Moe"]),
        ("葵つかさ", ["葵司", "Tsukasa Aoi", "Aoi Tsukasa"]),
        ("小島みなみ", ["小岛南", "Minami Kojima", "Kojima Minami"]),
        ("篠田ゆう", ["筱田优", "Yu Shinoda", "Shinoda Yu"]),
        ("森沢かな", ["森泽佳奈", "Kana Morisawa", "Morisawa Kana"]),
        ("松本いちか", ["松本一香", "Ichika Matsumoto", "Matsumoto Ichika"]),
        ("倉本すみれ", ["仓本堇", "Sumire Kuramoto", "Kuramoto Sumire"]),
        ("木下ひまり", ["木下日葵", "Himari Kinoshita", "Kinoshita Himari"]),
        ("神宮寺ナオ", ["神宫寺奈绪", "Nao Jinguji", "Jinguji Nao"]),
        ("水卜さくら", ["水卜樱", "Sakura Miura", "Miura Sakura"]),
        ("架乃ゆら", ["架乃由罗", "Yura Kano", "Kano Yura"]),
        ("小宵こなん", ["小宵虎南", "Konan Koyoi", "Koyoi Konan"]),
        ("夢乃あいか", ["梦乃爱华", "Aika Yumeno", "Yumeno Aika"]),
        ("鷲尾めい", ["鹫尾芽衣", "Mei Washio", "Washio Mei"]),
        ("凪ひかる", ["凪光", "Hikaru Nagi", "Nagi Hikaru"]),
        ("安齋らら", ["安斋拉拉", "Rara Anzai", "Anzai Rara"]),
        ("明日花キララ", ["明日花绮罗", "Kirara Asuka", "Asuka Kirara"]),
        ("高橋しょう子", ["高桥圣子", "Shoko Takahashi", "Takahashi Shoko"]),
        ("蒼井そら", ["苍井空", "Sora Aoi", "Aoi Sora"]),
        ("上原亜衣", ["上原亚衣", "Ai Uehara", "Uehara Ai"]),
        ("吉沢明歩", ["吉泽明步", "Akiho Yoshizawa", "Yoshizawa Akiho"]),
        ("波多野結衣", ["波多野结衣", "Yui Hatano", "Hatano Yui"]),
        ("明里つむぎ", ["明里紬", "明里䌷", "Tsumugi Akari", "Akari Tsumugi"]),
        ("未歩なな", ["未步奈奈", "Nana Miho", "Miho Nana"]),
        ("香水じゅん", ["香水纯", "Jun Kasui", "Kasui Jun"]),
        ("長浜みつり", ["长浜蜜璃", "长滨蜜璃", "Mitsuri Nagahama", "Nagahama Mitsuri"]),
        ("浅野こころ", ["浅野心", "Kokoro Asano", "Asano Kokoro"]),
        ("弥生みづき", ["弥生美月", "Mizuki Yayoi", "Yayoi Mizuki"]),
        ("黒川すみれ", ["黑川堇", "Sumire Kurokawa", "Kurokawa Sumire"]),
        ("橘メアリー", ["橘玛丽", "Mary Tachibana", "Tachibana Mary"]),
        ("うんぱい", ["Unpai"]),
        ("八木奈々", ["八木奈奈", "Nana Yagi", "Yagi Nana"]),
        ("児玉七海", ["儿玉七海", "Nanami Kodama", "Kodama Nanami"]),
        ("桜乃りの", ["樱乃莉乃", "Rino Sakurano", "Sakurano Rino"]),
        ("絵恋空", ["绘恋空", "Sora Eren", "Eren Sora"]),
        ("金松季歩", ["金松季步", "Kiho Kanematsu", "Kanematsu Kiho"]),
        ("美乃すずめ", ["美乃雀", "Suzume Mino", "Mino Suzume"]),
        ("本庄鈴", ["本庄铃", "Suzu Honjo", "Honjo Suzu"]),
        ("小倉由菜", ["小仓由菜", "Yuna Ogura", "Ogura Yuna"]),
        ("紗倉まな", ["纱仓真菜", "Mana Sakura", "Sakura Mana"]),
        ("唯井まひろ", ["唯井真寻", "Mahiro Tadai", "Tadai Mahiro"]),
        ("神木麗", ["神木丽", "Rei Kamiki", "Kamiki Rei"]),
        ("恋渕ももな", ["恋渊桃菜", "Momona Koibuchi", "Koibuchi Momona"]),
        ("小湊よつ葉", ["小凑四叶", "Yotsuha Kominato", "Kominato Yotsuha"]),
        ("山手梨愛", ["山手梨爱", "Ria Yamate", "Yamate Ria"]),
        ("松下紗栄子", ["松下纱荣子", "Saeko Matsushita", "Matsushita Saeko"]),
        ("桃乃木かな", ["桃乃木香奈", "Kana Momonogi", "Momonogi Kana"]),
        ("伊藤舞雪", ["Mayuki Ito", "Ito Mayuki"]),
        ("石川澪", ["Mio Ishikawa", "Ishikawa Mio"]),
        ("宮下玲奈", ["宫下玲奈", "Rena Miyashita", "Miyashita Rena"]),
        ("小野六花", ["Rikka Ono", "Ono Rikka"]),
        ("村上悠華", ["村上悠华", "Yuka Murakami", "Murakami Yuka"]),
        ("田野憂", ["田野忧", "Yu Tano", "Tano Yu"]),
        ("塔乃花鈴", ["塔乃花铃", "Karin Tono", "Tono Karin"]),
        ("彩月七緒", ["彩月七绪", "Nao Satsuki", "Satsuki Nao"]),
        ("星宮一花", ["星宫一花", "Ichika Hoshimiya", "Hoshimiya Ichika"]),
        ("美谷朱里", ["Akari Mitani", "Mitani Akari"]),
        ("美谷朱音", ["Akane Mitani", "Mitani Akane"]),
        ("miru", ["坂道美琉", "坂道みる"]),
    ]

    private static let aliasLookup: (toCanonical: [String: String], keysByCanonical: [String: [String]]) = {
        var toCanonical: [String: String] = [:]
        var keysByCanonical: [String: [String]] = [:]
        for entry in canonicalEntries {
            let canonicalKey = basicKey(entry.canonical)
            guard !canonicalKey.isEmpty else { continue }
            var allKeys: [String] = [canonicalKey]
            toCanonical[canonicalKey] = entry.canonical
            for alias in entry.aliases {
                let aliasKey = basicKey(alias)
                guard !aliasKey.isEmpty else { continue }
                if toCanonical[aliasKey] == nil {
                    toCanonical[aliasKey] = entry.canonical
                }
                if !allKeys.contains(aliasKey) {
                    allKeys.append(aliasKey)
                }
            }
            keysByCanonical[canonicalKey] = allKeys
        }
        return (toCanonical, keysByCanonical)
    }()

    /// 基础归一化：全半角统一、不分大小写、去掉空白和标点、繁体转简体、折叠常见日文新字体并展开「々」。
    static func basicKey(_ name: String) -> String {
        let compat = name.precomposedStringWithCompatibilityMapping.lowercased()
        let ignored = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters).union(.symbols)
        let stripped = String(String.UnicodeScalarView(compat.unicodeScalars.filter { !ignored.contains($0) }))
        guard !stripped.isEmpty else { return "" }
        let simplified = stripped.applyingTransform(hantToHans, reverse: false) ?? stripped
        var result = ""
        result.reserveCapacity(simplified.count)
        var previous: Character?
        for ch in simplified {
            if ch == "々", let prev = previous {
                result.append(prev)
                continue
            }
            let mapped = shinjitaiToSimplified[ch] ?? ch
            result.append(mapped)
            previous = mapped
        }
        return result
    }

    /// 若整段文本命中已知演员别名（如「八卦海」「八挂海」「Umi Yatsugake」），返回其官方日文艺名（「八掛うみ」）。
    static func canonicalName(for name: String) -> String? {
        let normalized = basicKey(name)
        guard !normalized.isEmpty else { return nil }
        return aliasLookup.toCanonical[normalized]
    }

    /// 远端站点搜索用的关键字：命中已知演员别名时转为官方日文名，其余原样返回。
    static func remoteSearchKeyword(for query: String) -> String {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return trimmed }
        return canonicalName(for: trimmed) ?? trimmed
    }

    /// 远端站点（如 JavBus）用原关键字搜不到时的繁体回退（仅当包含汉字且转换后确实不同时返回）。
    static func traditionalFallback(for query: String) -> String? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.range(of: #"\p{Han}"#, options: .regularExpression) != nil,
              let traditional = trimmed.applyingTransform(hansToHant, reverse: false),
              traditional != trimmed else { return nil }
        return traditional
    }

    /// 判断是不是同一个人：除空白、标点、全半角与简繁/新字体外，也归并已知中译名与罗马字别名。
    static func key(_ name: String) -> String {
        let normalized = basicKey(name)
        guard !normalized.isEmpty else { return "" }
        if let canonical = aliasLookup.toCanonical[normalized] {
            return basicKey(canonical)
        }
        return normalized
    }

    /// 片库搜索匹配：支持原字包含、简繁/日文新字体/「々」忽略差异，以及已知演员别名的双向命中。
    static func matches(_ candidate: String, query: String) -> Bool {
        if candidate.localizedCaseInsensitiveContains(query) { return true }
        let queryKey = basicKey(query)
        guard !queryKey.isEmpty else { return false }
        let candidateKey = basicKey(candidate)
        guard !candidateKey.isEmpty else { return false }
        if candidateKey.contains(queryKey) { return true }
        if let canonical = aliasLookup.toCanonical[queryKey] {
            let canonicalKey = basicKey(canonical)
            if let variants = aliasLookup.keysByCanonical[canonicalKey] {
                return variants.contains { candidateKey.contains($0) }
            }
            return candidateKey.contains(canonicalKey)
        }
        return false
    }

    /// 合并同一演员的多条记录时，优先展示含汉字/假名的官方艺名，而非纯罗马字。
    static func prefersDisplay(_ candidate: String, over current: String) -> Bool {
        containsCJK(candidate) && !containsCJK(current)
    }

    private static func containsCJK(_ text: String) -> Bool {
        text.range(of: #"[\p{Han}\p{Hiragana}\p{Katakana}]"#, options: .regularExpression) != nil
    }

    /// 显示用：去掉首尾空白，中间连续的空白合成一个空格。
    static func display(_ name: String) -> String {
        name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// 一份演员名列表去掉重复（按 key 判断）并整理写法，保持原来的先后顺序。
    static func unique(_ names: [String]) -> [String] {
        var seen = Set<String>()
        return names.compactMap { raw in
            let shown = display(raw)
            let id = key(shown)
            return id.isEmpty || !seen.insert(id).inserted ? nil : shown
        }
    }
}
