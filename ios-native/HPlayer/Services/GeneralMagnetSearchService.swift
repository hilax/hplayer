import Foundation

/// 全网磁力资源搜索的分类筛选。
enum GeneralMagnetCategory: String, CaseIterable, Identifiable, Sendable {
    case all
    case audio
    case video
    case anime
    case other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "全部"
        case .audio: return "音乐"
        case .video: return "影视"
        case .anime: return "动漫"
        case .other: return "其他"
        }
    }

    var badgeTitle: String {
        switch self {
        case .all: return "资源"
        case .audio: return "音乐"
        case .video: return "影视"
        case .anime: return "动漫"
        case .other: return "其他"
        }
    }
}

/// 全网磁力资源搜索排序方式。
enum GeneralMagnetSort: String, CaseIterable, Identifiable, Sendable {
    case seeders
    case newest
    case size

    var id: String { rawValue }

    var title: String {
        switch self {
        case .seeders: return "热度优先"
        case .newest: return "最新上传"
        case .size: return "体积最大"
        }
    }
}

/// 单条全网磁力检索结果（音乐、电影、剧集、动漫、软件等通用资源）。
struct GeneralMagnetItem: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let infoHash: String
    let magnetURL: String
    let title: String
    let sizeBytes: Int64?
    let sizeDisplay: String
    let date: String?
    let timestamp: TimeInterval?
    let seeders: Int?
    let leechers: Int?
    let category: GeneralMagnetCategory
    let source: String
    /// 来源自带的热度顺位（例如 BT4G 按 `orderby=seeders` 返回但不附带具体做种数），用于排序保序。
    let sourceRank: Int

    init(
        infoHash: String,
        magnetURL: String,
        title: String,
        sizeBytes: Int64? = nil,
        sizeDisplay: String? = nil,
        date: String? = nil,
        timestamp: TimeInterval? = nil,
        seeders: Int? = nil,
        leechers: Int? = nil,
        category: GeneralMagnetCategory = .other,
        source: String,
        sourceRank: Int = 0
    ) {
        let normalizedHash = infoHash.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.id = normalizedHash
        self.infoHash = normalizedHash
        self.magnetURL = magnetURL
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.sizeBytes = sizeBytes
        if let sizeDisplay, !sizeDisplay.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            self.sizeDisplay = sizeDisplay
        } else if let sizeBytes, sizeBytes > 0 {
            self.sizeDisplay = GeneralMagnetFormat.bytes(sizeBytes)
        } else {
            self.sizeDisplay = "未知大小"
        }
        self.date = date
        self.timestamp = timestamp
        self.seeders = seeders
        self.leechers = leechers
        self.category = category
        self.source = source
        self.sourceRank = sourceRank
    }

    /// 交给 115 云离线使用的精简规范磁力链接（确保 40 位十六进制哈希且不超过长度上限）。
    var cloudOfflineURI: String {
        MagnetLink.parse(magnetURL)?.cloudOfflineURI ?? magnetURL
    }

    /// 从标题自动提取最多 2 个格式/画质标签（如 FLAC、WAV、无损、4K、1080P、HDR）。
    var qualityBadges: [String] {
        let upper = title.uppercased()
        var badges: [String] = []
        let audioTags: [(pattern: String, label: String)] = [
            ("FLAC", "FLAC"),
            ("WAV", "WAV"),
            ("DSD", "DSD"),
            ("ALAC", "ALAC"),
            ("APE", "APE"),
            ("HI-RES", "Hi-Res"),
            ("HIRES", "Hi-Res"),
            ("MP3", "MP3"),
        ]
        for entry in audioTags where upper.contains(entry.pattern) {
            if !badges.contains(entry.label) { badges.append(entry.label) }
            if badges.count >= 2 { return badges }
        }
        if badges.isEmpty && (title.contains("无损") || title.contains("無損") || upper.contains("LOSSLESS")) {
            badges.append("无损")
        }
        let videoTags: [(pattern: String, label: String)] = [
            ("2160P", "4K"),
            ("4K", "4K"),
            ("UHD", "4K"),
            ("1080P", "1080P"),
            ("HDR", "HDR"),
            ("BLURAY", "蓝光"),
            ("BLU-RAY", "蓝光"),
        ]
        for entry in videoTags where upper.contains(entry.pattern) {
            if !badges.contains(entry.label) { badges.append(entry.label) }
            if badges.count >= 2 { return badges }
        }
        return badges
    }
}

enum GeneralMagnetSearchError: LocalizedError, Equatable {
    case emptyKeyword
    case allSourcesFailed(String)

    var errorDescription: String? {
        switch self {
        case .emptyKeyword:
            return "请输入想搜索的资源名称"
        case .allSourcesFailed(let detail):
            return detail.isEmpty ? "全网磁力检索暂时无响应，请稍后重试" : detail
        }
    }
}

/// 体积、日期、实体解码与分类推断工具。
enum GeneralMagnetFormat {
    private static let isoDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let rfc2822Formatters: [DateFormatter] = [
        "EEE, dd MMM yyyy HH:mm:ss Z",
        "EEE,dd MMM yyyy HH:mm:ss Z",
        "EEE, d MMM yyyy HH:mm:ss Z",
        "EEE,d MMM yyyy HH:mm:ss Z",
        "EEE, dd MMM yyyy HH:mm:ss zzz",
    ].map { format in
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = format
        return formatter
    }

    static func bytes(_ value: Int64) -> String {
        guard value > 0 else { return "未知大小" }
        let units = ["B", "KB", "MB", "GB", "TB"]
        var size = Double(value)
        var index = 0
        while size >= 1024, index < units.count - 1 {
            size /= 1024
            index += 1
        }
        if index == 0 { return "\(Int(size)) B" }
        if size >= 100 { return String(format: "%.0f %@", size, units[index]) }
        if size >= 10 { return String(format: "%.1f %@", size, units[index]) }
        return String(format: "%.2f %@", size, units[index])
    }

    static func parseSizeBytes(_ text: String) -> Int64? {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !cleaned.isEmpty else { return nil }
        guard let regex = try? NSRegularExpression(pattern: #"([0-9]+(?:\.[0-9]+)?)\s*(TIB|GIB|MIB|KIB|TB|GB|MB|KB|B)\b"#),
              let match = regex.firstMatch(in: cleaned, range: NSRange(cleaned.startIndex..., in: cleaned)),
              let numberRange = Range(match.range(at: 1), in: cleaned),
              let unitRange = Range(match.range(at: 2), in: cleaned),
              let number = Double(cleaned[numberRange]) else {
            return nil
        }
        let unit = String(cleaned[unitRange])
        let multiplier: Double
        switch unit {
        case "B": multiplier = 1
        case "KB", "KIB": multiplier = 1024
        case "MB", "MIB": multiplier = 1024 * 1024
        case "GB", "GIB": multiplier = 1024 * 1024 * 1024
        case "TB", "TIB": multiplier = 1024 * 1024 * 1024 * 1024
        default: return nil
        }
        return Int64(number * multiplier)
    }

    static func parseDate(_ raw: String?) -> (day: String, timestamp: TimeInterval)? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let parsed = iso.date(from: trimmed) {
            return (isoDayFormatter.string(from: parsed), parsed.timeIntervalSince1970)
        }
        iso.formatOptions = [.withInternetDateTime]
        if let parsed = iso.date(from: trimmed) {
            return (isoDayFormatter.string(from: parsed), parsed.timeIntervalSince1970)
        }
        for formatter in rfc2822Formatters {
            if let parsed = formatter.date(from: trimmed) {
                return (isoDayFormatter.string(from: parsed), parsed.timeIntervalSince1970)
            }
        }
        if let parsed = isoDayFormatter.date(from: String(trimmed.prefix(10))) {
            return (String(trimmed.prefix(10)), parsed.timeIntervalSince1970)
        }
        return nil
    }

    static func formatUnix(_ unix: TimeInterval?) -> (day: String, timestamp: TimeInterval)? {
        guard let unix, unix > 0 else { return nil }
        let date = Date(timeIntervalSince1970: unix)
        return (isoDayFormatter.string(from: date), unix)
    }

    static func inferCategory(title: String, rawCategory: String? = nil) -> GeneralMagnetCategory {
        let cat = (rawCategory ?? "").lowercased()
        let lowerTitle = title.lowercased()

        if cat.contains("anime") || cat.contains("動畫") || cat.contains("动画") || cat.contains("番") || cat.contains("漫画") || cat.contains("漫畫") {
            return .anime
        }
        if cat.contains("audio") || cat.contains("music") || cat.contains("音樂") || cat.contains("音乐") || cat.contains("mp3") || cat.contains("flac") {
            return .audio
        }
        if cat.contains("movie") || cat.contains("video") || cat.contains("tv") || cat.contains("live action") || cat.contains("日劇") || cat.contains("影视") {
            return .video
        }

        let audioHints = [
            ".flac", ".mp3", ".wav", ".ape", ".alac", ".dsf", ".dff", "flac", "wav", "mp3",
            "320kbps", "lossless", "无损", "無損", "专辑", "專輯", "单曲", "單曲", "歌曲",
            "音乐", "音樂", "ost", "soundtrack", "整轨", "整軌", "discography", "hi-res",
        ]
        let videoHints = [
            "1080p", "2160p", "720p", "4k", "bluray", "blu-ray", "bdrip", "webrip", "web-dl",
            "remux", "x264", "x265", "hevc", ".mkv", ".mp4", ".avi", "演唱会", "演唱會",
            "live.", "mtv", "mv", "电影", "電影", "剧场版", "劇場版", "纪录片", "紀錄片",
        ]
        let animeHints = ["字幕组", "字幕組", "番剧", "番劇", "ova", "oad", "anime", "动漫", "動漫"]

        let hasAudioHint = audioHints.contains { lowerTitle.contains($0) }
        let hasVideoHint = videoHints.contains { lowerTitle.contains($0) }
        let hasAnimeHint = animeHints.contains { lowerTitle.contains($0) }

        if hasAnimeHint && !hasAudioHint { return .anime }
        // 例如「演唱会 [FLAC 48kHz 24bit]」同时含演唱会与 FLAC，优先归入音乐
        if hasAudioHint && !lowerTitle.contains(".mkv") && !lowerTitle.contains(".mp4") && !lowerTitle.contains(".avi") && !lowerTitle.contains("1080p") && !lowerTitle.contains("2160p") {
            return .audio
        }
        if hasVideoHint { return .video }
        if hasAudioHint { return .audio }
        if hasAnimeHint { return .anime }
        return .other
    }

    static func buildMagnetURI(infoHash: String, title: String, trackers: [String] = []) -> String {
        let normalized = infoHash.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        var parts = ["xt=urn:btih:\(normalized)"]
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedTitle.isEmpty,
           let encodedName = trimmedTitle.addingPercentEncoding(withAllowedCharacters: allowed) {
            parts.append("dn=\(encodedName)")
        }
        for tracker in trackers.prefix(6) {
            if MagnetLink.isValidTracker(tracker),
               let encodedTracker = tracker.addingPercentEncoding(withAllowedCharacters: allowed) {
                parts.append("tr=\(encodedTracker)")
            }
        }
        return "magnet:?" + parts.joined(separator: "&")
    }

    static func decodeXMLText(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("<![CDATA["), text.hasSuffix("]]>") {
            text = String(text.dropFirst(9).dropLast(3))
        }
        guard text.contains("&") else { return text }
        var result = text
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
        if result.contains("&#"),
           let regex = try? NSRegularExpression(pattern: #"&#(x[0-9a-fA-F]+|[0-9]+);"#) {
            let ns = result as NSString
            let matches = regex.matches(in: result, range: NSRange(location: 0, length: ns.length))
            for match in matches.reversed() {
                let code = ns.substring(with: match.range(at: 1))
                let scalarValue: UInt32?
                if code.lowercased().hasPrefix("x") {
                    scalarValue = UInt32(code.dropFirst(), radix: 16)
                } else {
                    scalarValue = UInt32(code, radix: 10)
                }
                if let scalarValue, let scalar = UnicodeScalar(scalarValue) {
                    result = (result as NSString).replacingCharacters(in: match.range, with: String(scalar))
                }
            }
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 容错提取 RSS 中的 `<item>...</item>` 区块，避免个别条目含未转义字符导致整页解析失败。
    static func extractItemBlocks(from xml: String) -> [String] {
        var blocks: [String] = []
        var cursor = xml.startIndex
        while let open = xml.range(of: "<item", options: .caseInsensitive, range: cursor..<xml.endIndex),
              let openEnd = xml.range(of: ">", range: open.upperBound..<xml.endIndex),
              let close = xml.range(of: "</item>", options: .caseInsensitive, range: openEnd.upperBound..<xml.endIndex) {
            blocks.append(String(xml[openEnd.upperBound..<close.lowerBound]))
            cursor = close.upperBound
        }
        return blocks
    }

    static func firstTagValue(_ tag: String, in block: String) -> String? {
        guard let open = block.range(of: "<\(tag)", options: .caseInsensitive),
              let openEnd = block.range(of: ">", range: open.upperBound..<block.endIndex) else {
            return nil
        }
        // 确认标签名完整结束（后面是 `>` 或空白），避免 `<title>` 匹配 `<title2>`
        if open.upperBound < openEnd.lowerBound {
            let nextChar = block[open.upperBound]
            guard nextChar.isWhitespace else { return nil }
        }
        guard let close = block.range(of: "</\(tag)>", options: .caseInsensitive, range: openEnd.upperBound..<block.endIndex) else {
            return nil
        }
        return decodeXMLText(String(block[openEnd.upperBound..<close.lowerBound]))
    }

    static func firstAttributeValue(_ attribute: String, inTag tag: String, of block: String) -> String? {
        guard let open = block.range(of: "<\(tag)", options: .caseInsensitive),
              let openEnd = block.range(of: ">", range: open.upperBound..<block.endIndex) else {
            return nil
        }
        let header = String(block[open.upperBound..<openEnd.lowerBound])
        let pattern = #"\b"# + NSRegularExpression.escapedPattern(for: attribute) + #"\s*=\s*(?:"([^"]*)"|'([^']*)')"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = regex.firstMatch(in: header, range: NSRange(header.startIndex..., in: header)) else {
            return nil
        }
        for group in [1, 2] {
            let range = match.range(at: group)
            if range.location != NSNotFound, let swiftRange = Range(range, in: header) {
                return decodeXMLText(String(header[swiftRange]))
            }
        }
        return nil
    }
}

/// 通用全网磁力资源聚合检索服务：
/// 并发查询 BT4G RSS（中文 DHT 资源最丰富）、Knaben JSON API（多站聚合）、Torrents-CSV JSON、Nyaa RSS、动漫花园 RSS，
/// 按 infoHash 自动去重补全，支持分类筛选、排序与 3 分钟内存缓存。
final class GeneralMagnetSearchService: @unchecked Sendable {
    static let shared = GeneralMagnetSearchService()

    private struct CacheKey: Hashable {
        let keyword: String
        let category: GeneralMagnetCategory
    }

    private struct CacheEntry {
        let savedAt: Date
        let items: [GeneralMagnetItem]
    }

    private let session: URLSession
    private let cacheLifetime: TimeInterval
    private let now: @Sendable () -> Date
    private let cacheLock = NSLock()
    private var cache: [CacheKey: CacheEntry] = [:]
    private var bt4gCooldownUntil: Date = .distantPast
    private var btdigCooldownUntil: Date = .distantPast

    init(
        session: URLSession? = nil,
        cacheLifetime: TimeInterval = 180,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.cacheLifetime = cacheLifetime
        self.now = now
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.default
            config.httpShouldSetCookies = false
            config.httpCookieStorage = nil
            config.urlCache = nil
            config.httpMaximumConnectionsPerHost = 4
            config.timeoutIntervalForRequest = 8
            config.timeoutIntervalForResource = 12
            self.session = URLSession(configuration: config)
        }
    }

    func clearCache() {
        cacheLock.lock()
        cache.removeAll()
        bt4gCooldownUntil = .distantPast
        btdigCooldownUntil = .distantPast
        cacheLock.unlock()
    }

    // MARK: - 聚合检索入口

    /// 并发查询多个公开免验证磁力源，每到达一个来源即增量合并去重并回调 `onUpdate`。
    func search(
        keyword rawKeyword: String,
        category: GeneralMagnetCategory = .all,
        sort: GeneralMagnetSort = .seeders,
        forceRefresh: Bool = false,
        onUpdate: (@MainActor @Sendable ([GeneralMagnetItem]) -> Void)? = nil
    ) async throws -> [GeneralMagnetItem] {
        let keyword = rawKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { throw GeneralMagnetSearchError.emptyKeyword }

        let key = CacheKey(keyword: keyword.lowercased(), category: category)
        if !forceRefresh, let cached = readCache(for: key) {
            let sorted = Self.sortItems(cached, by: sort)
            if let onUpdate { await onUpdate(sorted) }
            return sorted
        }

        let providers = activeProviders(for: category)
        var aggregated: [GeneralMagnetItem] = []
        var succeededSources = 0
        var lastErrorText = ""

        try await withThrowingTaskGroup(of: Result<[GeneralMagnetItem], Error>.self) { group in
            for provider in providers {
                group.addTask { [self] in
                    do {
                        let items = try await self.fetch(provider: provider, keyword: keyword, category: category, sort: sort)
                        return .success(items)
                    } catch is CancellationError {
                        return .failure(CancellationError())
                    } catch {
                        return .failure(error)
                    }
                }
            }

            for try await outcome in group {
                try Task.checkCancellation()
                switch outcome {
                case .success(let batch):
                    succeededSources += 1
                    if !batch.isEmpty {
                        aggregated = Self.mergeAndSort(existing: aggregated, incoming: batch, category: category, sort: sort)
                        if let onUpdate {
                            await onUpdate(aggregated)
                        }
                    }
                case .failure(let error):
                    if error is CancellationError { throw error }
                    if lastErrorText.isEmpty {
                        lastErrorText = error.userMessage
                    }
                }
            }
        }

        if succeededSources == 0 {
            throw GeneralMagnetSearchError.allSourcesFailed(lastErrorText)
        }

        writeCache(aggregated, for: key)
        if let onUpdate {
            await onUpdate(aggregated)
        }
        return aggregated
    }

    // MARK: - 合并、去重与排序

    static func mergeAndSort(
        existing: [GeneralMagnetItem],
        incoming: [GeneralMagnetItem],
        category: GeneralMagnetCategory,
        sort: GeneralMagnetSort
    ) -> [GeneralMagnetItem] {
        var order: [String] = []
        var byHash: [String: GeneralMagnetItem] = [:]

        for item in existing + incoming {
            guard !item.infoHash.isEmpty else { continue }
            if let prev = byHash[item.infoHash] {
                let mergedSeeders: Int?
                switch (prev.seeders, item.seeders) {
                case let (a?, b?): mergedSeeders = max(a, b)
                case let (a?, nil): mergedSeeders = a
                case let (nil, b?): mergedSeeders = b
                case (nil, nil): mergedSeeders = nil
                }
                let mergedSizeBytes = prev.sizeBytes ?? item.sizeBytes
                let mergedSizeDisplay = prev.sizeDisplay != "未知大小" ? prev.sizeDisplay : item.sizeDisplay
                let mergedDate = prev.date ?? item.date
                let mergedTimestamp = prev.timestamp ?? item.timestamp
                let mergedCategory = prev.category != .other ? prev.category : item.category
                let mergedTitle = prev.title.count >= item.title.count ? prev.title : item.title
                byHash[item.infoHash] = GeneralMagnetItem(
                    infoHash: prev.infoHash,
                    magnetURL: prev.magnetURL,
                    title: mergedTitle,
                    sizeBytes: mergedSizeBytes,
                    sizeDisplay: mergedSizeDisplay,
                    date: mergedDate,
                    timestamp: mergedTimestamp,
                    seeders: mergedSeeders,
                    leechers: prev.leechers ?? item.leechers,
                    category: mergedCategory,
                    source: prev.source,
                    sourceRank: min(prev.sourceRank, item.sourceRank)
                )
            } else {
                order.append(item.infoHash)
                byHash[item.infoHash] = item
            }
        }

        var items = order.compactMap { byHash[$0] }
        if category != .all {
            let filtered = items.filter { $0.category == category }
            if !filtered.isEmpty {
                items = filtered
            }
        }
        return sortItems(items, by: sort)
    }

    static func sortItems(_ items: [GeneralMagnetItem], by sort: GeneralMagnetSort) -> [GeneralMagnetItem] {
        items.enumerated().sorted { lhs, rhs in
            let a = lhs.element
            let b = rhs.element
            switch sort {
            case .seeders:
                // 分层排序：
                // 1) 明确有活跃做种（seeders > 0）的排最前，按做种数降序；
                // 2) 未公布做种数但来源本身按热度排序（如 BT4G orderby=seeders）的排第二，保持来源顺位；
                // 3) 明确 0 做种的排在后面，按时间新旧排序。
                let tierA = seederTier(a)
                let tierB = seederTier(b)
                if tierA != tierB { return tierA > tierB }
                if tierA == 2 {
                    let sA = a.seeders ?? 0
                    let sB = b.seeders ?? 0
                    if sA != sB { return sA > sB }
                } else if tierA == 1 {
                    if a.sourceRank != b.sourceRank { return a.sourceRank < b.sourceRank }
                }
                let tA = a.timestamp ?? 0
                let tB = b.timestamp ?? 0
                if tA != tB { return tA > tB }
                return lhs.offset < rhs.offset

            case .newest:
                let tA = a.timestamp ?? 0
                let tB = b.timestamp ?? 0
                if tA != tB { return tA > tB }
                return lhs.offset < rhs.offset

            case .size:
                let bA = a.sizeBytes ?? -1
                let bB = b.sizeBytes ?? -1
                if bA != bB { return bA > bB }
                return lhs.offset < rhs.offset
            }
        }.map(\.element)
    }

    private static func seederTier(_ item: GeneralMagnetItem) -> Int {
        if let seeders = item.seeders {
            return seeders > 0 ? 2 : 0
        }
        return 1
    }

    // MARK: - 公开来源调度

    private enum Provider {
        case bt4g
        case btdig
        case knaben
        case torrentsCSV
        case nyaa
        case dmhy
    }

    private func activeProviders(for category: GeneralMagnetCategory) -> [Provider] {
        switch category {
        case .all:
            return [.bt4g, .btdig, .knaben, .torrentsCSV, .nyaa, .dmhy]
        case .audio:
            return [.bt4g, .btdig, .knaben, .torrentsCSV, .nyaa]
        case .video:
            return [.bt4g, .btdig, .knaben, .torrentsCSV, .nyaa]
        case .anime:
            return [.dmhy, .nyaa, .knaben, .bt4g, .btdig]
        case .other:
            return [.bt4g, .btdig, .knaben, .torrentsCSV]
        }
    }

    private func fetch(
        provider: Provider,
        keyword: String,
        category: GeneralMagnetCategory,
        sort: GeneralMagnetSort
    ) async throws -> [GeneralMagnetItem] {
        switch provider {
        case .bt4g:
            return try await fetchBT4G(keyword: keyword, category: category, sort: sort)
        case .btdig:
            return try await fetchBTDig(keyword: keyword, sort: sort)
        case .knaben:
            return try await fetchKnaben(keyword: keyword, category: category, sort: sort)
        case .torrentsCSV:
            return try await fetchTorrentsCSV(keyword: keyword)
        case .nyaa:
            return try await fetchNyaa(keyword: keyword, category: category)
        case .dmhy:
            return try await fetchDMHY(keyword: keyword)
        }
    }

    // MARK: - 1. BT4G RSS

    static func makeBT4GURL(keyword: String, category: GeneralMagnetCategory, sort: GeneralMagnetSort) -> URL? {
        var components = URLComponents(string: "https://bt4gprx.com/search")
        let orderBy: String
        switch sort {
        case .seeders: orderBy = "seeders"
        case .newest: orderBy = "time"
        case .size: orderBy = "size"
        }
        var items = [
            URLQueryItem(name: "q", value: keyword),
            URLQueryItem(name: "page", value: "rss"),
            URLQueryItem(name: "orderby", value: orderBy),
        ]
        switch category {
        case .audio:
            items.append(URLQueryItem(name: "category", value: "audio"))
        case .video:
            items.append(URLQueryItem(name: "category", value: "movie"))
        case .all, .anime, .other:
            break
        }
        components?.queryItems = items
        return components?.url
    }

    private func fetchBT4G(keyword: String, category: GeneralMagnetCategory, sort: GeneralMagnetSort) async throws -> [GeneralMagnetItem] {
        guard !isBT4GInCooldown() else { return [] }
        guard let url = Self.makeBT4GURL(keyword: keyword, category: category, sort: sort) else { return [] }
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148", forHTTPHeaderField: "User-Agent")
        request.setValue("application/rss+xml, application/xml, text/xml;q=0.9, */*;q=0.8", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        if http.statusCode == 429 {
            markBT4GRateLimited()
            throw URLError(.badServerResponse)
        }
        guard (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return Self.parseBT4GRSS(String(decoding: data, as: UTF8.self))
    }

    static func parseBT4GRSS(_ xml: String) -> [GeneralMagnetItem] {
        let blocks = GeneralMagnetFormat.extractItemBlocks(from: xml)
        var results: [GeneralMagnetItem] = []
        results.reserveCapacity(blocks.count)

        for (index, block) in blocks.enumerated() {
            let rawTitle = GeneralMagnetFormat.firstTagValue("title", in: block) ?? ""
            let rawLink = GeneralMagnetFormat.firstTagValue("link", in: block) ?? ""
            let rawDesc = GeneralMagnetFormat.firstTagValue("description", in: block) ?? ""
            let rawDate = GeneralMagnetFormat.firstTagValue("pubDate", in: block)

            // description 常见格式：title<br>524.11MB<br>Audio<br>9342cb65...
            let descParts = rawDesc
                .replacingOccurrences(of: "<br/>", with: "\n", options: .caseInsensitive)
                .replacingOccurrences(of: "<br />", with: "\n", options: .caseInsensitive)
                .replacingOccurrences(of: "<br>", with: "\n", options: .caseInsensitive)
                .components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }

            var sizeBytes: Int64?
            var sizeDisplay: String?
            var rawCategory: String?
            var descHash: String?

            for part in descParts.dropFirst() {
                if sizeBytes == nil, let parsed = GeneralMagnetFormat.parseSizeBytes(part) {
                    sizeBytes = parsed
                    sizeDisplay = GeneralMagnetFormat.bytes(parsed)
                } else if descHash == nil, part.count == 40, part.allSatisfy(\.isHexDigit) {
                    descHash = part.lowercased()
                } else if rawCategory == nil {
                    rawCategory = part
                }
            }

            let parsedLink = MagnetLink.parse(rawLink) ?? descHash.flatMap { MagnetLink.parse($0) }
            guard let link = parsedLink else { continue }
            let title = rawTitle.isEmpty ? (link.displayName ?? link.shortHash) : rawTitle
            let dateInfo = GeneralMagnetFormat.parseDate(rawDate)
            let inferredCategory = GeneralMagnetFormat.inferCategory(title: title, rawCategory: rawCategory)
            let normalizedURI = GeneralMagnetFormat.buildMagnetURI(infoHash: link.infoHash, title: title, trackers: link.trackers)

            results.append(GeneralMagnetItem(
                infoHash: link.infoHash,
                magnetURL: normalizedURI,
                title: title,
                sizeBytes: sizeBytes,
                sizeDisplay: sizeDisplay,
                date: dateInfo?.day,
                timestamp: dateInfo?.timestamp,
                seeders: nil,
                leechers: nil,
                category: inferredCategory,
                source: "BT4G",
                sourceRank: index
            ))
        }
        return results
    }

    // MARK: - 1b. BTDig DHT 检索

    static func makeBTDigURL(keyword: String, sort: GeneralMagnetSort) -> URL? {
        var components = URLComponents(string: "https://btdig.com/search")
        let order: String
        switch sort {
        case .seeders: order = "0"
        case .newest: order = "2"
        case .size: order = "3"
        }
        components?.queryItems = [
            URLQueryItem(name: "q", value: keyword),
            URLQueryItem(name: "order", value: order),
        ]
        return components?.url
    }

    private func fetchBTDig(keyword: String, sort: GeneralMagnetSort) async throws -> [GeneralMagnetItem] {
        guard !isBTDigInCooldown() else { return [] }
        guard let url = Self.makeBTDigURL(keyword: keyword, sort: sort) else { return [] }
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148", forHTTPHeaderField: "User-Agent")
        request.setValue("zh-CN,zh;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        if http.statusCode == 429 {
            markBTDigRateLimited()
            throw URLError(.badServerResponse)
        }
        guard (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return Self.parseBTDigHTML(String(decoding: data, as: UTF8.self))
    }

    static func parseBTDigHTML(_ html: String) -> [GeneralMagnetItem] {
        let chunks = html.components(separatedBy: "class=\"one_result\"")
        guard chunks.count > 1 else { return [] }

        let nameRegex = try? NSRegularExpression(
            pattern: #"class="torrent_name"[^>]*>.*?<a[^>]*href="[^"]*/([0-9a-fA-F]{40})[^"]*"[^>]*>(.*?)</a>"#,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        )
        let sizeRegex = try? NSRegularExpression(
            pattern: #"class="torrent_size"[^>]*>(.*?)</span>"#,
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        )
        let tagStripRegex = try? NSRegularExpression(pattern: #"<[^>]+>"#)

        var results: [GeneralMagnetItem] = []
        for (index, rawBlock) in chunks.dropFirst().prefix(20).enumerated() {
            let nsBlock = rawBlock as NSString
            let fullRange = NSRange(location: 0, length: nsBlock.length)

            var infoHash: String?
            var rawTitle = ""
            if let nameMatch = nameRegex?.firstMatch(in: rawBlock, range: fullRange) {
                infoHash = nsBlock.substring(with: nameMatch.range(at: 1)).lowercased()
                let htmlTitle = nsBlock.substring(with: nameMatch.range(at: 2))
                let plain = tagStripRegex?.stringByReplacingMatches(
                    in: htmlTitle,
                    range: NSRange(location: 0, length: (htmlTitle as NSString).length),
                    withTemplate: ""
                ) ?? htmlTitle
                rawTitle = GeneralMagnetFormat.decodeXMLText(plain)
            }

            let parsedMagnet = MagnetLink.parse(rawBlock)
            let resolvedHash = infoHash ?? parsedMagnet?.infoHash
            guard let hash = resolvedHash, hash.count == 40 else { continue }

            let title = rawTitle.isEmpty ? (parsedMagnet?.displayName ?? String(hash.prefix(12)).uppercased()) : rawTitle
            var sizeBytes: Int64?
            if let sizeMatch = sizeRegex?.firstMatch(in: rawBlock, range: fullRange) {
                let rawSize = GeneralMagnetFormat.decodeXMLText(nsBlock.substring(with: sizeMatch.range(at: 1)))
                    .replacingOccurrences(of: "\u{00A0}", with: " ")
                sizeBytes = GeneralMagnetFormat.parseSizeBytes(rawSize)
            }

            let inferredCategory = GeneralMagnetFormat.inferCategory(title: title)
            let uri = GeneralMagnetFormat.buildMagnetURI(infoHash: hash, title: title, trackers: parsedMagnet?.trackers ?? [])
            results.append(GeneralMagnetItem(
                infoHash: hash,
                magnetURL: uri,
                title: title,
                sizeBytes: sizeBytes,
                date: nil,
                timestamp: nil,
                seeders: nil,
                leechers: nil,
                category: inferredCategory,
                source: "BTDig",
                sourceRank: index + 1
            ))
        }
        return results
    }

    // MARK: - 2. Knaben JSON API

    static func makeKnabenRequest(keyword: String, category: GeneralMagnetCategory, sort: GeneralMagnetSort) -> URLRequest? {
        guard let url = URL(string: "https://api.knaben.org/v1") else { return nil }
        var body: [String: Any] = [
            "query": keyword,
            "size": 30,
            "from": 0,
            "order_direction": "desc",
            "hide_unsafe": true,
        ]
        switch sort {
        case .seeders: body["order_by"] = "seeders"
        case .newest: body["order_by"] = "date"
        case .size: body["order_by"] = "bytes"
        }
        switch category {
        case .all: break
        case .audio: body["categories"] = [1_000_000]
        case .video: body["categories"] = [2_000_000, 3_000_000]
        case .anime: body["categories"] = [6_000_000]
        case .other: body["categories"] = [4_000_000, 5_000_000, 7_000_000, 8_000_000]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = data
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("HPlayer/1.4", forHTTPHeaderField: "User-Agent")
        return request
    }

    private func fetchKnaben(keyword: String, category: GeneralMagnetCategory, sort: GeneralMagnetSort) async throws -> [GeneralMagnetItem] {
        guard let request = Self.makeKnabenRequest(keyword: keyword, category: category, sort: sort) else { return [] }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return Self.parseKnabenJSON(data)
    }

    static func parseKnabenJSON(_ data: Data) -> [GeneralMagnetItem] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let hits = root["hits"] as? [[String: Any]] else {
            return []
        }
        var results: [GeneralMagnetItem] = []
        results.reserveCapacity(hits.count)

        for (index, hit) in hits.enumerated() {
            let rawMagnet = hit["magnetUrl"] as? String
            let rawHash = hit["hash"] as? String
            let parsedLink = rawMagnet.flatMap(MagnetLink.parse) ?? rawHash.flatMap(MagnetLink.parse)
            guard let link = parsedLink else { continue }

            let title = (hit["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                ?? (hit["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                ?? link.displayName
                ?? link.shortHash
            guard !title.isEmpty else { continue }

            let bytes: Int64?
            if let num = hit["bytes"] as? NSNumber {
                bytes = num.int64Value > 0 ? num.int64Value : nil
            } else {
                bytes = nil
            }
            let seeders = (hit["seeders"] as? NSNumber)?.intValue
            let leechers = (hit["peers"] as? NSNumber)?.intValue
            let dateInfo = GeneralMagnetFormat.parseDate(hit["date"] as? String)
            let rawCategory = hit["category"] as? String
            let inferredCategory = GeneralMagnetFormat.inferCategory(title: title, rawCategory: rawCategory)
            let origin = (hit["cachedOrigin"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Knaben"
            let normalizedURI = GeneralMagnetFormat.buildMagnetURI(infoHash: link.infoHash, title: title, trackers: link.trackers)

            results.append(GeneralMagnetItem(
                infoHash: link.infoHash,
                magnetURL: normalizedURI,
                title: title,
                sizeBytes: bytes,
                date: dateInfo?.day,
                timestamp: dateInfo?.timestamp,
                seeders: seeders,
                leechers: leechers,
                category: inferredCategory,
                source: origin == "Nyaa.si" ? "Nyaa" : "Knaben",
                sourceRank: index
            ))
        }
        return results
    }

    // MARK: - 3. Torrents-CSV JSON API

    static func makeTorrentsCSVURL(keyword: String) -> URL? {
        var components = URLComponents(string: "https://torrents-csv.com/service/search")
        components?.queryItems = [
            URLQueryItem(name: "q", value: keyword),
            URLQueryItem(name: "size", value: "30"),
        ]
        return components?.url
    }

    private func fetchTorrentsCSV(keyword: String) async throws -> [GeneralMagnetItem] {
        guard let url = Self.makeTorrentsCSVURL(keyword: keyword) else { return [] }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("HPlayer/1.4", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return Self.parseTorrentsCSVJSON(data)
    }

    static func parseTorrentsCSVJSON(_ data: Data) -> [GeneralMagnetItem] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let torrents = root["torrents"] as? [[String: Any]] else {
            return []
        }
        var results: [GeneralMagnetItem] = []
        results.reserveCapacity(torrents.count)

        for (index, item) in torrents.enumerated() {
            guard let rawHash = item["infohash"] as? String,
                  let link = MagnetLink.parse(rawHash) else { continue }
            let title = (item["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? link.shortHash
            guard !title.isEmpty else { continue }
            let bytes = (item["size_bytes"] as? NSNumber).flatMap { $0.int64Value > 0 ? $0.int64Value : nil }
            let seeders = (item["seeders"] as? NSNumber)?.intValue
            let leechers = (item["leechers"] as? NSNumber)?.intValue
            let unix = (item["created_unix"] as? NSNumber)?.doubleValue
            let dateInfo = GeneralMagnetFormat.formatUnix(unix)
            let inferredCategory = GeneralMagnetFormat.inferCategory(title: title)
            let uri = GeneralMagnetFormat.buildMagnetURI(infoHash: link.infoHash, title: title)

            results.append(GeneralMagnetItem(
                infoHash: link.infoHash,
                magnetURL: uri,
                title: title,
                sizeBytes: bytes,
                date: dateInfo?.day,
                timestamp: dateInfo?.timestamp,
                seeders: seeders,
                leechers: leechers,
                category: inferredCategory,
                source: "TorrentsCSV",
                sourceRank: index
            ))
        }
        return results
    }

    // MARK: - 4. Nyaa.si RSS

    static func makeNyaaURL(keyword: String, category: GeneralMagnetCategory) -> URL? {
        var components = URLComponents(string: "https://nyaa.si/")
        let catCode: String
        switch category {
        case .all, .other: catCode = "0_0"
        case .audio: catCode = "2_0"
        case .anime: catCode = "1_0"
        case .video: catCode = "4_0"
        }
        components?.queryItems = [
            URLQueryItem(name: "page", value: "rss"),
            URLQueryItem(name: "c", value: catCode),
            URLQueryItem(name: "q", value: keyword),
        ]
        return components?.url
    }

    private func fetchNyaa(keyword: String, category: GeneralMagnetCategory) async throws -> [GeneralMagnetItem] {
        guard let url = Self.makeNyaaURL(keyword: keyword, category: category) else { return [] }
        var request = URLRequest(url: url)
        request.setValue("HPlayer/1.4", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return Self.parseNyaaRSS(String(decoding: data, as: UTF8.self))
    }

    static func parseNyaaRSS(_ xml: String) -> [GeneralMagnetItem] {
        let blocks = GeneralMagnetFormat.extractItemBlocks(from: xml).prefix(30)
        var results: [GeneralMagnetItem] = []
        for (index, block) in blocks.enumerated() {
            guard let rawHash = GeneralMagnetFormat.firstTagValue("nyaa:infoHash", in: block),
                  let link = MagnetLink.parse(rawHash) else { continue }
            let title = GeneralMagnetFormat.firstTagValue("title", in: block) ?? link.shortHash
            guard !title.isEmpty else { continue }
            let rawSize = GeneralMagnetFormat.firstTagValue("nyaa:size", in: block) ?? ""
            let bytes = GeneralMagnetFormat.parseSizeBytes(rawSize)
            let seeders = GeneralMagnetFormat.firstTagValue("nyaa:seeders", in: block).flatMap(Int.init)
            let leechers = GeneralMagnetFormat.firstTagValue("nyaa:leechers", in: block).flatMap(Int.init)
            let rawCategory = GeneralMagnetFormat.firstTagValue("nyaa:category", in: block)
            let dateInfo = GeneralMagnetFormat.parseDate(GeneralMagnetFormat.firstTagValue("pubDate", in: block))
            let inferredCategory = GeneralMagnetFormat.inferCategory(title: title, rawCategory: rawCategory)
            let uri = GeneralMagnetFormat.buildMagnetURI(infoHash: link.infoHash, title: title)

            results.append(GeneralMagnetItem(
                infoHash: link.infoHash,
                magnetURL: uri,
                title: title,
                sizeBytes: bytes,
                sizeDisplay: bytes.map(GeneralMagnetFormat.bytes) ?? (rawSize.isEmpty ? nil : rawSize),
                date: dateInfo?.day,
                timestamp: dateInfo?.timestamp,
                seeders: seeders,
                leechers: leechers,
                category: inferredCategory,
                source: "Nyaa",
                sourceRank: index
            ))
        }
        return results
    }

    // MARK: - 5. 动漫花园 (DMHY) RSS

    static func makeDMHYURL(keyword: String) -> URL? {
        var components = URLComponents(string: "https://share.dmhy.org/topics/rss/rss.xml")
        components?.queryItems = [URLQueryItem(name: "keyword", value: keyword)]
        return components?.url
    }

    private func fetchDMHY(keyword: String) async throws -> [GeneralMagnetItem] {
        guard let url = Self.makeDMHYURL(keyword: keyword) else { return [] }
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return Self.parseDMHYRSS(String(decoding: data, as: UTF8.self))
    }

    static func parseDMHYRSS(_ xml: String) -> [GeneralMagnetItem] {
        let blocks = GeneralMagnetFormat.extractItemBlocks(from: xml).prefix(25)
        var results: [GeneralMagnetItem] = []
        for (index, block) in blocks.enumerated() {
            guard let enclosureURL = GeneralMagnetFormat.firstAttributeValue("url", inTag: "enclosure", of: block),
                  let link = MagnetLink.parse(enclosureURL) else { continue }
            let title = GeneralMagnetFormat.firstTagValue("title", in: block) ?? link.displayName ?? link.shortHash
            guard !title.isEmpty else { continue }
            let rawCategory = GeneralMagnetFormat.firstTagValue("category", in: block)
            let dateInfo = GeneralMagnetFormat.parseDate(GeneralMagnetFormat.firstTagValue("pubDate", in: block))
            let inferredCategory = GeneralMagnetFormat.inferCategory(title: title, rawCategory: rawCategory)
            let uri = GeneralMagnetFormat.buildMagnetURI(infoHash: link.infoHash, title: title, trackers: link.trackers)

            results.append(GeneralMagnetItem(
                infoHash: link.infoHash,
                magnetURL: uri,
                title: title,
                sizeBytes: nil,
                date: dateInfo?.day,
                timestamp: dateInfo?.timestamp,
                seeders: nil,
                leechers: nil,
                category: inferredCategory,
                source: "动漫花园",
                sourceRank: index
            ))
        }
        return results
    }

    // MARK: - 缓存读写

    private func isBT4GInCooldown() -> Bool {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return now() < bt4gCooldownUntil
    }

    private func markBT4GRateLimited() {
        cacheLock.lock()
        bt4gCooldownUntil = now().addingTimeInterval(600)
        cacheLock.unlock()
    }

    private func isBTDigInCooldown() -> Bool {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return now() < btdigCooldownUntil
    }

    private func markBTDigRateLimited() {
        cacheLock.lock()
        btdigCooldownUntil = now().addingTimeInterval(180)
        cacheLock.unlock()
    }

    private func readCache(for key: CacheKey) -> [GeneralMagnetItem]? {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        guard let entry = cache[key], now().timeIntervalSince(entry.savedAt) < cacheLifetime else {
            return nil
        }
        return entry.items
    }

    private func writeCache(_ items: [GeneralMagnetItem], for key: CacheKey) {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        cache[key] = CacheEntry(savedAt: now(), items: items)
        if cache.count > 24 {
            let expired = cache.keys.sorted { (cache[$0]?.savedAt ?? .distantPast) < (cache[$1]?.savedAt ?? .distantPast) }
            for victim in expired.prefix(cache.count - 24) {
                cache.removeValue(forKey: victim)
            }
        }
    }
}

/// 全网磁力搜索历史持久化（最多保留 12 条）。
enum GeneralMagnetSearchHistory {
    static let storageKey = "hplayer.magnet.generalSearch.history"
    private static let maxEntries = 12

    static func load(from defaults: UserDefaults = .standard) -> [String] {
        defaults.stringArray(forKey: storageKey) ?? []
    }

    @discardableResult
    static func record(_ keyword: String, in defaults: UserDefaults = .standard) -> [String] {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return load(from: defaults) }
        var items = load(from: defaults).filter { $0.caseInsensitiveCompare(trimmed) != .orderedSame }
        items.insert(trimmed, at: 0)
        if items.count > maxEntries {
            items = Array(items.prefix(maxEntries))
        }
        defaults.set(items, forKey: storageKey)
        return items
    }

    static func clear(in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: storageKey)
    }
}
