import Foundation

// MARK: - 首页轮播、货架与分类

/// 橘汁首页轮播条目（来自 /api/ex/v3/security/tag/list 的 carousels）
struct JuzhiBanner: Identifiable, Hashable, Codable, Sendable {
    let id: Int
    let videoId: Int
    let title: String
    let subtitle: String
    let coverUrl: String
    let fallbackCoverUrl: String
    let themeColor: String

    init(id: Int,
         videoId: Int,
         title: String,
         subtitle: String,
         coverUrl: String,
         fallbackCoverUrl: String = "",
         themeColor: String) {
        self.id = id
        self.videoId = videoId
        self.title = title
        self.subtitle = subtitle
        self.coverUrl = coverUrl
        self.fallbackCoverUrl = fallbackCoverUrl
        self.themeColor = themeColor
    }

    enum CodingKeys: String, CodingKey {
        case id, videoId, title, subtitle, coverUrl, fallbackCoverUrl, themeColor
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        videoId = try c.decode(Int.self, forKey: .videoId)
        title = try c.decode(String.self, forKey: .title)
        subtitle = try c.decode(String.self, forKey: .subtitle)
        let rawCover = try c.decode(String.self, forKey: .coverUrl)
        let rawFallback = try c.decodeIfPresent(String.self, forKey: .fallbackCoverUrl) ?? ""
        let resolved = JuzhiCoverURL.resolve(primary: rawCover, secondary: rawFallback)
        coverUrl = resolved.primary
        fallbackCoverUrl = resolved.fallback
        themeColor = try c.decode(String.self, forKey: .themeColor)
    }

    /// 从 `/navigate/video?id=728928` 这类路由串里提取影片 ID
    static func parseVideoId(from link: String) -> Int? {
        let trimmed = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let components = URLComponents(string: trimmed),
           let value = components.queryItems?.first(where: { $0.name == "id" || $0.name == "vodId" })?.value,
           let id = Int(value), id > 0 {
            return id
        }
        guard let range = trimmed.range(of: #"(?:^|[?&])id=(\d+)"#, options: .regularExpression) else { return nil }
        let digits = trimmed[range].split(separator: "=").last.map(String.init) ?? ""
        guard let id = Int(digits), id > 0 else { return nil }
        return id
    }
}

/// 橘汁顶部/一级分类（剧集 21 / 电影 20 / 综艺 22 / 动漫 23 / 短剧 24 / 漫剧 26 / 直播 25）
struct JuzhiCategory: Identifiable, Hashable, Codable, Sendable {
    let typeId: Int
    let name: String
    let columnCount: Int

    var id: Int { typeId }
}

/// 橘汁首页推荐货架（如 全网热播 / 电影推荐 / 动漫推荐 / 爆笑综艺 / 高分外剧）
struct JuzhiSection: Identifiable, Hashable, Codable, Sendable {
    let id: String
    let title: String
    let typeId: Int?
    let items: [JuzhiVideoCard]
}

/// 橘汁首页完整快照（单次 tag/list 解密后得到，支持本地缓存）
struct JuzhiHomeSnapshot: Codable, Sendable, Equatable {
    let carousels: [JuzhiBanner]
    let sections: [JuzhiSection]
    let categories: [JuzhiCategory]
}

// MARK: - 筛选与榜单

/// 某分类的扩展筛选项（来自 /api/ex/v3/drama/typeExtend?cate={id}）
struct JuzhiFilterOptions: Hashable, Codable, Sendable {
    var classes: [String] = []
    var areas: [String] = []
    var years: [String] = []
    var languages: [String] = []

    var isEmpty: Bool {
        classes.isEmpty && areas.isEmpty && years.isEmpty && languages.isEmpty
    }

    static func splitCSV(_ raw: String?) -> [String] {
        guard let raw else { return [] }
        var seen = Set<String>()
        return raw
            .split(whereSeparator: { $0 == "," || $0 == "，" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != "全部" && seen.insert($0).inserted }
    }
}

/// 分类列表排序项（对应 APK FilterMenuBarViewN 的 vodOrderBy）
enum JuzhiSortOption: String, CaseIterable, Identifiable, Hashable, Sendable {
    case defaultOrder = "vod_id"
    case latest = "vod_year"
    case hot = "vod_hits"
    case score = "vod_score"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .defaultOrder: return "推荐"
        case .latest: return "最新"
        case .hot: return "最热"
        case .score: return "好评"
        }
    }
}

/// 榜单分类（来自 /api/ex/v3/ranking/rankList）
struct JuzhiRankTab: Identifiable, Hashable, Codable, Sendable {
    let id: Int
    let name: String
    let cate: Int
}

// MARK: - 影片卡片与详情

/// 橘汁影片卡片（列表、货架、搜索、榜单、相关推荐共用）
struct JuzhiVideoCard: Identifiable, Hashable, Codable, Sendable {
    let id: Int
    let name: String
    let coverUrl: String
    let fallbackCoverUrl: String
    let remark: String
    let area: String
    let year: Int
    let stars: Double
    let clazz: String
    let actor: String
    let director: String
    let brief: String
    let cateType2: Int

    init(id: Int,
         name: String,
         coverUrl: String = "",
         fallbackCoverUrl: String = "",
         remark: String = "",
         area: String = "",
         year: Int = 0,
         stars: Double = 0,
         clazz: String = "",
         actor: String = "",
         director: String = "",
         brief: String = "",
         cateType2: Int = 0) {
        self.id = id
        self.name = name
        self.coverUrl = coverUrl
        self.fallbackCoverUrl = fallbackCoverUrl
        self.remark = remark
        self.area = area
        self.year = year
        self.stars = stars
        self.clazz = clazz
        self.actor = actor
        self.director = director
        self.brief = brief
        self.cateType2 = cateType2
    }

    enum CodingKeys: String, CodingKey {
        case id, name, coverUrl, fallbackCoverUrl, remark, area, year, stars, clazz, actor, director, brief, cateType2
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        let rawCover = try c.decode(String.self, forKey: .coverUrl)
        let rawFallback = try c.decodeIfPresent(String.self, forKey: .fallbackCoverUrl) ?? ""
        let resolved = JuzhiCoverURL.resolve(primary: rawCover, secondary: rawFallback)
        coverUrl = resolved.primary
        fallbackCoverUrl = resolved.fallback
        remark = try c.decode(String.self, forKey: .remark)
        area = try c.decode(String.self, forKey: .area)
        year = try c.decode(Int.self, forKey: .year)
        stars = try c.decode(Double.self, forKey: .stars)
        clazz = try c.decode(String.self, forKey: .clazz)
        actor = try c.decode(String.self, forKey: .actor)
        director = try c.decode(String.self, forKey: .director)
        brief = try c.decode(String.self, forKey: .brief)
        cateType2 = try c.decode(Int.self, forKey: .cateType2)
    }

    var formattedStars: String? {
        guard stars > 0 else { return nil }
        return String(format: "%.1f", stars)
    }

    var shortRemark: String? {
        let trimmed = remark.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 14 else { return nil }
        return trimmed
    }

    var isFinished: Bool {
        remark.contains("完结") || remark.contains("全") || remark == "HD" || remark == "正片"
    }

    var isUpdating: Bool {
        !isFinished && remark.contains("更")
    }

    var tags: [String] {
        JuzhiFilterOptions.splitCSV(clazz)
    }

    var cleanBrief: String {
        JuzhiText.stripHTML(brief)
    }

    var cleanDirector: String {
        let s = director.trimmingCharacters(in: .whitespacesAndNewlines)
        return s == "未知" ? "" : s
    }

    var cleanActor: String {
        let s = actor.trimmingCharacters(in: .whitespacesAndNewlines)
        return s == "未知" ? "" : s
    }

    var subtitleText: String {
        var parts: [String] = []
        if year > 0 { parts.append("\(year)") }
        let cleanArea = area.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanArea.isEmpty && cleanArea != "未知" { parts.append(cleanArea) }
        if let firstTag = tags.first(where: { $0 != "电视" && $0 != "剧集" && $0 != "电影" }) ?? tags.first {
            parts.append(firstTag)
        }
        return parts.prefix(2).joined(separator: " · ")
    }
}

/// 单条线路下的一集（对应 DramaVideoProto.DramaVideoBean）
struct JuzhiEpisode: Identifiable, Hashable, Codable, Sendable {
    let dramaId: Int
    let episode: Int
    let season: Int
    let title: String
    let titleOld: String
    let source: String
    let sourceCn: String
    let path: String
    let isVip: Bool

    var id: String { "\(source)|\(episode)|\(path)" }

    /// 展示在选集格子上的短标签
    var shortLabel: String {
        let raw = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !raw.isEmpty { return raw }
        let old = titleOld.trimmingCharacters(in: .whitespacesAndNewlines)
        if !old.isEmpty { return old }
        return "\(episode)"
    }

    /// 展示在播放器标题与播放按钮上的集数名（纯数字补「第X集」）
    var displayName: String {
        let raw = shortLabel
        if !raw.isEmpty && raw.allSatisfy(\.isNumber) {
            return "第\(raw)集"
        }
        return raw
    }
}

/// 按 sourceCn 首次出现顺序分组的播放线路（复刻 APK OooO.OooOO0 LinkedHashMap 逻辑）
struct JuzhiPlayRoute: Identifiable, Hashable, Codable, Sendable {
    /// 橘汁优先默认选中的播放源名称
    static let preferredDefaultSourceName = "自建4K-2"

    let source: String
    let sourceName: String
    let episodes: [JuzhiEpisode]

    var id: String { "\(sourceName)|\(source)" }

    /// 是否为优先默认播放源（「自建4K-2」，兼容大小写及空白/连字符差异）
    var isPreferredDefault: Bool {
        Self.isPreferredDefaultName(sourceName)
    }

    static func isPreferredDefaultName(_ name: String) -> Bool {
        let normalized = name
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "－", with: "-")
            .replacingOccurrences(of: "—", with: "-")
            .uppercased()
        return normalized == preferredDefaultSourceName
    }

    /// 在当前播放源下查找与指定分集引用对应的那一集（优先精确匹配集号，再按集名或单集回退）
    func episode(matching ref: JuzhiEpisodeRef) -> JuzhiEpisode? {
        if ref.episode > 0, let exact = episodes.first(where: { $0.episode == ref.episode }) {
            return exact
        }
        let targetName = ref.episodeName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !targetName.isEmpty,
           let byName = episodes.first(where: {
               $0.displayName == targetName || $0.shortLabel == targetName
           }) {
            return byName
        }
        if ref.episode <= 1, episodes.count == 1 {
            return episodes.first
        }
        return nil
    }

    func episodeRef(for episode: JuzhiEpisode, dramaId: Int, dramaName: String, coverUrl: String) -> JuzhiEpisodeRef {
        JuzhiEpisodeRef(
            dramaId: dramaId,
            dramaName: dramaName,
            source: episode.source,
            sourceCn: sourceName.isEmpty ? episode.sourceCn : sourceName,
            episode: episode.episode,
            episodeName: episode.displayName,
            path: episode.path,
            coverUrl: coverUrl
        )
    }

    func playbackSources(dramaId: Int, dramaName: String, coverUrl: String) -> [PlaybackSource] {
        episodes.map { ep in
            .juzhi(episodeRef(for: ep, dramaId: dramaId, dramaName: dramaName, coverUrl: coverUrl))
        }
    }

    static func group(_ videos: [JuzhiEpisode]) -> [JuzhiPlayRoute] {
        var order: [String] = []
        var buckets: [String: [JuzhiEpisode]] = [:]
        for video in videos {
            let key = video.sourceCn.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? video.source
                : video.sourceCn.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { continue }
            if buckets[key] == nil {
                order.append(key)
                buckets[key] = []
            }
            buckets[key]?.append(video)
        }
        return order.compactMap { name in
            guard let list = buckets[name], let first = list.first else { return nil }
            return JuzhiPlayRoute(source: first.source, sourceName: name, episodes: list)
        }
    }
}

/// 橘汁影片详情（对应 DramaDetailProto.DramaDetailBean）
struct JuzhiVideoDetail: Identifiable, Hashable, Sendable {
    let id: Int
    let name: String
    let coverUrl: String
    let fallbackCoverUrl: String
    let remark: String
    let area: String
    let year: Int
    let stars: Double
    let starsCount: Int
    let director: String
    let actor: String
    let brief: String
    let intro: String
    let tag: String
    let isEnd: Bool
    let isVip: Bool
    let cateType1: Int
    let cateType2: Int
    let vodPubdate: String
    let routes: [JuzhiPlayRoute]

    init(id: Int,
         name: String,
         coverUrl: String,
         fallbackCoverUrl: String = "",
         remark: String,
         area: String,
         year: Int,
         stars: Double,
         starsCount: Int,
         director: String,
         actor: String,
         brief: String,
         intro: String,
         tag: String,
         isEnd: Bool,
         isVip: Bool,
         cateType1: Int,
         cateType2: Int,
         vodPubdate: String,
         routes: [JuzhiPlayRoute]) {
        self.id = id
        self.name = name
        self.coverUrl = coverUrl
        self.fallbackCoverUrl = fallbackCoverUrl
        self.remark = remark
        self.area = area
        self.year = year
        self.stars = stars
        self.starsCount = starsCount
        self.director = director
        self.actor = actor
        self.brief = brief
        self.intro = intro
        self.tag = tag
        self.isEnd = isEnd
        self.isVip = isVip
        self.cateType1 = cateType1
        self.cateType2 = cateType2
        self.vodPubdate = vodPubdate
        self.routes = routes
    }

    var formattedStars: String? {
        guard stars > 0 else { return nil }
        return String(format: "%.1f", stars)
    }

    var tags: [String] {
        JuzhiFilterOptions.splitCSV(tag)
    }

    var cleanSynopsis: String {
        let candidate = intro.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? brief : intro
        return JuzhiText.stripHTML(candidate)
    }

    var cleanDirector: String {
        let s = director.trimmingCharacters(in: .whitespacesAndNewlines)
        return s == "未知" ? "" : s
    }

    var cleanActor: String {
        let s = actor.trimmingCharacters(in: .whitespacesAndNewlines)
        return s == "未知" ? "" : s
    }

    /// 无历史线路记录时的默认播放源下标：有「自建4K-2」时优先选它，否则选第一条线路。
    var defaultRouteIndex: Int {
        if let preferred = routes.firstIndex(where: \.isPreferredDefault) {
            return preferred
        }
        return 0
    }

    /// 结合上次观看线路决定应选中的播放源下标：
    /// 命中有效历史线路则沿用，否则优先「自建4K-2」，再回退到第一条线路。
    func resolvedRouteIndex(savedSource: String?, savedSourceName: String? = nil) -> Int {
        if let savedSourceName, !savedSourceName.isEmpty,
           let exact = routes.firstIndex(where: {
               $0.sourceName == savedSourceName && (savedSource == nil || savedSource?.isEmpty == true || $0.source == savedSource)
           }) {
            return exact
        }
        if let savedSource, !savedSource.isEmpty,
           let idx = routes.firstIndex(where: { $0.source == savedSource }) {
            return idx
        }
        return defaultRouteIndex
    }

    /// 查找匹配指定 source / sourceName 的播放源
    func route(matchingSource source: String, sourceName: String = "") -> JuzhiPlayRoute? {
        if !sourceName.isEmpty,
           let exact = routes.first(where: { $0.sourceName == sourceName && (source.isEmpty || $0.source == source) }) {
            return exact
        }
        if !source.isEmpty, let bySource = routes.first(where: { $0.source == source }) {
            return bySource
        }
        if !sourceName.isEmpty, let byName = routes.first(where: { $0.sourceName == sourceName }) {
            return byName
        }
        return nil
    }

    /// 返回包含当前分集的可用播放源列表（保持线路原顺序），用于播放器画质菜单直接切换播放源。
    func routesMatching(episode ref: JuzhiEpisodeRef) -> [(route: JuzhiPlayRoute, episode: JuzhiEpisode)] {
        routes.compactMap { route in
            guard let ep = route.episode(matching: ref), !ep.path.isEmpty else { return nil }
            return (route, ep)
        }
    }
}

/// 解析后的可播放流地址（对应 ParsePlayUrlProto.ParsePlayUrlBean）
struct JuzhiResolvedStream: Hashable, Sendable {
    let url: URL
    let headers: [String: String]
    let direct: Int
    let routeName: String
    let source: String
}

// MARK: - 播放器与历史记录引用

/// 橘汁客户端动态弹幕配置（来自 `GET /api/v2/config/getConfigList.do?brief=true` 的 `app.config.danmu`）
struct JuzhiDanmuConfig: Equatable, Sendable {
    let url: String
    let fieldName: String
    let playGroup: [String]
    let timeIndex: Int
    let colorIndex: Int
    let positionIndex: Int
    let contentIndex: Int
    let serverFetch: Bool

    static let fallback = JuzhiDanmuConfig(
        url: "http://114.66.60.166:8098/?key=D8okDMzhgv&url=",
        fieldName: "danmuku",
        playGroup: ["mgtv", "qq", "qiyi", "youku", "bilibili"],
        timeIndex: 0,
        colorIndex: 2,
        positionIndex: 1,
        contentIndex: 4,
        serverFetch: false
    )
}

/// 橘汁单集播放引用：存入 `PlaybackSource` 与 `RecentStore`，播放时现取新鲜地址。
struct JuzhiEpisodeRef: Codable, Hashable, Sendable {
    let dramaId: Int
    let dramaName: String
    let source: String
    let sourceCn: String
    let episode: Int
    let episodeName: String
    let path: String
    let coverUrl: String

    static let scheme = "hpjuzhi"

    /// 同一部剧的同一集共用 key：切换播放线路后仍保留续播进度和已看完标记。
    var id: String { "juzhi|\(dramaId)|\(episode)" }

    var episodeTitle: String {
        let ep = episodeName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ep.isEmpty else { return dramaName }
        return "\(dramaName) \(ep)"
    }

    /// 存入 `RecentItem.url` 的占位地址，兼容旧版持久化结构，无需新增字段。
    var recordURL: String {
        var components = URLComponents()
        components.scheme = Self.scheme
        components.host = "video"
        components.path = "/\(dramaId)/\(episode)"
        var query: [URLQueryItem] = []
        if !source.isEmpty { query.append(URLQueryItem(name: "src", value: source)) }
        if !sourceCn.isEmpty { query.append(URLQueryItem(name: "scn", value: sourceCn)) }
        if !episodeName.isEmpty { query.append(URLQueryItem(name: "epName", value: episodeName)) }
        if !path.isEmpty { query.append(URLQueryItem(name: "path", value: path)) }
        if !coverUrl.isEmpty { query.append(URLQueryItem(name: "cover", value: coverUrl)) }
        if !query.isEmpty { components.queryItems = query }
        return components.string ?? "\(Self.scheme)://video/\(dramaId)/\(episode)"
    }

    init(dramaId: Int,
         dramaName: String,
         source: String,
         sourceCn: String = "",
         episode: Int,
         episodeName: String,
         path: String,
         coverUrl: String = "") {
        self.dramaId = dramaId
        self.dramaName = dramaName
        self.source = source
        self.sourceCn = sourceCn
        self.episode = episode
        self.episodeName = episodeName
        self.path = path
        self.coverUrl = coverUrl
    }

    /// 从 `RecentItem` 的占位地址还原播放引用
    init?(recordURL: String, title: String) {
        guard let components = URLComponents(string: recordURL),
              components.scheme == Self.scheme,
              components.host == "video" else { return nil }
        let parts = components.path.split(separator: "/").map(String.init)
        guard parts.count >= 2,
              let dramaId = Int(parts[0]), dramaId > 0,
              let episode = Int(parts[1]) else { return nil }
        let items = components.queryItems ?? []
        let lookup = { (name: String) in items.first(where: { $0.name == name })?.value ?? "" }
        let epName = lookup("epName")
        let suffix = epName.isEmpty ? "" : " \(epName)"
        let dramaName = !suffix.isEmpty && title.hasSuffix(suffix)
            ? String(title.dropLast(suffix.count))
            : title
        self.init(
            dramaId: dramaId,
            dramaName: dramaName,
            source: lookup("src"),
            sourceCn: lookup("scn"),
            episode: episode,
            episodeName: epName.isEmpty ? "第\(episode)集" : epName,
            path: lookup("path"),
            coverUrl: lookup("cover")
        )
    }

    func rememberAsLastWatched() {
        UserDefaults.standard.set(episode, forKey: Self.lastEpisodeKey(dramaId))
        Self.rememberRoute(dramaId: dramaId, source: source, sourceName: sourceCn)
    }

    static func rememberRoute(dramaId: Int, source: String, sourceName: String = "") {
        if !source.isEmpty {
            UserDefaults.standard.set(source, forKey: lastSourceKey(dramaId))
        }
        if !sourceName.isEmpty {
            UserDefaults.standard.set(sourceName, forKey: lastSourceNameKey(dramaId))
        }
    }

    static func lastWatchedEpisode(for dramaId: Int) -> Int? {
        let key = lastEpisodeKey(dramaId)
        guard UserDefaults.standard.object(forKey: key) != nil else { return nil }
        return UserDefaults.standard.integer(forKey: key)
    }

    static func lastWatchedSource(for dramaId: Int) -> String? {
        UserDefaults.standard.string(forKey: lastSourceKey(dramaId))
    }

    static func lastWatchedSourceName(for dramaId: Int) -> String? {
        UserDefaults.standard.string(forKey: lastSourceNameKey(dramaId))
    }

    private static func lastEpisodeKey(_ dramaId: Int) -> String { "juzhi.last_ep.\(dramaId)" }
    private static func lastSourceKey(_ dramaId: Int) -> String { "juzhi.last_src.\(dramaId)" }
    private static func lastSourceNameKey(_ dramaId: Int) -> String { "juzhi.last_src_name.\(dramaId)" }
}

// MARK: - 文本清理工具

enum JuzhiText {
    /// 去掉服务端货架标题里的装饰 Emoji（如「全网热播🎉」→「全网热播」），保持与全局排版一致
    static func cleanSectionTitle(_ raw: String) -> String {
        let filtered = raw.unicodeScalars.filter { scalar in
            if scalar.properties.isEmojiPresentation { return false }
            if scalar.value == 0xFE0F || scalar.value == 0x200D { return false }
            return true
        }
        let result = String(String.UnicodeScalarView(filtered)).trimmingCharacters(in: .whitespacesAndNewlines)
        return result.isEmpty ? raw.trimmingCharacters(in: .whitespacesAndNewlines) : result
    }

    /// 去掉简介中的 HTML 标签、全角缩进和常见实体
    static func stripHTML(_ raw: String) -> String {
        var text = raw.replacingOccurrences(of: #"<br\s*/?>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: #"</p>\s*<p[^>]*>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        text = text
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "\u{3000}", with: "")
        let lines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return lines.joined(separator: "\n")
    }
}

// MARK: - 封面地址归一化与备用图解析

enum JuzhiCoverURL {
    /// 实测支持 HTTPS 的主流影视封面图床，自动把 `http://` 升级为 `https://`；
    /// 未知域名或纯 IP 端口（如 `http://43.248.128.122:6789`）保留原协议。
    private static let httpsCapableDomains: [String] = [
        "ykimg.com",
        "iqiyipic.com",
        "qpic.cn",
        "qwapp.top",
        "hitv.com",
        "hdslb.com",
        "doubanio.com",
        "gtimg.cn",
        "alicdn.com",
        "bdstatic.com",
        "bfvp26.com",
        "hxx2023.cc",
        "zuoyebang.cc",
        "3688baihuo.com",
    ]

    private static let urlAllowedKeepingPercent: CharacterSet = {
        var set = CharacterSet.urlQueryAllowed
        set.insert(charactersIn: ":#[]@!$&'()*+,;=/%")
        return set
    }()

    /// 归一化单条封面地址：清理空白换行、还原多重 `&amp;` 转义、补全 `//` 与 `mac://`、升级已知 HTTPS 图床。
    static func normalize(_ raw: String?) -> String {
        var value = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return "" }

        var iterations = 0
        while value.contains("&amp;"), iterations < 4 {
            value = value.replacingOccurrences(of: "&amp;", with: "&")
            iterations += 1
        }

        if value.hasPrefix("//") {
            value = "https:" + value
        } else if value.hasPrefix("mac://") {
            value = "https://" + value.dropFirst(6)
        } else if value.hasPrefix("http://"),
                  let host = URL(string: value)?.host?.lowercased(),
                  supportsHTTPS(host: host) {
            value = "https://" + value.dropFirst(7)
        }

        if URL(string: value) == nil,
           let encoded = value.addingPercentEncoding(withAllowedCharacters: urlAllowedKeepingPercent) {
            value = encoded
        }
        return value
    }

    /// 解析 `.../img.php?url=https://img3.doubanio.com/...` 这类反代地址，优先直连原图床（配合 `ImagePipeline` 的 Referer），
    /// 并保留原反代地址作为失败备用。
    static func unwrapProxy(_ urlString: String) -> String? {
        guard let components = URLComponents(string: urlString),
              components.path.lowercased().hasSuffix("/img.php"),
              let rawTarget = components.queryItems?.first(where: { $0.name == "url" })?.value else {
            return nil
        }
        let target = normalize(rawTarget)
        guard (target.hasPrefix("https://") || target.hasPrefix("http://")), target != urlString else {
            return nil
        }
        return target
    }

    /// 结合主图（`path`/`cover`）与备用图（`thumbnailPath`/`picLink`）产出 `(主地址, 备用地址)`。
    static func resolve(primary: String?, secondary: String?) -> (primary: String, fallback: String) {
        var candidates: [String] = []
        func appendCandidate(_ raw: String?) {
            let normalized = normalize(raw)
            guard !normalized.isEmpty else { return }
            if let direct = unwrapProxy(normalized) {
                if !candidates.contains(direct) { candidates.append(direct) }
            }
            if !candidates.contains(normalized) { candidates.append(normalized) }
        }
        appendCandidate(primary)
        appendCandidate(secondary)
        return (candidates.first ?? "", candidates.count > 1 ? candidates[1] : "")
    }

    private static func supportsHTTPS(host: String) -> Bool {
        httpsCapableDomains.contains { domain in
            host == domain || host.hasSuffix(".\(domain)")
        }
    }
}
