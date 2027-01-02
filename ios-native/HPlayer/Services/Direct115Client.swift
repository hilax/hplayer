import Foundation

struct Direct115Stream: Identifiable {
    let id: String
    let title: String
    let url: URL

    static func url(forQuality title: String, in streams: [Direct115Stream]) throws -> URL {
        guard let match = streams.first(where: { $0.title == title }) else {
            throw APIError.server("当前画质暂不可用，请重试或手动选择其他画质")
        }
        return match.url
    }
}

/// 解析后的 115 原画直链，附带签发该地址时绑定的 User-Agent 与合并后的 Cookie。
struct Direct115ResolvedStream: Equatable, Sendable {
    let url: URL
    let userAgent: String
    let cookie: String

    var headers: [String: String] {
        var result = [
            "User-Agent": userAgent,
            "Referer": "https://115.com/",
        ]
        let cleaned = Direct115Client.cleanedCookieHeader(cookie)
        if !cleaned.isEmpty { result["Cookie"] = cleaned }
        return result
    }
}

/// A single directory page. A nil offset means the directory was fully enumerated.
struct Direct115FilePage {
    let files: [P115File]
    let nextOffset: Int?
}

struct Direct115HTTPError: LocalizedError {
    let statusCode: Int
    var errorDescription: String? { "115 请求失败（\(statusCode)）" }
}

/// 115 网页会话直连，Cookie 仅保存在本机 Keychain。
struct Direct115Client: @unchecked Sendable {
    let cookie: String
    /// 测试用：换成假网络。正常使用时保持 nil。
    var protocolClasses: [AnyClass]? = nil
    /// 连接意外中断（-1005）或瞬时超时时的退避重试间隔；测试可设为空或 0 加速断言。
    var retryDelaysNanoseconds: [UInt64] = [200_000_000, 500_000_000]
    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
    /// 115 原画下载接口（`/app/chrome/downurl`）与其颁发的直链绑定的客户端 UA，降低高频 Range 跳转触发边缘节点静默限流。
    static let originalStreamUserAgent = "Mozilla/5.0 115Browser/27.0.5.7"

    /// 允许随 302 重定向继续携带 115 Cookie 的官方域名与自有 CDN 域名。
    static func is115CookieHost(_ host: String) -> Bool {
        let lower = host.lowercased()
        let allowed = ["115.com", "115cdn.net", "115cdn.com", "115rc.com"]
        return allowed.contains { lower == $0 || lower.hasSuffix(".\($0)") }
    }

    /// 过滤掉 Path / Domain / Expires 等 Cookie 属性，只保留可放进请求头的 `name=value` 对。
    static func cleanedCookieHeader(_ raw: String) -> String {
        raw.split(separator: ";")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { pair in
                guard let equals = pair.firstIndex(of: "=") else { return false }
                let name = String(pair[..<equals]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                return !name.isEmpty && !["path", "domain", "expires", "max-age", "samesite", "secure", "httponly", "priority"].contains(name)
            }
            .joined(separator: "; ")
    }

    /// 把 115 接口响应中的 `Set-Cookie` 合并回当前 Cookie（如 CDN 节点颁发的短时访问令牌），
    /// 同名键覆盖为最新值，不丢弃原有登录凭证。
    static func mergeCookies(base: String, response: HTTPURLResponse) -> String {
        var order: [String] = []
        var values: [String: String] = [:]

        func upsert(name rawName: String, value rawValue: String) {
            let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = name.lowercased()
            guard !name.isEmpty,
                  !["path", "domain", "expires", "max-age", "samesite", "secure", "httponly", "priority"].contains(lower) else {
                return
            }
            if values[name] == nil {
                order.append(name)
            }
            values[name] = value
        }

        for part in base.split(separator: ";") {
            let pair = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let eq = pair.firstIndex(of: "=") else { continue }
            upsert(name: String(pair[..<eq]), value: String(pair[pair.index(after: eq)...]))
        }

        var headerMap: [String: String] = [:]
        var rawSetCookies: [String] = []
        for (rawKey, rawVal) in response.allHeaderFields {
            guard let key = rawKey as? String, let val = rawVal as? String else { continue }
            headerMap[key] = val
            if key.caseInsensitiveCompare("Set-Cookie") == .orderedSame {
                rawSetCookies.append(val)
            }
        }

        if let url = response.url {
            for item in HTTPCookie.cookies(withResponseHeaderFields: headerMap, for: url) {
                upsert(name: item.name, value: item.value)
            }
        }
        // 兜底解析（兼容自定义 Set-Cookie 或域名略异的 CDN 凭证）
        for header in rawSetCookies {
            for candidate in splitSetCookieHeader(header) {
                let firstPart = candidate.split(separator: ";", maxSplits: 1).first.map(String.init) ?? candidate
                guard let eq = firstPart.firstIndex(of: "=") else { continue }
                upsert(name: String(firstPart[..<eq]), value: String(firstPart[firstPart.index(after: eq)...]))
            }
        }

        return order.compactMap { key in values[key].map { "\(key)=\($0)" } }.joined(separator: "; ")
    }

    private static func splitSetCookieHeader(_ header: String) -> [String] {
        // Set-Cookie 中只有 Expires=Wed, 01 Jan ... 含逗号，其余逗号分隔多条 Cookie
        var results: [String] = []
        var current = ""
        var inExpires = false
        let chars = Array(header)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == ";" {
                inExpires = false
                current.append(c)
            } else if c == "," && !inExpires {
                let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { results.append(trimmed) }
                current = ""
            } else {
                current.append(c)
                if current.lowercased().hasSuffix("expires=") {
                    inExpires = true
                }
            }
            i += 1
        }
        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { results.append(tail) }
        return results
    }

    func user() async throws -> P115Status {
        let json = try await jsonRequest("https://my.115.com/", query: ["ct": "ajax", "ac": "nav"])
        let data = json["data"] as? [String: Any] ?? [:]
        let id = Self.integer(data["user_id"])
        guard id > 0 else { throw APIError.server("115 登录状态无效，请重新登录") }
        if protocolClasses == nil {
            Direct115SessionCache.shared.storeUserID(id, for: cookie)
        }
        return P115Status(configured: true, userId: id, userName: Self.string(data["user_name"]), vip: Self.integer(data["vip"]), error: nil, message: nil)
    }

    /// 从登录 Cookie 的 `UID=<user_id>_...` 提取正整数用户编号，作为 `my.115.com` 瞬时断连时的兜底来源。
    static func cookieUserID(in rawCookie: String) -> Int? {
        for part in cleanedCookieHeader(rawCookie).split(separator: ";") {
            let pair = part.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard pair.count == 2, pair[0] == "UID",
                  let prefix = pair[1].split(separator: "_").first, !prefix.isEmpty,
                  prefix.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let id = Int(prefix), id > 0 else { continue }
            return id
        }
        return nil
    }

    /// 进程内按 Cookie 缓存用户编号，避免每次提交离线任务都额外发一次用户信息请求。
    func cachedUserID() async throws -> Int {
        if protocolClasses == nil, let cached = Direct115SessionCache.shared.userID(for: cookie) {
            return cached
        }
        do {
            guard let id = try await user().userId, id > 0 else {
                throw APIError.server("115 登录状态无效，请重新登录")
            }
            if protocolClasses == nil {
                Direct115SessionCache.shared.storeUserID(id, for: cookie)
            }
            return id
        } catch {
            if Self.isRetryableConnectionError(error), let fallbackID = Self.cookieUserID(in: cookie) {
                return fallbackID
            }
            throw error
        }
    }

    func quota() async throws -> QuotaResponse {
        let json = try await jsonRequest("https://webapi.115.com/user/space")
        let data = json["data"] as? [String: Any] ?? [:]
        return Self.parseQuota(data)
    }

    /// 115 的 `size` 是字节数（不是带单位的文字），`size_format` 才是文字；
    /// 以前把 `size` 直接当文字显示、又去读不存在的 `size_byte`，所以数字很长、进度条是 0。
    static func parseQuota(_ data: [String: Any]) -> QuotaResponse {
        let used = data["all_use"] as? [String: Any] ?? [:]
        let total = data["all_total"] as? [String: Any] ?? [:]
        func bytes(_ item: [String: Any]) -> Int {
            let value = integer(item["size_byte"])
            return value > 0 ? value : integer(item["size"])
        }
        return QuotaResponse(
            usedBytes: bytes(used), totalBytes: bytes(total),
            usedFallback: string(used["size_format"]), totalFallback: string(total["size_format"])
        )
    }

    func files(cid: String) async throws -> [P115File] {
        try await Self.collectFiles { offset in
            try await filesPage(cid: cid, offset: offset, limit: 1000)
        }
    }

    /// Shares the browser's pagination safety checks with deterministic, network-free tests.
    static func collectFiles(
        pageDelayNanoseconds: UInt64 = 350_000_000,
        fetchPage: (Int) async throws -> Direct115FilePage
    ) async throws -> [P115File] {
        var result: [P115File] = []
        // 翻页期间文件夹内容变了（比如离线下载正往里加文件），前后两页会有重叠；同一个文件只留一份，
        // 否则列表里会出现 id 相同的两行
        var seen = Set<String>()
        var offset = 0
        var previousSignature = ""
        repeat {
            try Task.checkCancellation()
            let page = try await fetchPage(offset)
            try Task.checkCancellation()
            let signature = page.files.map { "\($0.isDir ? "d" : "f"):\($0.id)" }.joined(separator: ",")
            guard offset == 0 || page.files.isEmpty || signature != previousSignature else {
                throw APIError.server("115 返回了重复的文件分页，请稍后重试")
            }
            result.append(contentsOf: page.files.filter { $0.id.isEmpty || seen.insert("\($0.isDir ? "d" : "f"):\($0.id)").inserted })
            guard let next = page.nextOffset else { break }
            guard next > offset, !page.files.isEmpty else { throw APIError.server("115 文件分页未前进，请稍后重试") }
            offset = next
            previousSignature = signature
            if pageDelayNanoseconds > 0 { try await Task.sleep(nanoseconds: pageDelayNanoseconds) }
        } while true
        return result
    }

    /// Used by the whole-drive scanner so it can checkpoint and throttle every page.
    func filesPage(cid: String, offset: Int, limit: Int = 500) async throws -> Direct115FilePage {
        guard !cid.isEmpty, cid.allSatisfy(\.isNumber), offset >= 0, (1...1000).contains(limit) else {
            throw APIError.server("目录分页参数无效")
        }
        try Task.checkCancellation()
        let json = try await jsonRequest("https://webapi.115.com/files", query: ["aid": "1", "cid": cid, "offset": String(offset), "limit": String(limit), "show_dir": "1", "format": "json", "fc_mix": "0"])
        return try Self.parseFilesPage(json, cid: cid, requestedOffset: offset, limit: limit)
    }

    static func parseFilesPage(_ json: [String: Any], cid: String, requestedOffset offset: Int, limit: Int) throws -> Direct115FilePage {
        if let reported = json["offset"] {
            guard let reportedOffset = Int(string(reported)), reportedOffset == offset else {
                throw APIError.server("115 返回的文件分页位置不一致，请稍后重试")
            }
        }
        guard let files = json["data"] as? [[String: Any]] else { throw APIError.server("115 未返回文件列表") }
        guard offset >= 0, limit > 0, offset <= Int.max - files.count else { throw APIError.server("115 文件分页参数无效") }
        let next = offset + files.count
        let count: Int
        if let rawCount = json["count"] {
            guard let total = Int(string(rawCount)), total >= 0 else { throw APIError.server("115 返回的文件数量无效") }
            count = total
        } else {
            count = 0
        }
        guard !files.isEmpty || count <= offset else { throw APIError.server("115 文件列表不完整，请稍后重试") }
        let finished = files.isEmpty || (count > 0 && next >= count) || (count == 0 && files.count < limit)
        return Direct115FilePage(files: files.map { Self.file($0, parent: cid) }, nextOffset: finished ? nil : next)
    }

    func search(_ keyword: String) async throws -> [P115File] {
        let json = try await jsonRequest("https://webapi.115.com/files/search", query: ["aid": "1", "search_value": keyword, "offset": "0", "limit": "100", "show_dir": "1", "format": "json", "fc_mix": "0"])
        guard let files = json["data"] as? [[String: Any]] else { throw APIError.server("115 未返回搜索结果") }
        return files.map { Self.file($0, parent: "0") }
    }

    /// 115 网页端返回主播放列表；请求和播放器使用相同 UA。
    func streams(pickCode: String) async throws -> [Direct115Stream] {
        guard !pickCode.isEmpty, pickCode.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { throw APIError.server("视频提取码无效") }
        let url = URL(string: "https://115.com/api/video/m3u8/\(pickCode).m3u8?definition=0")!
        let (data, response) = try await request(url)
        guard (200..<300).contains(response.statusCode), let text = String(data: data, encoding: .utf8), text.hasPrefix("#EXTM3U") else {
            throw APIError.server("115 没有返回可播放的在线视频，请检查账号权益或稍后重试")
        }
        var results: [Direct115Stream] = []
        var metadata: String?
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("#EXT-X-STREAM-INF:") { metadata = line; continue }
            guard let attributes = metadata, !line.isEmpty, !line.hasPrefix("#") else { continue }
            metadata = nil
            guard let streamURL = URL(string: line, relativeTo: response.url ?? url)?.absoluteURL,
                  streamURL.scheme?.lowercased() == "https", streamURL.host != nil else { continue }
            let resolution = attributes.range(of: #"RESOLUTION=\d+x(\d+)"#, options: .regularExpression).map { String(attributes[$0]) }
            let title = resolution?.components(separatedBy: "x").last.map { "\($0)P" } ?? "画质 \(results.count + 1)"
            results.append(Direct115Stream(id: String(results.count), title: title, url: streamURL))
        }
        guard !results.isEmpty else { throw APIError.server("115 未返回可选择的在线播放画质；此视频可能尚未转码或账号无权限") }
        return results
    }

    private func jsonRequest(_ address: String, query: [String: String] = [:]) async throws -> [String: Any] {
        guard var components = URLComponents(string: address) else { throw APIError.badURL }
        components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = components.url else { throw APIError.badURL }
        let (data, response) = try await request(url)
        guard (200..<300).contains(response.statusCode) else { throw Direct115HTTPError(statusCode: response.statusCode) }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw APIError.server("115 返回的数据无法识别") }
        let failedState = (json["state"] as? Bool) == false || (json["state"] as? Int) == 0
        let errorCode = Self.integer(json["errno"] ?? json["errNo"])
        if failedState || errorCode != 0 {
            let message = Self.string(json["error"] ?? json["message"] ?? json["msg"])
            throw APIError.server(message.isEmpty ? "115 请求失败，请检查登录状态" : message)
        }
        return json
    }

    private func request(_ url: URL) async throws -> (Data, HTTPURLResponse) {
        try await send(url)
    }

    private static let redirectGuard = RedirectGuard()

    /// 判断是否为可安全轮换连接池并重试的底层断连/瞬时传输错误（含 `-1005`、连接重置、半关套接字等）。
    static func isRetryableConnectionError(_ error: Error, depth: Int = 0) -> Bool {
        guard depth < 4, !(error is CancellationError) else { return false }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            switch nsError.code {
            case NSURLErrorNetworkConnectionLost,
                 NSURLErrorTimedOut,
                 NSURLErrorCannotConnectToHost,
                 NSURLErrorSecureConnectionFailed:
                return true
            default:
                break
            }
        }
        if nsError.domain == "kCFErrorDomainCFNetwork" {
            switch nsError.code {
            case -1005, -1001, -1004, 302...305:
                return true
            default:
                break
            }
        }
        if nsError.domain == NSPOSIXErrorDomain {
            switch Int32(nsError.code) {
            case ECONNRESET, EPIPE, ECONNABORTED, ETIMEDOUT, ENOTCONN:
                return true
            default:
                break
            }
        }
        if let cfDomain = nsError.userInfo["_kCFStreamErrorDomainKey"] as? Int,
           cfDomain == 1,
           let cfCode = nsError.userInfo["_kCFStreamErrorCodeKey"] as? Int {
            switch Int32(cfCode) {
            case ECONNRESET, EPIPE, ECONNABORTED, ETIMEDOUT, ENOTCONN:
                return true
            default:
                break
            }
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError {
            return isRetryableConnectionError(underlying, depth: depth + 1)
        }
        return false
    }

    /// 发送带登录 Cookie 的请求；传入 form 时用 POST 表单提交。
    /// 关闭 HTTP/3 探测、隔离系统 Cookie 存储；遇到 `-1005` 等瞬时断连时轮换独立临时连接池并强制新建连接重试。
    func send(
        _ url: URL,
        form: [String: String]? = nil,
        formPairs: [(String, String)]? = nil,
        userAgent: String? = nil,
        timeout: TimeInterval = 20,
        retryOnConnectionError: Bool? = nil,
        maxConnectionRetries: Int? = nil,
        preferFreshConnection: Bool = false
    ) async throws -> (Data, HTTPURLResponse) {
        let hasPostBody = form != nil || formPairs != nil
        let shouldRetry = retryOnConnectionError ?? !hasPostBody
        let configuredDelays = shouldRetry ? retryDelaysNanoseconds : []
        let retryCount: Int
        if let maxConnectionRetries {
            retryCount = min(max(0, maxConnectionRetries), configuredDelays.count)
        } else {
            retryCount = configuredDelays.count
        }

        let cleanedCookie = Self.cleanedCookieHeader(cookie)
        let cookieHeader = cleanedCookie.isEmpty ? cookie : cleanedCookie
        let encodedBody: Data?
        if let formPairs {
            encodedBody = Self.formBody(formPairs).data(using: .utf8)
        } else if let form {
            encodedBody = Self.formBody(form).data(using: .utf8)
        } else {
            encodedBody = nil
        }

        func makeRequest(closeConnection: Bool) -> URLRequest {
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
            // 代理或运营商环境常丢弃/重置 UDP 443（HTTP/3 QUIC），关闭 HTTP/3 探测防止首包直接 -1005 断连。
            request.assumesHTTP3Capable = false
            request.httpShouldHandleCookies = false
            request.setValue(cookieHeader, forHTTPHeaderField: "Cookie")
            request.setValue(userAgent ?? Self.userAgent, forHTTPHeaderField: "User-Agent")
            request.setValue("https://115.com/", forHTTPHeaderField: "Referer")
            if closeConnection {
                request.setValue("close", forHTTPHeaderField: "Connection")
            }
            if let encodedBody {
                request.httpMethod = "POST"
                request.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
                request.httpBody = encodedBody
            }
            return request
        }

        func makeTestSession() -> URLSession {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.httpCookieStorage = nil
            configuration.httpShouldSetCookies = false
            configuration.urlCache = nil
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            configuration.protocolClasses = protocolClasses
            return URLSession(configuration: configuration, delegate: Self.redirectGuard, delegateQueue: nil)
        }

        var currentSession: URLSession = protocolClasses != nil
            ? makeTestSession()
            : Direct115SessionPool.shared.activeSession()
        let ownsCurrentSession = protocolClasses != nil
        defer {
            if ownsCurrentSession { currentSession.finishTasksAndInvalidate() }
        }

        var lastError: Error = URLError(.networkConnectionLost)
        for attempt in 0...retryCount {
            try Task.checkCancellation()
            let request = makeRequest(closeConnection: preferFreshConnection || attempt > 0)
            do {
                let (data, response) = try await currentSession.data(for: request)
                guard let http = response as? HTTPURLResponse else { throw APIError.server("115 响应无效") }
                return (data, http)
            } catch is CancellationError {
                throw CancellationError()
            } catch let urlError as URLError where urlError.code == .cancelled {
                throw CancellationError()
            } catch {
                lastError = error
                let retryable = Self.isRetryableConnectionError(error)
                // 即使本次不重试，一旦连接池出现 -1005 等断连也立刻轮换，避免后续请求继续复用到半关/失效套接字。
                if retryable, !ownsCurrentSession {
                    currentSession = Direct115SessionPool.shared.rotateSession(replacing: currentSession)
                }
                guard attempt < retryCount, retryable else {
                    throw error
                }
                let delay = configuredDelays[attempt]
                if delay > 0 {
                    try await Task.sleep(nanoseconds: delay)
                }
                try Task.checkCancellation()
                if ownsCurrentSession {
                    currentSession.finishTasksAndInvalidate()
                    currentSession = makeTestSession()
                }
            }
        }
        throw lastError
    }

    private static let formAllowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    private static func formBody(_ form: [String: String]) -> String {
        formBody(form.sorted { $0.key < $1.key }.map { ($0.key, $0.value) })
    }

    static func formBody(_ pairs: [(String, String)]) -> String {
        pairs.map { key, value in
            let name = key.addingPercentEncoding(withAllowedCharacters: formAllowed) ?? key
            let encoded = value.addingPercentEncoding(withAllowedCharacters: formAllowed) ?? value
            return "\(name)=\(encoded)"
        }
        .joined(separator: "&")
    }

    private static func file(_ raw: [String: Any], parent: String) -> P115File {
        let fid = string(raw["fid"])
        let isDir = fid.isEmpty || fid == "0"
        let name = string(raw["n"])
        let ext = (name as NSString).pathExtension.lowercased()
        let ico = string(raw["ico"]).lowercased()
        let video = integer(raw["isv"]) == 1 || ico == "video" || ["mp4", "mkv", "mov", "m4v", "avi", "ts", "webm", "wmv", "flv", "m2ts", "mpg", "mpeg"].contains(ext)
        let audio = !isDir && !video && (ico == "audio" || P115File.audioExtensions.contains(ext))
        let archive = !isDir && !video && !audio && (P115File.archiveExtensions.contains(ext) || P115File.archiveExtensions.contains(ico) || P115File.matchesSplitArchiveName(name))
        let kind = isDir ? "folder" : (video ? "video" : (audio ? "audio" : (archive ? "archive" : string(raw["ico"]))))
        return P115File(id: isDir ? string(raw["cid"]) : fid, parentId: string(raw["pid"]).isEmpty ? parent : string(raw["pid"]), name: name, isDir: isDir, kind: kind, size: integer(raw["s"]), pickCode: string(raw["pc"]), sha1: string(raw["sha"]), updatedAt: string(raw["t"]), thumbUrl: string(raw["u"]))
    }

    private static func string(_ value: Any?) -> String {
        if let value = value as? String { return value }
        if let value = value as? NSNumber { return value.stringValue }
        return ""
    }
    private static func integer(_ value: Any?) -> Int {
        if let number = value as? NSNumber { return Int(truncating: number) }
        if let text = value as? String { return Int(text) ?? Int(Double(text) ?? 0) }
        return 0
    }
}

/// 托管可轮换的 115 临时连接池：禁用系统 Cookie 存储与 URLCache，遇到 `-1005` 断连时整体切换到新会话，
/// 甩掉代理/运营商/服务端半关的 Keep-Alive 或 TLS 连接。
private final class Direct115SessionPool: @unchecked Sendable {
    static let shared = Direct115SessionPool()

    private let lock = NSLock()
    private let redirectGuard = RedirectGuard()
    private var session: URLSession

    private init() {
        self.session = Self.makeSession(delegate: redirectGuard)
    }

    private static func makeSession(delegate: URLSessionDelegate) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    }

    func activeSession() -> URLSession {
        lock.lock()
        defer { lock.unlock() }
        return session
    }

    func rotateSession(replacing failedSession: URLSession) -> URLSession {
        lock.lock()
        guard session === failedSession else {
            let current = session
            lock.unlock()
            return current
        }
        let previous = session
        let replacement = Self.makeSession(delegate: redirectGuard)
        session = replacement
        lock.unlock()
        previous.finishTasksAndInvalidate()
        return replacement
    }
}

/// 重定向至外部 CDN 时剥离 115 登录 Cookie；跳往 115 官方及自有 CDN 域名时保留 Cookie。
private final class RedirectGuard: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let url = request.url, url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { completionHandler(nil); return }
        var next = request
        next.assumesHTTP3Capable = false
        next.httpShouldHandleCookies = false
        if !Direct115Client.is115CookieHost(host) { next.setValue(nil, forHTTPHeaderField: "Cookie") }
        completionHandler(next)
    }
}

/// 进程内按登录 Cookie 隔离的 115 短时会话缓存（userID 与最近预取的原画直链）及并发解析合并器。
final class Direct115SessionCache: @unchecked Sendable {
    static let shared = Direct115SessionCache()

    private struct CachedStream {
        let stream: Direct115ResolvedStream
        let expiresAt: Date
    }

    static let defaultOriginalURLTTL: TimeInterval = 15 * 60

    private let lock = NSLock()
    private var userIDs: [String: Int] = [:]
    private var userOrder: [String] = []
    private var originalStreams: [String: CachedStream] = [:]
    private var urlOrder: [String] = []
    private var inFlightOriginal: [String: Task<Direct115ResolvedStream, Error>] = [:]
    private let originalURLTTL: TimeInterval

    init(originalURLTTL: TimeInterval = Direct115SessionCache.defaultOriginalURLTTL) {
        self.originalURLTTL = originalURLTTL
    }

    func userID(for cookie: String) -> Int? {
        lock.lock()
        defer { lock.unlock() }
        return userIDs[cookie]
    }

    func storeUserID(_ id: Int, for cookie: String) {
        guard id > 0, !cookie.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        userIDs[cookie] = id
        userOrder.removeAll { $0 == cookie }
        userOrder.append(cookie)
        if userOrder.count > 16, let evicted = userOrder.first {
            userOrder.removeFirst()
            userIDs.removeValue(forKey: evicted)
        }
    }

    func originalURL(cookie: String, pickCode: String, now: Date = Date()) -> URL? {
        originalStream(cookie: cookie, pickCode: pickCode, now: now)?.url
    }

    func originalStream(cookie: String, pickCode: String, now: Date = Date()) -> Direct115ResolvedStream? {
        let key = "\(cookie)|\(pickCode)"
        lock.lock()
        defer { lock.unlock() }
        guard let entry = originalStreams[key] else { return nil }
        if entry.expiresAt <= now {
            originalStreams.removeValue(forKey: key)
            urlOrder.removeAll { $0 == key }
            return nil
        }
        return entry.stream
    }

    func storeOriginalURL(_ url: URL, cookie: String, pickCode: String, now: Date = Date()) {
        storeOriginalStream(
            Direct115ResolvedStream(url: url, userAgent: Direct115Client.userAgent, cookie: cookie),
            cookie: cookie,
            pickCode: pickCode,
            now: now
        )
    }

    func storeOriginalStream(_ stream: Direct115ResolvedStream, cookie: String, pickCode: String, now: Date = Date()) {
        guard !cookie.isEmpty, !pickCode.isEmpty else { return }
        let key = "\(cookie)|\(pickCode)"
        lock.lock()
        defer { lock.unlock() }
        originalStreams[key] = CachedStream(stream: stream, expiresAt: now.addingTimeInterval(originalURLTTL))
        urlOrder.removeAll { $0 == key }
        urlOrder.append(key)
        if urlOrder.count > 64, let evicted = urlOrder.first {
            urlOrder.removeFirst()
            originalStreams.removeValue(forKey: evicted)
        }
    }

    func invalidateOriginalURL(cookie: String, pickCode: String) {
        let key = "\(cookie)|\(pickCode)"
        lock.lock()
        defer { lock.unlock() }
        originalStreams.removeValue(forKey: key)
        urlOrder.removeAll { $0 == key }
    }

    /// 合并同一 `(cookie, pickCode)` 并发发起的原画地址解析，避免重复打 115 接口触发风控。
    func resolveOriginalStream(
        cookie: String,
        pickCode: String,
        useCache: Bool,
        now: Date = Date(),
        fetch: @escaping @Sendable () async throws -> Direct115ResolvedStream
    ) async throws -> Direct115ResolvedStream {
        let key = "\(cookie)|\(pickCode)"
        lock.lock()
        if useCache, let entry = originalStreams[key] {
            if entry.expiresAt > now {
                lock.unlock()
                return entry.stream
            }
            originalStreams.removeValue(forKey: key)
            urlOrder.removeAll { $0 == key }
        } else if !useCache {
            originalStreams.removeValue(forKey: key)
            urlOrder.removeAll { $0 == key }
        }
        if useCache, let existing = inFlightOriginal[key] {
            lock.unlock()
            return try await existing.value
        }
        let task = Task<Direct115ResolvedStream, Error> {
            try await fetch()
        }
        if useCache {
            inFlightOriginal[key] = task
        }
        lock.unlock()

        do {
            let resolved = try await task.value
            lock.lock()
            if inFlightOriginal[key] == task {
                inFlightOriginal.removeValue(forKey: key)
            }
            if !cookie.isEmpty, !pickCode.isEmpty {
                originalStreams[key] = CachedStream(stream: resolved, expiresAt: Date().addingTimeInterval(originalURLTTL))
                urlOrder.removeAll { $0 == key }
                urlOrder.append(key)
                if urlOrder.count > 64, let evicted = urlOrder.first {
                    urlOrder.removeFirst()
                    originalStreams.removeValue(forKey: evicted)
                }
            }
            lock.unlock()
            return resolved
        } catch {
            lock.lock()
            if inFlightOriginal[key] == task {
                inFlightOriginal.removeValue(forKey: key)
            }
            lock.unlock()
            throw error
        }
    }

    func reset() {
        lock.lock()
        defer { lock.unlock() }
        userIDs.removeAll()
        userOrder.removeAll()
        originalStreams.removeAll()
        urlOrder.removeAll()
        inFlightOriginal.removeAll()
    }
}
