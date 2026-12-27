import Foundation

/// 服务端按番剧保存最后一次观看。传输使用毫秒，播放器和 RecentStore 使用秒。
struct AnimeHistoryPoint: Codable, Equatable {
    let videoID: String
    let episode: Int
    let source: String
    let positionMS: Int64
    let durationMS: Int64
    let playedMS: Int64
    let finished: Bool

    init?(context: AnimeV1PlaybackContext, seconds: Double, duration: Double, ended: Bool, now: Int64) {
        guard !context.videoId.isEmpty, context.episodeNum > 0, !context.code.isEmpty,
              seconds.isFinite, seconds > 0, duration.isFinite, duration > 0, duration < 1e9 else { return nil }
        videoID = context.videoId
        episode = context.episodeNum
        source = context.code
        finished = ended || seconds >= duration - 1
        durationMS = Int64((duration * 1000).rounded())
        positionMS = finished ? durationMS : Int64((min(seconds, duration) * 1000).rounded())
        playedMS = now
    }

    init?(json: [String: Any]) {
        guard let id = AnimeJSON.string(json, ["videoId"]), let number = Int(id), number > 0,
              let code = AnimeJSON.string(json, ["videoSource"]),
              let ep = AnimeJSON.int(json, ["episodeNum"]), ep > 0,
              let ms = AnimeJSON.int(json, ["playProgress"]), ms >= 0,
              let total = AnimeJSON.int(json, ["totalDuration"]), total > 0 else { return nil }
        let last = AnimeJSON.int(json, ["lastPlayTime"]) ?? 0
        let timestamp = last > 0 ? last : AnimeJSON.int(json, ["updatedAt"]) ?? 0
        guard timestamp > 0 else { return nil }
        videoID = id
        episode = ep
        source = code
        positionMS = Int64(min(ms, total))
        durationMS = Int64(total)
        playedMS = Int64(timestamp < 10_000_000_000 ? timestamp * 1000 : timestamp)
        finished = AnimeJSON.int(json, ["playStatus"]) == 3 || ms >= total
    }

    var date: Date { Date(timeIntervalSince1970: Double(playedMS) / 1000) }

    func payload(deviceID: String) -> [String: Any] {
        [
            "videoId": videoID, "episodeNum": episode, "videoSource": source,
            "playProgress": positionMS, "playDuration": positionMS, "totalDuration": durationMS,
            "lastPlayTime": playedMS, "playStatus": finished ? 3 : 1,
            "deviceId": deviceID, "platform": "ios", "reportSource": "app",
            "appVersion": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        ]
    }
}

struct AnimeHistoryRow {
    let point: AnimeHistoryPoint
    let name: String
    let part: String

    init?(json: [String: Any]) {
        guard let point = AnimeHistoryPoint(json: json),
              let name = AnimeJSON.string(json, ["videoName", "playerName"]) else { return nil }
        self.point = point
        self.name = name
        part = AnimeJSON.string(json, ["episodeName"]) ?? "第\(point.episode)集"
    }
}

extension AnimeZhuqueClient {
    func fetchAnimeHistory() async throws -> [AnimeHistoryRow] {
        guard hasUserToken else { throw AnimeZhuqueError.authRequired }
        let envelope = try await callEnvelope(
            path: "/api/v1/app/client/history/list",
            params: ["pageIndex": 1, "pageSize": 30, "distinctVideo": true, "seriesMerge": 0],
            attachAuth: true, allowAuthRecovery: true
        )
        try ensureBusinessSuccess(envelope)
        guard let data = envelope.data as? [String: Any],
              let rows = data["playHistorys"] as? [[String: Any]] else { throw AnimeZhuqueError.invalidResponse }
        return rows.compactMap(AnimeHistoryRow.init(json:))
    }

    func uploadAnimeHistory(_ point: AnimeHistoryPoint) async throws {
        guard hasUserToken else { throw AnimeZhuqueError.authRequired }
        let envelope = try await callEnvelope(
            path: "/api/v1/app/client/history/upload", params: point.payload(deviceID: historyDeviceID),
            attachAuth: true, allowAuthRecovery: true
        )
        try ensureBusinessSuccess(envelope)
    }
}

@MainActor
final class AnimeHistorySync {
    static let shared = AnimeHistorySync()
    private let client: AnimeZhuqueClient
    private let recent: RecentStore
    private let defaults: UserDefaults
    private var owner: Int?
    private var lastPull = Date.distantPast
    private var pull: Task<Void, Never>?
    private var push: Task<Void, Never>?
    private var pending: [String: AnimeHistoryPoint] = [:]

    init(client: AnimeZhuqueClient = .shared, recent: RecentStore = .shared, defaults: UserDefaults = .standard) {
        self.client = client
        self.recent = recent
        self.defaults = defaults
    }

    func selectAccount(_ id: Int?) {
        recent.selectAnimeAccount(id)
        guard id != owner else { return }
        pull?.cancel()
        push?.cancel()
        pull = nil
        push = nil
        lastPull = .distantPast
        owner = id
        pending = [:]
        if let id, let data = defaults.data(forKey: storageKey(id)) {
            pending = (try? JSONDecoder().decode([String: AnimeHistoryPoint].self, from: data)) ?? [:]
        }
    }

    private func storageKey(_ id: Int) -> String { "hplayer.anime.pending.\(id)" }

    private func persist(_ id: Int) {
        if pending.isEmpty { defaults.removeObject(forKey: storageKey(id)) }
        else { defaults.set(try? JSONEncoder().encode(pending), forKey: storageKey(id)) }
    }

    func refresh(force: Bool = false) async {
        guard let id = owner, client.hasUserToken else { return }
        if let pull { await pull.value; return }
        guard force || Date().timeIntervalSince(lastPull) > 20 else { return }
        let task = Task { @MainActor in
            defer {
                if !Task.isCancelled {
                    self.pull = nil
                    self.flush()
                }
            }
            guard let rows = try? await client.fetchAnimeHistory(), !Task.isCancelled, owner == id else { return }
            lastPull = Date()
            for row in rows {
                let key = row.point.videoID
                if let local = pending[key], row.point.playedMS >= local.playedMS { pending[key] = nil }
            }
            persist(id)
            recent.mergeAnimeHistory(rows.filter { pending[$0.point.videoID] == nil }, owner: id, client: client)
        }
        pull = task
        await task.value
    }

    func submit(_ point: AnimeHistoryPoint, account: Int) {
        guard owner == account, client.hasUserToken else { return }
        if let old = pending[point.videoID], old.playedMS > point.playedMS { return }
        pending[point.videoID] = point
        persist(account)
        flush()
    }

    // 串行上报。请求在途时同一部番只保留最新进度，断网时留到下次同步。
    private func flush() {
        guard let id = owner, pull == nil, push == nil, !pending.isEmpty else { return }
        push = Task { @MainActor in
            defer { if !Task.isCancelled { self.push = nil } }
            var failed = Set<String>()
            while !Task.isCancelled, owner == id,
                  let point = pending.values.filter({ !failed.contains($0.videoID) }).max(by: { $0.playedMS < $1.playedMS }) {
                do {
                    try await client.uploadAnimeHistory(point)
                    guard !Task.isCancelled, owner == id else { return }
                    if pending[point.videoID] == point { pending[point.videoID] = nil }
                    persist(id)
                } catch {
                    failed.insert(point.videoID)
                }
            }
        }
    }
}
