import Foundation

// MARK: - ZhuQue v1 播放与内容模型

struct AnimeV1Episode: Equatable {
    let code: String
    let displayName: String
    let episodeName: String
    let episodeNum: Int
    let duration: Int64
    let sourceId: String

    init?(json: [String: Any]) {
        guard let episodeNum = AnimeJSON.int(json, ["episodeNum"]) else { return nil }
        code = AnimeJSON.string(json, ["code"]) ?? ""
        let rawDisplay = AnimeJSON.string(json, ["displayName"]) ?? ""
        episodeName = AnimeJSON.string(json, ["episodeName"]) ?? "\(episodeNum)"
        displayName = rawDisplay.isEmpty ? "第\(String(format: "%02d", episodeNum))集" : rawDisplay
        self.episodeNum = episodeNum
        duration = Int64(AnimeJSON.int(json, ["duration"]) ?? 0)
        sourceId = AnimeJSON.string(json, ["sourceId"]) ?? ""
    }
}

struct AnimeV1QualityOption: Equatable, Hashable, Codable {
    let quality: String
    let label: String
    let isVipOnly: Bool
    let isDefault: Bool
    let requiredLevelId: String

    init(quality: String, label: String, isVipOnly: Bool = false, isDefault: Bool = false, requiredLevelId: String = "") {
        self.quality = quality
        self.label = label
        self.isVipOnly = isVipOnly
        self.isDefault = isDefault
        self.requiredLevelId = requiredLevelId
    }

    init?(json: [String: Any]) {
        guard let quality = AnimeJSON.string(json, ["quality"]), !quality.isEmpty else { return nil }
        self.quality = quality
        label = AnimeJSON.string(json, ["label"]) ?? quality.uppercased()
        isVipOnly = AnimeJSON.bool(json["isVipOnly"])
        isDefault = AnimeJSON.bool(json["isDefault"])
        requiredLevelId = AnimeJSON.string(json, ["requiredLevelId"]) ?? ""
    }

    var resolution: Int {
        let name = "\(quality) \(label)".lowercased()
        if name.contains("8k") || name.contains("4320") { return 4320 }
        if name.contains("4k") || name.contains("2160") || name.contains("uhd") { return 2160 }
        if name.contains("2k") || name.contains("1440") { return 1440 }
        if name.contains("1080") || name.contains("fhd") || name.contains("蓝光") { return 1080 }
        if name.contains("720") || name.contains("超清") { return 720 }
        if name.contains("480") || name.contains("高清") { return 480 }
        if name.contains("360") || name.contains("标清") { return 360 }
        return 0
    }

    var menuTitle: String {
        if isVipOnly && !label.uppercased().contains("VIP") {
            return "\(label) · VIP"
        }
        return label
    }
}

struct AnimeV1QualitiesResponse: Equatable {
    let qualities: [AnimeV1QualityOption]
    let exchangeToken: String
    let expiresAt: Int64
    let isClientParse: Bool
    let playMode: String?
    let prefetch: Bool?

    init(json: [String: Any]) {
        let rawList = json["qualities"] as? [[String: Any]] ?? []
        qualities = rawList.compactMap(AnimeV1QualityOption.init(json:))
        exchangeToken = AnimeJSON.string(json, ["exchangeToken"]) ?? ""
        expiresAt = Int64(AnimeJSON.double(json["expiresAt"]) ?? 0)
        isClientParse = AnimeJSON.bool(json["isClientParse"])
        playMode = AnimeJSON.string(json, ["playMode"])
        if let rawPrefetch = json["prefetch"], !(rawPrefetch is NSNull) {
            prefetch = AnimeJSON.bool(rawPrefetch)
        } else {
            prefetch = nil
        }
    }
}

struct AnimeV1V2Key: Equatable {
    let method: String
    let uri: String
    let iv: String?

    init(method: String, uri: String, iv: String? = nil) {
        self.method = method
        self.uri = uri
        self.iv = iv
    }

    init?(json: [String: Any]) {
        guard let method = AnimeJSON.string(json, ["method"]),
              let uri = AnimeJSON.string(json, ["uri"]) else { return nil }
        self.method = method
        self.uri = uri
        let rawIv = AnimeJSON.string(json, ["iv"])?.trimmingCharacters(in: .whitespacesAndNewlines)
        iv = (rawIv?.isEmpty == false) ? rawIv : nil
    }
}

struct AnimeV1V2Segment: Equatable {
    let seq: Int
    let duration: Double
    let url: String

    init(seq: Int, duration: Double, url: String) {
        self.seq = seq
        self.duration = duration
        self.url = url
    }

    init?(json: [String: Any]) {
        guard let seq = AnimeJSON.int(json, ["seq"]),
              let duration = AnimeJSON.double(json["duration"]),
              let url = AnimeJSON.string(json, ["url"]) else { return nil }
        self.seq = seq
        self.duration = duration
        self.url = url
    }
}

struct AnimeV1V2Playlist: Equatable {
    let type: String
    let totalDuration: Double
    let key: AnimeV1V2Key?
    let segments: [AnimeV1V2Segment]

    init(type: String, totalDuration: Double, key: AnimeV1V2Key? = nil, segments: [AnimeV1V2Segment]) {
        self.type = type
        self.totalDuration = totalDuration
        self.key = key
        self.segments = segments
    }

    init?(json: [String: Any]) {
        let type = AnimeJSON.string(json, ["type"]) ?? ""
        let totalDuration = AnimeJSON.double(json["totalDuration"]) ?? 0
        let rawSegments = json["segments"] as? [[String: Any]] ?? []
        let segments = rawSegments.compactMap(AnimeV1V2Segment.init(json:))
        guard !type.isEmpty || !segments.isEmpty else { return nil }
        self.type = type
        self.totalDuration = totalDuration
        self.key = (json["key"] as? [String: Any]).flatMap(AnimeV1V2Key.init(json:))
        self.segments = segments
    }
}

struct AnimeV1CloudVodRoute: Equatable {
    let cloudVideoId: String
    let gatewayHost: String

    init?(json: [String: Any]) {
        guard let cloudVideoId = AnimeJSON.string(json, ["cloudVideoId"])?.trimmingCharacters(in: .whitespacesAndNewlines),
              let gatewayHost = AnimeJSON.string(json, ["gatewayHost"])?.trimmingCharacters(in: .whitespacesAndNewlines),
              !cloudVideoId.isEmpty,
              !gatewayHost.isEmpty else { return nil }
        self.cloudVideoId = cloudVideoId
        self.gatewayHost = gatewayHost
    }
}

struct AnimeV1CloudVodTicket: Equatable {
    let ticket: String
    let expiresAt: Int64
    let p2pAllowed: Bool
    let p2pDomains: [String]

    init(json: [String: Any]) {
        ticket = AnimeJSON.string(json, ["ticket"]) ?? ""
        expiresAt = Int64(AnimeJSON.double(json["expiresAt"]) ?? 0)
        p2pAllowed = AnimeJSON.bool(json["p2pAllowed"])
        p2pDomains = json["p2pDomains"] as? [String] ?? []
    }
}

struct AnimeV1ExchangeResult: Equatable {
    let playMode: String
    let playUrl: String?
    let playlist: AnimeV1V2Playlist?
    let cloudVod: AnimeV1CloudVodRoute?
    let quality: String
    let expiresIn: Int64
    let trial: Bool
    let isClientParse: Bool
    let luaScript: String?
    let originalUrl: String?
    let p2pKey: String?

    init(json: [String: Any], fallbackUsed: Bool = false) {
        let mode = AnimeJSON.string(json, ["playMode"]) ?? "v1"
        playMode = mode
        playUrl = AnimeJSON.string(json, ["playUrl"])
        playlist = (json["playlist"] as? [String: Any]).flatMap(AnimeV1V2Playlist.init(json:))
        cloudVod = (json["cloudVod"] as? [String: Any]).flatMap(AnimeV1CloudVodRoute.init(json:))
        quality = AnimeJSON.string(json, ["quality"]) ?? ""
        expiresIn = Int64(AnimeJSON.double(json["expiresIn"]) ?? 0)
        trial = AnimeJSON.bool(json["trial"])
        isClientParse = AnimeJSON.bool(json["isClientParse"])
        luaScript = AnimeJSON.string(json, ["luaScript"])
        originalUrl = AnimeJSON.string(json, ["originalUrl"])
        let p2pEnabled = AnimeJSON.bool(json["p2pEnabled"])
        if p2pEnabled, let vcode = AnimeJSON.string(json, ["vcode"]), !vcode.isEmpty {
            p2pKey = (fallbackUsed || mode == "v1_fallback") ? "\(vcode)_fb" : vcode
        } else {
            p2pKey = nil
        }
    }
}

struct AnimeV1PlaybackContext: Equatable {
    let videoId: String
    let code: String
    let episodeNum: Int
    let activeQuality: String
    let exchangeToken: String
    let exchangeTokenExpiresAtMs: Int64
    let qualities: [AnimeV1QualityOption]
}

// MARK: - v2 服务端 HLS 本地清单构建（严格校验对齐 ServerPlaylistSourceFactoryKt）

enum AnimeV2PlaylistError: LocalizedError, Equatable {
    case unsupportedType(String)
    case emptySegments
    case invalidTotalDuration
    case invalidSequence(expected: Int, got: Int)
    case invalidSegmentDuration
    case invalidURL(String)
    case unsupportedKeyMethod(String)
    case invalidKeyIV(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedType: return "服务端清单类型必须为 hls_ts"
        case .emptySegments: return "服务端清单没有媒体分片"
        case .invalidTotalDuration: return "服务端清单总时长无效"
        case .invalidSequence: return "服务端分片序号必须从 0 连续递增"
        case .invalidSegmentDuration: return "服务端分片时长无效"
        case .invalidURL(let msg): return msg
        case .unsupportedKeyMethod: return "服务端 HLS 密钥方法不受支持"
        case .invalidKeyIV: return "服务端 HLS 初始化向量无效"
        }
    }
}

enum AnimeV2PlaylistBuilder {
    private static let ivRegex = try! NSRegularExpression(pattern: "^0[xX][0-9a-fA-F]{32}$")
    private static let maxCachedFiles = 50

    static func toHlsMediaPlaylist(_ playlist: AnimeV1V2Playlist) throws -> String {
        guard playlist.type == "hls_ts" else {
            throw AnimeV2PlaylistError.unsupportedType(playlist.type)
        }
        guard !playlist.segments.isEmpty else {
            throw AnimeV2PlaylistError.emptySegments
        }
        guard playlist.totalDuration.isFinite, playlist.totalDuration > 0 else {
            throw AnimeV2PlaylistError.invalidTotalDuration
        }

        var maxDuration = 0.0
        for (index, segment) in playlist.segments.enumerated() {
            guard segment.seq == index else {
                throw AnimeV2PlaylistError.invalidSequence(expected: index, got: segment.seq)
            }
            guard segment.duration.isFinite, segment.duration > 0 else {
                throw AnimeV2PlaylistError.invalidSegmentDuration
            }
            try validateHttpURL(segment.url, message: "服务端分片地址无效")
            if segment.duration > maxDuration {
                maxDuration = segment.duration
            }
        }

        if let key = playlist.key {
            guard key.method == "AES-128" else {
                throw AnimeV2PlaylistError.unsupportedKeyMethod(key.method)
            }
            try validateHttpURL(key.uri, message: "服务端 HLS 密钥地址无效")
            if let iv = key.iv {
                let range = NSRange(iv.startIndex..<iv.endIndex, in: iv)
                guard ivRegex.firstMatch(in: iv, options: [], range: range) != nil else {
                    throw AnimeV2PlaylistError.invalidKeyIV(iv)
                }
            }
        }

        let targetDuration = max(Int(ceil(maxDuration)), 1)
        var lines: [String] = [
            "#EXTM3U",
            "#EXT-X-VERSION:3",
            "#EXT-X-TARGETDURATION:\(targetDuration)",
            "#EXT-X-MEDIA-SEQUENCE:0",
            "#EXT-X-PLAYLIST-TYPE:VOD",
        ]
        if let key = playlist.key {
            var keyLine = "#EXT-X-KEY:METHOD=\(key.method),URI=\"\(key.uri)\""
            if let iv = key.iv {
                keyLine += ",IV=\(iv)"
            }
            lines.append(keyLine)
        }
        for segment in playlist.segments {
            lines.append("#EXTINF:\(segment.duration),")
            lines.append(segment.url)
        }
        lines.append("#EXT-X-ENDLIST")
        return lines.joined(separator: "\n") + "\n"
    }

    static func writeTemporaryPlaylist(_ m3u8: String, directory: URL? = nil) throws -> URL {
        let fm = FileManager.default
        let targetDir: URL
        if let directory {
            targetDir = directory
        } else {
            let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
            targetDir = caches.appendingPathComponent("anime-v2-playlists", isDirectory: true)
        }
        try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
        pruneOldPlaylists(in: targetDir, fm: fm)

        let fileURL = targetDir.appendingPathComponent("\(UUID().uuidString.lowercased()).m3u8")
        try Data(m3u8.utf8).write(to: fileURL, options: [.atomic])
        return fileURL
    }

    private static func validateHttpURL(_ raw: String, message: String) throws {
        guard !raw.contains("\""),
              raw.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty else {
            throw AnimeV2PlaylistError.invalidURL(message)
        }
    }

    private static func pruneOldPlaylists(in dir: URL, fm: FileManager) {
        guard let urls = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        let m3u8Files = urls.filter { $0.pathExtension.lowercased() == "m3u8" }
        guard m3u8Files.count >= maxCachedFiles else { return }
        let sorted = m3u8Files.sorted { lhs, rhs in
            let lDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let rDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return lDate < rDate
        }
        let removeCount = sorted.count - (maxCachedFiles - 1)
        for url in sorted.prefix(max(0, removeCount)) {
            try? fm.removeItem(at: url)
        }
    }
}

// MARK: - ZhuQueClient 播放、ID 映射、内容、用户、弹幕与评论接口

extension AnimeZhuqueClient {
    static let defaultPlaybackCaps = ["v2ts"]

    // MARK: 旧 ID → 新 Snowflake ID 映射

    func mapLegacyVideoIds(_ oldIds: [Int]) async throws -> [Int: String] {
        let unique = Array(Set(oldIds.filter { $0 > 0 && $0 < Self.v1SnowflakeThreshold }))
        guard !unique.isEmpty else { return [:] }
        var result: [Int: String] = [:]
        var toPersist: [String: String] = [:]

        var index = 0
        while index < unique.count {
            let chunk = Array(unique[index..<min(index + 20, unique.count)])
            index += 20
            let envelope = try await callEnvelope(
                path: "/api/v1/app/client/video/idMapping",
                params: ["oldIds": chunk.map(String.init)],
                attachAuth: false,
                allowAuthRecovery: false
            )
            try ensureBusinessSuccess(envelope)
            guard let dict = envelope.data as? [String: Any],
                  let items = dict["items"] as? [[String: Any]] else {
                continue
            }
            for item in items {
                guard AnimeJSON.string(item, ["status"]) == "mapped",
                      let oldStr = AnimeJSON.string(item, ["oldId"]),
                      let oldInt = Int(oldStr),
                      let newId = AnimeJSON.string(item, ["newId"]),
                      !newId.isEmpty else { continue }
                result[oldInt] = newId
                toPersist[oldStr] = newId
            }
        }
        cacheMappedV1Ids(toPersist)
        return result
    }

    func resolveV1VideoId(for animeId: Int) async -> String? {
        guard animeId > 0 else { return nil }
        if animeId >= Self.v1SnowflakeThreshold {
            return String(animeId)
        }
        if let cached = cachedMappedV1Id(for: animeId) {
            return cached
        }
        return try? await mapLegacyVideoIds([animeId])[animeId]
    }

    // MARK: 播放解析（Section 9）

    func fetchResolveEpisodes(videoId: String, code: String = "") async throws -> [AnimeV1Episode] {
        let envelope = try await callEnvelopeOptionalAuth(
            path: "/api/v1/app/client/resolve/episodes",
            params: ["videoId": videoId, "code": code]
        )
        try ensureBusinessSuccess(envelope)
        guard let dict = envelope.data as? [String: Any] else {
            throw AnimeZhuqueError.invalidResponse
        }
        let rawEpisodes = dict["episodes"] as? [[String: Any]] ?? []
        return rawEpisodes.compactMap(AnimeV1Episode.init(json:))
    }

    func fetchResolveQualities(
        videoId: String,
        code: String,
        episodeNum: Int,
        caps: [String] = AnimeZhuqueClient.defaultPlaybackCaps,
        prefetch: Bool = false
    ) async throws -> AnimeV1QualitiesResponse {
        var params: [String: Any] = [
            "videoId": videoId,
            "code": code,
            "episodeNum": episodeNum,
            "prefetch": prefetch,
        ]
        if !caps.isEmpty {
            params["caps"] = caps
        }
        let envelope = try await callEnvelopeOptionalAuth(
            path: "/api/v1/app/client/resolve/qualities",
            params: params
        )
        try ensureBusinessSuccess(envelope)
        guard let dict = envelope.data as? [String: Any] else {
            throw AnimeZhuqueError.invalidResponse
        }
        return AnimeV1QualitiesResponse(json: dict)
    }

    func exchangePlaySource(
        videoId: String,
        code: String,
        episodeNum: Int,
        quality: String,
        exchangeToken: String,
        caps: [String]? = AnimeZhuqueClient.defaultPlaybackCaps,
        prefetch: Bool = false,
        sessionRetried: Bool = false,
        fallbackUsed: Bool = false
    ) async throws -> AnimeV1ExchangeResult {
        var params: [String: Any] = [
            "videoId": videoId,
            "code": code,
            "episodeNum": episodeNum,
            "quality": quality,
            "exchangeToken": exchangeToken,
            "prefetch": prefetch,
        ]
        if let caps, !caps.isEmpty {
            params["caps"] = caps
        }
        let envelope = try await callEnvelopeOptionalAuth(
            path: "/api/v1/app/client/resolve/exchange",
            params: params
        )
        if envelope.code == 4020, !sessionRetried {
            await invalidateBootstrapCache()
            return try await exchangePlaySource(
                videoId: videoId,
                code: code,
                episodeNum: episodeNum,
                quality: quality,
                exchangeToken: exchangeToken,
                caps: caps,
                prefetch: prefetch,
                sessionRetried: true,
                fallbackUsed: fallbackUsed
            )
        }
        try ensureBusinessSuccess(envelope)
        guard let dict = envelope.data as? [String: Any] else {
            throw AnimeZhuqueError.invalidResponse
        }
        return AnimeV1ExchangeResult(json: dict, fallbackUsed: fallbackUsed)
    }

    /// 对齐 PlaybackResolveRepositoryImpl.mapExchangeResponse + fallbackToV1：
    /// 收到 v2 清单时严格校验并写入本地 `.m3u8`；清单为空/校验失败/写盘失败时自动去掉 caps 再兑换一次 v1。
    func resolvePlayableExchange(
        videoId: String,
        code: String,
        episodeNum: Int,
        quality: String,
        exchangeToken: String,
        caps: [String]? = AnimeZhuqueClient.defaultPlaybackCaps,
        prefetch: Bool = false,
        playlistDirectory: URL? = nil
    ) async throws -> (url: URL, format: String, result: AnimeV1ExchangeResult) {
        let initial = try await exchangePlaySource(
            videoId: videoId,
            code: code,
            episodeNum: episodeNum,
            quality: quality,
            exchangeToken: exchangeToken,
            caps: caps,
            prefetch: prefetch
        )
        let declaredCaps = (caps?.isEmpty == false)

        if initial.playMode == "v2" {
            guard declaredCaps else {
                throw AnimePlaybackError.parserFailed("服务端在未声明能力时返回了 v2 清单")
            }
            if let playlist = initial.playlist, !playlist.segments.isEmpty {
                do {
                    let m3u8 = try AnimeV2PlaylistBuilder.toHlsMediaPlaylist(playlist)
                    let fileURL = try AnimeV2PlaylistBuilder.writeTemporaryPlaylist(m3u8, directory: playlistDirectory)
                    return (url: fileURL, format: "hls", result: initial)
                } catch {
                    // 回退到不带 caps 的 v1 兑换
                }
            }
            let fallback = try await exchangePlaySource(
                videoId: videoId,
                code: code,
                episodeNum: episodeNum,
                quality: quality,
                exchangeToken: exchangeToken,
                caps: nil,
                prefetch: prefetch,
                fallbackUsed: true
            )
            if fallback.playMode == "v2" || fallback.playMode == "v2_client_inject" {
                throw AnimePlaybackError.parserFailed("服务端在未声明能力时返回了 v2 播放模式")
            }
            return try Self.extractLegacyPlayableURL(from: fallback)
        }

        if initial.playMode == "v2_client_inject" {
            guard declaredCaps else {
                throw AnimePlaybackError.parserFailed("服务端在未声明能力时返回了注入模式")
            }
            if let raw = initial.playUrl, !raw.isEmpty {
                return try Self.extractLegacyPlayableURL(from: initial)
            }
            throw AnimePlaybackError.parserFailed("暂不支持客户端注入脚本解析模式")
        }

        return try Self.extractLegacyPlayableURL(from: initial)
    }

    private static func extractLegacyPlayableURL(
        from result: AnimeV1ExchangeResult
    ) throws -> (url: URL, format: String, result: AnimeV1ExchangeResult) {
        if result.isClientParse, (result.playUrl ?? "").isEmpty {
            throw AnimePlaybackError.parserFailed("暂不支持客户端脚本解析模式")
        }
        guard let raw = result.playUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            throw AnimePlaybackError.noPlayableURL
        }
        let rewritten = AnimePlaybackResolver.applyRewrites(raw)
        guard let url = URL(string: rewritten), ["http", "https"].contains(url.scheme?.lowercased()) else {
            throw AnimePlaybackError.noPlayableURL
        }
        let isMp4 = url.absoluteString.lowercased().contains(".mp4")
        return (url: url, format: isMp4 ? "mp4" : "hls", result: result)
    }

    func fetchResolveSign(
        videoId: String,
        code: String,
        episodeNum: Int,
        action: String,
        params: [String: Any] = [:]
    ) async throws -> String {
        let envelope = try await callEnvelopeOptionalAuth(
            path: "/api/v1/app/client/resolve/sign",
            params: [
                "videoId": videoId,
                "code": code,
                "episodeNum": episodeNum,
                "action": action,
                "params": params,
            ]
        )
        try ensureBusinessSuccess(envelope)
        guard let dict = envelope.data as? [String: Any],
              let sign = AnimeJSON.string(dict, ["sign"]),
              !sign.isEmpty else {
            throw AnimeZhuqueError.invalidResponse
        }
        return sign
    }

    func fetchCloudVodTicket(
        videoId: String,
        code: String,
        episodeNum: Int,
        cloudVideoId: String,
        gatewayHost: String
    ) async throws -> AnimeV1CloudVodTicket {
        let envelope = try await callEnvelopeOptionalAuth(
            path: "/api/v1/app/client/cloudvod/ticket",
            params: [
                "videoId": videoId,
                "code": code,
                "episodeNum": episodeNum,
                "cloudVideoId": cloudVideoId,
                "gatewayHost": gatewayHost,
            ]
        )
        try ensureBusinessSuccess(envelope)
        guard let dict = envelope.data as? [String: Any] else {
            throw AnimeZhuqueError.invalidResponse
        }
        return AnimeV1CloudVodTicket(json: dict)
    }

    // MARK: 用户信息

    func fetchUserInfo() async throws -> AnimeUser {
        let envelope = try await callEnvelope(
            path: "/api/v1/app/client/auth/userInfo",
            params: [:],
            attachAuth: true,
            allowAuthRecovery: true
        )
        try ensureBusinessSuccess(envelope)
        guard let dict = envelope.data as? [String: Any] else {
            throw AnimeZhuqueError.invalidResponse
        }
        return AnimeUser(json: dict)
    }

    // MARK: 频道、轮播、列表、搜索、详情

    func fetchV1Channels() async throws -> [AnimeChannel] {
        let topTask = Task {
            try await self.callEnvelopeOptionalAuth(
                path: "/api/v1/app/client/type/listActive",
                params: ["parentId": "0", "pageIndex": 1, "pageSize": 50]
            )
        }
        let allTypesTask = Task {
            try? await self.callEnvelopeOptionalAuth(
                path: "/api/v1/app/client/type/listActive",
                params: ["pageIndex": 1, "pageSize": 200]
            )
        }
        let dimsTask = Task {
            try? await self.callEnvelopeOptionalAuth(
                path: "/api/v1/app/client/filter/dimensions",
                params: [:]
            )
        }

        let (topEnvelope, allTypesEnvelope, dimsEnvelope) = await withTaskCancellationHandler {
            let t = try? await topTask.value
            let a = await allTypesTask.value
            let d = await dimsTask.value
            return (t, a, d)
        } onCancel: {
            topTask.cancel()
            allTypesTask.cancel()
            dimsTask.cancel()
        }

        guard let topEnvelope else {
            throw AnimeZhuqueError.invalidResponse
        }
        try ensureBusinessSuccess(topEnvelope)
        guard let topDict = topEnvelope.data as? [String: Any],
              let rawTop = topDict["types"] as? [[String: Any]] else {
            throw AnimeZhuqueError.invalidResponse
        }

        // 解析筛选维度（地区 / 年份 / 类型）并缓存 name -> (dimensionCode, optionId)
        var areas: [String] = []
        var years: [String] = []
        var optionTable: [String: [String: (dimensionCode: String, optionId: String)]] = [:]
        if let dimsEnvelope,
           dimsEnvelope.httpStatus == 200,
           (dimsEnvelope.code == 200 || dimsEnvelope.code == 0),
           let dimsDict = dimsEnvelope.data as? [String: Any],
           let dimensions = dimsDict["dimensions"] as? [[String: Any]] {
            for dim in dimensions {
                let code = (AnimeJSON.string(dim, ["canonicalCode", "code"]) ?? "").lowercased()
                let rawCode = AnimeJSON.string(dim, ["code"]) ?? code
                let options = dim["options"] as? [[String: Any]] ?? []
                let fieldKey: String?
                if code.contains("area") || code.contains("region") {
                    fieldKey = "area"
                } else if code.contains("year") {
                    fieldKey = "year"
                } else if code.contains("type") || code.contains("genre") || code.contains("tag") {
                    fieldKey = "type"
                } else if code.contains("status") || code.contains("finish") || code.contains("end") {
                    fieldKey = "isend"
                } else {
                    fieldKey = nil
                }
                for opt in options {
                    guard let optId = AnimeJSON.string(opt, ["id"]),
                          let optName = AnimeJSON.string(opt, ["name"]) else { continue }
                    if let fieldKey {
                        optionTable[fieldKey, default: [:]][optName] = (dimensionCode: rawCode, optionId: optId)
                    }
                    if fieldKey == "area", !areas.contains(optName) { areas.append(optName) }
                    if fieldKey == "year", !years.contains(optName) { years.append(optName) }
                }
            }
            if !optionTable.isEmpty {
                cacheFilterOptions(optionTable)
            }
        }

        // 解析子类型
        var childTypesByParent: [String: [String]] = [:]
        if let allTypesEnvelope,
           allTypesEnvelope.httpStatus == 200,
           let dict = allTypesEnvelope.data as? [String: Any],
           let allTypes = dict["types"] as? [[String: Any]] {
            for item in allTypes {
                guard let parentId = AnimeJSON.string(item, ["parentId"]),
                      parentId != "0",
                      let name = AnimeJSON.string(item, ["name"]) else { continue }
                if !(childTypesByParent[parentId]?.contains(name) ?? false) {
                    childTypesByParent[parentId, default: []].append(name)
                }
            }
        }

        var channels: [AnimeChannel] = []
        for item in rawTop {
            guard let idStr = AnimeJSON.string(item, ["id"]),
                  let idInt = Int(idStr),
                  let name = AnimeJSON.string(item, ["name"]),
                  name != "猜你想看" else { continue }
            let subTypes = childTypesByParent[idStr]
            channels.append(AnimeChannel(
                id: idInt,
                name: name,
                types: (subTypes?.isEmpty == false) ? subTypes : nil,
                years: years.isEmpty ? nil : years,
                areas: areas.isEmpty ? nil : areas,
                oid: AnimeJSON.int(item, ["sortOrder"]),
                pid: 0
            ))
        }
        return channels
    }

    func fetchV1Banners() async throws -> [AnimeBanner] {
        let envelope = try await callEnvelopeOptionalAuth(
            path: "/api/v1/app/client/banner/list",
            params: [:]
        )
        try ensureBusinessSuccess(envelope)
        guard let dict = envelope.data as? [String: Any],
              let rawBanners = dict["banners"] as? [[String: Any]] else {
            return []
        }
        return rawBanners.compactMap { item in
            guard let imageUrl = AnimeJSON.string(item, ["imageUrl"]), !imageUrl.isEmpty else { return nil }
            let linkType = AnimeJSON.int(item, ["linkType"]) ?? 0
            let linkIdStr = AnimeJSON.string(item, ["linkId"])
            let vid = (linkType == 1) ? linkIdStr.flatMap(Int.init) : nil
            let bannerId = AnimeJSON.int(item, ["id"]) ?? vid ?? 0
            guard bannerId != 0 else { return nil }
            return AnimeBanner(
                id: bannerId,
                vid: vid,
                img: imageUrl,
                vname: AnimeJSON.string(item, ["title"]) ?? "",
                continu: nil,
                content: nil,
                gold: nil,
                oid: AnimeJSON.int(item, ["sortOrder"]),
                pid: nil
            )
        }
    }

    static func mapV1Sort(_ sort: String) -> String {
        switch sort.lowercased() {
        case "hits", "hottest", "hot": return "hottest"
        case "addtime", "latest", "newest": return "latest"
        case "gold", "stars", "score", "top_rated": return "score"
        case "discuss", "most_discussed": return "discuss"
        default: return ""
        }
    }

    func fetchV1VideoList(
        channel: Int? = nil,
        sort: String = "weight",
        limit: Int = 18,
        page: Int = 1,
        filters: [(name: String, value: String)] = []
    ) async throws -> AnimeVideoListResult {
        var mappedFilters: [[String: String]] = []
        for filter in filters {
            if let hit = cachedFilterOption(field: filter.name, name: filter.value) {
                mappedFilters.append(["dimensionCode": hit.dimensionCode, "optionId": hit.optionId])
            }
        }
        var params: [String: Any] = [
            "pageIndex": max(1, page),
            "pageSize": max(1, limit),
            "categoryId": channel.map(String.init) ?? "",
            "sort": Self.mapV1Sort(sort),
            "seriesMerge": 1,
        ]
        if !mappedFilters.isEmpty {
            params["filters"] = mappedFilters
        }
        let envelope = try await callEnvelopeOptionalAuth(
            path: "/api/v1/app/client/video/categoryList",
            params: params
        )
        try ensureBusinessSuccess(envelope)
        return Self.parseVideoListResult(from: envelope.data)
    }

    func searchV1Videos(keyword: String, limit: Int = 20, page: Int = 1) async throws -> AnimeVideoListResult {
        let envelope = try await callEnvelopeOptionalAuth(
            path: "/api/v1/app/client/video/search",
            params: [
                "keyword": keyword,
                "pageIndex": max(1, page),
                "pageSize": max(1, limit),
                "seriesMerge": 1,
            ]
        )
        try ensureBusinessSuccess(envelope)
        return Self.parseVideoListResult(from: envelope.data)
    }

    func fetchV1VideoDetail(videoId: String, preservedId: Int? = nil) async throws -> AnimeVideoDetail {
        let envelope = try await callEnvelopeOptionalAuth(
            path: "/api/v1/app/client/video/detail",
            params: ["videoId": videoId]
        )
        try ensureBusinessSuccess(envelope)
        guard let dict = envelope.data as? [String: Any],
              let video = dict["video"] as? [String: Any] else {
            throw AnimeZhuqueError.invalidResponse
        }

        let players = video["player"] as? [[String: Any]] ?? []
        var routes: [AnimePlayRoute] = []

        if players.count <= 1 {
            let code = players.first.flatMap { AnimeJSON.string($0, ["playerCode"]) } ?? ""
            let name = players.first.flatMap { AnimeJSON.string($0, ["playerName"]) } ?? "默认线路"
            let episodes = try await fetchResolveEpisodes(videoId: videoId, code: code)
            if !episodes.isEmpty {
                let effectiveCode = code.isEmpty ? (episodes.first?.code ?? "") : code
                routes.append(AnimePlayRoute(
                    play: effectiveCode,
                    playZh: name,
                    singleClarityDisplay: nil,
                    part: episodes.map(\.displayName),
                    episodeNums: episodes.map(\.episodeNum)
                ))
            }
        } else {
            let tasks: [(code: String, name: String, task: Task<[AnimeV1Episode], Error>)] = players.map { p in
                let code = AnimeJSON.string(p, ["playerCode"]) ?? ""
                let name = AnimeJSON.string(p, ["playerName"]) ?? (code.isEmpty ? "默认线路" : code)
                let task = Task { try await self.fetchResolveEpisodes(videoId: videoId, code: code) }
                return (code: code, name: name, task: task)
            }
            let fetched = await withTaskCancellationHandler {
                var results: [(code: String, name: String, episodes: [AnimeV1Episode])] = []
                for entry in tasks {
                    let eps = (try? await entry.task.value) ?? []
                    results.append((code: entry.code, name: entry.name, episodes: eps))
                }
                return results
            } onCancel: {
                for entry in tasks { entry.task.cancel() }
            }
            for entry in fetched where !entry.episodes.isEmpty {
                let effectiveCode = entry.code.isEmpty ? (entry.episodes.first?.code ?? "") : entry.code
                routes.append(AnimePlayRoute(
                    play: effectiveCode,
                    playZh: entry.name,
                    singleClarityDisplay: nil,
                    part: entry.episodes.map(\.displayName),
                    episodeNums: entry.episodes.map(\.episodeNum)
                ))
            }
        }

        let numericId = preservedId ?? Int(AnimeJSON.string(video, ["id"]) ?? videoId) ?? 0
        let yearInt = AnimeJSON.int(video, ["year"])
        let scoreVal = AnimeJSON.double(video["score"]) ?? 0
        let stars = scoreVal > 0 ? String(format: scoreVal.truncatingRemainder(dividingBy: 1) == 0 ? "%.0f" : "%.1f", scoreVal) : nil
        return AnimeVideoDetail(
            id: numericId,
            name: AnimeJSON.string(video, ["title", "name"]) ?? "",
            source: nil,
            parts: routes,
            continu: Self.formatV1Continu(video),
            year: (yearInt ?? 0) > 0 ? String(yearInt!) : nil,
            area: AnimeJSON.string(video, ["area"]),
            type: AnimeJSON.string(video, ["types", "tags"]),
            actor: AnimeJSON.string(video, ["actors"]),
            director: AnimeJSON.string(video, ["director"]),
            content: AnimeJSON.string(video, ["description"]),
            stars: stars,
            autoPlay: AnimeJSON.int(video, ["autoPlay"]),
            pic: AnimeJSON.string(video, ["coverUrl", "posterUrl"]),
            hits: AnimeJSON.int(video, ["playCount"]),
            commentTotal: AnimeJSON.int(video, ["comment_count", "commentCount"]),
            danmuCount: nil
        )
    }

    // MARK: 弹幕 & 评论

    func fetchV1Danmaku(
        videoId: String,
        playerCode: String,
        episodeNum: Int,
        timeFromMs: Int,
        timeToMs: Int
    ) async throws -> [AnimeDanmaku] {
        let envelope = try await callEnvelopeOptionalAuth(
            path: "/api/v1/app/client/comment/danmaku",
            params: [
                "videoId": videoId,
                "playerCode": playerCode,
                "episodeNum": episodeNum,
                "timeFrom": timeFromMs,
                "timeTo": timeToMs,
            ]
        )
        try ensureBusinessSuccess(envelope)
        return AnimeDanmaku.list(from: envelope.data)
    }

    func sendV1Danmaku(
        videoId: String,
        playerCode: String,
        episodeNum: Int,
        content: String,
        timeOffsetMs: Int,
        colorHex: String
    ) async throws -> String {
        let envelope = try await callEnvelope(
            path: "/api/v1/app/client/comment/send",
            params: [
                "videoId": videoId,
                "playerCode": playerCode,
                "episodeNum": episodeNum,
                "content": content,
                "timeOffset": timeOffsetMs,
                "color": colorHex,
                "fontSize": 18,
                "mode": 1,
            ],
            attachAuth: true,
            allowAuthRecovery: true
        )
        try ensureBusinessSuccess(envelope)
        if let dict = envelope.data as? [String: Any],
           let id = AnimeJSON.string(dict, ["id", "danmakuId"]) {
            return id
        }
        return "mine-\(UUID().uuidString)"
    }

    func fetchV1Comments(
        videoId: String,
        kind: AnimeCommentKind,
        page: Int = 1,
        limit: Int = 20
    ) async throws -> AnimeCommentPage {
        // v1 的 comment/list 已内联置顶评论（isTop > 0），单独返回空以避免重复展示。
        if kind == .top {
            return AnimeCommentPage(items: [], rawCount: 0, total: nil)
        }
        let sortBy = kind == .hot ? "hot" : "latest"
        let envelope = try await callEnvelopeOptionalAuth(
            path: "/api/v1/app/client/comment/list",
            params: [
                "videoId": videoId,
                "episodeNum": 0,
                "pageIndex": max(1, page),
                "pageSize": max(1, limit),
                "sortBy": sortBy,
            ]
        )
        try ensureBusinessSuccess(envelope)
        let records = AnimeJSON.records(in: envelope.data)
        let total = Self.extractTotal(from: envelope.data)
        let items = records.compactMap { AnimeComment(json: $0, kind: kind) }
        return AnimeCommentPage(items: items, rawCount: records.count, total: total)
    }

    func fetchV1CommentReplies(
        rootId: String,
        page: Int = 1,
        limit: Int = 20
    ) async throws -> AnimeCommentPage {
        let envelope = try await callEnvelopeOptionalAuth(
            path: "/api/v1/app/client/comment/replies",
            params: [
                "rootId": rootId,
                "pageIndex": max(1, page),
                "pageSize": max(1, limit),
                "sortBy": "latest",
            ]
        )
        try ensureBusinessSuccess(envelope)
        let records = AnimeJSON.records(in: envelope.data)
        let total = Self.extractTotal(from: envelope.data)
        return AnimeCommentPage(
            items: records.compactMap { AnimeComment(json: $0, kind: .list) },
            rawCount: records.count,
            total: total
        )
    }

    @discardableResult
    func createV1Comment(
        videoId: String,
        content: String,
        parentId: String = "",
        rootId: String = "",
        replyToCommentId: String = "",
        replyToUserId: String = ""
    ) async throws -> Int {
        let envelope = try await callEnvelope(
            path: "/api/v1/app/client/comment/create",
            params: [
                "videoId": videoId,
                "episodeNum": 0,
                "content": content,
                "parentId": parentId,
                "rootId": rootId,
                "replyToUserId": replyToUserId,
                "replyToCommentId": replyToCommentId,
            ],
            attachAuth: true,
            allowAuthRecovery: true
        )
        try ensureBusinessSuccess(envelope)
        if let dict = envelope.data as? [String: Any] {
            if let comment = dict["comment"] as? [String: Any],
               let id = AnimeJSON.int(comment, ["id"]) {
                return id
            }
            if let id = AnimeJSON.int(dict, ["id"]) {
                return id
            }
        }
        return 0
    }

    func likeV1Comment(commentId: String, like: Bool) async throws {
        let envelope = try await callEnvelope(
            path: "/api/v1/app/client/interaction/operate",
            params: [
                "targetId": commentId,
                "targetType": 2,
                "actionType": like ? 1 : 2,
            ],
            attachAuth: true,
            allowAuthRecovery: true
        )
        try ensureBusinessSuccess(envelope)
    }

    // MARK: 内部解析辅助

    static func parseVideoListResult(from data: Any) -> AnimeVideoListResult {
        guard let dict = data as? [String: Any] else {
            return AnimeVideoListResult(total: 0, items: [])
        }
        let rawVideos = dict["videos"] as? [[String: Any]] ?? []
        let items: [AnimeVideoItem] = rawVideos.compactMap { v in
            guard let idStr = AnimeJSON.string(v, ["id"]),
                  let idInt = Int(idStr) else { return nil }
            let yearInt = AnimeJSON.int(v, ["year"])
            let scoreVal = AnimeJSON.double(v["score"]) ?? 0
            let stars = scoreVal > 0 ? String(format: scoreVal.truncatingRemainder(dividingBy: 1) == 0 ? "%.0f" : "%.1f", scoreVal) : nil
            return AnimeVideoItem(
                id: idInt,
                cid: AnimeJSON.string(v, ["categoryId"]).flatMap(Int.init),
                name: AnimeJSON.string(v, ["title", "name"]) ?? "",
                ename: AnimeJSON.string(v, ["subTitle", "alias"]),
                pic: AnimeJSON.string(v, ["coverUrl", "posterUrl"]),
                year: (yearInt ?? 0) > 0 ? String(yearInt!) : nil,
                area: AnimeJSON.string(v, ["area"]),
                continu: formatV1Continu(v),
                total: AnimeJSON.int(v, ["totalEpisodes"]),
                isend: AnimeJSON.int(v, ["isFinished"]),
                type: AnimeJSON.string(v, ["types", "tags"]),
                actor: AnimeJSON.string(v, ["actors"]),
                director: AnimeJSON.string(v, ["director"]),
                content: AnimeJSON.string(v, ["description"]),
                updatedAt: AnimeJSON.string(v, ["updatedAt"]),
                stars: stars
            )
        }
        let total = extractTotal(from: dict) ?? items.count
        return AnimeVideoListResult(total: total, items: items)
    }

    private static func formatV1Continu(_ video: [String: Any]) -> String? {
        if let schedule = AnimeJSON.string(video, ["updateSchedule", "customText"])?.trimmingCharacters(in: .whitespacesAndNewlines),
           !schedule.isEmpty {
            return schedule
        }
        let isFinished = (AnimeJSON.int(video, ["isFinished"]) ?? 0) == 1
        let total = AnimeJSON.int(video, ["totalEpisodes"]) ?? 0
        let current = AnimeJSON.int(video, ["currentEpisodes"]) ?? 0
        if isFinished && (total > 0 || current > 0) {
            return "全\(max(total, current))集"
        }
        if current > 0 {
            return "更新至\(current)集"
        }
        return nil
    }

    private static func extractTotal(from data: Any) -> Int? {
        guard let dict = data as? [String: Any] else { return nil }
        if let total = AnimeJSON.int(dict, ["total", "totalCount"]) {
            return total
        }
        if let pageinfo = dict["pageinfo"] as? [String: Any],
           let total = AnimeJSON.int(pageinfo, ["total"]) {
            return total
        }
        return nil
    }
}
