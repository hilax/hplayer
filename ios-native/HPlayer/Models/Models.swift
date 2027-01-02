import Foundation

struct P115File: Identifiable, Codable, Hashable {
    let id: String
    let parentId: String
    let name: String
    let isDir: Bool
    let kind: String
    let size: Int
    let pickCode: String
    let sha1: String
    let updatedAt: String
    let thumbUrl: String

    var isVideo: Bool { kind == "video" }

    /// 常见无损与有损音频扩展名（115 无损音乐库全格式支持，mpv/FFmpeg 原生解码）。
    static let losslessAudioExtensions: Set<String> = [
        "flac", "ape", "wav", "alac", "aiff", "aif", "dsf", "dff", "wv", "tta", "tak"
    ]

    static let lossyAudioExtensions: Set<String> = [
        "mp3", "m4a", "aac", "ogg", "opus", "wma", "mka", "ac3", "dts"
    ]

    static let audioExtensions: Set<String> = losslessAudioExtensions.union(lossyAudioExtensions)

    /// 常见压缩包与归档扩展名（网盘默认显示，并支持 115 在线云解压）。
    static let archiveExtensions: Set<String> = [
        "zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "tbz2", "xz", "txz", "iso", "cab", "zst"
    ]

    var isAudio: Bool {
        guard !isDir, !isVideo else { return false }
        let ext = (name as NSString).pathExtension.lowercased()
        if Self.audioExtensions.contains(ext) { return true }
        return kind.lowercased() == "audio"
    }

    /// 判断文件名是否符合常见分卷压缩命名（如 `.part1.rar`、`.7z.001`、`.zip.001`、`.z01`、`.r01`）。
    static func matchesSplitArchiveName(_ name: String) -> Bool {
        let lower = name.lowercased()
        if lower.range(of: #"\.part\d+\.rar$"#, options: .regularExpression) != nil { return true }
        if lower.range(of: #"\.(z\d{2}|r\d{2}|7z\.\d{3}|zip\.\d{3}|rar\.\d{3})$"#, options: .regularExpression) != nil { return true }
        return false
    }

    var isArchive: Bool {
        guard !isDir, !isVideo, !isAudio else { return false }
        let ext = (name as NSString).pathExtension.lowercased()
        if Self.archiveExtensions.contains(ext) { return true }
        if Self.matchesSplitArchiveName(name) { return true }
        let lowerKind = kind.lowercased()
        return lowerKind == "archive" || Self.archiveExtensions.contains(lowerKind)
    }

    /// 是否疑似分卷压缩包（115 云解压不支持分卷，界面给出明确提示）。
    var isLikelySplitArchive: Bool {
        guard isArchive else { return false }
        return Self.matchesSplitArchiveName(name)
    }

    /// 规范化压缩包格式徽标（如 ZIP、RAR、7Z、TAR.GZ、ISO）。
    var archiveFormatBadge: String {
        guard isArchive else { return "" }
        let lower = name.lowercased()
        for compound in [".tar.gz", ".tar.bz2", ".tar.xz"] where lower.hasSuffix(compound) {
            return String(compound.dropFirst()).uppercased()
        }
        if lower.range(of: #"\.7z\.\d{3}$"#, options: .regularExpression) != nil { return "7Z" }
        if lower.range(of: #"\.zip\.\d{3}$"#, options: .regularExpression) != nil || lower.range(of: #"\.z\d{2}$"#, options: .regularExpression) != nil { return "ZIP" }
        if lower.range(of: #"\.rar\.\d{3}$"#, options: .regularExpression) != nil || lower.range(of: #"\.r\d{2}$"#, options: .regularExpression) != nil { return "RAR" }
        let ext = (name as NSString).pathExtension.uppercased()
        return ext.isEmpty ? "压缩包" : ext
    }

    /// 去掉压缩包扩展名后的安全文件夹名，用于「解压到同名文件夹」。
    var archiveBaseName: String {
        let lower = name.lowercased()
        var stripped = name
        for compound in [".tar.gz", ".tar.bz2", ".tar.xz"] where lower.hasSuffix(compound) {
            stripped = String(name.dropLast(compound.count))
            break
        }
        if stripped == name, let range = lower.range(of: #"\.part\d+\.rar$"#, options: .regularExpression) {
            stripped = String(name[..<range.lowerBound])
        } else if stripped == name, let range = lower.range(of: #"\.(7z|zip|rar)\.\d{3}$"#, options: .regularExpression) {
            stripped = String(name[..<range.lowerBound])
        } else if stripped == name {
            stripped = (name as NSString).deletingPathExtension
        }
        let cleaned = stripped
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "\\", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "解压文件" : cleaned
    }

    var isLosslessAudio: Bool {
        guard isAudio else { return false }
        let ext = (name as NSString).pathExtension.lowercased()
        return Self.losslessAudioExtensions.contains(ext)
    }

    var isLyricsFile: Bool {
        guard !isDir else { return false }
        return (name as NSString).pathExtension.lowercased() == "lrc"
    }

    /// 规范化音频格式徽标（如 FLAC、APE、DSD、WAV、ALAC、MP3）。
    var audioFormatBadge: String {
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "dsf", "dff": return "DSD"
        case "aif", "aiff": return "AIFF"
        case "": return isAudio ? "AUDIO" : ""
        default: return ext.uppercased()
        }
    }
}

extension P115File {
    /// 更新时间。115 不同接口返回的格式不一样：秒或毫秒时间戳，或者「2024-05-01 12:30」这样的文本。
    var updatedDate: Date? {
        let text = updatedAt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if let number = Double(text) {
            guard number > 0 else { return nil }
            return Date(timeIntervalSince1970: number > 100_000_000_000 ? number / 1000 : number)
        }
        for formatter in Self.dateParsers {
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }

    private static let dateParsers: [DateFormatter] = ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd"].map { (format: String) -> DateFormatter in
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = format
        return formatter
    }
}

extension P115File {
    /// 改名、移动之后的新记录；其余字段保持不变。
    func replacing(name: String? = nil, parentId: String? = nil) -> P115File {
        P115File(id: id, parentId: parentId ?? self.parentId, name: name ?? self.name, isDir: isDir, kind: kind,
                 size: size, pickCode: pickCode, sha1: sha1, updatedAt: updatedAt, thumbUrl: thumbUrl)
    }

    /// 文件名里的扩展名（大写），例如 MKV；没有扩展名时为空
    var extensionLabel: String {
        isDir ? "" : (name as NSString).pathExtension.uppercased()
    }
}

struct MediaInfo: Codable {
    let container: String
    let videoCodec: String
    let audioCodec: String
    let duration: Double
    let width: Int
    let height: Int
    let directPlay: Bool
    let fileName: String
    let fileSize: Int
}

struct P115Status: Codable {
    let configured: Bool
    let userId: Int?
    let userName: String?
    let vip: Int?
    let error: String?
    let message: String?
}

struct QuotaResponse: Codable {
    let usedText: String
    let totalText: String
    let usedBytes: Int
    let totalBytes: Int

    /// 用字节数换算成 GB / TB 的显示文字；拿不到字节数时才用接口给的文字。
    init(usedBytes: Int, totalBytes: Int, usedFallback: String = "", totalFallback: String = "") {
        self.usedBytes = usedBytes
        self.totalBytes = totalBytes
        self.usedText = usedBytes > 0 ? formatCapacity(usedBytes) : (usedFallback.isEmpty ? "0 B" : usedFallback)
        self.totalText = totalBytes > 0 ? formatCapacity(totalBytes) : totalFallback
    }

    init(usedText: String, totalText: String, usedBytes: Int, totalBytes: Int) {
        self.usedText = usedText
        self.totalText = totalText
        self.usedBytes = usedBytes
        self.totalBytes = totalBytes
    }
}

/// 网盘容量：换算到合适的单位，TB 保留两位小数（14.27 TB），其余最多一位。
func formatCapacity(_ bytes: Int) -> String {
    guard bytes > 0 else { return "0 B" }
    let units = ["B", "KB", "MB", "GB", "TB", "PB"]
    var value = Double(bytes)
    var index = 0
    while value >= 1024 && index < units.count - 1 {
        value /= 1024
        index += 1
    }
    let decimals: Int
    if index == 0 { decimals = 0 }
    else if index >= 4 { decimals = 2 }
    else { decimals = value >= 100 ? 0 : 1 }
    return String(format: "%.\(decimals)f %@", value, units[index])
}

func formatSize(_ bytes: Int) -> String {
    guard bytes > 0 else { return "" }
    let units = ["B", "KB", "MB", "GB", "TB"]
    var value = Double(bytes)
    var index = 0
    while value >= 1024 && index < units.count - 1 {
        value /= 1024
        index += 1
    }
    let decimals = value >= 10 || index == 0 ? 0 : 1
    return String(format: "%.\(decimals)f %@", value, units[index])
}
