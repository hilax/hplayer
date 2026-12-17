import Foundation

extension Notification.Name {
    /// 视频播放器即将打开时发出：后台正在播放的音乐收到后自动暂停，避免音画混播。
    static let hplayerVideoPlaybackWillStart = Notification.Name("app.hplayer.videoPlaybackWillStart")
}

// MARK: - 音频实时技术规格

/// mpv 解码后读取到的音频流技术规格（采样率、位深、码率、声道）。
struct MusicAudioSpec: Codable, Hashable, Sendable {
    var codec: String
    /// 采样率（Hz），例如 44100 / 48000 / 96000 / 192000
    var sampleRate: Int
    /// 位深（bit），例如 16 / 24 / 32；有损压缩或未知时为 nil
    var bitDepth: Int?
    /// 码率（kbps），例如 980 / 2840 / 320
    var bitrateKbps: Int?
    /// 声道数，例如 2
    var channels: Int?

    var isHiRes: Bool {
        let upper = codec.uppercased()
        if upper.contains("DSD") { return true }
        if sampleRate >= 88_200 { return true }
        if sampleRate >= 48_000, let bitDepth, bitDepth >= 24 { return true }
        return false
    }

    var isLosslessCodec: Bool {
        let lower = codec.lowercased()
        let lossless = ["flac", "ape", "alac", "wav", "pcm", "dsd", "wavpack", "wv", "tta", "tak", "aiff"]
        return lossless.contains { lower.contains($0) }
    }

    /// 紧凑展示文字，例如「24-bit / 96 kHz · 2840 kbps」
    var technicalSummary: String {
        var parts: [String] = []
        if let bitDepth, bitDepth > 0 {
            parts.append("\(bitDepth)-bit")
        }
        if sampleRate > 0 {
            let khz = Double(sampleRate) / 1000.0
            let formatted = khz.truncatingRemainder(dividingBy: 1) == 0
                ? String(format: "%.0f kHz", khz)
                : String(format: "%.1f kHz", khz)
            if parts.isEmpty {
                parts.append(formatted)
            } else {
                parts[0] += " / \(formatted)"
            }
        }
        if let bitrateKbps, bitrateKbps > 0 {
            parts.append("\(bitrateKbps) kbps")
        }
        return parts.joined(separator: " · ")
    }

    /// 音质分级标签（Hi-Res / 无损 / 高品质）
    var tierLabel: String {
        if isHiRes { return "Hi-Res" }
        if isLosslessCodec { return "无损" }
        if let bitrateKbps, bitrateKbps >= 256 { return "HQ" }
        return codec.isEmpty ? "" : codec.uppercased()
    }

    /// 从 mpv 的 `audio-params/format`（如 s16 / s24 / s32 / s32p / fltp / dsd）推定位深。
    static func inferBitDepth(fromSampleFormat raw: String?, codec: String) -> Int? {
        let lower = (raw ?? "").lowercased()
        let lowerCodec = codec.lowercased()
        if lowerCodec.contains("dsd") { return 1 }
        if lower.contains("24") { return 24 }
        if lower.contains("32") { return 32 }
        if lower.contains("16") { return 16 }
        if lower.contains("64") { return 64 }
        // 有损格式（mp3/aac/opus/vorbis）解码后多为 floatp，不虚标位深
        if ["mp3", "aac", "opus", "vorbis", "wma"].contains(where: { lowerCodec.contains($0) }) {
            return nil
        }
        if lower.contains("float") || lower.contains("flt") {
            return 24
        }
        return nil
    }

    static func normalizedCodecName(_ raw: String, fallbackExtension: String) -> String {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.isEmpty { return fallbackExtension.uppercased() }
        if lower.contains("flac") { return "FLAC" }
        if lower.contains("alac") { return "ALAC" }
        if lower.contains("ape") { return "APE" }
        if lower.contains("wavpack") { return "WV" }
        if lower.contains("dsd") { return "DSD" }
        if lower.contains("pcm") {
            let ext = fallbackExtension.lowercased()
            if ext == "aif" || ext == "aiff" { return "AIFF" }
            return "WAV"
        }
        if lower.contains("tta") { return "TTA" }
        if lower.contains("tak") { return "TAK" }
        if lower.contains("mp3") { return "MP3" }
        if lower.contains("aac") { return "AAC" }
        if lower.contains("opus") { return "Opus" }
        if lower.contains("vorbis") { return "Vorbis" }
        if lower.contains("wma") { return "WMA" }
        return raw.uppercased()
    }
}

// MARK: - 曲目模型

/// 115 网盘无损音乐库里的一首曲目。以 `pickCode` 作为唯一稳定标识。
struct MusicTrack: Identifiable, Codable, Hashable, Sendable {
    let pickCode: String
    let fileID: String
    let parentID: String
    var folderName: String
    var fileName: String
    let sha1: String
    let size: Int
    let updatedAt: String
    /// 同文件夹下的同名 `.lrc` 歌词文件提取码（扫描时顺带匹配）
    var lrcPickCode: String?

    var title: String
    var artist: String
    var album: String
    var trackNumber: Int?
    var duration: Double?
    var artworkURL: String?
    var audioSpec: MusicAudioSpec?

    var id: String { pickCode }

    var fileExtension: String {
        (fileName as NSString).pathExtension.lowercased()
    }

    var isLossless: Bool {
        if let spec = audioSpec, spec.isLosslessCodec { return true }
        return P115File.losslessAudioExtensions.contains(fileExtension)
    }

    var isHiRes: Bool {
        audioSpec?.isHiRes == true || fileExtension == "dsf" || fileExtension == "dff"
    }

    var formatBadge: String {
        if let spec = audioSpec, !spec.codec.isEmpty {
            return spec.codec
        }
        switch fileExtension {
        case "dsf", "dff": return "DSD"
        case "aif", "aiff": return "AIFF"
        case "": return "AUDIO"
        default: return fileExtension.uppercased()
        }
    }

    var displayArtist: String {
        artist.isEmpty ? "未知歌手" : artist
    }

    var displayAlbum: String {
        if !album.isEmpty { return album }
        if !folderName.isEmpty, folderName != "115 网盘", folderName != "网盘" {
            return folderName
        }
        return "未知专辑"
    }

    /// 专辑聚合键：同一专辑下保持曲目归组一致
    var albumGroupID: String {
        let normalizedAlbum = displayAlbum.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if !parentID.isEmpty, displayAlbum == folderName {
            return "dir:\(parentID)|\(normalizedAlbum)"
        }
        let normalizedArtist = displayArtist.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        return "alb:\(normalizedAlbum)|\(normalizedArtist)"
    }

    /// 副标题信息（歌手 · 专辑）
    var subtitleLine: String {
        var parts: [String] = []
        if !artist.isEmpty { parts.append(artist) }
        if !album.isEmpty && album != title { parts.append(album) }
        else if parts.isEmpty && !folderName.isEmpty && folderName != "115 网盘" { parts.append(folderName) }
        return parts.isEmpty ? formatBadge : parts.joined(separator: " · ")
    }

    /// 从 115 文件构造初始曲目，利用文件名与父文件夹自动解析曲名、歌手、专辑与曲目号。
    init(file: P115File, folderName: String = "", lrcPickCode: String? = nil) {
        self.pickCode = file.pickCode
        self.fileID = file.id
        self.parentID = file.parentId
        self.folderName = folderName
        self.fileName = file.name
        self.sha1 = file.sha1
        self.size = file.size
        self.updatedAt = file.updatedAt
        self.lrcPickCode = lrcPickCode

        let parsed = MusicFileNameParser.parse(fileName: file.name, folderName: folderName)
        self.title = parsed.title
        self.artist = parsed.artist
        self.album = parsed.album
        self.trackNumber = parsed.trackNumber
        self.duration = nil
        self.artworkURL = nil
        self.audioSpec = nil
    }

    init(
        pickCode: String,
        fileID: String,
        parentID: String,
        folderName: String,
        fileName: String,
        sha1: String = "",
        size: Int = 0,
        updatedAt: String = "",
        lrcPickCode: String? = nil,
        title: String,
        artist: String,
        album: String,
        trackNumber: Int? = nil,
        duration: Double? = nil,
        artworkURL: String? = nil,
        audioSpec: MusicAudioSpec? = nil
    ) {
        self.pickCode = pickCode
        self.fileID = fileID
        self.parentID = parentID
        self.folderName = folderName
        self.fileName = fileName
        self.sha1 = sha1
        self.size = size
        self.updatedAt = updatedAt
        self.lrcPickCode = lrcPickCode
        self.title = title
        self.artist = artist
        self.album = album
        self.trackNumber = trackNumber
        self.duration = duration
        self.artworkURL = artworkURL
        self.audioSpec = audioSpec
    }
}

// MARK: - 播放模式与定时

enum MusicRepeatMode: String, CaseIterable, Codable, Identifiable {
    case sequence
    case repeatOne
    case shuffle

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sequence: return "列表循环"
        case .repeatOne: return "单曲循环"
        case .shuffle: return "随机播放"
        }
    }

    var shortLabel: String {
        switch self {
        case .sequence: return "循环"
        case .repeatOne: return "单曲"
        case .shuffle: return "随机"
        }
    }

    var next: MusicRepeatMode {
        switch self {
        case .sequence: return .repeatOne
        case .repeatOne: return .shuffle
        case .shuffle: return .sequence
        }
    }
}

enum MusicSleepTimerOption: Equatable, Identifiable {
    case off
    case endOfTrack
    case minutes(Int)

    var id: String {
        switch self {
        case .off: return "off"
        case .endOfTrack: return "track"
        case .minutes(let m): return "min-\(m)"
        }
    }

    var title: String {
        switch self {
        case .off: return "关闭"
        case .endOfTrack: return "播完当前曲目"
        case .minutes(let m): return "\(m) 分钟"
        }
    }

    static let presets: [MusicSleepTimerOption] = [
        .off, .endOfTrack, .minutes(15), .minutes(30), .minutes(60)
    ]
}

// MARK: - 聚合分组模型

struct MusicAlbumGroup: Identifiable, Hashable {
    let id: String
    let title: String
    let artist: String
    let artworkURL: String?
    let tracks: [MusicTrack]

    var losslessCount: Int { tracks.filter(\.isLossless).count }
    var totalSize: Int { tracks.reduce(0) { $0 + $1.size } }
    var primaryFormat: String { tracks.first?.formatBadge ?? "" }
}

struct MusicArtistGroup: Identifiable, Hashable {
    let id: String
    let name: String
    let artworkURL: String?
    let tracks: [MusicTrack]
    let albumCount: Int
}

// MARK: - 曲名与文件夹元数据解析

struct ParsedMusicMetadata: Equatable, Sendable {
    let title: String
    let artist: String
    let album: String
    let trackNumber: Int?
}

/// 面向 115 网盘常见无损资源命名习惯的离线解析器。
/// 示例：
/// - `01. 周杰伦 - 晴天 [FLAC 24bit-96kHz].flac`
/// - `05 - 晴天.flac`（父目录：`周杰伦 - 叶惠美 (2003) [FLAC]`）
/// - `1-03 富士山下 (Live).ape`
enum MusicFileNameParser {
    private static let qualityTagRegex = try? NSRegularExpression(
        pattern: #"(?:\[[^\]]*(?:flac|ape|wav|alac|dsd|hi-?res|24\s*bit|16\s*bit|96\s*khz|48\s*khz|44\.1|192\s*khz|sq|hq|mqa|无损|母带|分轨|整轨|cd|web|320k)[^\]]*\]|\([^)]*(?:flac|ape|wav|alac|dsd|hi-?res|24\s*bit|16\s*bit|96\s*khz|192\s*khz|sq|hq|mqa|无损|母带|320k)[^)]*\)|【[^】]*(?:flac|ape|wav|无损|母带|hi-?res|分轨)[^】]*】)"#,
        options: [.caseInsensitive]
    )

    private static let yearTagRegex = try? NSRegularExpression(
        pattern: #"(?:\s*[\(\[【](?:19|20)\d{2}(?:[.\-/]\d{1,2})?[\)\]】])"#,
        options: []
    )

    private static let trackPrefixRegex = try? NSRegularExpression(
        pattern: #"^(?:(?:cd|disc)\s*\d+\s*[-_.]\s*|\d+\s*[-_]\s*)?(?:track\s*)?(\d{1,3})(?:\s*[.\-_、）\)]\s*|\s+)(.+)$"#,
        options: [.caseInsensitive]
    )

    private static let genericFolderNames: Set<String> = [
        "", "0", "115", "115网盘", "115 网盘", "网盘", "音乐", "无损音乐", "无损", "music", "audio",
        "flac", "lossless", "hi-res", "hires", "mp3", "songs", "downloads", "云下载", "离线下载",
        "cd1", "cd2", "cd3", "disc1", "disc2", "disc 1", "disc 2"
    ]

    static func parse(fileName: String, folderName: String = "") -> ParsedMusicMetadata {
        let baseName = stripExtension(fileName)
        let cleanedBase = stripQualityTags(baseName)
            .replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let (trackNumber, withoutTrack) = extractTrackNumber(from: cleanedBase)
        let (folderArtist, folderAlbum) = parseFolder(folderName)

        var artist = ""
        var title = withoutTrack.isEmpty ? cleanedBase : withoutTrack

        if let split = splitArtistAndTitle(title) {
            artist = split.artist
            title = split.title
        }

        if artist.isEmpty {
            artist = folderArtist
        }
        let album = folderAlbum

        let finalTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return ParsedMusicMetadata(
            title: finalTitle.isEmpty ? baseName : finalTitle,
            artist: artist.trimmingCharacters(in: .whitespacesAndNewlines),
            album: album.trimmingCharacters(in: .whitespacesAndNewlines),
            trackNumber: trackNumber
        )
    }

    static func stripExtension(_ name: String) -> String {
        let ext = (name as NSString).pathExtension
        guard !ext.isEmpty else { return name }
        return (name as NSString).deletingPathExtension
    }

    static func stripQualityTags(_ text: String) -> String {
        var result = text
        if let regex = qualityTagRegex {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "")
        }
        return collapseSpaces(result)
    }

    private static func stripYearTags(_ text: String) -> String {
        var result = text
        if let regex = yearTagRegex {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "")
        }
        return collapseSpaces(result)
    }

    private static func extractTrackNumber(from text: String) -> (Int?, String) {
        guard let regex = trackPrefixRegex else { return (nil, text) }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              match.numberOfRanges >= 3,
              let numRange = Range(match.range(at: 1), in: text),
              let restRange = Range(match.range(at: 2), in: text),
              let number = Int(text[numRange]),
              (1...299).contains(number) else {
            return (nil, text)
        }
        let rest = String(text[restRange]).trimmingCharacters(in: .whitespacesAndNewlines)
        // 防止把「2024 新年快乐」里的年份当成曲目号（number > 299 已挡掉），也避免剩下空字符串
        guard !rest.isEmpty else { return (nil, text) }
        return (number, rest)
    }

    private static func splitArtistAndTitle(_ text: String) -> (artist: String, title: String)? {
        let separators = [" - ", " – ", " — ", "－"]
        for sep in separators {
            guard let range = text.range(of: sep) else { continue }
            let left = String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let right = String(text[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !left.isEmpty, !right.isEmpty {
                return (left, right)
            }
        }
        return nil
    }

    private static func parseFolder(_ rawFolder: String) -> (artist: String, album: String) {
        let cleaned = stripYearTags(stripQualityTags(rawFolder))
            .replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, !genericFolderNames.contains(cleaned.lowercased()) else {
            return ("", "")
        }
        if let split = splitArtistAndTitle(cleaned) {
            return (split.artist, split.title)
        }
        return ("", cleaned)
    }

    private static func collapseSpaces(_ text: String) -> String {
        text.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

// MARK: - LRC 同步歌词解析器

struct MusicLyricLine: Identifiable, Equatable, Sendable {
    let id: Int
    let time: TimeInterval
    let text: String
    var translation: String?
}

enum MusicLRCParser {
    private static let timestampRegex = try? NSRegularExpression(
        pattern: #"\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]"#,
        options: []
    )

    static func parse(_ raw: String) -> [MusicLyricLine] {
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        guard let regex = timestampRegex else { return [] }

        var entries: [(time: TimeInterval, text: String)] = []
        let lines = raw.components(separatedBy: .newlines)

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let nsRange = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
            let matches = regex.matches(in: trimmed, options: [], range: nsRange)
            guard !matches.isEmpty else { continue }

            let lyricText = regex.stringByReplacingMatches(in: trimmed, options: [], range: nsRange, withTemplate: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !lyricText.isEmpty else { continue }

            for match in matches {
                guard match.numberOfRanges >= 3,
                      let minRange = Range(match.range(at: 1), in: trimmed),
                      let secRange = Range(match.range(at: 2), in: trimmed),
                      let minutes = Double(trimmed[minRange]),
                      let seconds = Double(trimmed[secRange]) else { continue }

                var fraction: Double = 0
                if match.numberOfRanges >= 4, match.range(at: 3).location != NSNotFound,
                   let fracRange = Range(match.range(at: 3), in: trimmed) {
                    let fracStr = String(trimmed[fracRange])
                    if let fracVal = Double(fracStr) {
                        switch fracStr.count {
                        case 1: fraction = fracVal / 10.0
                        case 2: fraction = fracVal / 100.0
                        default: fraction = fracVal / 1000.0
                        }
                    }
                }
                let time = minutes * 60.0 + seconds + fraction
                entries.append((time: time, text: lyricText))
            }
        }

        guard !entries.isEmpty else { return [] }
        entries.sort { $0.time < $1.time }

        // 合并相同时间戳（容差 0.05s）作为双语翻译行
        var merged: [MusicLyricLine] = []
        for entry in entries {
            if let last = merged.last, abs(last.time - entry.time) < 0.05 {
                if last.text != entry.text && last.translation == nil {
                    merged[merged.count - 1].translation = entry.text
                }
            } else {
                merged.append(MusicLyricLine(id: merged.count, time: entry.time, text: entry.text, translation: nil))
            }
        }
        return merged
    }

    /// 合并独立原文 LRC 与译文 LRC（例如网易云 `lrc` + `tlyric`）
    static func merge(primary rawPrimary: String, translation rawTranslation: String?) -> [MusicLyricLine] {
        var lines = parse(rawPrimary)
        guard let rawTranslation, !rawTranslation.isEmpty else { return lines }
        let trans = parse(rawTranslation)
        guard !trans.isEmpty else { return lines }

        for index in lines.indices where lines[index].translation == nil {
            let t = lines[index].time
            if let match = trans.first(where: { abs($0.time - t) < 0.35 }), match.text != lines[index].text {
                lines[index].translation = match.text
            }
        }
        return lines
    }

    /// 二分查找当前播放时间对应的歌词行索引
    static func activeLineIndex(at time: TimeInterval, in lines: [MusicLyricLine]) -> Int? {
        guard !lines.isEmpty, time >= lines[0].time else { return nil }
        var low = 0
        var high = lines.count - 1
        var answer = 0
        while low <= high {
            let mid = (low + high) / 2
            if lines[mid].time <= time + 0.15 {
                answer = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return answer
    }
}
