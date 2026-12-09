import Foundation

enum JuzhiError: LocalizedError {
    case invalidURL
    case badResponse
    case server(code: Int, message: String)
    case handshakeFailed(String)
    case unplayable(String)
    case network(Error)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "接口地址无效"
        case .badResponse:
            return "服务器返回的数据无法解析"
        case .server(_, let message):
            return message.isEmpty ? "服务暂时不可用，请稍后再试" : message
        case .handshakeFailed(let message):
            return message.isEmpty ? "安全握手失败，请重试" : "安全握手失败：\(message)"
        case .unplayable(let message):
            return message
        case .network(let error):
            return NetworkErrorFormatter.message(for: error)
        }
    }
}

/// 橘汁在线影视客户端（v3.0.8.0 协议）：
/// 1. 启动时从 OSS `az.txt` 获取最新 `domain`（失败回退默认域名 `http://vip1.hzhcbkj.cn`）；
/// 2. 调 `POST /api/v5/find/app/zone` 交换二级 RSA 公钥，并发请求自动复用同一次握手；
/// 3. 每次业务请求在 `publicParams` 头中写入时间戳 + 二级 RSA `sig` + AES `sig2`/`sig3`；
/// 4. 列表 / 搜索 / 详情 / 榜单 / 播放解析走 `application/x-protobuf` 的 `SecureRequest`；
/// 5. 首页配置 `/api/ex/v3/security/tag/list` 走双层 AES-256-ECB 解密。
actor JuzhiClient {
    static let shared = JuzhiClient()

    static let defaultBaseURL = "http://vip1.hzhcbkj.cn"
    static let bootstrapURLs: [String] = [
        "https://1848463092.cdn.123clouddisk.com/1848463092/cct/az.txt",
        "http://tenxuncos.gexuanyi.top/az.txt",
        "http://oss.gexuanyi.top/az.txt",
        "http://oss2.gexuanyi.top/az.txt",
    ]

    private let session: URLSession
    private let deviceId: String
    private let bootstrapMirrors: [String]

    private var baseURL: String
    private var domainResolvedAt: Date?
    private var secondLevelPublicKey: String?
    private var handshakeTask: Task<String, Error>?
    private var domainTask: Task<String, Never>?
    private var detailCache: [Int: (detail: JuzhiVideoDetail, fetchedAt: Date)] = [:]
    private var inFlightDetails: [Int: Task<JuzhiVideoDetail, Error>] = [:]
    private var danmuConfig: (config: JuzhiDanmuConfig, fetchedAt: Date)?
    private var danmuConfigTask: Task<JuzhiDanmuConfig, Never>?

    private let domainTTL: TimeInterval = 30 * 60
    private let detailTTL: TimeInterval = 5 * 60
    private let detailCacheLimit = 40
    private let danmuConfigTTL: TimeInterval = 30 * 60

    init(session: URLSession? = nil,
         baseURL: String = JuzhiClient.defaultBaseURL,
         bootstrapURLs: [String] = JuzhiClient.bootstrapURLs,
         deviceId: String? = nil) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 15
            config.timeoutIntervalForResource = 30
            config.httpMaximumConnectionsPerHost = 6
            config.requestCachePolicy = .reloadIgnoringLocalCacheData
            self.session = URLSession(configuration: config)
        }
        self.baseURL = Self.normalizeBaseURL(baseURL)
        self.bootstrapMirrors = bootstrapURLs
        self.deviceId = deviceId ?? Self.loadOrCreateDeviceId()
    }

    // MARK: - 公开业务接口

    /// 首页推荐轮播、货架与一级分类列表（`GET /api/ex/v3/security/tag/list`）。
    func fetchHome() async throws -> JuzhiHomeSnapshot {
        let data = try await sendJSONWithRetry(path: "/api/ex/v3/security/tag/list")
        return try Self.parseHomeResponse(data)
    }

    /// 某分类的扩展筛选项（`GET /api/ex/v3/drama/typeExtend?cate={typeId}`）。
    func fetchTypeExtend(typeId: Int) async throws -> JuzhiFilterOptions {
        let data = try await sendJSONWithRetry(path: "/api/ex/v3/drama/typeExtend?cate=\(typeId)")
        return try Self.parseTypeExtendResponse(data)
    }

    /// 榜单分类列表（`GET /api/ex/v3/ranking/rankList`）。
    func fetchRankTabs() async throws -> [JuzhiRankTab] {
        let data = try await sendJSONWithRetry(path: "/api/ex/v3/ranking/rankList")
        return try Self.parseRankTabsResponse(data)
    }

    /// 分类筛选列表（`POST /api/proto/v5/drama/category`）。
    func fetchCategory(typeId: Int?,
                       page: Int = 1,
                       pageSize: Int = 21,
                       orderBy: JuzhiSortOption = .defaultOrder,
                       vodClass: String = "",
                       area: String = "",
                       language: String = "",
                       year: String = "") async throws -> [JuzhiVideoCard] {
        var pairs: [(String, String)] = [
            ("page", "\(max(1, page))"),
            ("pagesize", "\(max(1, pageSize))"),
        ]
        if let typeId, typeId > 0 { pairs.append(("typeId1", "\(typeId)")) }
        if orderBy != .defaultOrder { pairs.append(("vodOrderBy", orderBy.rawValue)) }
        if !vodClass.isEmpty { pairs.append(("vodClass", vodClass)) }
        if !area.isEmpty { pairs.append(("vodArea", area)) }
        if !language.isEmpty { pairs.append(("vodLang", language)) }
        if !year.isEmpty { pairs.append(("vodYear", year)) }
        let payload = try await sendProtoWithRetry(path: "/api/proto/v5/drama/category", pairs: pairs)
        return try Self.parseDramaPage(payload)
    }

    /// 榜单影片列表（`POST /api/proto/v5/rank/dramaList`）。
    func fetchRankList(rankId: Int, page: Int = 1, pageSize: Int = 21) async throws -> [JuzhiVideoCard] {
        let payload = try await sendProtoWithRetry(path: "/api/proto/v5/rank/dramaList", pairs: [
            ("id", "\(rankId)"),
            ("page", "\(max(1, page))"),
            ("pagesize", "\(max(1, pageSize))"),
        ])
        return try Self.parseDramaPage(payload)
    }

    /// 关键词搜索（`POST /api/proto/v5/drama/search`）。
    func search(keyword: String, typeId: Int? = nil, page: Int = 1, pageSize: Int = 24) async throws -> [JuzhiVideoCard] {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var pairs: [(String, String)] = [
            ("searchKeys", trimmed),
            ("page", "\(max(1, page))"),
            ("pagesize", "\(max(1, pageSize))"),
        ]
        if let typeId, typeId > 0 { pairs.append(("typeId1", "\(typeId)")) }
        let payload = try await sendProtoWithRetry(path: "/api/proto/v5/drama/search", pairs: pairs)
        return try Self.parseDramaPage(payload)
    }

    /// 后台静默预热域名发现与二级 RSA 握手，避免首页命中磁盘缓存后首次点进详情页串行等待三次往返。
    func warmUp() async {
        _ = try? await ensureSecondLevelPublicKey()
    }

    /// 影片详情（含全部线路与选集，`POST /api/proto/v5/drama/getDetail`）。
    /// 带 5 分钟内存缓存与并发去重，重复点进同一部影片直接命中。
    func fetchDetail(id: Int, forceRefresh: Bool = false) async throws -> JuzhiVideoDetail {
        if !forceRefresh,
           let cached = detailCache[id],
           Date().timeIntervalSince(cached.fetchedAt) < detailTTL {
            return cached.detail
        }
        if !forceRefresh, let existing = inFlightDetails[id] {
            return try await existing.value
        }
        let task = Task<JuzhiVideoDetail, Error> {
            let payload = try await self.sendProtoWithRetry(path: "/api/proto/v5/drama/getDetail", pairs: [
                ("id", "\(id)"),
            ])
            return try Self.parseDramaDetail(payload)
        }
        inFlightDetails[id] = task
        do {
            let fetched = try await task.value
            inFlightDetails.removeValue(forKey: id)
            storeDetailInCache(fetched)
            return fetched
        } catch {
            inFlightDetails.removeValue(forKey: id)
            throw error
        }
    }

    private func storeDetailInCache(_ detail: JuzhiVideoDetail) {
        detailCache[detail.id] = (detail, Date())
        if detailCache.count > detailCacheLimit,
           let oldestKey = detailCache.min(by: { $0.value.fetchedAt < $1.value.fetchedAt })?.key {
            detailCache.removeValue(forKey: oldestKey)
        }
    }

    /// 后台预取影片详情（用于点击卡片推进动画期间提前发起请求，自动与详情页 `fetchDetail` 合并去重）。
    func prefetchDetail(id: Int) {
        guard id > 0 else { return }
        if let cached = detailCache[id], Date().timeIntervalSince(cached.fetchedAt) < detailTTL { return }
        guard inFlightDetails[id] == nil else { return }
        Task { _ = try? await self.fetchDetail(id: id) }
    }

    /// 获取当前橘汁客户端弹幕配置（`GET /api/v2/config/getConfigList.do?brief=true` 中的 `app.config.danmu`）。
    func fetchDanmuConfig(forceRefresh: Bool = false) async -> JuzhiDanmuConfig {
        if !forceRefresh,
           let cached = danmuConfig,
           Date().timeIntervalSince(cached.fetchedAt) < danmuConfigTTL {
            return cached.config
        }
        if let existing = danmuConfigTask {
            return await existing.value
        }
        let task = Task<JuzhiDanmuConfig, Never> {
            let host = await self.currentBaseURL()
            guard let url = URL(string: host + "/api/v2/config/getConfigList.do?brief=true") else {
                return .fallback
            }
            var req = URLRequest(url: url)
            req.httpMethod = "GET"
            req.timeoutInterval = 8
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
            if let (data, resp) = try? await self.session.data(for: req),
               let http = resp as? HTTPURLResponse,
               (200...299).contains(http.statusCode),
               let parsed = Self.parseDanmuConfigResponse(data) {
                return parsed
            }
            return .fallback
        }
        danmuConfigTask = task
        let resolved = await task.value
        danmuConfigTask = nil
        danmuConfig = (resolved, Date())
        return resolved
    }

    /// 拉取橘汁单集弹幕：并行获取三方官源弹幕（对齐 APK `o0000ooO` 匹配 `mgtv/qq/qiyi/youku/bilibili` 同集链接）
    /// 与橘汁本地弹幕（`POST /api/danmu/getMovieDanmuList.do`），合并去重并按时间排序。
    func fetchDanmaku(for ref: JuzhiEpisodeRef) async -> [AnimeDanmaku] {
        async let configTask = fetchDanmuConfig()
        async let detailTask = try? fetchDetail(id: ref.dramaId)
        let config = await configTask
        let detail = await detailTask

        let candidatePaths = Self.danmuCandidatePaths(ref: ref, detail: detail, playGroup: config.playGroup)
        let movieKey = Self.danmuMovieKey(ref: ref, detail: detail)

        async let thirdPartyTask: [AnimeDanmaku] = {
            guard !config.serverFetch, !config.url.isEmpty, !candidatePaths.isEmpty else { return [] }
            for path in candidatePaths {
                guard !Task.isCancelled else { return [] }
                let batch = await self.fetchThirdPartyDanmaku(videoPath: path, config: config)
                if !batch.isEmpty { return batch }
            }
            return []
        }()

        async let localTask: [AnimeDanmaku] = self.fetchLocalDanmaku(movieId: ref.dramaId, movieKey: movieKey)

        let thirdParty = await thirdPartyTask
        let local = await localTask
        return Self.mergeDanmaku(thirdParty: thirdParty, local: local)
    }

    private func fetchThirdPartyDanmaku(videoPath: String, config: JuzhiDanmuConfig) async -> [AnimeDanmaku] {
        guard let url = Self.buildThirdPartyDanmuURL(base: config.url, videoPath: videoPath) else { return [] }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 15
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode) else {
            return []
        }
        return Self.parseThirdPartyDanmaku(data, config: config)
    }

    private func fetchLocalDanmaku(movieId: Int, movieKey: String) async -> [AnimeDanmaku] {
        guard movieId > 0, !movieKey.isEmpty else { return [] }
        let host = await currentBaseURL()
        guard var components = URLComponents(string: host + "/api/danmu/getMovieDanmuList.do") else { return [] }
        components.queryItems = [
            URLQueryItem(name: "movieId", value: "\(movieId)"),
            URLQueryItem(name: "movieKey", value: movieKey),
            URLQueryItem(name: "danmuStart", value: "0"),
            URLQueryItem(name: "danmuEnd", value: "600000"),
        ]
        guard let url = components.url else { return [] }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 10
        req.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode) else {
            return []
        }
        return Self.parseLocalDanmaku(data)
    }

    /// 相关推荐（`POST /api/proto/v5/drama/recommend`）。
    func fetchRecommend(id: Int, page: Int = 1, pageSize: Int = 12) async throws -> [JuzhiVideoCard] {
        let payload = try await sendProtoWithRetry(path: "/api/proto/v5/drama/recommend", pairs: [
            ("id", "\(id)"),
            ("page", "\(max(1, page))"),
            ("pagesize", "\(max(1, pageSize))"),
        ])
        return try Self.parseDramaPage(payload)
    }

    /// 单条线路播放地址解析（`POST /api/proto/v5/videoUsableUrl`）。
    func resolveStream(source: String, sourceName: String = "", path: String) async throws -> JuzhiResolvedStream {
        let encodedPath = JuzhiCrypto.formURLEncode(path)
        let payload = try await sendProtoWithRetry(path: "/api/proto/v5/videoUsableUrl", pairs: [
            ("vodPlayFrom", source),
            ("playUrl", encodedPath),
        ])
        var parsed = try Self.parsePlayUrl(payload, source: source, routeName: sourceName)
        if parsed.direct == 1 {
            let finalURL = await resolveRedirect(for: parsed.url, headers: parsed.headers)
            parsed = JuzhiResolvedStream(url: finalURL, headers: parsed.headers, direct: parsed.direct,
                                         routeName: parsed.routeName, source: parsed.source)
        }
        return parsed
    }

    /// 解析指定单集的播放地址；若所选线路返回未解析的原始 token（例如部分 `SH4K` 线路）或解析失败，
    /// 自动回退尝试同一集的其他可用线路，提升一次点击的起播成功率。
    func resolvePlayback(for ref: JuzhiEpisodeRef) async throws -> JuzhiResolvedStream {
        var tried = Set<String>()
        var primaryError: Error?

        if !ref.source.isEmpty && !ref.path.isEmpty {
            let token = "\(ref.source)|\(ref.path)"
            tried.insert(token)
            do {
                return try await resolveStream(source: ref.source, sourceName: ref.sourceCn, path: ref.path)
            } catch {
                primaryError = error
            }
        }

        // 拉取详情并尝试同一集的其他线路（若存在「自建4K-2」则优先尝试，其余保持原有顺序）
        guard let detail = try? await fetchDetail(id: ref.dramaId) else {
            throw primaryError ?? JuzhiError.unplayable("无法获取该视频的可用播放线路")
        }
        let orderedRoutes = detail.routes.filter(\.isPreferredDefault) + detail.routes.filter { !$0.isPreferredDefault }
        let candidates = orderedRoutes.compactMap { route -> (routeName: String, episode: JuzhiEpisode)? in
            guard let episode = route.episode(matching: ref) else { return nil }
            return (route.sourceName, episode)
        }
        for candidate in candidates {
            let token = "\(candidate.episode.source)|\(candidate.episode.path)"
            guard !tried.contains(token), !candidate.episode.path.isEmpty else { continue }
            tried.insert(token)
            if let stream = try? await resolveStream(source: candidate.episode.source,
                                                     sourceName: candidate.routeName,
                                                     path: candidate.episode.path) {
                return stream
            }
        }
        if let primaryError {
            throw primaryError
        }
        throw JuzhiError.unplayable("当前视频暂无可用播放线路，请稍后重试")
    }

    // MARK: - 域名发现与二级 RSA 握手

    func resetSession() {
        secondLevelPublicKey = nil
        domainResolvedAt = nil
        detailCache.removeAll()
        danmuConfig = nil
    }

    private func currentBaseURL(forceRefresh: Bool = false) async -> String {
        if !forceRefresh, let resolved = domainResolvedAt, Date().timeIntervalSince(resolved) < domainTTL {
            return baseURL
        }
        if bootstrapMirrors.isEmpty {
            domainResolvedAt = Date()
            return baseURL
        }
        if let existing = domainTask {
            return await existing.value
        }
        let mirrors = bootstrapMirrors
        let fallback = baseURL
        let session = self.session
        let task = Task<String, Never> {
            for mirror in mirrors {
                guard let url = URL(string: mirror) else { continue }
                var req = URLRequest(url: url)
                req.timeoutInterval = 5
                req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
                guard let (data, resp) = try? await session.data(for: req),
                      let http = resp as? HTTPURLResponse,
                      (200...299).contains(http.statusCode),
                      let domain = Self.parseBootstrapDomain(data) else {
                    continue
                }
                return Self.normalizeBaseURL(domain)
            }
            return fallback
        }
        domainTask = task
        let resolved = await task.value
        domainTask = nil
        baseURL = resolved
        domainResolvedAt = Date()
        return resolved
    }

    private func ensureSecondLevelPublicKey(forceRefresh: Bool = false) async throws -> String {
        if !forceRefresh, let key = secondLevelPublicKey, !key.isEmpty {
            return key
        }
        if let existing = handshakeTask {
            return try await existing.value
        }
        let task = Task<String, Error> {
            let host = await self.currentBaseURL(forceRefresh: forceRefresh)
            guard let url = URL(string: host + "/api/v5/find/app/zone") else {
                throw JuzhiError.invalidURL
            }
            let body = try JuzhiCrypto.makeRSARequestBody()
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.httpBody = body
            req.setValue("application/x-protobuf", forHTTPHeaderField: "Content-Type")
            req.setValue("application/x-protobuf", forHTTPHeaderField: "Accept")
            req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
            req.setValue(try Self.buildPublicParamsHeader(deviceId: self.deviceId, secondLevelPublicKey: nil),
                         forHTTPHeaderField: "publicParams")

            let raw: Data
            do {
                let (data, resp) = try await self.session.data(for: req)
                guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                    throw JuzhiError.badResponse
                }
                raw = data
            } catch let err as JuzhiError {
                throw err
            } catch {
                throw JuzhiError.network(error)
            }

            let apiResult = try Self.parseApiResult(raw)
            guard apiResult.code == 200 else {
                throw JuzhiError.handshakeFailed(apiResult.msg)
            }
            let key = try Self.parseRSAPublic(apiResult.data)
            guard !key.isEmpty else {
                throw JuzhiError.handshakeFailed("二级公钥为空")
            }
            return key
        }
        handshakeTask = task
        do {
            let key = try await task.value
            handshakeTask = nil
            secondLevelPublicKey = key
            return key
        } catch {
            handshakeTask = nil
            throw error
        }
    }

    // MARK: - 通用请求发送与签名重试

    private func sendProtoWithRetry(path: String, pairs: [(String, String)]) async throws -> Data {
        let query = pairs.map { "\($0.0)=\($0.1)" }.joined(separator: "&")
        do {
            let pub2 = try await ensureSecondLevelPublicKey()
            return try await sendProto(path: path, query: query, pub2: pub2)
        } catch let err as JuzhiError where err.shouldRetryWithFreshHandshake {
            secondLevelPublicKey = nil
            let pub2 = try await ensureSecondLevelPublicKey(forceRefresh: true)
            return try await sendProto(path: path, query: query, pub2: pub2)
        }
    }

    private func sendProto(path: String, query: String, pub2: String) async throws -> Data {
        let host = await currentBaseURL()
        guard let url = URL(string: host + path) else { throw JuzhiError.invalidURL }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = try JuzhiCrypto.makeSecureRequestBody(queryString: query)
        req.setValue("application/x-protobuf", forHTTPHeaderField: "Content-Type")
        req.setValue("application/x-protobuf", forHTTPHeaderField: "Accept")
        req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        req.setValue(try Self.buildPublicParamsHeader(deviceId: deviceId, secondLevelPublicKey: pub2),
                     forHTTPHeaderField: "publicParams")

        let data: Data
        do {
            let (body, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                throw JuzhiError.badResponse
            }
            data = body
        } catch let err as JuzhiError {
            throw err
        } catch {
            throw JuzhiError.network(error)
        }

        let result = try Self.parseApiResult(data)
        guard result.code == 200 else {
            throw JuzhiError.server(code: result.code, message: result.msg)
        }
        return result.data
    }

    private func sendJSONWithRetry(path: String) async throws -> Data {
        do {
            let pub2 = try await ensureSecondLevelPublicKey()
            return try await sendJSON(path: path, pub2: pub2)
        } catch let err as JuzhiError where err.shouldRetryWithFreshHandshake {
            secondLevelPublicKey = nil
            let pub2 = try await ensureSecondLevelPublicKey(forceRefresh: true)
            return try await sendJSON(path: path, pub2: pub2)
        }
    }

    private func sendJSON(path: String, pub2: String) async throws -> Data {
        let host = await currentBaseURL()
        guard let url = URL(string: host + path) else { throw JuzhiError.invalidURL }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("application/json;charset=UTF-8", forHTTPHeaderField: "Content-Type")
        req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        req.setValue(try Self.buildPublicParamsHeader(deviceId: deviceId, secondLevelPublicKey: pub2),
                     forHTTPHeaderField: "publicParams")

        let data: Data
        do {
            let (body, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                throw JuzhiError.badResponse
            }
            data = body
        } catch let err as JuzhiError {
            throw err
        } catch {
            throw JuzhiError.network(error)
        }

        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let code = obj["code"] as? Int, code != 200 {
            let msg = obj["msg"] as? String ?? ""
            throw JuzhiError.server(code: code, message: msg)
        }
        return data
    }

    private func resolveRedirect(for url: URL, headers: [String: String]) async -> URL {
        var req = URLRequest(url: url)
        req.httpMethod = "HEAD"
        req.timeoutInterval = 8
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        if let (_, resp) = try? await session.data(for: req),
           let finalURL = resp.url,
           let scheme = finalURL.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
            return finalURL
        }
        return url
    }

    // MARK: - 请求头构造

    static func buildPublicParamsHeader(deviceId: String,
                                        secondLevelPublicKey: String?,
                                        timestampMs: Int64? = nil,
                                        randomStr: String? = nil) throws -> String {
        var dict: [String: Any] = [
            "plat": "android",
            "v": "1",
            "vOs": "14",
            "_vOsCode": "34",
            "vApp": JuzhiCrypto.versionCode,
            "vName": JuzhiCrypto.versionName,
            "pkg": JuzhiCrypto.packageName,
            "appName": "%E6%A9%98%E6%B1%81",
            "mac": "02%3A00%3A00%3A00%3A00%3A00",
            "model": "Pixel",
            "brand": "Google",
            "facturer": "Google",
            "udid": deviceId,
            "uuid": deviceId,
            "chid": "10000",
            "androidID": deviceId,
            "resolution": "1080x2400",
            "density": "3.0",
            "dpi": "480",
            "net": "wifi",
            "carrier": "",
            "cpu": "arm64-v8a",
            "abid": "arm64-v8a",
            "cpuId": "",
            "device": "0",
            "lang": "zh",
            "country": "CN",
            "tenantId": "",
            "young": 0,
        ]
        if let pub2 = secondLevelPublicKey, !pub2.isEmpty {
            let ts = timestampMs ?? Int64(Date().timeIntervalSince1970 * 1000)
            let rand = randomStr ?? JuzhiCrypto.randomToken(length: 16)
            let sig = try JuzhiCrypto.rsaEncrypt("\(ts)\(rand)\(JuzhiCrypto.versionCode)", spkiBase64: pub2)
            let aesSig = try JuzhiCrypto.aes256ECBEncrypt("\(ts)\(rand)", key: JuzhiCrypto.safeSecretKey)
            guard aesSig.count >= 8 else { throw JuzhiCryptoError.encryptionFailed }
            let splitIdx = aesSig.index(aesSig.startIndex, offsetBy: 8)
            dict["timestamp"] = ts
            dict["random_str"] = rand
            dict["sig"] = sig
            dict["sig2"] = String(aesSig[..<splitIdx])
            dict["sig3"] = String(aesSig[splitIdx...])
        }
        let jsonData = try JSONSerialization.data(withJSONObject: dict, options: [.withoutEscapingSlashes])
        guard let text = String(data: jsonData, encoding: .utf8) else {
            throw JuzhiCryptoError.encryptionFailed
        }
        return text
    }

    // MARK: - 静态解析器（便于单元测试）

    static func parseBootstrapDomain(_ data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let enabled = obj["enabled"] as? Bool, !enabled { return nil }
        guard let domain = obj["domain"] as? String else { return nil }
        let trimmed = domain.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") else { return nil }
        return trimmed
    }

    static func normalizeBaseURL(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        return s.isEmpty ? defaultBaseURL : s
    }

    struct ApiResultEnvelope {
        let code: Int
        let msg: String
        let data: Data
    }

    static func parseApiResult(_ raw: Data) throws -> ApiResultEnvelope {
        let fields = try JuzhiProtoReader.parse(raw)
        var code = 0
        var msg = ""
        var data = Data()
        for f in fields {
            switch f.number {
            case 1: code = f.value.intValue
            case 2: msg = f.value.stringValue
            case 3: data = f.value.dataValue
            default: break
            }
        }
        return ApiResultEnvelope(code: code, msg: msg, data: data)
    }

    static func parseRSAPublic(_ raw: Data) throws -> String {
        let fields = try JuzhiProtoReader.parse(raw)
        var s1 = "", s2 = "", s3 = "", s4 = "", s5 = ""
        for f in fields {
            switch f.number {
            case 1: s1 = f.value.stringValue
            case 2: s2 = f.value.stringValue
            case 3: s3 = f.value.stringValue
            case 4: s4 = f.value.stringValue
            case 5: s5 = f.value.stringValue
            default: break
            }
        }
        return JuzhiCrypto.assembleSecondLevelPublicKey(str1: s1, str2: s2, str3: s3, str4: s4, str5: s5)
    }

    static func parseHomeResponse(_ raw: Data) throws -> JuzhiHomeSnapshot {
        guard let envelope = try JSONSerialization.jsonObject(with: raw) as? [String: Any] else {
            throw JuzhiError.badResponse
        }
        let code = envelope["code"] as? Int ?? 200
        guard code == 200 else {
            throw JuzhiError.server(code: code, message: envelope["msg"] as? String ?? "")
        }
        let tabsArray: [[String: Any]]
        if let encrypted = envelope["data"] as? String {
            let trimmed = encrypted.trimmingCharacters(in: .whitespacesAndNewlines)
            let jsonText = (trimmed.hasPrefix("[") || trimmed.hasPrefix("{"))
                ? trimmed
                : try JuzhiCrypto.decryptDoubleAES(trimmed)
            guard let jsonData = jsonText.data(using: .utf8),
                  let decoded = try JSONSerialization.jsonObject(with: jsonData) as? [[String: Any]] else {
                throw JuzhiError.badResponse
            }
            tabsArray = decoded
        } else if let direct = envelope["data"] as? [[String: Any]] {
            tabsArray = direct
        } else {
            throw JuzhiError.badResponse
        }

        var carousels: [JuzhiBanner] = []
        var seenBannerVideos = Set<Int>()
        var sections: [JuzhiSection] = []
        var categories: [JuzhiCategory] = []
        var seenCateIds = Set<Int>()

        for (tabIdx, tab) in tabsArray.enumerated() {
            if let state = tab["state"] as? Int, state == 0 { continue }

            // 仅主推荐页与专题页（无 typeId）带轮播和货架
            if let rawCarousels = tab["carousels"] as? [[String: Any]], !rawCarousels.isEmpty {
                // 优先保留第一个 tab（推荐）的轮播，若不足再补充后续专题页
                if tabIdx == 0 || carousels.isEmpty {
                    for c in rawCarousels {
                        let link = c["link"] as? String ?? ""
                        guard let videoId = JuzhiBanner.parseVideoId(from: link),
                              seenBannerVideos.insert(videoId).inserted else { continue }
                        let resolvedCover = JuzhiCoverURL.resolve(primary: c["cover"] as? String,
                                                                  secondary: c["picLink"] as? String)
                        guard !resolvedCover.primary.isEmpty else { continue }
                        let title = (c["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        let desc = (c["description"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        let id = c["id"] as? Int ?? videoId
                        let subtitle = (desc.isEmpty || desc == title) ? "" : desc
                        carousels.append(JuzhiBanner(
                            id: id,
                            videoId: videoId,
                            title: title.isEmpty ? desc : title,
                            subtitle: subtitle,
                            coverUrl: resolvedCover.primary,
                            fallbackCoverUrl: resolvedCover.fallback,
                            themeColor: c["themeColor"] as? String ?? ""
                        ))
                    }
                }
            }

            if let rawSections = tab["sections"] as? [[String: Any]] {
                for (secIdx, sec) in rawSections.enumerated() {
                    guard let rawList = sec["vodList"] as? [[String: Any]], !rawList.isEmpty else { continue }
                    let rawName = sec["sectionName"] as? String ?? ""
                    let title = JuzhiText.cleanSectionTitle(rawName)
                    guard !title.isEmpty else { continue }
                    let typeId = intValue(sec["typeId"])
                    var seenCardIds = Set<Int>()
                    let cards = rawList.compactMap(parseJSONDramaCard).filter { seenCardIds.insert($0.id).inserted }
                    guard !cards.isEmpty else { continue }
                    sections.append(JuzhiSection(
                        id: "\(tabIdx)-\(secIdx)-\(title)",
                        title: title,
                        typeId: typeId,
                        items: cards
                    ))
                }
            }

            if let typeId = intValue(tab["typeId"]), typeId > 0, seenCateIds.insert(typeId).inserted {
                let rawName = nonEmpty(tab["name"] as? String, tab["typeName"] as? String)
                let name = JuzhiText.cleanSectionTitle(rawName)
                let col = max(2, intValue(tab["columnCount"]) ?? 3)
                if !name.isEmpty {
                    categories.append(JuzhiCategory(typeId: typeId, name: name, columnCount: col))
                }
            }
        }

        return JuzhiHomeSnapshot(carousels: carousels, sections: sections, categories: categories)
    }

    static func parseTypeExtendResponse(_ raw: Data) throws -> JuzhiFilterOptions {
        guard let envelope = try JSONSerialization.jsonObject(with: raw) as? [String: Any],
              let data = envelope["data"] as? [String: Any] else {
            return JuzhiFilterOptions()
        }
        return JuzhiFilterOptions(
            classes: JuzhiFilterOptions.splitCSV(data["movieClass"] as? String),
            areas: JuzhiFilterOptions.splitCSV(data["area"] as? String),
            years: JuzhiFilterOptions.splitCSV(data["year"] as? String),
            languages: JuzhiFilterOptions.splitCSV(data["lang"] as? String)
        )
    }

    static func parseRankTabsResponse(_ raw: Data) throws -> [JuzhiRankTab] {
        guard let envelope = try JSONSerialization.jsonObject(with: raw) as? [String: Any],
              let list = envelope["data"] as? [[String: Any]] else {
            throw JuzhiError.badResponse
        }
        return list.compactMap { item in
            if let state = intValue(item["state"]), state == 0 { return nil }
            guard let id = intValue(item["id"]), id > 0 else { return nil }
            let name = (item["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }
            return JuzhiRankTab(id: id, name: name, cate: intValue(item["cate"]) ?? 0)
        }
    }

    static func parseDramaPage(_ raw: Data) throws -> [JuzhiVideoCard] {
        guard !raw.isEmpty else { return [] }
        let fields = try JuzhiProtoReader.parse(raw)
        var result: [JuzhiVideoCard] = []
        var seen = Set<Int>()
        for f in fields where f.number == 1 {
            if let card = try parseProtoDramaCard(f.value.dataValue), seen.insert(card.id).inserted {
                result.append(card)
            }
        }
        return result
    }

    static func parseProtoDramaCard(_ raw: Data) throws -> JuzhiVideoCard? {
        let fields = try JuzhiProtoReader.parse(raw)
        var id = 0
        var name = ""
        var cover = ""
        var fallbackCover = ""
        var area = ""
        var brief = ""
        var stars = 0.0
        var director = ""
        var cateType2 = 0
        var actor = ""
        var remark = ""
        var year = 0
        var clazz = ""
        for f in fields {
            switch f.number {
            case 1: area = f.value.stringValue
            case 2:
                let resolved = parseCoverImage(f.value.dataValue)
                cover = resolved.primary
                fallbackCover = resolved.fallback
            case 3: id = f.value.intValue
            case 4: brief = f.value.stringValue
            case 5: name = f.value.stringValue
            case 6: stars = Double(f.value.floatValue)
            case 7: director = f.value.stringValue
            case 9: cateType2 = f.value.intValue
            case 12: actor = f.value.stringValue
            case 13: remark = f.value.stringValue
            case 14: year = f.value.intValue
            case 15: clazz = f.value.stringValue
            default: break
            }
        }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard id > 0, !cleanName.isEmpty else { return nil }
        return JuzhiVideoCard(
            id: id,
            name: cleanName,
            coverUrl: cover,
            fallbackCoverUrl: fallbackCover,
            remark: remark,
            area: area,
            year: year,
            stars: stars,
            clazz: clazz,
            actor: actor,
            director: director,
            brief: brief,
            cateType2: cateType2
        )
    }

    static func parseDramaDetail(_ raw: Data) throws -> JuzhiVideoDetail {
        let fields = try JuzhiProtoReader.parse(raw)
        var area = ""
        var cover = ""
        var fallbackCover = ""
        var id = 0
        var intro = ""
        var brief = ""
        var name = ""
        var stars = 0.0
        var starsCount = 0
        var director = ""
        var tag = ""
        var cateType2 = 0
        var cateType1 = 0
        var year = 0
        var actor = ""
        var remark = ""
        var isEnd = false
        var vodPubdate = ""
        var isVip = false
        var videos: [JuzhiEpisode] = []

        for f in fields {
            switch f.number {
            case 1: area = f.value.stringValue
            case 2:
                let resolved = parseCoverImage(f.value.dataValue)
                cover = resolved.primary
                fallbackCover = resolved.fallback
            case 4: id = f.value.intValue
            case 6: intro = f.value.stringValue
            case 7: brief = f.value.stringValue
            case 9: name = f.value.stringValue
            case 10: stars = Double(f.value.floatValue)
            case 11: starsCount = f.value.intValue
            case 12: director = f.value.stringValue
            case 13: tag = f.value.stringValue
            case 15: cateType2 = f.value.intValue
            case 16: cateType1 = f.value.intValue
            case 18: year = f.value.intValue
            case 25: actor = f.value.stringValue
            case 26: remark = f.value.stringValue
            case 27: isEnd = f.value.boolValue
            case 28: vodPubdate = f.value.stringValue
            case 29:
                if let ep = try? parseProtoVideo(f.value.dataValue, fallbackDramaId: id) {
                    videos.append(ep)
                }
            case 35: isVip = f.value.boolValue
            default: break
            }
        }
        guard id > 0 else { throw JuzhiError.badResponse }
        return JuzhiVideoDetail(
            id: id,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            coverUrl: cover,
            fallbackCoverUrl: fallbackCover,
            remark: remark,
            area: area,
            year: year,
            stars: stars,
            starsCount: starsCount,
            director: director,
            actor: actor,
            brief: brief,
            intro: intro,
            tag: tag,
            isEnd: isEnd,
            isVip: isVip,
            cateType1: cateType1,
            cateType2: cateType2,
            vodPubdate: vodPubdate,
            routes: JuzhiPlayRoute.group(videos)
        )
    }

    static func parsePlayUrl(_ raw: Data, source: String, routeName: String) throws -> JuzhiResolvedStream {
        let fields = try JuzhiProtoReader.parse(raw)
        var playUrl = ""
        var direct = 0
        var msg = ""
        var headers: [String: String] = [:]
        for f in fields {
            switch f.number {
            case 1: playUrl = f.value.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            case 5: direct = f.value.intValue
            case 6:
                if let entry = try? JuzhiProtoReader.parse(f.value.dataValue) {
                    var k = "", v = ""
                    for ef in entry {
                        if ef.number == 1 { k = ef.value.stringValue }
                        if ef.number == 2 { v = ef.value.stringValue }
                    }
                    if !k.isEmpty { headers[k] = v }
                }
            case 9: msg = f.value.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            default: break
            }
        }
        guard let url = URL(string: playUrl),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            let label = routeName.isEmpty ? source : routeName
            let reason = msg.isEmpty ? "线路「\(label)」暂不可用，请切换其他线路" : msg
            throw JuzhiError.unplayable(reason)
        }
        return JuzhiResolvedStream(url: url, headers: headers, direct: direct,
                                   routeName: routeName.isEmpty ? source : routeName, source: source)
    }

    // MARK: - 弹幕解析与辅助（便于单元测试）

    static func parseDanmuConfigResponse(_ raw: Data) -> JuzhiDanmuConfig? {
        guard let obj = try? JSONSerialization.jsonObject(with: raw) as? [String: Any],
              let list = obj["data"] as? [[String: Any]],
              let entry = list.first(where: { ($0["keyName"] as? String) == "app.config.danmu" }),
              let rawValue = entry["keyValue"] as? String,
              let valueData = rawValue.data(using: .utf8),
              let cfg = try? JSONSerialization.jsonObject(with: valueData) as? [String: Any] else {
            return nil
        }
        let url = (cfg["url"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty else { return nil }
        let fieldName = (cfg["fieldName"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "danmuku"
        let playGroup = (cfg["playGroup"] as? [String])?.filter { !$0.isEmpty } ?? JuzhiDanmuConfig.fallback.playGroup
        return JuzhiDanmuConfig(
            url: url,
            fieldName: fieldName,
            playGroup: playGroup,
            timeIndex: intValue(cfg["timeIndex"]) ?? 0,
            colorIndex: intValue(cfg["colorIndex"]) ?? 2,
            positionIndex: intValue(cfg["positionIndex"]) ?? 1,
            contentIndex: intValue(cfg["contentIndex"]) ?? 4,
            serverFetch: (cfg["serverFetch"] as? Bool) ?? false
        )
    }

    /// 复刻 APK `PlayerDetailFragment.o0000ooO`：从同剧所有属于 `playGroup` 的官源线路收集对应集数的链接。
    static func danmuCandidatePaths(ref: JuzhiEpisodeRef, detail: JuzhiVideoDetail?, playGroup: [String]) -> [String] {
        let allowed = Set(playGroup.map { $0.lowercased() })
        var result: [String] = []

        func isOfficialURL(_ raw: String) -> Bool {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://")
        }

        if let detail {
            for route in detail.routes where allowed.contains(route.source.lowercased()) {
                if let exact = route.episodes.first(where: { !$0.path.isEmpty && $0.path == ref.path }),
                   isOfficialURL(exact.path) {
                    if !result.contains(exact.path) { result.insert(exact.path, at: 0) }
                    continue
                }
                if let sameEp = route.episodes.first(where: { $0.episode == ref.episode && isOfficialURL($0.path) })
                    ?? (ref.episode <= 1 ? route.episodes.first(where: { isOfficialURL($0.path) }) : nil) {
                    if !result.contains(sameEp.path) { result.append(sameEp.path) }
                }
            }
        }

        if allowed.contains(ref.source.lowercased()), isOfficialURL(ref.path), !result.contains(ref.path) {
            result.insert(ref.path, at: 0)
        }
        return result
    }

    static func danmuMovieKey(ref: JuzhiEpisodeRef, detail: JuzhiVideoDetail?) -> String {
        if let detail {
            for route in detail.routes {
                if let ep = route.episodes.first(where: { $0.episode == ref.episode }) {
                    let raw = ep.title.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !raw.isEmpty { return raw }
                }
            }
        }
        if ref.episode > 0 { return "\(ref.episode)" }
        return ref.episodeName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func buildThirdPartyDanmuURL(base: String, videoPath: String) -> URL? {
        let trimmedPath = videoPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPath.isEmpty else { return nil }
        // 若原链接自身带有 query 参数（& / #），避免污染外层 ?key=...&url= 参数
        let safePath: String
        if trimmedPath.contains("&") || trimmedPath.contains("#") {
            var allowed = CharacterSet.urlQueryAllowed
            allowed.remove(charactersIn: "&+#")
            safePath = trimmedPath.addingPercentEncoding(withAllowedCharacters: allowed) ?? trimmedPath
        } else {
            safePath = trimmedPath
        }
        return URL(string: base + safePath)
    }

    static func parseThirdPartyDanmaku(_ raw: Data, config: JuzhiDanmuConfig = .fallback) -> [AnimeDanmaku] {
        guard let obj = try? JSONSerialization.jsonObject(with: raw) as? [String: Any],
              let rows = (obj[config.fieldName] as? [[Any]]) ?? (obj["danmuku"] as? [[Any]]) else {
            return []
        }
        var result: [AnimeDanmaku] = []
        result.reserveCapacity(rows.count)
        let needed = max(config.timeIndex, config.colorIndex, config.contentIndex)
        for (idx, row) in rows.enumerated() {
            guard row.count > needed else { continue }
            guard let rawText = row[config.contentIndex] as? String else { continue }
            let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, !isPromoDanmaku(text) else { continue }
            guard let seconds = doubleValue(row[config.timeIndex]), seconds.isFinite, seconds >= 0 else { continue }
            let color = parseDanmakuColor(row[config.colorIndex] as? String)
            result.append(AnimeDanmaku(id: "jz3-\(idx)-\(Int((seconds * 10).rounded()))", time: seconds, text: text, color: color))
        }
        return result
    }

    static func parseLocalDanmaku(_ raw: Data) -> [AnimeDanmaku] {
        guard let obj = try? JSONSerialization.jsonObject(with: raw) as? [String: Any],
              let rows = obj["data"] as? [[String: Any]] else {
            return []
        }
        var result: [AnimeDanmaku] = []
        result.reserveCapacity(rows.count)
        for (idx, row) in rows.enumerated() {
            guard let rawText = row["danmuContent"] as? String else { continue }
            let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, !isPromoDanmaku(text) else { continue }
            guard let seconds = doubleValue(row["danmuTime"]), seconds.isFinite, seconds >= 0 else { continue }
            let idVal = intValue(row["id"]) ?? idx
            var colorHex: String?
            if let attrs = row["danmuAttrs"] as? String,
               let attrData = attrs.data(using: .utf8),
               let attrObj = try? JSONSerialization.jsonObject(with: attrData) as? [String: Any] {
                colorHex = attrObj["c"] as? String
            }
            let color = parseDanmakuColor(colorHex)
            result.append(AnimeDanmaku(id: "jzl-\(idVal)", time: seconds, text: text, color: color))
        }
        return result
    }

    static func mergeDanmaku(thirdParty: [AnimeDanmaku], local: [AnimeDanmaku]) -> [AnimeDanmaku] {
        var combined: [AnimeDanmaku] = []
        combined.reserveCapacity(thirdParty.count + local.count)
        var seen = Set<String>()
        // 本地弹幕优先保留，再合并三方官方弹幕（同秒同文本去重）
        for item in local {
            let dedup = "\(Int(item.time.rounded()))|\(item.text)"
            if seen.insert(dedup).inserted { combined.append(item) }
        }
        for item in thirdParty {
            let dedup = "\(Int(item.time.rounded()))|\(item.text)"
            if seen.insert(dedup).inserted { combined.append(item) }
        }
        combined.sort { ($0.time, $0.id) < ($1.time, $1.id) }
        return combined
    }

    /// 解析 `#RRGGBB` / `#AARRGGBB` / `rgb(r,g,b)` / 整数颜色为 ARGB；过暗颜色（视频画面上难看清）自动回退默认白色。
    static func parseDanmakuColor(_ raw: String?) -> UInt32? {
        guard let raw else { return nil }
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !s.isEmpty else { return nil }

        let rgb: UInt32
        if s.hasPrefix("#") {
            let hex = String(s.dropFirst())
            guard let parsed = UInt32(hex, radix: 16) else { return nil }
            if hex.count == 6 {
                rgb = parsed
            } else if hex.count == 8 {
                rgb = parsed & 0x00FFFFFF
            } else {
                return nil
            }
        } else if s.hasPrefix("rgb("), s.hasSuffix(")") {
            let parts = s.dropFirst(4).dropLast().split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            guard parts.count == 3 else { return nil }
            let r = UInt32(min(max(parts[0], 0), 255))
            let g = UInt32(min(max(parts[1], 0), 255))
            let b = UInt32(min(max(parts[2], 0), 255))
            rgb = (r << 16) | (g << 8) | b
        } else if let decimal = UInt32(s) {
            rgb = decimal & 0x00FFFFFF
        } else {
            return nil
        }

        let r = Double((rgb >> 16) & 0xFF)
        let g = Double((rgb >> 8) & 0xFF)
        let b = Double(rgb & 0xFF)
        // 亮度低于 48 的深黑/深蓝文字在视频画面上难以辨识，统一回退白色
        let luminance = 0.299 * r + 0.587 * g + 0.114 * b
        guard luminance >= 48 else { return nil }
        return 0xFF000000 | rgb
    }

    private static func isPromoDanmaku(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("juzhi666")
            || lower.contains("唯一官网")
            || lower.contains("app官网")
            || lower.contains("认准橘汁")
            || lower.contains("橘汁祝您")
    }

    private static func doubleValue(_ raw: Any?) -> Double? {
        if let d = raw as? Double { return d }
        if let i = raw as? Int { return Double(i) }
        if let n = raw as? NSNumber { return n.doubleValue }
        if let s = raw as? String { return Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    // MARK: - 内部解析辅助

    private static func parseProtoVideo(_ raw: Data, fallbackDramaId: Int) throws -> JuzhiEpisode? {
        let fields = try JuzhiProtoReader.parse(raw)
        var title = ""
        var titleOld = ""
        var path = ""
        var source = ""
        var sourceCn = ""
        var season = 1
        var episode = 0
        var isVip = false
        var dramaId = fallbackDramaId
        for f in fields {
            switch f.number {
            case 2: title = f.value.stringValue
            case 3: titleOld = f.value.stringValue
            case 4: path = f.value.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            case 9: source = f.value.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            case 10: sourceCn = f.value.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            case 12: season = f.value.intValue
            case 13: episode = f.value.intValue
            case 14: isVip = f.value.boolValue
            case 15: dramaId = f.value.intValue
            default: break
            }
        }
        guard !path.isEmpty, !source.isEmpty else { return nil }
        return JuzhiEpisode(
            dramaId: dramaId > 0 ? dramaId : fallbackDramaId,
            episode: episode,
            season: max(1, season),
            title: title,
            titleOld: titleOld,
            source: source,
            sourceCn: sourceCn.isEmpty ? source : sourceCn,
            path: path,
            isVip: isVip
        )
    }

    private static func parseCoverImage(_ raw: Data) -> (primary: String, fallback: String) {
        guard !raw.isEmpty, let fields = try? JuzhiProtoReader.parse(raw) else { return ("", "") }
        var path = ""
        var thumb = ""
        for f in fields {
            if f.number == 1 { path = f.value.stringValue }
            if f.number == 2 { thumb = f.value.stringValue }
        }
        return JuzhiCoverURL.resolve(primary: path, secondary: thumb)
    }

    private static func parseJSONDramaCard(_ dict: [String: Any]) -> JuzhiVideoCard? {
        guard let id = intValue(dict["id"]), id > 0 else { return nil }
        let name = (dict["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let coverObj = dict["coverImage"] as? [String: Any]
        let resolvedCover = JuzhiCoverURL.resolve(primary: coverObj?["path"] as? String,
                                                  secondary: coverObj?["thumbnailPath"] as? String)
        let stars: Double
        if let d = dict["stars"] as? Double { stars = d }
        else if let n = dict["stars"] as? NSNumber { stars = n.doubleValue }
        else { stars = 0 }
        return JuzhiVideoCard(
            id: id,
            name: name,
            coverUrl: resolvedCover.primary,
            fallbackCoverUrl: resolvedCover.fallback,
            remark: (dict["remark"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            area: (dict["area"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            year: intValue(dict["year"]) ?? 0,
            stars: stars,
            clazz: dict["clazz"] as? String ?? "",
            actor: dict["actor"] as? String ?? "",
            director: dict["director"] as? String ?? "",
            brief: dict["brief"] as? String ?? "",
            cateType2: intValue(dict["cateType2"]) ?? 0
        )
    }

    private static func intValue(_ raw: Any?) -> Int? {
        if let i = raw as? Int { return i }
        if let n = raw as? NSNumber { return n.intValue }
        if let s = raw as? String { return Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private static func nonEmpty(_ first: String?, _ second: String?) -> String {
        let a = (first ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !a.isEmpty { return a }
        return (second ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func loadOrCreateDeviceId() -> String {
        let key = "juzhi.device_id"
        if let saved = UserDefaults.standard.string(forKey: key), saved.count == 16 {
            return saved
        }
        let hex = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16).lowercased()
        let id = String(hex)
        UserDefaults.standard.set(id, forKey: key)
        return id
    }
}

private extension JuzhiError {
    var shouldRetryWithFreshHandshake: Bool {
        switch self {
        case .server(let code, let message):
            if (100001...100020).contains(code) || code == 401 { return true }
            return message.contains("sig") || message.contains("公钥") || message.contains("签名") || message.contains("过期")
        default:
            return false
        }
    }
}
