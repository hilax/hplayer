import Foundation

/// 115 在线云解压错误。
enum Direct115ExtractError: LocalizedError, Equatable {
    case invalidPickCode
    case fileTooLarge
    case passwordRequired(String)
    case notLoggedIn
    case emptyArchive
    case server(code: Int, message: String)

    var errorDescription: String? {
        switch self {
        case .invalidPickCode:
            return "压缩包提取码无效，请刷新目录后重试"
        case .fileTooLarge:
            return "115 云解压仅支持 20 GB 以内的压缩包"
        case .passwordRequired(let message):
            return message.isEmpty ? "此压缩包需要解压密码" : message
        case .notLoggedIn:
            return "115 登录已失效，请重新登录"
        case .emptyArchive:
            return "压缩包内没有可解压的文件"
        case .server(let code, let message):
            if !message.isEmpty { return message }
            return code == 0 ? "115 在线解压失败，请稍后重试" : "115 在线解压失败（\(code)）"
        }
    }
}

/// 115 云端压缩包预处理（读取目录结构）的状态。
struct Direct115ExtractPushState: Equatable, Sendable {
    enum Status: Equatable, Sendable {
        case notStarted
        case preparing(percent: Int)
        case ready
        case passwordRequired(String)
        case failed(String)
    }

    let status: Status
    let unzipStatusCode: Int
    let message: String
}

/// 压缩包内的单个文件或文件夹条目。
struct Direct115ArchiveEntry: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let name: String
    let isDir: Bool
    let size: Int64
    let ico: String
    let updatedAt: Date?

    var isVideo: Bool {
        guard !isDir else { return false }
        let ext = (name as NSString).pathExtension.lowercased()
        return ico.lowercased() == "video"
            || ["mp4", "mkv", "mov", "m4v", "avi", "ts", "webm", "wmv", "flv", "m2ts", "mpg", "mpeg"].contains(ext)
    }

    var isAudio: Bool {
        guard !isDir, !isVideo else { return false }
        let ext = (name as NSString).pathExtension.lowercased()
        return ico.lowercased() == "audio" || P115File.audioExtensions.contains(ext)
    }

    var isArchive: Bool {
        guard !isDir, !isVideo, !isAudio else { return false }
        let ext = (name as NSString).pathExtension.lowercased()
        return P115File.archiveExtensions.contains(ext)
    }
}

/// 压缩包目录分页结果。
struct Direct115ArchivePage: Equatable, Sendable {
    let entries: [Direct115ArchiveEntry]
    let nextMarker: String?
}

/// 「解压到网盘目录」任务的实时进度。
struct Direct115ExtractTaskProgress: Equatable, Sendable {
    let extractID: String
    let percent: Int

    var isDone: Bool { percent >= 100 }
}

/// 115 网盘在线云解压（支持查看包内文件列表、加密压缩包密码输入、选择解压目录、实时进度查询）。
/// 接口与参数对照开源项目 `p115client`（均走网页登录 Cookie，直连 `webapi.115.com`）。
extension Direct115Client {
    /// 115 云解压单文件体积上限：20 GiB。
    static let maxCloudExtractBytes: Int64 = 20 * 1_073_741_824

    static func validatedPickCode(_ raw: String) throws -> String {
        let code = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty, code.count <= 32, code.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else {
            throw Direct115ExtractError.invalidPickCode
        }
        return code
    }

    /// 推送云解压预处理任务（完成后即可浏览包内目录并解压到网盘文件夹）。
    /// `POST https://webapi.115.com/files/push_extract`
    func pushExtract(pickCode: String, secret: String = "") async throws -> Direct115ExtractPushState {
        let code = try Self.validatedPickCode(pickCode)
        var form: [(String, String)] = [("pick_code", code)]
        if !secret.isEmpty {
            form.append(("secret", secret))
        }
        guard let url = URL(string: "https://webapi.115.com/files/push_extract") else { throw APIError.badURL }
        let json = try jsonObject(try await send(url, formPairs: form, timeout: 30, retryOnConnectionError: true, maxConnectionRetries: 1))
        return try Self.parsePushExtractState(json, submittedSecret: secret)
    }

    /// 查询云解压预处理任务状态。
    /// `GET https://webapi.115.com/files/push_extract?pick_code=...`
    func extractPushProgress(pickCode: String) async throws -> Direct115ExtractPushState {
        let code = try Self.validatedPickCode(pickCode)
        guard var components = URLComponents(string: "https://webapi.115.com/files/push_extract") else { throw APIError.badURL }
        components.queryItems = [URLQueryItem(name: "pick_code", value: code)]
        guard let url = components.url else { throw APIError.badURL }
        let json = try jsonObject(try await send(url, timeout: 25))
        return try Self.parsePushExtractState(json, submittedSecret: "")
    }

    /// 获取已预处理压缩包内某一目录的一页文件列表。
    /// `GET https://webapi.115.com/files/extract_info`
    func extractListPage(
        pickCode: String,
        path: String = "",
        nextMarker: String = "",
        pageCount: Int = 999
    ) async throws -> Direct115ArchivePage {
        let code = try Self.validatedPickCode(pickCode)
        let normalizedPath = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let clampedCount = min(max(pageCount, 1), 999)
        guard var components = URLComponents(string: "https://webapi.115.com/files/extract_info") else { throw APIError.badURL }
        components.queryItems = [
            URLQueryItem(name: "pick_code", value: code),
            URLQueryItem(name: "file_name", value: normalizedPath),
            URLQueryItem(name: "paths", value: "文件"),
            URLQueryItem(name: "next_marker", value: nextMarker),
            URLQueryItem(name: "page_count", value: String(clampedCount)),
        ]
        guard let url = components.url else { throw APIError.badURL }
        let json = try jsonObject(try await send(url, timeout: 30))
        return try Self.parseArchivePage(json, path: normalizedPath)
    }

    /// 拉取压缩包内某一目录下的全部文件与子目录（自动翻页）。
    func extractListAll(pickCode: String, path: String = "") async throws -> [Direct115ArchiveEntry] {
        var collected: [Direct115ArchiveEntry] = []
        var seenIDs = Set<String>()
        var seenMarkers = Set<String>()
        var marker = ""
        for _ in 0..<50 {
            try Task.checkCancellation()
            let page = try await extractListPage(pickCode: pickCode, path: path, nextMarker: marker, pageCount: 999)
            for entry in page.entries where seenIDs.insert(entry.id).inserted {
                collected.append(entry)
            }
            guard let next = page.nextMarker, !next.isEmpty, seenMarkers.insert(next).inserted else {
                break
            }
            marker = next
        }
        return collected.sorted { lhs, rhs in
            if lhs.isDir != rhs.isDir { return lhs.isDir }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    /// 提交「解压到指定网盘目录」任务，返回 `extract_id` 供轮询进度。
    /// 若 `files` 与 `dirs` 均为空，自动枚举 `inArchivePath` 下全部项目并整体解压。
    /// `POST https://webapi.115.com/files/add_extract_file`
    func startExtractToFolder(
        pickCode: String,
        inArchivePath: String = "",
        files: [String] = [],
        dirs: [String] = [],
        toParentID: String
    ) async throws -> String {
        let code = try Self.validatedPickCode(pickCode)
        let targetPID = try Self.validatedID(toParentID, allowRoot: true)
        let cleanDir = inArchivePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        var selectedFiles = files.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "/")) }.filter { !$0.isEmpty }
        var selectedDirs = dirs.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "/")) }.filter { !$0.isEmpty }

        if selectedFiles.isEmpty && selectedDirs.isEmpty {
            let entries = try await extractListAll(pickCode: code, path: cleanDir)
            for entry in entries {
                if entry.isDir {
                    selectedDirs.append(entry.name)
                } else {
                    selectedFiles.append(entry.name)
                }
            }
        }
        guard !selectedFiles.isEmpty || !selectedDirs.isEmpty else {
            throw Direct115ExtractError.emptyArchive
        }

        let pathsValue = cleanDir.isEmpty ? "文件" : "文件/\(cleanDir)"
        var payload: [(String, String)] = [
            ("pick_code", code),
            ("paths", pathsValue),
            ("to_pid", targetPID),
        ]
        for file in selectedFiles {
            payload.append(("extract_file[]", file))
        }
        for dir in selectedDirs {
            payload.append(("extract_dir[]", dir))
        }

        guard let url = URL(string: "https://webapi.115.com/files/add_extract_file") else { throw APIError.badURL }
        let json = try jsonObject(try await send(url, formPairs: payload, timeout: 30, retryOnConnectionError: true, maxConnectionRetries: 1))
        return try Self.parseStartExtractID(json)
    }

    /// 轮询「解压到网盘目录」任务进度（0...100）。
    /// `GET https://webapi.115.com/files/add_extract_file?extract_id=...`
    func extractTaskProgress(extractID: String) async throws -> Direct115ExtractTaskProgress {
        let trimmed = extractID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw Direct115ExtractError.server(code: 0, message: "解压任务编号无效")
        }
        guard var components = URLComponents(string: "https://webapi.115.com/files/add_extract_file") else { throw APIError.badURL }
        components.queryItems = [URLQueryItem(name: "extract_id", value: trimmed)]
        guard let url = components.url else { throw APIError.badURL }
        let json = try jsonObject(try await send(url, timeout: 25))
        return try Self.parseExtractProgress(json, extractID: trimmed)
    }

    // MARK: - JSON 解析

    static func parsePushExtractState(_ json: [String: Any], submittedSecret: String) throws -> Direct115ExtractPushState {
        let data = json["data"] as? [String: Any]
        let extractStatus = data?["extract_status"] as? [String: Any]

        let code = firstNonZeroInt([
            json["errno"], json["errNo"], json["errcode"], json["code"],
            data?["code"], extractStatus?["error_code"],
        ])
        let message = firstNonEmptyText([
            extractStatus?["error_msg"],
            data?["error_msg"], data?["error"], data?["message"], data?["msg"],
            json["error"], json["message"], json["msg"],
        ])
        if code == 99 || code == 990001 {
            throw Direct115ExtractError.notLoggedIn
        }

        let explicitFailure = (json["state"] as? Bool) == false || ((json["state"] as? NSNumber)?.intValue == 0)
        if explicitFailure {
            if isPasswordMessage(message) || code == 91012 {
                let text = submittedSecret.isEmpty
                    ? (message.isEmpty ? "此压缩包已加密，请输入解压密码" : message)
                    : (message.isEmpty ? "解压密码错误，请重新输入" : message)
                return Direct115ExtractPushState(status: .passwordRequired(text), unzipStatusCode: 6, message: text)
            }
            throw Direct115ExtractError.server(code: code, message: message)
        }

        let rawStatus = extractStatus?["unzip_status"] ?? data?["unzip_status"] ?? json["unzip_status"]
        let unzipStatus = rawStatus.map(Direct115Value.integer) ?? -1
        let percent = min(max(Direct115Value.integer(extractStatus?["progress"] ?? data?["progress"] ?? data?["percent"]), 0), 99)

        switch unzipStatus {
        case 4:
            return Direct115ExtractPushState(status: .ready, unzipStatusCode: 4, message: message)
        case 0:
            return Direct115ExtractPushState(status: .notStarted, unzipStatusCode: 0, message: message)
        case 1, 2, 3:
            return Direct115ExtractPushState(status: .preparing(percent: percent), unzipStatusCode: unzipStatus, message: message)
        case 5, 6:
            let hint: String
            if !submittedSecret.isEmpty {
                hint = message.isEmpty ? "解压密码不正确，请核对后重新输入" : message
            } else if isPasswordMessage(message) {
                hint = message
            } else {
                hint = message.isEmpty
                    ? "此压缩包可能已加密，请输入解压密码重试（如无密码，可能是 115 暂不支持的分卷或损坏压缩包）"
                    : message
            }
            return Direct115ExtractPushState(status: .passwordRequired(hint), unzipStatusCode: unzipStatus, message: hint)
        case 7:
            if isPasswordMessage(message) {
                return Direct115ExtractPushState(status: .passwordRequired(message), unzipStatusCode: 7, message: message)
            }
            let detail = message.isEmpty ? "115 云端解析压缩包失败，请确认文件未损坏且非分卷压缩包" : message
            return Direct115ExtractPushState(status: .failed(detail), unzipStatusCode: 7, message: detail)
        default:
            if isPasswordMessage(message) {
                return Direct115ExtractPushState(status: .passwordRequired(message), unzipStatusCode: unzipStatus, message: message)
            }
            return Direct115ExtractPushState(status: .preparing(percent: percent), unzipStatusCode: unzipStatus, message: message)
        }
    }

    static func parseArchivePage(_ json: [String: Any], path: String) throws -> Direct115ArchivePage {
        let code = firstNonZeroInt([json["errno"], json["errNo"], json["errcode"], json["code"]])
        let message = firstNonEmptyText([json["error"], json["message"], json["msg"]])
        if code == 99 || code == 990001 {
            throw Direct115ExtractError.notLoggedIn
        }
        let explicitFailure = (json["state"] as? Bool) == false || ((json["state"] as? NSNumber)?.intValue == 0)
        if explicitFailure {
            if isPasswordMessage(message) {
                throw Direct115ExtractError.passwordRequired(message)
            }
            throw Direct115ExtractError.server(code: code, message: message)
        }

        let data = json["data"] as? [String: Any] ?? [:]
        let rows = data["list"] as? [[String: Any]] ?? []
        let cleanPath = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let entries: [Direct115ArchiveEntry] = rows.compactMap { row in
            let name = Direct115Value.text(row["file_name"]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }
            let isDir = Direct115Value.integer(row["file_category"]) == 0
            let size = Int64(max(0, Direct115Value.integer(row["size"])))
            let ico = Direct115Value.text(row["ico"])
            let date = Direct115Value.date(row["time"])
            let fullID = (cleanPath.isEmpty ? name : "\(cleanPath)/\(name)") + (isDir ? "/" : "")
            return Direct115ArchiveEntry(id: fullID, name: name, isDir: isDir, size: size, ico: ico, updatedAt: date)
        }
        let rawMarker = Direct115Value.text(data["next_marker"]).trimmingCharacters(in: .whitespacesAndNewlines)
        return Direct115ArchivePage(entries: entries, nextMarker: rawMarker.isEmpty ? nil : rawMarker)
    }

    static func parseStartExtractID(_ json: [String: Any]) throws -> String {
        let code = firstNonZeroInt([json["errno"], json["errNo"], json["errcode"], json["code"]])
        let message = firstNonEmptyText([json["error"], json["message"], json["msg"]])
        if code == 99 || code == 990001 {
            throw Direct115ExtractError.notLoggedIn
        }
        let explicitFailure = (json["state"] as? Bool) == false || ((json["state"] as? NSNumber)?.intValue == 0)
        if explicitFailure {
            throw Direct115ExtractError.server(code: code, message: message)
        }
        let data = json["data"] as? [String: Any]
        let extractID = Direct115Value.text(data?["extract_id"] ?? json["extract_id"]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !extractID.isEmpty, extractID != "0" else {
            throw Direct115ExtractError.server(code: code, message: message.isEmpty ? "115 未返回解压任务编号，请稍后重试" : message)
        }
        return extractID
    }

    static func parseExtractProgress(_ json: [String: Any], extractID: String) throws -> Direct115ExtractTaskProgress {
        let code = firstNonZeroInt([json["errno"], json["errNo"], json["errcode"], json["code"]])
        let message = firstNonEmptyText([json["error"], json["message"], json["msg"]])
        if code == 99 || code == 990001 {
            throw Direct115ExtractError.notLoggedIn
        }
        let explicitFailure = (json["state"] as? Bool) == false || ((json["state"] as? NSNumber)?.intValue == 0)
        if explicitFailure {
            throw Direct115ExtractError.server(code: code, message: message)
        }
        let data = json["data"] as? [String: Any] ?? [:]
        let rawPercent = Direct115Value.integer(data["percent"] ?? json["percent"])
        return Direct115ExtractTaskProgress(extractID: extractID, percent: min(max(rawPercent, 0), 100))
    }

    private static func firstNonZeroInt(_ values: [Any?]) -> Int {
        for value in values {
            let parsed = Direct115Value.integer(value)
            if parsed != 0 { return parsed }
        }
        return 0
    }

    private static func firstNonEmptyText(_ values: [Any?]) -> String {
        for value in values {
            let text = Direct115Value.text(value).trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { return text }
        }
        return ""
    }

    private static func isPasswordMessage(_ message: String) -> Bool {
        let lower = message.lowercased()
        return message.contains("密码") || message.contains("口令") || lower.contains("password") || lower.contains("secret")
    }
}
