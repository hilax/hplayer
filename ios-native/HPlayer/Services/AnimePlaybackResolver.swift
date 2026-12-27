import Foundation

enum AnimePlaybackError: LocalizedError {
    case invalidPlayCode
    case parserFailed(String)
    case decryptUrlFailed
    case noPlayableURL

    var errorDescription: String? {
        switch self {
        case .invalidPlayCode: return "无效的播放凭证"
        case .parserFailed(let msg): return "解析服务失败：\(NetworkErrorFormatter.localizeRawMessage(msg))"
        case .decryptUrlFailed: return "媒体地址解密失败"
        case .noPlayableURL: return "未找到有效的播放地址"
        }
    }
}

struct AnimeQualityAccess {
    let isVip: Bool
    var info: AnimeVipCenterInfo?

    func allows(_ option: AnimeV1QualityOption) -> Bool {
        guard option.isVipOnly else { return true }
        guard isVip else { return false }
        // 旧版账号可能只有会员标记，具体权限仍由兑换接口校验。
        guard !option.requiredLevelId.isEmpty, let info,
              let current = info.tiers.first(where: { $0.levelId == info.currentLevelId || $0.isCurrent }),
              let required = info.tiers.first(where: { $0.levelId == option.requiredLevelId }),
              current.levelCode > 0, required.levelCode > 0 else { return true }
        return current.levelCode >= required.levelCode
    }
}

final class AnimePlaybackResolver {
    static let shared = AnimePlaybackResolver()

    private let md5AesKey = "UY9kxQEtk8Dn08Kr"
    private let md5AesIv  = "J5jQnzGVRfCe4CUk"
    private let apiEndpoint = "http://jxbfdm.cenmo.fun/?md5="
    private let apiHost = "jxbfdm.cenmo.fun"
    private let fallbackIPs = ["120.240.157.64", "183.232.189.187", "111.29.14.203", "183.214.145.89"]
    private let authKey = "EV330AVbUcpZz5csLp6k8g4XYAqlbWG"
    private let authExpire = 600

    private let headerAuthKey = "T8qW2mN6rY4pLc9V"
    private let headerExtraKey = "C6rX9mQ2tV7pLs4N"
    private let headerProbeKey = "522828731F1A016B"
    private let headerCheckKey = "522828731F1A016B"

    private init() {}

    // MARK: - 主解析入口

    /// 按集数现取播放地址：优先走新版 ZhuQue v1（resolve.episodes -> resolve.qualities -> resolve.exchange），
    /// 若为尚未映射的旧版 ID 或非业务错误（如客户端解析脚本），回退到旧版链路。
    func resolve(
        episode ref: AnimeEpisodeRef,
        preferredQuality: String? = nil,
        access: AnimeQualityAccess = .init(isVip: false),
        client: AnimeZhuqueClient = .shared
    ) async throws -> AnimeResolvedStream {
        let videoId = await client.resolveV1VideoId(for: ref.animeId)
        if let videoId {
            do {
                return try await resolveViaV1(
                    videoId: videoId,
                    ref: ref,
                    preferredQuality: preferredQuality,
                    access: access,
                    client: client
                )
            } catch let serverErr as AnimeClientError {
                if case .serverError(let code, _) = serverErr, code == 4032 || code == 4213 {
                    throw serverErr
                }
                if ref.animeId >= AnimeZhuqueClient.v1SnowflakeThreshold {
                    throw serverErr
                }
            } catch {
                if ref.animeId >= AnimeZhuqueClient.v1SnowflakeThreshold {
                    throw error
                }
            }
        } else if ref.animeId >= AnimeZhuqueClient.v1SnowflakeThreshold {
            throw AnimePlaybackError.noPlayableURL
        }

        let cred = try await AnimeClient.shared.fetchPlayCredential(id: ref.animeId, play: ref.play, part: ref.part)
        return try await resolve(playCode: cred.url, title: ref.episodeTitle)
    }

    func resolveViaV1(
        videoId: String,
        ref: AnimeEpisodeRef,
        preferredQuality: String? = nil,
        access: AnimeQualityAccess = .init(isVip: false),
        client: AnimeZhuqueClient = .shared,
        playlistDirectory: URL? = nil
    ) async throws -> AnimeResolvedStream {
        var code = ref.play
        var epNum = ref.inferredEpisodeNum
        var refreshedEpisodes = false

        if code.isEmpty || epNum == nil {
            let episodes = try await client.fetchResolveEpisodes(videoId: videoId, code: "")
            refreshedEpisodes = true
            if let matched = Self.matchEpisode(in: episodes, part: ref.part, preferredCode: code, preferredNum: epNum) {
                code = matched.code
                epNum = matched.episodeNum
            } else if let first = episodes.first {
                code = first.code
                epNum = first.episodeNum
            }
        }

        let targetEpNum = epNum ?? 1
        var qResp: AnimeV1QualitiesResponse
        do {
            qResp = try await client.fetchResolveQualities(
                videoId: videoId,
                code: code,
                episodeNum: targetEpNum,
                caps: AnimeZhuqueClient.defaultPlaybackCaps,
                prefetch: false
            )
            if (qResp.qualities.isEmpty || qResp.exchangeToken.isEmpty) && !refreshedEpisodes {
                throw AnimePlaybackError.noPlayableURL
            }
        } catch {
            guard !refreshedEpisodes else { throw error }
            let episodes = try await client.fetchResolveEpisodes(videoId: videoId, code: "")
            guard let matched = Self.matchEpisode(in: episodes, part: ref.part, preferredCode: code, preferredNum: epNum) ?? episodes.first else {
                throw error
            }
            code = matched.code
            epNum = matched.episodeNum
            qResp = try await client.fetchResolveQualities(
                videoId: videoId,
                code: code,
                episodeNum: matched.episodeNum,
                caps: AnimeZhuqueClient.defaultPlaybackCaps,
                prefetch: false
            )
        }

        guard !qResp.qualities.isEmpty, !qResp.exchangeToken.isEmpty else {
            throw AnimePlaybackError.noPlayableURL
        }

        let options = Self.qualityCandidates(qResp.qualities, preferred: preferredQuality, access: access)
        for (index, option) in options.enumerated() {
            try Task.checkCancellation()
            let context = AnimeV1PlaybackContext(
                videoId: videoId, code: code, episodeNum: epNum ?? targetEpNum,
                activeQuality: option.quality, exchangeToken: qResp.exchangeToken,
                exchangeTokenExpiresAtMs: qResp.expiresAt, qualities: qResp.qualities
            )
            do {
                return try await switchV1Quality(
                    to: option.quality, context: context, title: ref.episodeTitle,
                    client: client, playlistDirectory: playlistDirectory
                )
            } catch AnimeClientError.serverError(let code, _) where code == 4032 && index + 1 < options.count {
                // 本地会员信息可能过期。仅自动选档遇到权限不足时尝试下一档。
                continue
            }
        }
        throw AnimePlaybackError.noPlayableURL
    }

    func switchV1Quality(
        to qualityCode: String,
        context: AnimeV1PlaybackContext,
        title: String,
        client: AnimeZhuqueClient = .shared,
        playlistDirectory: URL? = nil
    ) async throws -> AnimeResolvedStream {
        var exchangeToken = context.exchangeToken
        var expiresAt = context.exchangeTokenExpiresAtMs
        var qualities = context.qualities
        let nowMs = client.currentTimestampMs

        if exchangeToken.isEmpty || (expiresAt > 0 && nowMs + 15_000 >= expiresAt) {
            let fresh = try await client.fetchResolveQualities(
                videoId: context.videoId,
                code: context.code,
                episodeNum: context.episodeNum,
                caps: AnimeZhuqueClient.defaultPlaybackCaps,
                prefetch: false
            )
            guard !fresh.exchangeToken.isEmpty else {
                throw AnimePlaybackError.noPlayableURL
            }
            exchangeToken = fresh.exchangeToken
            expiresAt = fresh.expiresAt
            if !fresh.qualities.isEmpty {
                qualities = fresh.qualities
            }
        }

        let exchanged = try await client.resolvePlayableExchange(
            videoId: context.videoId,
            code: context.code,
            episodeNum: context.episodeNum,
            quality: qualityCode,
            exchangeToken: exchangeToken,
            caps: AnimeZhuqueClient.defaultPlaybackCaps,
            prefetch: false,
            playlistDirectory: playlistDirectory
        )

        let activeOption = qualities.first(where: { $0.quality == qualityCode })
        let updatedContext = AnimeV1PlaybackContext(
            videoId: context.videoId,
            code: context.code,
            episodeNum: context.episodeNum,
            activeQuality: qualityCode,
            exchangeToken: exchangeToken,
            exchangeTokenExpiresAtMs: expiresAt,
            qualities: qualities
        )
        let items = qualities.map { option in
            PlaybackQualityItem(
                id: option.quality,
                title: option.menuTitle,
                url: exchanged.url,
                qualityCode: option.quality,
                isVipOnly: option.isVipOnly
            )
        }
        return AnimeResolvedStream(
            url: exchanged.url,
            headers: ["User-Agent": ""],
            format: exchanged.format,
            title: title,
            qualityTitle: activeOption?.menuTitle ?? qualityCode.uppercased(),
            qualities: items,
            v1Context: updatedContext
        )
    }

    func refreshV1StreamURL(
        context: AnimeV1PlaybackContext,
        client: AnimeZhuqueClient = .shared
    ) async throws -> URL {
        let refreshed = try await switchV1Quality(
            to: context.activeQuality,
            context: context,
            title: "",
            client: client
        )
        return refreshed.url
    }

    static func qualityCandidates(
        _ qualities: [AnimeV1QualityOption], preferred: String?, access: AnimeQualityAccess
    ) -> [AnimeV1QualityOption] {
        if let preferred, let match = qualities.first(where: { $0.quality == preferred }) {
            return [match]
        }
        let available = qualities.filter(access.allows)
        // 全部受限时保留一次正常兑换，让服务端给出会员提示。
        if available.isEmpty { return Array(qualities.prefix(1)) }
        return available.sorted {
            if $0.resolution != $1.resolution { return $0.resolution > $1.resolution }
            return $0.isDefault && !$1.isDefault
        }
    }

    private static func matchEpisode(
        in episodes: [AnimeV1Episode],
        part: String,
        preferredCode: String,
        preferredNum: Int?
    ) -> AnimeV1Episode? {
        if !preferredCode.isEmpty {
            if let exact = episodes.first(where: { $0.code == preferredCode && ($0.displayName == part || $0.episodeName == part) }) {
                return exact
            }
            if let preferredNum, let byNum = episodes.first(where: { $0.code == preferredCode && $0.episodeNum == preferredNum }) {
                return byNum
            }
        }
        if let exact = episodes.first(where: { $0.displayName == part || $0.episodeName == part }) {
            return exact
        }
        if let preferredNum, let byNum = episodes.first(where: { $0.episodeNum == preferredNum }) {
            return byNum
        }
        return nil
    }

    func resolve(playCode: String, title: String = "") async throws -> AnimeResolvedStream {
        let clean = playCode.trimmingCharacters(in: .whitespacesAndNewlines)

        // 1. 如果本身就是直链（如小红书 MP4）
        if clean.hasPrefix("http://") || clean.hasPrefix("https://") {
            guard let url = URL(string: applyRewrites(clean)) else {
                throw AnimePlaybackError.invalidPlayCode
            }
            let isMp4 = url.absoluteString.lowercased().contains(".mp4")
            let quality = PlaybackQualityItem(id: "default", title: "1080P 高清", url: url)
            return AnimeResolvedStream(
                url: url,
                headers: ["User-Agent": ""],
                format: isMp4 ? "mp4" : "hls",
                title: title,
                qualityTitle: "1080P 高清",
                qualities: [quality]
            )
        }

        // 2. 必须以 new- 开头
        guard clean.hasPrefix("new-") else {
            throw AnimePlaybackError.invalidPlayCode
        }

        let md5source = String(clean.dropFirst(4))
        let apiSource = encryptMd5Id(md5source)
        let authParam = generateAuthParams(path: "/", expire: authExpire, key: authKey)
        let headers = buildApiHeaders(path: "/", md5Param: apiSource, authParam: authParam)

        let requestURLString = apiEndpoint + apiSource + "&" + authParam

        // 3. 发送解析请求（支持备用 IP 回退）
        let responseData = try await performParseRequest(urlString: requestURLString, headers: headers)

        // 4. 解析响应并解密流地址
        return try parseResponse(data: responseData, title: title)
    }

    // MARK: - 逆向混淆算法实现

    private func encryptMd5Id(_ md5str: String) -> String {
        let prefix = String(format: "%04d", Int.random(in: 0..<10000))
        let scrambled = String(md5str.lowercased().reversed())
        let guardHash = String(AnimeCrypto.md5("\(prefix):\(scrambled):\(md5AesKey):\(md5AesIv)").prefix(2))

        let index16 = scrambled.index(scrambled.startIndex, offsetBy: min(16, scrambled.count))
        let first16 = String(scrambled[..<index16])
        let remaining = String(scrambled[index16...])
        let wrapped = first16 + guardHash + remaining
        let dataStr = "\(prefix)-\(wrapped)"

        guard let data = dataStr.data(using: .utf8),
              let keyData = md5AesKey.data(using: .utf8),
              let ivData = md5AesIv.data(using: .utf8),
              let encrypted = AnimeCrypto.aes128CbcEncrypt(data: data, key: keyData, iv: ivData) else {
            return ""
        }
        return encrypted.base64EncodedString()
    }

    private func generateAuthParams(path: String, expire: Int, key: String) -> String {
        let expireAt = Int(Date().timeIntervalSince1970) + expire
        let rand = randomNonce(16)
        let uid = "0"
        let hash = AnimeCrypto.md5("\(path)-\(expireAt)-\(rand)-\(uid)-\(key)")
        return "sign=\(expireAt)-\(rand)-\(uid)-\(hash)"
    }

    private func buildClientHeader(path: String, md5Param: String, authParam: String, key: String, bindValues: [String]?, expireSeconds: Int?) -> String {
        let n = randomNonce(20)
        var seed: [String] = [path, md5Param, authParam]

        var expireAt: Int? = nil
        if let expireSeconds {
            expireAt = Int(Date().timeIntervalSince1970) + expireSeconds
            seed.append(String(expireAt!))
        }

        if let bindValues {
            for v in bindValues { seed.append(v) }
        }

        seed.append(n)
        seed.append(key)

        let hash = AnimeCrypto.md5(seed.joined(separator: "|"))
        if let expireAt {
            return "v1:\(expireAt):\(n):\(hash)"
        } else {
            return "v1:\(n):\(hash)"
        }
    }

    private func buildApiHeaders(path: String, md5Param: String, authParam: String) -> [String: String] {
        let auth = buildClientHeader(path: path, md5Param: md5Param, authParam: authParam, key: headerAuthKey, bindValues: nil, expireSeconds: authExpire)
        let extra = buildClientHeader(path: path, md5Param: md5Param, authParam: authParam, key: headerExtraKey, bindValues: [auth], expireSeconds: nil)
        let check = buildClientHeader(path: path, md5Param: md5Param, authParam: authParam, key: headerCheckKey, bindValues: [auth, extra], expireSeconds: nil)

        return [
            "Accept": "*/*",
            "Connection": "keep-alive",
            "X-Goepp-Client-Auth": auth,
            "X-Goepp-Client-Proof": extra,
            "X-Goepp-Client-Probe": headerProbeKey,
            "X-Goepp-Client-Check": check
        ]
    }

    private func randomNonce(_ count: Int) -> String {
        let chars = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
        return String((0..<count).compactMap { _ in chars.randomElement() })
    }

    // MARK: - 网络请求（节点竞速 + 可用节点锁定）

    private func performParseRequest(urlString: String, headers: [String: String]) async throws -> Data {
        guard let originalURL = URL(string: urlString) else {
            throw AnimePlaybackError.invalidPlayCode
        }
        let path = originalURL.path + (originalURL.query.map { "?\($0)" } ?? "")
        let transport = AnimeTransport(host: apiHost, fallbackIPs: fallbackIPs)
        do {
            let result = try await transport.send(path: path, headers: headers)
            return result.data
        } catch {
            throw AnimePlaybackError.parserFailed(error.userMessage)
        }
    }

    // MARK: - 响应解密与地址拼装

    private func parseResponse(data: Data, title: String) throws -> AnimeResolvedStream {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let code = json["code"] as? Int, code == 0,
              let dataDict = json["data"] as? [String: Any],
              let playAddrs = dataDict["playAddr"] as? [[String: Any]],
              !playAddrs.isEmpty else {
            throw AnimePlaybackError.parserFailed("解析响应数据为空或接口返回异常")
        }

        // 使用互换密钥解密: key = md5AesIv, iv = md5AesKey
        guard let keyData = md5AesIv.data(using: .utf8),
              let ivData = md5AesKey.data(using: .utf8) else {
            throw AnimePlaybackError.decryptUrlFailed
        }

        var decodedStreams: [(quality: PlaybackQualityItem, isMp4: Bool, score: Int)] = []

        for (index, addrItem) in playAddrs.enumerated() {
            guard let addrCipher = addrItem["addr"] as? String,
                  let domainCipher = addrItem["m3u8FileDomain"] as? String,
                  let addrData = Data(base64Encoded: addrCipher),
                  let domainData = Data(base64Encoded: domainCipher),
                  let addrPlain = AnimeCrypto.aes128CbcDecrypt(data: addrData, key: keyData, iv: ivData),
                  let domainPlain = AnimeCrypto.aes128CbcDecrypt(data: domainData, key: keyData, iv: ivData),
                  let addrStr = String(data: addrPlain, encoding: .utf8),
                  let domainStr = String(data: domainPlain, encoding: .utf8) else {
                continue
            }

            var fullUrl = domainStr + addrStr
            if domainStr.contains("anixx.r2") {
                fullUrl = "https://sns-music.xhscdn.com/104002e031m0qe7o84s0m6saf3o"
            } else {
                fullUrl = applyRewrites(fullUrl)
            }

            guard let targetURL = URL(string: fullUrl) else { continue }
            let isMp4 = fullUrl.lowercased().contains(".mp4")

            let desc = (addrItem["desc"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
            let itemTitle = (addrItem["title"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
            let qualityName = !desc.isEmpty ? desc : (!itemTitle.isEmpty ? itemTitle : "1080P 高清")

            let width = addrItem["width"] as? Int ?? 0
            let height = addrItem["height"] as? Int ?? 0

            var score = width * height
            if qualityName.uppercased().contains("4K") || qualityName.contains("2160") {
                score = max(score, 3840 * 2160)
            } else if qualityName.contains("1080") || qualityName.contains("原画") || qualityName.contains("蓝光") {
                score = max(score, 1920 * 1080)
            } else if qualityName.contains("720") || qualityName.contains("超清") {
                score = max(score, 1280 * 720)
            } else if qualityName.contains("480") || qualityName.contains("高清") {
                score = max(score, 854 * 480)
            } else if qualityName.contains("360") || qualityName.contains("标清") {
                score = max(score, 640 * 360)
            } else {
                score = max(score, 1)
            }

            let qualityItem = PlaybackQualityItem(id: "\(index)", title: qualityName, url: targetURL)
            decodedStreams.append((quality: qualityItem, isMp4: isMp4, score: score))
        }

        guard !decodedStreams.isEmpty else {
            throw AnimePlaybackError.noPlayableURL
        }

        // 按画质从最高到最低排序，默认播放最高画质
        decodedStreams.sort { $0.score > $1.score }

        let best = decodedStreams[0]
        let allQualities = decodedStreams.map(\.quality)

        return AnimeResolvedStream(
            url: best.quality.url,
            headers: ["User-Agent": ""],
            format: best.isMp4 ? "mp4" : "hls",
            title: title,
            qualityTitle: best.quality.title,
            qualities: allQualities
        )
    }

    // MARK: - 域名重写规则

    func applyRewrites(_ urlString: String) -> String {
        Self.applyRewrites(urlString)
    }

    static func applyRewrites(_ urlString: String) -> String {
        var u = urlString
        u = u.replacingOccurrences(of: "play.ddmm.hzhcbkj.cn", with: "m3bkbfdm.hzhcbkj.cn")
        u = u.replacingOccurrences(of: "new.ddmm.hzhcbkj.cn", with: "m3bkbfdm.hzhcbkj.cn")
        u = u.replacingOccurrences(of: "bdmov.a.yximgs.com", with: "v4-kling.kechuangai.com")
        u = u.replacingOccurrences(of: "hwmov6.a.yximgs.com", with: "v4-kling.kechuangai.com")
        u = u.replacingOccurrences(of: "sns-video-default.xhscdn.com", with: "sns-video-bd.xhscdn.com")
        return u
    }
}
