import Foundation

// MARK: - 磁力筛选与优先级选择器

/// 女优主演批量转存 115 的筛选与排序规则：
/// 1. 排除 VR 影片与 VR 磁力；
/// 2. 排除小于 1 GB（或未知大小）的磁力；
/// 3. 按磁力名称优先级挑出最佳一条：`LTX` > `-C` > `ch` > `完整番号`（精确完整番号优先）> 其他可用磁力。
enum StarMagnetSelector {
    /// 最低大小阈值：1 GB（按 1024 MiB 计算，保证 1.0GB / 1.0 GiB / 1024MB 均通过，999MB / 0.99GB 均排除）。
    static let minimumSizeBytes: Int64 = 1_073_741_824

    enum PriorityTier: Int, Comparable, CaseIterable, Sendable {
        case ltx = 0
        case dashC = 1
        case ch = 2
        case fullCode = 3
        case fallback = 4

        static func < (lhs: PriorityTier, rhs: PriorityTier) -> Bool {
            lhs.rawValue < rhs.rawValue
        }

        var badgeTitle: String {
            switch self {
            case .ltx: return "LTX"
            case .dashC: return "-C"
            case .ch: return "ch"
            case .fullCode: return "完整番号"
            case .fallback: return "其他"
            }
        }
    }

    enum SelectionOutcome: Equatable, Sendable {
        case selected(MagnetTorrentItem, tier: PriorityTier)
        case noMagnets
        case excludedVR
        case belowMinSize
    }

    private enum CodeMatchRank: Int, Comparable {
        case none = 0
        case variant = 1
        case containsFull = 2
        case exactFull = 3

        static func < (lhs: CodeMatchRank, rhs: CodeMatchRank) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    private struct CandidateEvaluation {
        let tier: PriorityTier
        let codeMatch: CodeMatchRank
        let matchedPrimaryName: Bool
        let isCleanOriginalName: Bool
    }

    private static let sizeRegex = try? NSRegularExpression(
        pattern: #"(?i)(\d+(?:\.\d+)?)\s*(tib|tb|t|gib|gb|g|mib|mb|m|kib|kb|k|bytes|b)(?![a-z])"#
    )
    private static let vrTokenRegex = try? NSRegularExpression(
        pattern: #"(?i)(?<![a-z])(?:[0-9]+k|3d|hq|uhq|hd|fhd)?vr(?:180|360|[0-9]+k)?(?![a-z])"#
    )
    private static let vrProjectionRegex = try? NSRegularExpression(
        pattern: #"(?i)(?<![a-z0-9])(?:180x180|lr[_-]?180|3dh[_-]?180|fisheye)(?![a-z0-9])"#
    )
    private static let vrCodeInTextRegex = try? NSRegularExpression(
        pattern: #"(?i)(?<![a-z0-9])[a-z0-9]{0,6}vr[0-9a-z]{0,2}[-_]\d{2,5}(?![0-9])"#
    )
    private static let ltxRegex = try? NSRegularExpression(
        pattern: #"(?i)(?<![a-z])ltx(?![a-z])"#
    )
    private static let dashCRegex = try? NSRegularExpression(
        pattern: #"(?i)-c(?![a-z0-9])"#
    )
    private static let chRegex = try? NSRegularExpression(
        pattern: #"(?i)(?<![a-z])ch(?![a-z])"#
    )
    private static let urlRegex = try? NSRegularExpression(
        pattern: #"(?i)https?://[^\s\]】)）]+"#
    )
    private static let domainAtRegex = try? NSRegularExpression(
        pattern: #"(?i)(?:www\.)?[a-z0-9-]+(?:\.[a-z0-9-]+)*\.[a-z]{2,10}@"#
    )
    private static let bracketDomainRegex = try? NSRegularExpression(
        pattern: #"(?i)(?:\[|【|\(|（)\s*(?:www\.)?[a-z0-9-]+(?:\.[a-z0-9-]+)*\.(?:com|net|org|cc|tv|xyz|top|vip|club|info|app|biz|live|site|fun|cn|ru|tk|pw|ws|xxx|work|link|online|store|red|me|to|in|co|io|us|la|one|pro|jp|tw|hk)\s*(?:\]|】|\)|）)"#
    )
    private static let bareDomainRegex = try? NSRegularExpression(
        pattern: #"(?i)(?<![a-z0-9])(?:www\.)?[a-z0-9-]+(?:\.[a-z0-9-]+)*\.(?:com|net|org|cc|tv|xyz|top|vip|club|info|app|biz|live|site|fun|xxx|work|online|store)(?![a-z0-9])"#
    )
    private static let mediaExtensionRegex = try? NSRegularExpression(
        pattern: #"(?i)\.(?:mp4|mkv|avi|wmv|ts|m2ts|iso|mov|rmvb|flv|m4v|webm|torrent)$"#
    )

    /// 把影片番号归一化为统一键（例如「sone-00456」与「SONE-456」归为同一个「SONE-456」），
    /// 确保同一部影片跨页或跨次点击都不会重复处理或重复保存。
    static func canonicalMovieKey(for movie: MagnetSearchItem) -> String {
        let trimmed = movie.code.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return extractCanonicalCode(from: trimmed) ?? trimmed.uppercased()
        }
        return movie.id.lowercased()
    }

    /// 从文件名或任务名里提取规范化番号（用于比对 115 目录与离线任务里是否已有同影片）。
    static func extractCanonicalCode(from text: String) -> String? {
        let cleaned = stripSiteWatermarks(text)
        guard !cleaned.isEmpty else { return nil }
        if let code = AVCatalogCode.extract(cleaned) {
            return code
        }
        if let fc2 = fc2Regex,
           let match = fc2.firstMatch(in: cleaned, range: NSRange(cleaned.startIndex..<cleaned.endIndex, in: cleaned)),
           match.numberOfRanges >= 2 {
            let digits = (cleaned as NSString).substring(with: match.range(at: 1))
            return "FC2-PPV-\(digits)"
        }
        return nil
    }

    private static let fc2Regex = try? NSRegularExpression(
        pattern: #"(?i)(?<![a-z0-9])fc2[-_ ]?ppv[-_ ]?(\d{5,8})(?![0-9])"#
    )

    // MARK: - 大小解析

    /// 把「5.20GB」「4.2 GiB」「1024MB」「1.5TB」等文本解析为字节数；无法识别返回 nil。
    static func parseSizeBytes(_ raw: String) -> Int64? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let regex = sizeRegex else { return nil }
        let ns = trimmed as NSString
        guard let match = regex.firstMatch(in: trimmed, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges >= 3 else {
            return nil
        }
        let numberText = ns.substring(with: match.range(at: 1))
        let unit = ns.substring(with: match.range(at: 2)).lowercased()
        guard let value = Double(numberText), value.isFinite, value >= 0 else { return nil }

        let multiplier: Double
        switch unit {
        case "tib", "tb", "t":
            multiplier = 1_099_511_627_776 // 1024^4
        case "gib", "gb", "g":
            multiplier = 1_073_741_824     // 1024^3
        case "mib", "mb", "m":
            multiplier = 1_048_576         // 1024^2
        case "kib", "kb", "k":
            multiplier = 1_024
        case "bytes", "b":
            multiplier = 1
        default:
            return nil
        }
        let bytes = value * multiplier
        guard bytes.isFinite, bytes <= Double(Int64.max / 2) else { return nil }
        return Int64(bytes.rounded())
    }

    static func meetsMinimumSize(_ torrent: MagnetTorrentItem) -> Bool {
        guard let bytes = parseSizeBytes(torrent.size) else { return false }
        return bytes >= minimumSizeBytes
    }

    // MARK: - VR 识别

    /// 番号前缀里包含 VR（如 SIVR-312、KAVR-401、VRKM-123、3DSVR-1000、WVR9-012、SOD-VR-001）。
    static func isVRCode(_ rawCode: String) -> Bool {
        let code = rawCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !code.isEmpty else { return false }

        if code.contains("-") || code.contains("_") {
            let segments = code.split(whereSeparator: { $0 == "-" || $0 == "_" })
            for segment in segments {
                let text = String(segment)
                if text.allSatisfy(\.isNumber) { continue }
                if text.contains("VR") { return true }
            }
            return false
        }

        // 无连字符番号（如 SIVR312 / VRKM123）：去掉末尾数字后检查前缀
        let stripped = code.replacingOccurrences(of: #"\d+$"#, with: "", options: .regularExpression)
        return stripped.contains("VR")
    }

    /// 标题、类别标签或文件名里是否包含 VR 标识（先去掉网址与站点域名水印，避免误判）。
    static func isVRText(_ text: String) -> Bool {
        let cleaned = stripSiteWatermarks(text)
        guard !cleaned.isEmpty else { return false }
        if matches(vrTokenRegex, in: cleaned)
            || matches(vrProjectionRegex, in: cleaned)
            || matches(vrCodeInTextRegex, in: cleaned) {
            return true
        }
        if let extracted = AVCatalogCode.extract(cleaned), isVRCode(extracted) {
            return true
        }
        return false
    }

    static func isVRMovie(_ movie: MagnetSearchItem) -> Bool {
        isVRCode(movie.code) || isVRText(movie.title)
    }

    static func isVRMagnet(_ torrent: MagnetTorrentItem) -> Bool {
        if isVRText(torrent.name) { return true }
        if let displayName = MagnetLink.parse(torrent.magnetURL)?.displayName, isVRText(displayName) {
            return true
        }
        return false
    }

    // MARK: - 优先级筛选

    static func select(from magnets: [MagnetTorrentItem], for movie: MagnetSearchItem) -> SelectionOutcome {
        guard !isVRMovie(movie) else { return .excludedVR }
        let validMagnets = magnets.filter { MagnetLink.parse($0.magnetURL) != nil }
        guard !validMagnets.isEmpty else { return .noMagnets }

        let nonVRMagnets = validMagnets.filter { !isVRMagnet($0) }
        guard !nonVRMagnets.isEmpty else { return .excludedVR }

        let sizedMagnets = nonVRMagnets.filter { meetsMinimumSize($0) }
        guard !sizedMagnets.isEmpty else { return .belowMinSize }

        let rawCode = movie.code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let canonicalCode = AVCatalogCode.extract(rawCode) ?? rawCode

        let ranked = sizedMagnets.enumerated().map { index, torrent in
            (
                index: index,
                torrent: torrent,
                eval: evaluate(torrent: torrent, rawCode: rawCode, canonicalCode: canonicalCode),
                sizeBytes: parseSizeBytes(torrent.size) ?? 0
            )
        }

        let best = ranked.min { lhs, rhs in
            // 1. 优先级档位：LTX > -C > ch > 完整番号 > 其他
            if lhs.eval.tier != rhs.eval.tier {
                return lhs.eval.tier < rhs.eval.tier
            }
            // 2. 同档内番号匹配度（完整番号档里精确番号 > 含完整番号 > 变体番号；前三档里带番号 > 不带番号）
            if lhs.eval.tier == .fullCode {
                if lhs.eval.codeMatch != rhs.eval.codeMatch {
                    return lhs.eval.codeMatch > rhs.eval.codeMatch
                }
            } else if lhs.eval.tier != .fallback {
                let lhsHasCode = lhs.eval.codeMatch != .none
                let rhsHasCode = rhs.eval.codeMatch != .none
                if lhsHasCode != rhsHasCode {
                    return lhsHasCode
                }
            }
            // 3. 高清 > 非高清
            if lhs.torrent.isHD != rhs.torrent.isHD {
                return lhs.torrent.isHD
            }
            // 4. 字幕标签 > 无字幕标签
            if lhs.torrent.hasSubtitles != rhs.torrent.hasSubtitles {
                return lhs.torrent.hasSubtitles
            }
            // 5. 同档下优先主标题直接命中的
            if lhs.eval.matchedPrimaryName != rhs.eval.matchedPrimaryName {
                return lhs.eval.matchedPrimaryName
            }
            // 6. 无站点水印的干净名称优先
            if lhs.eval.isCleanOriginalName != rhs.eval.isCleanOriginalName {
                return lhs.eval.isCleanOriginalName
            }
            // 7. 发行/发布日期更新
            let lhsDate = lhs.torrent.date ?? ""
            let rhsDate = rhs.torrent.date ?? ""
            if lhsDate != rhsDate {
                return lhsDate > rhsDate
            }
            // 8. 做种数更多
            let lhsSeeders = lhs.torrent.seeders ?? -1
            let rhsSeeders = rhs.torrent.seeders ?? -1
            if lhsSeeders != rhsSeeders {
                return lhsSeeders > rhsSeeders
            }
            // 9. 文件体积更大（更高码率）
            if lhs.sizeBytes != rhs.sizeBytes {
                return lhs.sizeBytes > rhs.sizeBytes
            }
            return lhs.index < rhs.index
        }

        guard let best else { return .noMagnets }
        return .selected(best.torrent, tier: best.eval.tier)
    }

    // MARK: - 名称评估细节

    private static func evaluate(
        torrent: MagnetTorrentItem,
        rawCode: String,
        canonicalCode: String
    ) -> CandidateEvaluation {
        var names: [(text: String, isPrimary: Bool)] = []
        let primary = torrent.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !primary.isEmpty, primary != "磁力资源" {
            names.append((primary, true))
        }
        if let dn = MagnetLink.parse(torrent.magnetURL)?.displayName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !dn.isEmpty,
           dn.caseInsensitiveCompare(primary) != .orderedSame {
            names.append((dn, false))
        }
        if names.isEmpty {
            return CandidateEvaluation(tier: .fallback, codeMatch: .none, matchedPrimaryName: false, isCleanOriginalName: false)
        }

        var best: CandidateEvaluation?
        for entry in names {
            let current = evaluateSingleName(
                entry.text,
                isPrimary: entry.isPrimary,
                rawCode: rawCode,
                canonicalCode: canonicalCode
            )
            guard let existing = best else {
                best = current
                continue
            }
            if isBetterEvaluation(current, than: existing) {
                best = current
            }
        }
        return best ?? CandidateEvaluation(tier: .fallback, codeMatch: .none, matchedPrimaryName: false, isCleanOriginalName: false)
    }

    private static func isBetterEvaluation(_ lhs: CandidateEvaluation, than rhs: CandidateEvaluation) -> Bool {
        if lhs.tier != rhs.tier { return lhs.tier < rhs.tier }
        if lhs.codeMatch != rhs.codeMatch { return lhs.codeMatch > rhs.codeMatch }
        if lhs.matchedPrimaryName != rhs.matchedPrimaryName { return lhs.matchedPrimaryName }
        if lhs.isCleanOriginalName != rhs.isCleanOriginalName { return lhs.isCleanOriginalName }
        return false
    }

    private static func evaluateSingleName(
        _ rawName: String,
        isPrimary: Bool,
        rawCode: String,
        canonicalCode: String
    ) -> CandidateEvaluation {
        let cleaned = stripSiteWatermarks(rawName)
        let isClean = cleaned.caseInsensitiveCompare(rawName.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
        let codeMatch = matchCode(in: cleaned, rawCode: rawCode, canonicalCode: canonicalCode)
        let tagText = stripOwnCode(from: cleaned, rawCode: rawCode, canonicalCode: canonicalCode)

        let tier: PriorityTier
        if matches(ltxRegex, in: tagText) {
            tier = .ltx
        } else if matches(dashCRegex, in: tagText) {
            tier = .dashC
        } else if matches(chRegex, in: tagText) {
            tier = .ch
        } else if codeMatch != .none {
            tier = .fullCode
        } else {
            tier = .fallback
        }

        return CandidateEvaluation(
            tier: tier,
            codeMatch: codeMatch,
            matchedPrimaryName: isPrimary,
            isCleanOriginalName: isClean
        )
    }

    private static func stripSiteWatermarks(_ text: String) -> String {
        var result = text
        for regex in [urlRegex, domainAtRegex, bracketDomainRegex, bareDomainRegex].compactMap({ $0 }) {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: " ")
        }
        return result
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func stripOwnCode(from cleaned: String, rawCode: String, canonicalCode: String) -> String {
        guard !canonicalCode.isEmpty || !rawCode.isEmpty else { return cleaned }
        var result = cleaned

        if let (prefix, number) = MagnetAggregator.splitCode(canonicalCode) {
            let escapedPrefix = NSRegularExpression.escapedPattern(for: prefix)
            let pattern = "(?i)(?<![a-z0-9])\(escapedPrefix)[-_ ]?0*\(number)(?![0-9])"
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let range = NSRange(result.startIndex..<result.endIndex, in: result)
                result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: " ")
            }
        } else if !rawCode.isEmpty {
            let escaped = NSRegularExpression.escapedPattern(for: rawCode)
            let pattern = "(?i)(?<![a-z0-9])\(escaped)(?![0-9])"
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let range = NSRange(result.startIndex..<result.endIndex, in: result)
                result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: " ")
            }
        }

        return result
    }

    private static func matchCode(in cleaned: String, rawCode: String, canonicalCode: String) -> CodeMatchRank {
        guard !cleaned.isEmpty, (!rawCode.isEmpty || !canonicalCode.isEmpty) else { return .none }

        // 去掉视频扩展名及外层空白/括号后，是否就是纯完整番号（例如 SONE-456 或 SONE-456.mp4）
        let edgeBrackets = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "[]【】()（）"))
        var stem = cleaned.trimmingCharacters(in: edgeBrackets)
        if let mediaExtensionRegex {
            let range = NSRange(stem.startIndex..<stem.endIndex, in: stem)
            stem = mediaExtensionRegex.stringByReplacingMatches(in: stem, range: range, withTemplate: "")
                .trimmingCharacters(in: edgeBrackets)
        }
        let upperStem = stem.uppercased()
        if (!rawCode.isEmpty && upperStem == rawCode) || (!canonicalCode.isEmpty && upperStem == canonicalCode) {
            return .exactFull
        }

        // 包含完整连字符番号（允许后面紧跟字母如 SONE-456ch / SONE-456LTX，但不允许紧跟数字如 SONE-4560）
        for code in Set([rawCode, canonicalCode].filter { !$0.isEmpty }) {
            let escaped = NSRegularExpression.escapedPattern(for: code)
            if let regex = try? NSRegularExpression(pattern: "(?i)(?<![a-z0-9])\(escaped)(?![0-9])"),
               matches(regex, in: cleaned) {
                return .containsFull
            }
        }

        // 兼容无连字符或下划线写法（如 SONE456 / SONE_456）
        if let (prefix, number) = MagnetAggregator.splitCode(canonicalCode) {
            let escapedPrefix = NSRegularExpression.escapedPattern(for: prefix)
            if let regex = try? NSRegularExpression(pattern: "(?i)(?<![a-z0-9])\(escapedPrefix)[-_ ]?0*\(number)(?![0-9])"),
               matches(regex, in: cleaned) {
                return .variant
            }
        }
        if !canonicalCode.isEmpty, AVCatalogCode.extract(cleaned) == canonicalCode {
            return .variant
        }

        return .none
    }

    private static func matches(_ regex: NSRegularExpression?, in text: String) -> Bool {
        guard let regex, !text.isEmpty else { return false }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, range: range) != nil
    }
}

// MARK: - 批量保存任务与进度状态

struct StarBatchMovieResult: Identifiable, Equatable, Sendable {
    enum Status: Equatable, Sendable {
        case submitted(torrent: MagnetTorrentItem, tier: StarMagnetSelector.PriorityTier)
        case alreadyInCloud
        case excludedVR
        case belowMinSize
        case noMagnets
        case duplicateHash(torrent: MagnetTorrentItem, tier: StarMagnetSelector.PriorityTier)
        case fetchFailed(String)
        case submitFailed(torrent: MagnetTorrentItem, tier: StarMagnetSelector.PriorityTier, reason: String)
    }

    let movie: MagnetSearchItem
    var status: Status

    var id: String { StarMagnetSelector.canonicalMovieKey(for: movie) }

    var isRetryableFailure: Bool {
        switch status {
        case .fetchFailed, .submitFailed: return true
        default: return false
        }
    }
}

struct StarBatchSaveSummary: Equatable, Sendable {
    let totalMovies: Int
    let submittedCount: Int
    let tierCounts: [StarMagnetSelector.PriorityTier: Int]
    let alreadyInCloudCount: Int
    let skippedVRCount: Int
    let skippedBelowMinSizeCount: Int
    let noMagnetsCount: Int
    let duplicateHashSkippedCount: Int
    let failedFetchCount: Int
    let failedSubmitCount: Int
    let folderLabel: String
    let warningMessage: String?
    let items: [StarBatchMovieResult]

    var failedCount: Int { failedFetchCount + failedSubmitCount }
    var hasRetryableFailures: Bool { failedCount > 0 }
}

/// 115 网盘里已存在的番号与磁力哈希快照（跳过失败任务），用于在批量转存前避免重复保存同一影片。
struct StarExistingCloudIndex: Equatable, Sendable {
    var codes: Set<String> = []
    var infoHashes: Set<String> = []

    func containsMovie(_ movie: MagnetSearchItem) -> Bool {
        guard !codes.isEmpty else { return false }
        let key = StarMagnetSelector.canonicalMovieKey(for: movie)
        return codes.contains(key)
    }

    func containsHash(_ hash: String) -> Bool {
        infoHashes.contains(hash.lowercased())
    }
}

/// 女优主演一键批量转存到 115 的总控制器：
/// - 收集全部「主演作品」分页；
/// - 跳过 VR，按有限并发抓取每部电影的磁力并按 `LTX > -C > ch > 完整番号`（且 `>= 1GB`、非 VR）挑出最佳磁力；
/// - 去重后分批提交 115 离线下载，离开页面后继续在后台运行，完成后弹窗提示。
@MainActor
final class StarMagnetBatchSaver: ObservableObject {
    static let shared = StarMagnetBatchSaver()

    enum Phase: Equatable {
        case idle
        case collectingMovies(loadedPages: Int, foundCount: Int)
        case fetchingMagnets(
            processed: Int,
            total: Int,
            selected: Int,
            skippedVR: Int,
            skippedOther: Int,
            failed: Int,
            currentCode: String
        )
        case submitting115(
            submittedBatches: Int,
            totalBatches: Int,
            submittedCount: Int,
            totalToSubmit: Int
        )
        case finished(StarBatchSaveSummary)
        case cancelled(StarBatchSaveSummary?)
        case failed(String, partial: StarBatchSaveSummary?)

        var isRunning: Bool {
            switch self {
            case .collectingMovies, .fetchingMagnets, .submitting115: return true
            case .idle, .finished, .cancelled, .failed: return false
            }
        }
    }

    struct JobState: Equatable {
        var phase: Phase = .idle
        var starName: String = ""
        var folderID: String? = nil
        var folderLabel: String = StarMagnetBatchSaver.defaultFolderLabel
    }

    typealias LeadPageFetcher = @Sendable (_ starName: String, _ page: Int) async throws -> [MagnetSearchItem]
    typealias MovieDetailFetcher = @Sendable (_ movie: MagnetSearchItem) async throws -> (magnets: [MagnetTorrentItem], isVR: Bool)
    typealias OfflineBatchSubmitter = @Sendable (_ links: [String], _ folderID: String?) async throws -> Direct115OfflineAddSummary
    typealias ExistingCloudIndexFetcher = @Sendable (_ folderID: String?) async -> StarExistingCloudIndex

    nonisolated static let defaultFolderLabel = "115 默认离线文件夹"
    /// 每批最多提交 30 条（低于 115 接口 50 条上限），避免单次加密请求体过大触发断连。
    nonisolated static let defaultSubmitBatchSize = 30
    /// 并发抓详情控制为 2，避免触发 JavBus / Cloudflare 限流。
    nonisolated static let defaultFetchConcurrency = 2
    nonisolated static let defaultMaxPages = 50

    @Published private(set) var states: [String: JobState] = [:]

    private let leadPageFetcher: LeadPageFetcher
    private let movieDetailFetcher: MovieDetailFetcher
    private let customSubmitter: OfflineBatchSubmitter?
    private let customCloudIndexFetcher: ExistingCloudIndexFetcher?
    private let fetchConcurrency: Int
    private let submitBatchSize: Int
    private let maxPages: Int
    private let requestPauseNanoseconds: UInt64
    private let batchPauseNanoseconds: UInt64
    private let onSubmittedSuccess: @MainActor () -> Void
    private let notifyBackgroundResult: @MainActor (String, HUDTone) -> Void

    private var tasks: [String: Task<Void, Never>] = [:]
    private var visibleStars: [String: Int] = [:]

    init(
        leadPageFetcher: @escaping LeadPageFetcher = { starName, page in
            try await JavBusSource.shared.fetchLeadMovies(starName: starName, page: page)
        },
        movieDetailFetcher: @escaping MovieDetailFetcher = { movie in
            let info = try await MagnetAggregator.shared.fetchDetailInfoWithVRCheck(for: movie)
            return (info.magnets, info.isVR)
        },
        customSubmitter: OfflineBatchSubmitter? = nil,
        customCloudIndexFetcher: ExistingCloudIndexFetcher? = nil,
        fetchConcurrency: Int = StarMagnetBatchSaver.defaultFetchConcurrency,
        submitBatchSize: Int = StarMagnetBatchSaver.defaultSubmitBatchSize,
        maxPages: Int = StarMagnetBatchSaver.defaultMaxPages,
        requestPauseNanoseconds: UInt64 = 150_000_000,
        batchPauseNanoseconds: UInt64 = 400_000_000,
        onSubmittedSuccess: @escaping @MainActor () -> Void = { OfflineTasksView.clearCache() },
        notifyBackgroundResult: @escaping @MainActor (String, HUDTone) -> Void = { text, tone in HUD.show(text, tone) }
    ) {
        self.leadPageFetcher = leadPageFetcher
        self.movieDetailFetcher = movieDetailFetcher
        self.customSubmitter = customSubmitter
        self.customCloudIndexFetcher = customCloudIndexFetcher
        self.fetchConcurrency = max(1, fetchConcurrency)
        self.submitBatchSize = min(max(1, submitBatchSize), Direct115Client.offlineAddLimit)
        self.maxPages = max(1, maxPages)
        self.requestPauseNanoseconds = requestPauseNanoseconds
        self.batchPauseNanoseconds = batchPauseNanoseconds
        self.onSubmittedSuccess = onSubmittedSuccess
        self.notifyBackgroundResult = notifyBackgroundResult
    }

    // MARK: - 页面可见性

    func markVisible(_ starID: String) {
        visibleStars[starID, default: 0] += 1
    }

    func markHidden(_ starID: String) {
        let remaining = (visibleStars[starID] ?? 0) - 1
        visibleStars[starID] = remaining > 0 ? remaining : nil
    }

    private func isVisible(_ starID: String) -> Bool {
        (visibleStars[starID] ?? 0) > 0
    }

    // MARK: - 状态读取与控制

    func state(for starID: String) -> JobState {
        states[starID] ?? JobState()
    }

    func start(
        star: MagnetStarItem,
        initialMovies: [MagnetSearchItem],
        initialPage: Int,
        hasMorePages: Bool,
        client: Direct115Client?,
        folderID: String?,
        folderLabel: String?
    ) {
        guard state(for: star.id).phase.isRunning == false else { return }
        let normalizedFolderID = folderID?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedFolderID = (normalizedFolderID?.isEmpty == false) ? normalizedFolderID : nil
        let resolvedLabel = (folderLabel?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? folderLabel!.trimmingCharacters(in: .whitespacesAndNewlines)
            : Self.defaultFolderLabel

        guard customSubmitter != nil || client != nil else {
            states[star.id] = JobState(
                phase: .failed("请先登录 115 账号后再批量保存", partial: nil),
                starName: star.name,
                folderID: resolvedFolderID,
                folderLabel: resolvedLabel
            )
            return
        }

        let submitter = makeSubmitter(client: client)
        let cloudIndexFetcher = makeCloudIndexFetcher(client: client)
        let starID = star.id
        let starName = star.name

        states[starID] = JobState(
            phase: .collectingMovies(loadedPages: max(initialMovies.isEmpty ? 0 : initialPage, 0), foundCount: initialMovies.count),
            starName: starName,
            folderID: resolvedFolderID,
            folderLabel: resolvedLabel
        )

        tasks[starID]?.cancel()
        tasks[starID] = Task { [weak self] in
            guard let self else { return }
            await self.runFullPipeline(
                starID: starID,
                starName: starName,
                initialMovies: initialMovies,
                initialPage: initialPage,
                hasMorePages: hasMorePages,
                folderID: resolvedFolderID,
                folderLabel: resolvedLabel,
                submitter: submitter,
                cloudIndexFetcher: cloudIndexFetcher
            )
            self.tasks[starID] = nil
        }
    }

    func retryFailed(
        for star: MagnetStarItem,
        client: Direct115Client?,
        folderID: String?,
        folderLabel: String?
    ) {
        let current = state(for: star.id)
        guard !current.phase.isRunning else { return }

        let previousSummary: StarBatchSaveSummary?
        switch current.phase {
        case .finished(let summary): previousSummary = summary
        case .cancelled(let partial): previousSummary = partial
        case .failed(_, let partial): previousSummary = partial
        default: previousSummary = nil
        }
        guard let previousSummary, previousSummary.hasRetryableFailures else { return }

        let normalizedFolderID = folderID?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedFolderID = (normalizedFolderID?.isEmpty == false) ? normalizedFolderID : current.folderID
        let resolvedLabel = (folderLabel?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? folderLabel!.trimmingCharacters(in: .whitespacesAndNewlines)
            : current.folderLabel

        guard customSubmitter != nil || client != nil else {
            states[star.id]?.phase = .failed("请先登录 115 账号后再重试", partial: previousSummary)
            return
        }

        let submitter = makeSubmitter(client: client)
        let cloudIndexFetcher = makeCloudIndexFetcher(client: client)
        let starID = star.id
        let starName = star.name

        tasks[starID]?.cancel()
        tasks[starID] = Task { [weak self] in
            guard let self else { return }
            await self.runRetryPipeline(
                starID: starID,
                starName: starName,
                previous: previousSummary,
                folderID: resolvedFolderID,
                folderLabel: resolvedLabel,
                submitter: submitter,
                cloudIndexFetcher: cloudIndexFetcher
            )
            self.tasks[starID] = nil
        }
    }

    func cancel(for starID: String) {
        tasks[starID]?.cancel()
    }

    func dismissResult(for starID: String) {
        guard state(for: starID).phase.isRunning == false else { return }
        states[starID] = nil
    }

    /// 等待指定女优的当前任务结束（供单元测试确定性断言使用）。
    func waitForCompletion(for starID: String) async {
        await tasks[starID]?.value
    }

    // MARK: - 主流程

    private func makeSubmitter(client: Direct115Client?) -> OfflineBatchSubmitter {
        if let customSubmitter {
            return customSubmitter
        }
        return { links, folderID in
            guard let client else {
                throw Direct115FileError.notLoggedIn
            }
            let userID = try await client.cachedUserID()
            return try await client.addOfflineTasks(links, userID: userID, folderID: folderID)
        }
    }

    private func makeCloudIndexFetcher(client: Direct115Client?) -> ExistingCloudIndexFetcher {
        if let customCloudIndexFetcher {
            return customCloudIndexFetcher
        }
        return { folderID in
            guard let client else { return StarExistingCloudIndex() }
            return await Self.fetchExistingCloudIndex(client: client, folderID: folderID)
        }
    }

    /// 尽力读取 115 目标目录与最近离线任务中已保存的番号和哈希（不含失败任务），
    /// 让同一部影片不会因为换了磁力版本或重复点击而被存进网盘两份；接口异常时优雅降级不阻塞保存。
    static func fetchExistingCloudIndex(client: Direct115Client, folderID: String?) async -> StarExistingCloudIndex {
        var index = StarExistingCloudIndex()
        var inferredDefaultFolder: String?

        // 1. 读取最近 5 页离线任务（最多约 150 条），过滤掉失败任务
        if let firstPage = try? await client.offlinePage(1) {
            var allTasks = firstPage.tasks
            var folderVotes: [String: Int] = [:]
            for task in firstPage.tasks where !task.folderID.isEmpty && task.folderID.allSatisfy(\.isNumber) {
                folderVotes[task.folderID, default: 0] += 1
            }
            inferredDefaultFolder = folderVotes.max(by: { $0.value < $1.value })?.key

            let maxOfflinePages = min(max(firstPage.pageCount, 1), 5)
            if maxOfflinePages >= 2 {
                for page in 2...maxOfflinePages {
                    if Task.isCancelled { break }
                    if let next = try? await client.offlinePage(page), !next.tasks.isEmpty {
                        allTasks.append(contentsOf: next.tasks)
                    } else {
                        break
                    }
                }
            }

            for task in allTasks where task.status != .failed {
                if !task.infoHash.isEmpty {
                    index.infoHashes.insert(task.infoHash.lowercased())
                }
                if let code = StarMagnetSelector.extractCanonicalCode(from: task.name) {
                    index.codes.insert(code)
                }
                if !task.sourceURL.isEmpty,
                   let dn = MagnetLink.parse(task.sourceURL)?.displayName,
                   let code = StarMagnetSelector.extractCanonicalCode(from: dn) {
                    index.codes.insert(code)
                }
            }
        }

        // 2. 读取目标保存目录（或推断出的默认离线目录）里的文件与子文件夹名称（最多 3 页 / 3000 项）
        let targetCID = (folderID?.isEmpty == false ? folderID : nil) ?? inferredDefaultFolder
        if let targetCID, targetCID.allSatisfy(\.isNumber) {
            var offset = 0
            for _ in 0..<3 {
                if Task.isCancelled { break }
                guard let page = try? await client.filesPage(cid: targetCID, offset: offset, limit: 1000) else {
                    break
                }
                for entry in page.files {
                    if let code = StarMagnetSelector.extractCanonicalCode(from: entry.name) {
                        index.codes.insert(code)
                    }
                }
                guard let next = page.nextOffset, next > offset, !page.files.isEmpty else { break }
                offset = next
            }
        }

        return index
    }

    /// 按规范化番号跨页去重（例如 SONE-456 与 SONE-00456 视作同一部电影）。
    private static func mergeCanonicalUniqueMovies(
        _ existing: [MagnetSearchItem],
        with new: [MagnetSearchItem]
    ) -> (merged: [MagnetSearchItem], added: Int) {
        var seen = Set(existing.map(StarMagnetSelector.canonicalMovieKey(for:)))
        var merged = existing
        var added = 0
        for item in new where seen.insert(StarMagnetSelector.canonicalMovieKey(for: item)).inserted {
            merged.append(item)
            added += 1
        }
        return (merged, added)
    }

    private func runFullPipeline(
        starID: String,
        starName: String,
        initialMovies: [MagnetSearchItem],
        initialPage: Int,
        hasMorePages: Bool,
        folderID: String?,
        folderLabel: String,
        submitter: @escaping OfflineBatchSubmitter,
        cloudIndexFetcher: @escaping ExistingCloudIndexFetcher
    ) async {
        // 并发启动 115 已有影片索引查询，避免额外等待时间
        let cloudIndexTask = Task { await cloudIndexFetcher(folderID) }

        // 阶段 1：收集全部主演作品（按规范化番号跨页去重）
        var collected = Self.mergeCanonicalUniqueMovies([], with: initialMovies).merged
        var loadedPages = collected.isEmpty ? 0 : max(initialPage, 1)
        var pageWarning: String?

        var nextPage = collected.isEmpty ? 1 : max(initialPage, 1) + 1
        var shouldFetchMore = collected.isEmpty || hasMorePages

        while shouldFetchMore && nextPage <= maxPages {
            if Task.isCancelled {
                cloudIndexTask.cancel()
                states[starID]?.phase = .cancelled(nil)
                return
            }
            updatePhase(starID, .collectingMovies(loadedPages: loadedPages, foundCount: collected.count))
            do {
                let pageItems = try await leadPageFetcher(starName, nextPage)
                if Task.isCancelled {
                    cloudIndexTask.cancel()
                    states[starID]?.phase = .cancelled(nil)
                    return
                }
                let merged = Self.mergeCanonicalUniqueMovies(collected, with: pageItems)
                collected = merged.merged
                loadedPages = nextPage
                updatePhase(starID, .collectingMovies(loadedPages: loadedPages, foundCount: collected.count))
                if merged.added == 0 || pageItems.isEmpty {
                    shouldFetchMore = false
                } else {
                    nextPage += 1
                }
            } catch is CancellationError {
                cloudIndexTask.cancel()
                states[starID]?.phase = .cancelled(nil)
                return
            } catch {
                if collected.isEmpty {
                    cloudIndexTask.cancel()
                    let message = "获取「\(starName)」主演列表失败：\(error.userMessage)"
                    states[starID]?.phase = .failed(message, partial: nil)
                    if !isVisible(starID) { notifyBackgroundResult(message, .error) }
                    return
                }
                // 已经拿到前几页，后续翻页出错时保留已拿到的继续处理并提示。
                pageWarning = "第 \(nextPage) 页加载中断（\(error.userMessage)），已先处理前 \(collected.count) 部主演作品。"
                shouldFetchMore = false
            }
        }

        let existingCloud = await cloudIndexTask.value
        if Task.isCancelled {
            states[starID]?.phase = .cancelled(nil)
            return
        }

        guard !collected.isEmpty else {
            let emptySummary = makeSummary(items: [], folderLabel: folderLabel, warning: nil)
            states[starID]?.phase = .finished(emptySummary)
            if !isVisible(starID) {
                notifyBackgroundResult("没有找到「\(starName)」的主演作品", .warning)
            }
            return
        }

        // 阶段 2 + 3：筛选磁力并批量提交到 115
        await fetchAndSubmit(
            starID: starID,
            starName: starName,
            moviesToFetch: collected,
            presolvedResults: [:],
            pendingSubmitFromRetry: [],
            orderedMovieList: collected,
            existingCloud: existingCloud,
            folderID: folderID,
            folderLabel: folderLabel,
            initialWarning: pageWarning,
            submitter: submitter
        )
    }

    private func runRetryPipeline(
        starID: String,
        starName: String,
        previous: StarBatchSaveSummary,
        folderID: String?,
        folderLabel: String,
        submitter: @escaping OfflineBatchSubmitter,
        cloudIndexFetcher: @escaping ExistingCloudIndexFetcher
    ) async {
        let existingCloud = await cloudIndexFetcher(folderID)
        if Task.isCancelled {
            states[starID]?.phase = .cancelled(previous)
            return
        }

        let orderedMovies = previous.items.map(\.movie)
        var presolved: [String: StarBatchMovieResult] = [:]
        var needFetch: [MagnetSearchItem] = []
        var needSubmitOnly: [(movie: MagnetSearchItem, torrent: MagnetTorrentItem, tier: StarMagnetSelector.PriorityTier)] = []

        for item in previous.items {
            switch item.status {
            case .fetchFailed:
                needFetch.append(item.movie)
            case .submitFailed(let torrent, let tier, _):
                needSubmitOnly.append((item.movie, torrent, tier))
            default:
                presolved[item.id] = item
            }
        }

        await fetchAndSubmit(
            starID: starID,
            starName: starName,
            moviesToFetch: needFetch,
            presolvedResults: presolved,
            pendingSubmitFromRetry: needSubmitOnly,
            orderedMovieList: orderedMovies,
            existingCloud: existingCloud,
            folderID: folderID,
            folderLabel: folderLabel,
            initialWarning: nil,
            submitter: submitter
        )
    }

    private struct FetchOutcome: Sendable {
        let movie: MagnetSearchItem
        let result: Result<(magnets: [MagnetTorrentItem], isVR: Bool), Error>
    }

    private func fetchAndSubmit(
        starID: String,
        starName: String,
        moviesToFetch: [MagnetSearchItem],
        presolvedResults: [String: StarBatchMovieResult],
        pendingSubmitFromRetry: [(movie: MagnetSearchItem, torrent: MagnetTorrentItem, tier: StarMagnetSelector.PriorityTier)],
        orderedMovieList: [MagnetSearchItem],
        existingCloud: StarExistingCloudIndex,
        folderID: String?,
        folderLabel: String,
        initialWarning: String?,
        submitter: @escaping OfflineBatchSubmitter
    ) async {
        var resultsByKey = presolvedResults
        var selectedCandidates: [(movie: MagnetSearchItem, torrent: MagnetTorrentItem, tier: StarMagnetSelector.PriorityTier)] = pendingSubmitFromRetry

        // 预先过滤 115 已有影片与明显 VR 影片，省去无效的网络请求并防止重复保存
        var queue: [MagnetSearchItem] = []
        var skippedVR = 0
        var skippedOther = 0
        var failedFetch = 0
        var processed = 0
        let totalToProcess = moviesToFetch.count

        for movie in moviesToFetch {
            let key = StarMagnetSelector.canonicalMovieKey(for: movie)
            if StarMagnetSelector.isVRMovie(movie) {
                resultsByKey[key] = StarBatchMovieResult(movie: movie, status: .excludedVR)
                skippedVR += 1
                processed += 1
            } else if existingCloud.containsMovie(movie) {
                resultsByKey[key] = StarBatchMovieResult(movie: movie, status: .alreadyInCloud)
                skippedOther += 1
                processed += 1
            } else {
                queue.append(movie)
            }
        }

        var warningMessage = initialWarning
        var cloudflareBlocked = false
        var wasCancelled = false

        if totalToProcess > 0 {
            updatePhase(
                starID,
                .fetchingMagnets(
                    processed: processed,
                    total: totalToProcess,
                    selected: selectedCandidates.count,
                    skippedVR: skippedVR,
                    skippedOther: skippedOther,
                    failed: failedFetch,
                    currentCode: queue.first?.code ?? ""
                )
            )
        }

        // 阶段 2：按受控并发抓磁力并按优先级筛选
        if !queue.isEmpty {
            var nextIndex = 0
            let pause = requestPauseNanoseconds
            let fetcher = movieDetailFetcher

            await withTaskGroup(of: FetchOutcome.self) { group in
                func scheduleNext(delay: UInt64) {
                    guard !cloudflareBlocked, !Task.isCancelled, nextIndex < queue.count else { return }
                    let movie = queue[nextIndex]
                    nextIndex += 1
                    group.addTask {
                        if delay > 0 {
                            try? await Task.sleep(nanoseconds: delay)
                        }
                        if Task.isCancelled {
                            return FetchOutcome(movie: movie, result: .failure(CancellationError()))
                        }
                        do {
                            let info = try await fetcher(movie)
                            return FetchOutcome(movie: movie, result: .success(info))
                        } catch {
                            return FetchOutcome(movie: movie, result: .failure(error))
                        }
                    }
                }

                let initialWorkers = min(fetchConcurrency, queue.count)
                for worker in 0..<initialWorkers {
                    scheduleNext(delay: worker == 0 ? 0 : pause / 2)
                }

                for await outcome in group {
                    let key = StarMagnetSelector.canonicalMovieKey(for: outcome.movie)
                    switch outcome.result {
                    case .success(let info):
                        if info.isVR {
                            resultsByKey[key] = StarBatchMovieResult(movie: outcome.movie, status: .excludedVR)
                            skippedVR += 1
                        } else {
                            switch StarMagnetSelector.select(from: info.magnets, for: outcome.movie) {
                            case .selected(let torrent, let tier):
                                selectedCandidates.append((outcome.movie, torrent, tier))
                            case .excludedVR:
                                resultsByKey[key] = StarBatchMovieResult(movie: outcome.movie, status: .excludedVR)
                                skippedVR += 1
                            case .belowMinSize:
                                resultsByKey[key] = StarBatchMovieResult(movie: outcome.movie, status: .belowMinSize)
                                skippedOther += 1
                            case .noMagnets:
                                resultsByKey[key] = StarBatchMovieResult(movie: outcome.movie, status: .noMagnets)
                                skippedOther += 1
                            }
                        }
                    case .failure(let error):
                        if error is CancellationError {
                            wasCancelled = true
                        } else {
                            if case JavBusError.cloudflareBlocked = error {
                                cloudflareBlocked = true
                                warningMessage = "抓取过程中遇到 Cloudflare 拦截，已暂停后续抓取并提交已获取到的磁力。"
                            }
                            resultsByKey[key] = StarBatchMovieResult(movie: outcome.movie, status: .fetchFailed(error.userMessage))
                            failedFetch += 1
                        }
                    }

                    processed += 1
                    if !Task.isCancelled && !wasCancelled {
                        updatePhase(
                            starID,
                            .fetchingMagnets(
                                processed: min(processed, totalToProcess),
                                total: totalToProcess,
                                selected: selectedCandidates.count,
                                skippedVR: skippedVR,
                                skippedOther: skippedOther,
                                failed: failedFetch,
                                currentCode: outcome.movie.code.isEmpty ? outcome.movie.title : outcome.movie.code
                            )
                        )
                        scheduleNext(delay: pause)
                    } else {
                        group.cancelAll()
                    }
                }
            }

            // 如果因为 Cloudflare 提前停止，把未抓取的影片标记为可重试的 fetchFailed
            if cloudflareBlocked {
                let reason = JavBusError.cloudflareBlocked.localizedDescription
                while nextIndex < queue.count {
                    let remaining = queue[nextIndex]
                    nextIndex += 1
                    let key = StarMagnetSelector.canonicalMovieKey(for: remaining)
                    resultsByKey[key] = StarBatchMovieResult(movie: remaining, status: .fetchFailed(reason))
                }
            }
        }

        if Task.isCancelled || wasCancelled {
            let partialItems = assembleItems(orderedMovies: orderedMovieList, resultsByKey: resultsByKey, pending: selectedCandidates)
            let partial = partialItems.isEmpty ? nil : makeSummary(items: partialItems, folderLabel: folderLabel, warning: "已取消批量保存。")
            states[starID]?.phase = .cancelled(partial)
            return
        }

        // 按原始影片顺序排好待提交列表，并按 infoHash 与 115 已有任务去重
        let orderIndex = Dictionary(
            uniqueKeysWithValues: orderedMovieList.enumerated().map { (StarMagnetSelector.canonicalMovieKey(for: $0.element), $0.offset) }
        )
        selectedCandidates.sort {
            (orderIndex[StarMagnetSelector.canonicalMovieKey(for: $0.movie)] ?? .max)
                < (orderIndex[StarMagnetSelector.canonicalMovieKey(for: $1.movie)] ?? .max)
        }

        // 把之前已经成功提交过的哈希也记进去，重试时避免重复提交
        var seenHashes = Set<String>()
        for existing in resultsByKey.values {
            if case .submitted(let torrent, _) = existing.status {
                seenHashes.insert(hashKey(for: torrent.magnetURL))
            }
        }

        struct PendingSubmitItem {
            let movie: MagnetSearchItem
            let torrent: MagnetTorrentItem
            let tier: StarMagnetSelector.PriorityTier
            let submitURI: String
        }

        var toSubmit: [PendingSubmitItem] = []
        for candidate in selectedCandidates {
            let key = StarMagnetSelector.canonicalMovieKey(for: candidate.movie)
            let hash = hashKey(for: candidate.torrent.magnetURL)
            if existingCloud.containsMovie(candidate.movie) || existingCloud.containsHash(hash) {
                resultsByKey[key] = StarBatchMovieResult(movie: candidate.movie, status: .alreadyInCloud)
            } else if seenHashes.insert(hash).inserted {
                let uri = MagnetLink.parse(candidate.torrent.magnetURL)?.cloudOfflineURI ?? candidate.torrent.magnetURL
                toSubmit.append(PendingSubmitItem(
                    movie: candidate.movie,
                    torrent: candidate.torrent,
                    tier: candidate.tier,
                    submitURI: uri
                ))
            } else {
                resultsByKey[key] = StarBatchMovieResult(
                    movie: candidate.movie,
                    status: .duplicateHash(torrent: candidate.torrent, tier: candidate.tier)
                )
            }
        }

        // 阶段 3：分批提交 115 离线下载
        if !toSubmit.isEmpty {
            let chunks = Direct115Client.batches(toSubmit, size: submitBatchSize)
            var submittedCount = 0
            var stopSubmitReason: String?

            for (chunkIndex, chunk) in chunks.enumerated() {
                if Task.isCancelled {
                    wasCancelled = true
                    break
                }
                if let stopSubmitReason {
                    for item in chunk {
                        let key = StarMagnetSelector.canonicalMovieKey(for: item.movie)
                        resultsByKey[key] = StarBatchMovieResult(
                            movie: item.movie,
                            status: .submitFailed(torrent: item.torrent, tier: item.tier, reason: stopSubmitReason)
                        )
                    }
                    continue
                }
                if chunkIndex > 0 && batchPauseNanoseconds > 0 {
                    try? await Task.sleep(nanoseconds: batchPauseNanoseconds)
                    if Task.isCancelled {
                        wasCancelled = true
                        break
                    }
                }

                updatePhase(
                    starID,
                    .submitting115(
                        submittedBatches: chunkIndex,
                        totalBatches: chunks.count,
                        submittedCount: submittedCount,
                        totalToSubmit: toSubmit.count
                    )
                )

                let links = chunk.map(\.submitURI)
                do {
                    let addResult = try await submitter(links, folderID)
                    var failureByLink: [String: String] = [:]
                    for failure in addResult.failures {
                        failureByLink[failure.link] = failure.error.errorDescription ?? "115 离线下载失败"
                    }
                    for item in chunk {
                        let key = StarMagnetSelector.canonicalMovieKey(for: item.movie)
                        if let reason = failureByLink[item.submitURI] {
                            resultsByKey[key] = StarBatchMovieResult(
                                movie: item.movie,
                                status: .submitFailed(torrent: item.torrent, tier: item.tier, reason: reason)
                            )
                        } else {
                            resultsByKey[key] = StarBatchMovieResult(
                                movie: item.movie,
                                status: .submitted(torrent: item.torrent, tier: item.tier)
                            )
                            submittedCount += 1
                        }
                    }
                    if addResult.failures.contains(where: {
                        if case .quotaExhausted = $0.error { return true }
                        return false
                    }) {
                        let msg = Direct115OfflineError.quotaExhausted.errorDescription ?? "115 离线下载额度用完了"
                        stopSubmitReason = msg
                        warningMessage = appendWarning(warningMessage, msg)
                    }
                } catch is CancellationError {
                    wasCancelled = true
                    break
                } catch {
                    let reason = error.userMessage
                    for item in chunk {
                        let key = StarMagnetSelector.canonicalMovieKey(for: item.movie)
                        resultsByKey[key] = StarBatchMovieResult(
                            movie: item.movie,
                            status: .submitFailed(torrent: item.torrent, tier: item.tier, reason: reason)
                        )
                    }
                    if isFatalSubmitError(error) {
                        stopSubmitReason = reason
                        warningMessage = appendWarning(warningMessage, reason)
                    }
                }

                updatePhase(
                    starID,
                    .submitting115(
                        submittedBatches: chunkIndex + 1,
                        totalBatches: chunks.count,
                        submittedCount: submittedCount,
                        totalToSubmit: toSubmit.count
                    )
                )
            }

            if submittedCount > 0 {
                onSubmittedSuccess()
            }
        }

        let finalItems = assembleItems(orderedMovies: orderedMovieList, resultsByKey: resultsByKey, pending: [])
        let summary = makeSummary(items: finalItems, folderLabel: folderLabel, warning: warningMessage)

        if Task.isCancelled || wasCancelled {
            states[starID]?.phase = .cancelled(summary)
            return
        }

        states[starID]?.phase = .finished(summary)

        if !isVisible(starID) {
            if summary.submittedCount > 0 {
                let tail = summary.failedCount > 0 ? "（\(summary.failedCount) 部失败）" : ""
                notifyBackgroundResult("「\(starName)」已提交 \(summary.submittedCount) 部到 115\(tail)", summary.failedCount > 0 ? .warning : .success)
            } else if summary.failedCount > 0 {
                notifyBackgroundResult("「\(starName)」批量保存到 115 未完成，请返回查看", .error)
            } else {
                notifyBackgroundResult("「\(starName)」没有符合条件的磁力可保存", .warning)
            }
        }
    }

    private func updatePhase(_ starID: String, _ phase: Phase) {
        if states[starID] == nil {
            states[starID] = JobState(phase: phase)
        } else {
            states[starID]?.phase = phase
        }
    }

    private func hashKey(for magnetURL: String) -> String {
        MagnetLink.parse(magnetURL)?.infoHash.lowercased() ?? magnetURL.lowercased()
    }

    private func isFatalSubmitError(_ error: Error) -> Bool {
        if let offline = error as? Direct115OfflineError, case .quotaExhausted = offline {
            return true
        }
        if let file = error as? Direct115FileError, case .notLoggedIn = file {
            return true
        }
        return false
    }

    private func appendWarning(_ existing: String?, _ addition: String) -> String {
        guard let existing, !existing.isEmpty else { return addition }
        if existing.contains(addition) { return existing }
        return "\(existing) \(addition)"
    }

    private func assembleItems(
        orderedMovies: [MagnetSearchItem],
        resultsByKey: [String: StarBatchMovieResult],
        pending: [(movie: MagnetSearchItem, torrent: MagnetTorrentItem, tier: StarMagnetSelector.PriorityTier)]
    ) -> [StarBatchMovieResult] {
        var map = resultsByKey
        for item in pending {
            let key = StarMagnetSelector.canonicalMovieKey(for: item.movie)
            if map[key] == nil {
                map[key] = StarBatchMovieResult(
                    movie: item.movie,
                    status: .submitFailed(torrent: item.torrent, tier: item.tier, reason: "已取消，未提交")
                )
            }
        }
        return orderedMovies.compactMap { map[StarMagnetSelector.canonicalMovieKey(for: $0)] }
    }

    private func makeSummary(
        items: [StarBatchMovieResult],
        folderLabel: String,
        warning: String?
    ) -> StarBatchSaveSummary {
        var submittedCount = 0
        var tierCounts: [StarMagnetSelector.PriorityTier: Int] = [:]
        var alreadyInCloud = 0
        var skippedVR = 0
        var skippedBelowMinSize = 0
        var noMagnets = 0
        var duplicateHash = 0
        var failedFetch = 0
        var failedSubmit = 0

        for item in items {
            switch item.status {
            case .submitted(_, let tier):
                submittedCount += 1
                tierCounts[tier, default: 0] += 1
            case .alreadyInCloud:
                alreadyInCloud += 1
            case .excludedVR:
                skippedVR += 1
            case .belowMinSize:
                skippedBelowMinSize += 1
            case .noMagnets:
                noMagnets += 1
            case .duplicateHash:
                duplicateHash += 1
            case .fetchFailed:
                failedFetch += 1
            case .submitFailed:
                failedSubmit += 1
            }
        }

        return StarBatchSaveSummary(
            totalMovies: items.count,
            submittedCount: submittedCount,
            tierCounts: tierCounts,
            alreadyInCloudCount: alreadyInCloud,
            skippedVRCount: skippedVR,
            skippedBelowMinSizeCount: skippedBelowMinSize,
            noMagnetsCount: noMagnets,
            duplicateHashSkippedCount: duplicateHash,
            failedFetchCount: failedFetch,
            failedSubmitCount: failedSubmit,
            folderLabel: folderLabel,
            warningMessage: warning,
            items: items
        )
    }
}
