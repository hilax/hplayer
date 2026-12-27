import Foundation
import UIKit

enum AnimeZhuqueError: LocalizedError {
    case authRequired
    case invalidURL
    case invalidResponse
    case badStatus(Int)
    case bootstrapFailed(String)
    case network(Error)

    var errorDescription: String? {
        switch self {
        case .authRequired:
            return "积分与签到已升级为新版接口，请退出并重新登录账号"
        case .invalidURL:
            return "新版接口地址无效"
        case .invalidResponse:
            return "新版接口返回数据格式异常"
        case .badStatus(let code):
            return "新版接口返回异常状态（\(code)）"
        case .bootstrapFailed(let detail):
            return detail.isEmpty ? "初始化新版接口配置失败" : "初始化新版接口配置失败：\(detail)"
        case .network(let error):
            return error.userMessage
        }
    }
}

struct AnimeZhuqueEnvelope {
    let httpStatus: Int
    let code: Int
    let success: Bool?
    let message: String
    let data: Any
    let raw: String
}

struct AnimeZhuqueLoginResult {
    let token: String
    let refreshToken: String?
    let expireTime: Int64?
    let refreshExpireTime: Int64?
    let userJSON: [String: Any]?
}

struct AnimeV1TaskList: Equatable {
    let coinBalance: Int?
    let vipStatus: Int
    let vipLabel: String
    let vipExpireTime: String
    let redeemTargetCoins: Int
    let redeemTargetLabel: String
    let todaySigned: Bool
    let currentSignDays: Int
    let continuousSignDays: Int
    let viewCredit: Int
    let tasks: [AnimeTask]
}

// MARK: - Token 存储

protocol AnimeZhuqueTokenStore: AnyObject {
    var accessToken: String? { get set }
    var refreshToken: String? { get set }
    var deviceId: String { get }
    func clearTokens()
}

final class KeychainAnimeZhuqueTokenStore: AnimeZhuqueTokenStore {
    private static let accessTokenKey = "anime.v1.token"
    private static let refreshTokenKey = "anime.v1.refresh_token"
    private static let deviceIdKey = "anime.v1.device_id"

    private let lock = NSLock()
    private var accessCache: String??
    private var refreshCache: String??
    private var deviceIdCache: String?

    var accessToken: String? {
        get {
            lock.lock(); defer { lock.unlock() }
            if let cached = accessCache { return cached }
            let stored = Keychain.load(Self.accessTokenKey)
            accessCache = .some(stored)
            return stored
        }
        set {
            lock.lock(); defer { lock.unlock() }
            if let newValue, !newValue.isEmpty {
                Keychain.save(newValue, for: Self.accessTokenKey)
                accessCache = .some(newValue)
            } else {
                Keychain.delete(Self.accessTokenKey)
                accessCache = .some(nil)
            }
        }
    }

    var refreshToken: String? {
        get {
            lock.lock(); defer { lock.unlock() }
            if let cached = refreshCache { return cached }
            let stored = Keychain.load(Self.refreshTokenKey)
            refreshCache = .some(stored)
            return stored
        }
        set {
            lock.lock(); defer { lock.unlock() }
            if let newValue, !newValue.isEmpty {
                Keychain.save(newValue, for: Self.refreshTokenKey)
                refreshCache = .some(newValue)
            } else {
                Keychain.delete(Self.refreshTokenKey)
                refreshCache = .some(nil)
            }
        }
    }

    var deviceId: String {
        lock.lock(); defer { lock.unlock() }
        if let deviceIdCache, !deviceIdCache.isEmpty { return deviceIdCache }
        if let stored = Keychain.load(Self.deviceIdKey), !stored.isEmpty {
            deviceIdCache = stored
            return stored
        }
        let generated: String
        if let vendor = UIDevice.current.identifierForVendor?.uuidString {
            generated = vendor.replacingOccurrences(of: "-", with: "").lowercased()
        } else {
            generated = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        }
        Keychain.save(generated, for: Self.deviceIdKey)
        deviceIdCache = generated
        return generated
    }

    func clearTokens() {
        lock.lock(); defer { lock.unlock() }
        Keychain.delete(Self.accessTokenKey)
        Keychain.delete(Self.refreshTokenKey)
        accessCache = .some(nil)
        refreshCache = .some(nil)
    }
}

// MARK: - 协调器（Bootstrap 与 Token 续签去重）

private actor AnimeZhuqueCoordinator {
    struct BootstrapState {
        let apiHost: String
        let config: AnimeZhuqueBootstrapConfig
    }

    private var cachedBootstrap: BootstrapState?
    private var pendingBootstrap: Task<BootstrapState, Error>?
    private var pendingRefresh: Task<Bool, Never>?
    private var pendingLegacyExchange: Task<Bool, Never>?

    func bootstrap(loader: @escaping @Sendable () async throws -> BootstrapState) async throws -> BootstrapState {
        if let cachedBootstrap { return cachedBootstrap }
        if let pendingBootstrap { return try await pendingBootstrap.value }
        let task = Task { try await loader() }
        pendingBootstrap = task
        do {
            let state = try await task.value
            cachedBootstrap = state
            pendingBootstrap = nil
            return state
        } catch {
            pendingBootstrap = nil
            throw error
        }
    }

    func invalidateBootstrap() {
        cachedBootstrap = nil
        pendingBootstrap = nil
    }

    func runRefresh(_ operation: @escaping @Sendable () async -> Bool) async -> Bool {
        if let pendingRefresh { return await pendingRefresh.value }
        let task = Task { await operation() }
        pendingRefresh = task
        let result = await task.value
        pendingRefresh = nil
        return result
    }

    func runLegacyExchange(_ operation: @escaping @Sendable () async -> Bool) async -> Bool {
        if let pendingLegacyExchange { return await pendingLegacyExchange.value }
        let task = Task { await operation() }
        pendingLegacyExchange = task
        let result = await task.value
        pendingLegacyExchange = nil
        return result
    }
}

// MARK: - 客户端

final class AnimeZhuqueClient {
    static let shared = AnimeZhuqueClient()

    static let defaultBootstrapNodes = [
        "http://101.32.65.111:8080",
        "http://43.162.221.241:8080",
        "http://43.162.187.126:8080",
        "http://42.194.164.97:8080",
    ]
    static let defaultFallbackHosts = [
        "https://qbfbf.zshtys888.com",
        "https://rgxbm.xiaoxiangkj.com",
        "http://1.14.219.185:7090",
    ]

    static let v1SnowflakeThreshold: Int = 1_000_000_000_000
    static let defaultIdMappingKey = "hplayer.anime.v1.idMapping"

    private let session: URLSession
    private let tokenStore: AnimeZhuqueTokenStore
    private let legacyTokenProvider: () -> String?
    private let bootstrapNodes: [String]
    private let fallbackHosts: [String]
    private let nowProvider: () -> Date
    private let coordinator = AnimeZhuqueCoordinator()
    private let idMappingDefaults: UserDefaults
    private let idMappingLock = NSLock()
    private var idMappingCache: [String: String]
    private let filterCacheLock = NSLock()
    private var filterDimensionCache: [String: [String: (dimensionCode: String, optionId: String)]] = [:]

    init(
        session: URLSession? = nil,
        tokenStore: AnimeZhuqueTokenStore = KeychainAnimeZhuqueTokenStore(),
        legacyTokenProvider: @escaping () -> String? = { AnimeSigner.shared.hasUserToken ? AnimeSigner.shared.token : nil },
        bootstrapNodes: [String] = AnimeZhuqueClient.defaultBootstrapNodes,
        fallbackHosts: [String] = AnimeZhuqueClient.defaultFallbackHosts,
        nowProvider: @escaping () -> Date = Date.init,
        idMappingDefaults: UserDefaults = .standard
    ) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 15
            config.timeoutIntervalForResource = 30
            config.httpMaximumConnectionsPerHost = 6
            config.urlCache = nil
            self.session = URLSession(configuration: config)
        }
        self.tokenStore = tokenStore
        self.legacyTokenProvider = legacyTokenProvider
        self.bootstrapNodes = bootstrapNodes
        self.fallbackHosts = fallbackHosts
        self.nowProvider = nowProvider
        self.idMappingDefaults = idMappingDefaults
        self.idMappingCache = idMappingDefaults.dictionary(forKey: Self.defaultIdMappingKey) as? [String: String] ?? [:]
    }

    var historyDeviceID: String { tokenStore.deviceId }

    var currentTimestampMs: Int64 {
        Int64(nowProvider().timeIntervalSince1970 * 1000)
    }

    func cachedMappedV1Id(for oldId: Int) -> String? {
        idMappingLock.lock(); defer { idMappingLock.unlock() }
        return idMappingCache[String(oldId)]
    }

    func cacheMappedV1Ids(_ pairs: [String: String]) {
        guard !pairs.isEmpty else { return }
        idMappingLock.lock()
        for (oldKey, newId) in pairs where !oldKey.isEmpty && !newId.isEmpty {
            idMappingCache[oldKey] = newId
        }
        let snapshot = idMappingCache
        idMappingLock.unlock()
        idMappingDefaults.set(snapshot, forKey: Self.defaultIdMappingKey)
    }

    func clearIdMappingCache() {
        idMappingLock.lock()
        idMappingCache.removeAll()
        idMappingLock.unlock()
        idMappingDefaults.removeObject(forKey: Self.defaultIdMappingKey)
    }

    func cacheFilterOptions(_ table: [String: [String: (dimensionCode: String, optionId: String)]]) {
        filterCacheLock.lock()
        filterDimensionCache = table
        filterCacheLock.unlock()
    }

    func cachedFilterOption(field: String, name: String) -> (dimensionCode: String, optionId: String)? {
        filterCacheLock.lock(); defer { filterCacheLock.unlock() }
        return filterDimensionCache[field]?[name]
    }

    var hasUserToken: Bool {
        guard let token = tokenStore.accessToken else { return false }
        return !token.isEmpty
    }

    var hasRefreshToken: Bool {
        guard let token = tokenStore.refreshToken else { return false }
        return !token.isEmpty
    }

    func clearTokens() {
        tokenStore.clearTokens()
    }

    func invalidateBootstrapCache() async {
        await coordinator.invalidateBootstrap()
    }

    // MARK: - 会话 & 登录

    /// 老用户仅持有旧版 x-token 时，尝试自动兑换新版 ZhuQue v1 token。
    @discardableResult
    func ensureV1SessionFromLegacyIfNeeded() async -> Bool {
        if hasUserToken { return true }
        if hasRefreshToken {
            return await refreshSessionCoalesced()
        }
        guard let legacy = legacyTokenProvider()?.trimmingCharacters(in: .whitespacesAndNewlines),
              !legacy.isEmpty else {
            return false
        }
        return await exchangeLegacyTokenCoalesced(legacy)
    }

    func login(account: String, password: String, accountType: String) async throws -> AnimeZhuqueLoginResult {
        let keyEnvelope = try await callEnvelope(
            path: "/api/v1/app/client/auth/encryptKey",
            params: [:],
            attachAuth: false,
            allowAuthRecovery: false
        )
        try ensureBusinessSuccess(keyEnvelope)
        guard let keyDict = keyEnvelope.data as? [String: Any],
              let publicKey = AnimeJSON.string(keyDict, ["publicKey"]),
              !publicKey.isEmpty else {
            throw AnimeZhuqueError.invalidResponse
        }
        let encryptedPassword = try AnimeZhuqueCrypto.rsaEncryptPassword(password, publicKeyPEM: publicKey)
        let envelope = try await callEnvelope(
            path: "/api/v1/app/client/auth/login",
            params: [
                "account": account,
                "password": encryptedPassword,
                "deviceId": tokenStore.deviceId,
                "deviceName": "",
                "accountType": accountType,
            ],
            attachAuth: false,
            allowAuthRecovery: false
        )
        try ensureBusinessSuccess(envelope)
        return try adoptLoginResult(from: envelope.data)
    }

    func exchangeLegacyToken(_ legacyToken: String) async throws -> AnimeZhuqueLoginResult {
        let envelope = try await callEnvelope(
            path: "/api/v1/app/client/auth/exchangeLegacyToken",
            params: ["legacyToken": legacyToken],
            attachAuth: false,
            allowAuthRecovery: false
        )
        try ensureBusinessSuccess(envelope)
        return try adoptLoginResult(from: envelope.data)
    }

    @discardableResult
    func refreshSession() async throws -> Bool {
        guard let rt = tokenStore.refreshToken, !rt.isEmpty else {
            return false
        }
        let envelope = try await callEnvelope(
            path: "/api/v1/app/client/auth/refreshToken",
            params: [
                "refreshToken": rt,
                "deviceId": tokenStore.deviceId,
            ],
            attachAuth: false,
            allowAuthRecovery: false
        )
        guard envelope.httpStatus == 200,
              envelope.code == 200 || envelope.code == 0,
              envelope.success != false,
              let dict = envelope.data as? [String: Any],
              let newToken = AnimeJSON.string(dict, ["token"]),
              !newToken.isEmpty else {
            return false
        }
        tokenStore.accessToken = newToken
        if let newRefresh = AnimeJSON.string(dict, ["refreshToken"]), !newRefresh.isEmpty {
            tokenStore.refreshToken = newRefresh
        }
        return true
    }

    private func adoptLoginResult(from data: Any) throws -> AnimeZhuqueLoginResult {
        guard let dict = data as? [String: Any],
              let token = AnimeJSON.string(dict, ["token"]),
              !token.isEmpty else {
            throw AnimeZhuqueError.invalidResponse
        }
        let refreshToken = AnimeJSON.string(dict, ["refreshToken"])
        tokenStore.accessToken = token
        if let refreshToken, !refreshToken.isEmpty {
            tokenStore.refreshToken = refreshToken
        }
        let expireTime = AnimeJSON.int(dict, ["expireTime"]).map(Int64.init)
        let refreshExpireTime = AnimeJSON.int(dict, ["refreshExpireTime"]).map(Int64.init)
        return AnimeZhuqueLoginResult(
            token: token,
            refreshToken: refreshToken,
            expireTime: expireTime,
            refreshExpireTime: refreshExpireTime,
            userJSON: dict["user"] as? [String: Any]
        )
    }

    private func refreshSessionCoalesced() async -> Bool {
        await coordinator.runRefresh { [weak self] in
            guard let self else { return false }
            return (try? await self.refreshSession()) ?? false
        }
    }

    private func exchangeLegacyTokenCoalesced(_ legacyToken: String) async -> Bool {
        await coordinator.runLegacyExchange { [weak self] in
            guard let self else { return false }
            return (try? await self.exchangeLegacyToken(legacyToken)) != nil
        }
    }

    // MARK: - 积分与签到业务接口

    func fetchTaskList() async throws -> AnimeV1TaskList {
        let envelope = try await callEnvelope(
            path: "/api/v1/app/client/vipCenter/task/list",
            params: [:],
            attachAuth: true,
            allowAuthRecovery: true
        )
        try ensureBusinessSuccess(envelope)
        guard let dict = envelope.data as? [String: Any] else {
            throw AnimeZhuqueError.invalidResponse
        }
        let rawTasks = dict["tasks"] as? [[String: Any]] ?? []
        return AnimeV1TaskList(
            coinBalance: AnimeJSON.int(dict, ["coinBalance"]),
            vipStatus: AnimeJSON.int(dict, ["vipStatus"]) ?? 0,
            vipLabel: AnimeJSON.string(dict, ["vipLabel"]) ?? "",
            vipExpireTime: AnimeJSON.string(dict, ["vipExpireTime"]) ?? "",
            redeemTargetCoins: AnimeJSON.int(dict, ["redeemTargetCoins"]) ?? 0,
            redeemTargetLabel: AnimeJSON.string(dict, ["redeemTargetLabel"]) ?? "",
            todaySigned: AnimeJSON.bool(dict["todaySigned"]),
            currentSignDays: AnimeJSON.int(dict, ["currentSignDays"]) ?? 0,
            continuousSignDays: AnimeJSON.int(dict, ["continuousSignDays"]) ?? 0,
            viewCredit: AnimeJSON.int(dict, ["viewCredit"]) ?? 0,
            tasks: rawTasks.compactMap(AnimeTask.init(json:))
        )
    }

    func fetchWalletInfo() async throws -> AnimeWalletInfo {
        let envelope = try await callEnvelope(
            path: "/api/v1/app/client/vipCenter/wallet/info",
            params: [:],
            attachAuth: true,
            allowAuthRecovery: true
        )
        try ensureBusinessSuccess(envelope)
        guard let dict = envelope.data as? [String: Any] else {
            throw AnimeZhuqueError.invalidResponse
        }
        return AnimeWalletInfo(json: dict)
    }

    func fetchSignInCalendar() async throws -> AnimeSignInCalendar {
        let envelope = try await callEnvelope(
            path: "/api/v1/app/client/vipCenter/signIn/calendar",
            params: [:],
            attachAuth: true,
            allowAuthRecovery: true
        )
        try ensureBusinessSuccess(envelope)
        guard let dict = envelope.data as? [String: Any] else {
            throw AnimeZhuqueError.invalidResponse
        }
        return AnimeSignInCalendar(json: dict)
    }

    func fetchSignInRewardPreview() async throws -> AnimeSignInCalendar {
        let envelope = try await callEnvelope(
            path: "/api/v1/app/client/vipCenter/signIn/rewardPreview",
            params: [:],
            attachAuth: true,
            allowAuthRecovery: false
        )
        try ensureBusinessSuccess(envelope)
        guard let dict = envelope.data as? [String: Any] else {
            throw AnimeZhuqueError.invalidResponse
        }
        return AnimeSignInCalendar(json: dict)
    }

    func signIn() async throws -> AnimeSignInResult {
        let envelope = try await callEnvelope(
            path: "/api/v1/app/client/vipCenter/task/signIn",
            params: [:],
            attachAuth: true,
            allowAuthRecovery: true
        )
        try ensureBusinessSuccess(envelope)
        guard let dict = envelope.data as? [String: Any] else {
            throw AnimeZhuqueError.invalidResponse
        }
        let result = AnimeSignInResult(json: dict)
        if !result.success {
            let msg = result.message.isEmpty ? envelope.message : result.message
            throw AnimeClientError.serverError(code: envelope.code, message: msg)
        }
        return result
    }

    func completeTask(taskId: String?, taskCode: String?, nonce: String? = nil) async throws -> AnimeTaskCompleteResult {
        var params = [String: Any]()
        if let taskId, !taskId.isEmpty { params["taskId"] = taskId }
        if let taskCode, !taskCode.isEmpty { params["taskCode"] = taskCode }
        if let nonce, !nonce.isEmpty { params["nonce"] = nonce }
        let envelope = try await callEnvelope(
            path: "/api/v1/app/client/vipCenter/task/complete",
            params: params,
            attachAuth: true,
            allowAuthRecovery: true
        )
        try ensureBusinessSuccess(envelope)
        guard let dict = envelope.data as? [String: Any] else {
            throw AnimeZhuqueError.invalidResponse
        }
        let result = AnimeTaskCompleteResult(json: dict)
        if !result.success {
            let msg = result.message.isEmpty ? envelope.message : result.message
            throw AnimeClientError.serverError(code: envelope.code, message: msg)
        }
        return result
    }

    /// 供诊断页只读查看原始解密 JSON。
    func probeRaw(path: String, params: [String: Any] = [:], attachAuth: Bool = true) async throws -> String {
        let envelope = try await callEnvelope(
            path: path,
            params: params,
            attachAuth: attachAuth,
            allowAuthRecovery: attachAuth
        )
        return envelope.raw
    }

    /// 对游客可访问但登录后带会员/账号态的接口使用：优先携带 token（必要时尝试续签），
    /// 若 token 无效且续签失败则自动退回匿名请求，避免过期登录态中断播放/浏览/弹幕/评论。
    func callEnvelopeOptionalAuth(
        path: String,
        params: [String: Any]
    ) async throws -> AnimeZhuqueEnvelope {
        guard hasUserToken || hasRefreshToken else {
            return try await callEnvelope(
                path: path,
                params: params,
                attachAuth: false,
                allowAuthRecovery: false
            )
        }
        do {
            return try await callEnvelope(
                path: path,
                params: params,
                attachAuth: true,
                allowAuthRecovery: true
            )
        } catch AnimeZhuqueError.authRequired {
            return try await callEnvelope(
                path: path,
                params: params,
                attachAuth: false,
                allowAuthRecovery: false
            )
        }
    }

    // MARK: - 寻址与 Bootstrap

    private func ensureBootstrap() async throws -> AnimeZhuqueCoordinator.BootstrapState {
        try await coordinator.bootstrap { [weak self] in
            guard let self else { throw AnimeZhuqueError.bootstrapFailed("客户端已释放") }
            return try await self.performBootstrap()
        }
    }

    private func performBootstrap() async throws -> AnimeZhuqueCoordinator.BootstrapState {
        let resolvedHosts = await resolveCandidateHosts()
        var candidates = [String]()
        var seen = Set<String>()
        for raw in resolvedHosts + fallbackHosts {
            let trimmed = raw.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            candidates.append(trimmed)
        }
        var lastError: Error = AnimeZhuqueError.bootstrapFailed("无可用节点")
        let tsMs = Int64(nowProvider().timeIntervalSince1970 * 1000)
        let nowSec = Int64(nowProvider().timeIntervalSince1970)
        for host in candidates {
            let urlString = "\(host)/api/v1/app/client/auth/bootstrap.jpg?appId=\(AnimeZhuqueCrypto.appId)&platform=android&sv=1&_t=\(tsMs)"
            guard let url = URL(string: urlString) else { continue }
            var request = URLRequest(url: url, timeoutInterval: 12)
            request.httpMethod = "GET"
            request.setValue("okhttp/4.12", forHTTPHeaderField: "User-Agent")
            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                    let status = (response as? HTTPURLResponse)?.statusCode ?? -1
                    lastError = AnimeZhuqueError.badStatus(status)
                    continue
                }
                let config = try AnimeZhuqueCrypto.decryptBootstrapConfig(jpeg: data, nowSeconds: nowSec)
                return AnimeZhuqueCoordinator.BootstrapState(apiHost: host, config: config)
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    private func resolveCandidateHosts() async -> [String] {
        for node in bootstrapNodes {
            let base = node.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
            guard let url = URL(string: "\(base)/api/v1/resolve?app_id=\(AnimeZhuqueCrypto.addressingAppId)") else {
                continue
            }
            var request = URLRequest(url: url, timeoutInterval: 8)
            request.httpMethod = "GET"
            request.setValue("okhttp/4.12", forHTTPHeaderField: "User-Agent")
            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { continue }
                let hosts = Self.extractPolyvisionHosts(from: data)
                if !hosts.isEmpty { return hosts }
            } catch {
                continue
            }
        }
        return []
    }

    static func extractPolyvisionHosts(from data: Data) -> [String] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = root["data"] as? [String: Any],
              let endpoints = payload["endpoints"] as? [String: Any],
              let list = endpoints["polyvision"] as? [[String: Any]] else {
            return []
        }
        var httpsHosts = [String]()
        var httpHosts = [String]()
        for item in list {
            let proto = (item["protocol"] as? String)?.lowercased() ?? ""
            let host = (item["host"] as? String) ?? (item["ip"] as? String) ?? ""
            guard !host.isEmpty else { continue }
            let port = AnimeJSON.int(item, ["port"])
            if proto == "https" {
                if let port, port != 443 {
                    httpsHosts.append("https://\(host):\(port)")
                } else {
                    httpsHosts.append("https://\(host)")
                }
            } else if proto == "http" {
                if let port, port != 80 {
                    httpHosts.append("http://\(host):\(port)")
                } else {
                    httpHosts.append("http://\(host)")
                }
            }
        }
        return httpsHosts + httpHosts
    }

    // MARK: - 请求管道

    func callEnvelope(
        path: String,
        params: [String: Any],
        attachAuth: Bool,
        allowAuthRecovery: Bool,
        rebootstrapRetried: Bool = false,
        legacyExchanged: Bool = false
    ) async throws -> AnimeZhuqueEnvelope {
        let state = try await ensureBootstrap()
        try Task.checkCancellation()
        guard let url = URL(string: state.apiHost + path) else {
            throw AnimeZhuqueError.invalidURL
        }
        let plainObject = params.isEmpty ? [:] : params
        let plainJSON = try JSONSerialization.data(withJSONObject: plainObject, options: [])
        let now = nowProvider()
        let nowSeconds = Int64(now.timeIntervalSince1970)
        let tsMs = String(Int64(now.timeIntervalSince1970 * 1000))
        let nonce = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let signature = AnimeZhuqueCrypto.signRequest(
            timestampMs: tsMs,
            nonce: nonce,
            signSecret: state.config.signSecret
        )
        let masterSecretData = Data(state.config.masterSecret.utf8)
        let encryptedBody = try AnimeEsdkV3.encryptV3(
            secret: masterSecretData,
            plaintext: plainJSON,
            nowSeconds: nowSeconds
        )

        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.httpBody = encryptedBody
        request.setValue(AnimeZhuqueCrypto.appId, forHTTPHeaderField: "X-App-Id")
        request.setValue("android", forHTTPHeaderField: "X-Platform")
        request.setValue(tsMs, forHTTPHeaderField: "X-Timestamp")
        request.setValue(nonce, forHTTPHeaderField: "X-Nonce")
        request.setValue(signature, forHTTPHeaderField: "X-Signature")
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.setValue("okhttp/4.12", forHTTPHeaderField: "User-Agent")
        if attachAuth, let token = tokenStore.accessToken, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let urlError as URLError where urlError.code == .cancelled {
            throw CancellationError()
        } catch {
            throw AnimeZhuqueError.network(error)
        }

        guard let http = response as? HTTPURLResponse else {
            throw AnimeZhuqueError.badStatus(-1)
        }

        let isEncrypted = Self.headerValue("x-encrypted", in: http) != nil
        let plainData: Data
        if isEncrypted {
            do {
                plainData = try AnimeEsdkV3.decryptV3(secret: masterSecretData, payload: data)
            } catch {
                if !rebootstrapRetried {
                    await coordinator.invalidateBootstrap()
                    return try await callEnvelope(
                        path: path,
                        params: params,
                        attachAuth: attachAuth,
                        allowAuthRecovery: allowAuthRecovery,
                        rebootstrapRetried: true,
                        legacyExchanged: legacyExchanged
                    )
                }
                throw error
            }
        } else {
            plainData = data
        }

        let rawText = String(data: plainData, encoding: .utf8) ?? ""
        let jsonObject = (try? JSONSerialization.jsonObject(with: plainData)) as? [String: Any]
        let code = jsonObject.flatMap { AnimeJSON.int($0, ["code"]) } ?? http.statusCode
        let successFlag = jsonObject?["success"].map { AnimeJSON.bool($0) }
        let message = jsonObject.flatMap { AnimeJSON.string($0, ["msg", "message"]) } ?? ""
        let payload = jsonObject?["data"] ?? NSNull()

        let isAuthFailure = (http.statusCode == 401 || code == 4012 || code == 4013)
        if attachAuth && allowAuthRecovery && isAuthFailure {
            if hasRefreshToken {
                let refreshed = await refreshSessionCoalesced()
                if refreshed {
                    return try await callEnvelope(
                        path: path,
                        params: params,
                        attachAuth: true,
                        allowAuthRecovery: false,
                        rebootstrapRetried: rebootstrapRetried,
                        legacyExchanged: legacyExchanged
                    )
                }
            } else if !legacyExchanged,
                      let legacy = legacyTokenProvider()?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !legacy.isEmpty {
                let exchanged = await exchangeLegacyTokenCoalesced(legacy)
                if exchanged {
                    return try await callEnvelope(
                        path: path,
                        params: params,
                        attachAuth: true,
                        allowAuthRecovery: false,
                        rebootstrapRetried: rebootstrapRetried,
                        legacyExchanged: true
                    )
                }
            }
            tokenStore.clearTokens()
            throw AnimeZhuqueError.authRequired
        }

        if attachAuth && isAuthFailure {
            tokenStore.clearTokens()
            throw AnimeZhuqueError.authRequired
        }

        return AnimeZhuqueEnvelope(
            httpStatus: http.statusCode,
            code: code,
            success: successFlag,
            message: message,
            data: payload,
            raw: rawText
        )
    }

    func ensureBusinessSuccess(_ envelope: AnimeZhuqueEnvelope) throws {
        if envelope.httpStatus == 200 && (envelope.code == 200 || envelope.code == 0) && envelope.success != false {
            return
        }
        if !envelope.message.isEmpty {
            throw AnimeClientError.serverError(code: envelope.code, message: envelope.message)
        }
        if envelope.httpStatus != 200 {
            throw AnimeZhuqueError.badStatus(envelope.httpStatus)
        }
        throw AnimeClientError.serverError(code: envelope.code, message: envelope.message)
    }

    private static func headerValue(_ name: String, in response: HTTPURLResponse) -> String? {
        let target = name.lowercased()
        for (key, value) in response.allHeaderFields {
            if String(describing: key).lowercased() == target {
                let text = String(describing: value).trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? nil : text
            }
        }
        return nil
    }
}
