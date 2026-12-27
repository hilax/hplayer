import Foundation

/// 最近播放记录和续播位置。直接地址（本地视频、网络地址）和 115 文件都会记下来；
/// 磁力资源的记录在 MagnetHistoryStore 里。
final class RecentStore: ObservableObject {
    static let shared = RecentStore()

    @Published private(set) var items: [RecentItem] = [] {
        didSet { rebuildIndex() }
    }
    /// key(of:) → 记录。选集网格每一格都要查进度：以前每格都把 30 条记录挨个算 key（还要解析 URL），
    /// 一两百集的网格每次重画都要做几千次，切换选集、正序倒序时会卡；现在记录一变就建一次索引。
    private var byKey: [String: RecentItem] = [:]
    /// 标题 → 最近一次的记录（动漫单集按标题查）
    private var byTitle: [String: RecentItem] = [:]

    private let defaults: UserDefaults
    private let storageKey = "hplayer.recent"
    private let limit = 30
    private var animeOwner: Int?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
        rebuildIndex()
    }

    private func rebuildIndex() {
        var keys: [String: RecentItem] = [:]
        var titles: [String: RecentItem] = [:]
        keys.reserveCapacity(items.count)
        titles.reserveCapacity(items.count)
        // items 按最近播放排序：同一个 key / 标题只留最前面那条
        for item in items {
            let key = Self.key(of: item)
            if keys[key] == nil { keys[key] = item }
            if titles[item.title] == nil { titles[item.title] = item }
        }
        byKey = keys
        byTitle = titles
    }

    /// 按 key(of:) 的格式直接查一条记录（例如「p115|提取码」「file|文件名」）
    func item(forKey key: String) -> RecentItem? {
        byKey[key]
    }

    func selectAnimeAccount(_ owner: Int?) {
        // 切换账号时只收起旧账号的记录。保留离线进度，重新登录时仍可续看。
        func archiveKey(_ id: Int) -> String { "hplayer.recent.anime.\(id)" }
        var visible = items
        for id in Set(items.compactMap(\.animeOwner)) where id != owner {
            let hidden = visible.filter { $0.animeOwner == id }
            if let data = try? JSONEncoder().encode(hidden) {
                defaults.set(data, forKey: archiveKey(id))
            }
            visible.removeAll { $0.animeOwner == id }
        }
        if let owner, owner != animeOwner, let data = defaults.data(forKey: archiveKey(owner)),
           let restored = try? JSONDecoder().decode([RecentItem].self, from: data) {
            let existing = Set(visible.map(Self.key(of:)))
            visible += restored.filter { $0.animeOwner == owner && !existing.contains(Self.key(of: $0)) }
            visible.sort { $0.playedAt > $1.playedAt }
            defaults.removeObject(forKey: archiveKey(owner))
        }
        animeOwner = owner
        guard visible != items else { return }
        items = Array(visible.prefix(limit))
        save()
    }

    private func sameAnime(_ item: RecentItem, videoID: String, client: AnimeZhuqueClient) -> Bool {
        guard let id = item.animeId else { return false }
        return String(id) == videoID || client.cachedMappedV1Id(for: id) == videoID
    }

    func latestAnime(id: Int, client: AnimeZhuqueClient = .shared) -> RecentItem? {
        let videoID = client.cachedMappedV1Id(for: id) ?? String(id)
        return items.first { sameAnime($0, videoID: videoID, client: client) }
    }

    func mergeAnimeHistory(_ rows: [AnimeHistoryRow], owner: Int, client: AnimeZhuqueClient) {
        guard owner == animeOwner else { return }
        var merged = items
        for row in rows {
            let point = row.point
            guard let id = Int(point.videoID) else { continue }
            let index = merged.firstIndex {
                sameAnime($0, videoID: point.videoID, client: client) && $0.animeRef?.inferredEpisodeNum == point.episode
            }
            if let index, merged[index].playedAt >= point.date { continue }
            var entry = index.map { merged[$0] } ?? RecentItem(
                id: UUID().uuidString, title: "\(row.name) \(row.part)", url: "", playedAt: point.date
            )
            entry.animeId = entry.animeId ?? id
            entry.animeOwner = owner
            entry.animeEpisodeNum = point.episode
            entry.animePlay = entry.animePlay ?? point.source
            entry.animePart = entry.animePart ?? row.part
            entry.playedAt = point.date
            entry.finished = point.finished
            entry.position = point.finished ? nil : Double(point.positionMS) / 1000
            entry.duration = point.finished ? nil : Double(point.durationMS) / 1000
            if let index { merged[index] = entry } else { merged.append(entry) }
        }
        let result = Array(merged.sorted { $0.playedAt > $1.playedAt }.prefix(limit))
        guard result != items else { return }
        items = result
        save()
    }

    private func matchedItem(for source: PlaybackSource) -> RecentItem? {
        if let exact = byKey[Self.key(for: source)] { return exact }
        guard case .anime(let ref) = source, let number = ref.inferredEpisodeNum else { return nil }
        let client = AnimeZhuqueClient.shared
        let id = client.cachedMappedV1Id(for: ref.animeId) ?? String(ref.animeId)
        return items.first { $0.animeOwner != nil && sameAnime($0, videoID: id, client: client)
            && $0.animeRef?.inferredEpisodeNum == number }
    }

    /// 开始播放时调用：新建或刷新记录并移到最前面，保留已有的观看位置
    func record(_ source: PlaybackSource) {
        let key = Self.key(for: source)
        var entry = matchedItem(for: source)
        // 老版本的动漫记录按带签名的流地址存，升级后按标题认领回来，续播位置和「已看完」不丢。
        if entry == nil, case .anime(let ref) = source {
            entry = items.first { $0.animeRef == nil && $0.isAnime && $0.title == ref.episodeTitle }
        }
        var updated = entry ?? RecentItem(
            id: UUID().uuidString,
            title: source.title,
            url: "",
            playedAt: Date()
        )
        updated.title = source.title
        updated.playedAt = Date()
        switch source {
        case .direct(_, let url), .online(_, let url, _, _, _):
            updated.url = url.absoluteString
            updated.pickCode = nil
        case .p115(_, let pickCode):
            updated.url = ""
            updated.pickCode = pickCode
        case .anime(let ref):
            updated.url = ""
            updated.pickCode = nil
            updated.animeId = ref.animeId
            updated.animePlay = ref.play
            updated.animeRoute = ref.routeIndex
            updated.animePart = ref.part
            updated.animeEpisodeNum = ref.episodeNum
            updated.animeOwner = animeOwner
        case .juzhi(let ref):
            updated.url = ref.recordURL
            updated.pickCode = nil
        case .jable(let ref):
            updated.url = ref.recordURL
            updated.pickCode = nil
        case .missav(let ref):
            updated.url = ref.recordURL
            updated.pickCode = nil
        }
        // 认领来的旧记录 id 相同但 key 不同，两个条件都要清，否则会留下重复的一条。
        items.removeAll { Self.key(of: $0) == key || $0.id == updated.id }
        items.insert(updated, at: 0)
        if items.count > limit {
            items = Array(items.prefix(limit))
        }
        save()
    }

    /// 兼容旧接口
    func add(title: String, url: URL) {
        record(.direct(title: title, url: url))
    }

    func animeEpisode(_ ref: AnimeEpisodeRef) -> RecentItem? {
        matchedItem(for: .anime(ref)) ?? animeEpisode(title: ref.episodeTitle)
    }

    func position(for source: PlaybackSource) -> Double? {
        matchedItem(for: source)?.position
    }

    /// 看到的比例（有续播位置时才有），播放页的选集里画成进度条
    func progress(for source: PlaybackSource) -> Double? {
        matchedItem(for: source)?.progress
    }

    /// 动漫单集记录。解析出的流地址带时效签名，每次解析都不一样，用 URL 做 key 必然查不到，
    /// 所以按稳定标题「番剧名 第XX集」匹配。items 已按最近播放排序，first 就是最近一次。
    func animeEpisode(title: String) -> RecentItem? {
        byTitle[title]
    }

    /// 刚开头或快看完时不记位置，下次从头播放
    func savePosition(for source: PlaybackSource, seconds: Double, duration: Double) {
        guard seconds.isFinite, duration.isFinite, duration > 0 else { return }
        let key = Self.key(for: source)
        guard let index = items.firstIndex(where: { Self.key(of: $0) == key }) else { return }
        var entry = items[index]
        if seconds < 10 || seconds > duration - 30 || seconds / duration > 0.95 {
            // 片尾判定为看完，单独留标记；开头就退出不算看完。
            let reachedEnd = seconds > duration - 30 || seconds / duration > 0.95
            if reachedEnd { entry.finished = true }
            guard entry.position != nil || reachedEnd else { return }
            entry.position = nil
            entry.duration = nil
        } else {
            if let old = entry.position, abs(old - seconds) < 1, entry.duration == duration { return }
            entry.position = seconds
            entry.duration = duration
        }
        if entry.animeRef != nil {
            entry.playedAt = Date()
            if entry.position != nil { entry.finished = false }
        }
        items[index] = entry
        save()
    }

    /// 把记录还原成播放源。本地文件在重装后路径会变，按文件名到媒体目录里再找一次。
    func source(for item: RecentItem, localDirectory: URL? = nil) -> PlaybackSource? {
        // 动漫按集数坐标还原，打开时重新解析；记录里那个签名地址早就过期了。
        if let ref = item.animeRef {
            return .anime(ref)
        }
        if let pickCode = item.pickCode, !pickCode.isEmpty {
            return .p115(title: item.title, pickCode: pickCode)
        }
        if let ref = item.juzhiRef {
            return .juzhi(ref)
        }
        if let ref = item.jableRef {
            return .jable(ref)
        }
        if let ref = item.missavRef {
            return .missav(ref)
        }
        guard let url = URL(string: item.url) else { return nil }
        if item.isAnime {
            return .online(title: item.title, url: url, headers: ["User-Agent": ""])
        }
        if url.isFileURL, !FileManager.default.fileExists(atPath: url.path), let localDirectory {
            let moved = localDirectory.appendingPathComponent(url.lastPathComponent)
            guard FileManager.default.fileExists(atPath: moved.path) else { return nil }
            return .direct(title: item.title, url: moved)
        }
        return .direct(title: item.title, url: url)
    }

    func remove(_ item: RecentItem) {
        items.removeAll { $0.id == item.id }
        save()
    }

    /// 网盘里的视频被删除后，清掉它们的续播记录
    func removeCloud(pickCodes: Set<String>) {
        guard !pickCodes.isEmpty else { return }
        let before = items.count
        items.removeAll { item in
            guard let code = item.pickCode, !code.isEmpty else { return false }
            return pickCodes.contains(code)
        }
        if items.count != before { save() }
    }

    func remove(at offsets: IndexSet) {
        items.remove(atOffsets: offsets)
        save()
    }

    func clear() {
        items = []
        save()
    }

    /// 同一个视频只留一条：115 按 pickCode，动漫按集数坐标，本地文件按文件名，网络地址按完整地址
    static func key(for source: PlaybackSource) -> String {
        switch source {
        case .p115(_, let pickCode):
            return "p115|\(pickCode)"
        case .anime(let ref):
            return ref.id
        case .juzhi(let ref):
            return ref.id
        case .jable(let ref):
            return "url|\(ref.recordURL)"
        case .missav(let ref):
            return "url|\(ref.recordURL)"
        case .direct(_, let url), .online(_, let url, _, _, _):
            return url.isFileURL ? "file|\(url.lastPathComponent)" : "url|\(url.absoluteString)"
        }
    }

    static func key(of item: RecentItem) -> String {
        if let ref = item.animeRef { return ref.id }
        if let ref = item.juzhiRef { return ref.id }
        if let ref = item.jableRef { return "url|\(ref.recordURL)" }
        if let ref = item.missavRef { return "url|\(ref.recordURL)" }
        if let pickCode = item.pickCode, !pickCode.isEmpty { return "p115|\(pickCode)" }
        guard let url = URL(string: item.url) else { return "url|\(item.url)" }
        return url.isFileURL ? "file|\(url.lastPathComponent)" : "url|\(url.absoluteString)"
    }

    private func load() {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([RecentItem].self, from: data) else {
            return
        }
        items = decoded.filter { !$0.url.hasPrefix("hpdrama://") }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        defaults.set(data, forKey: storageKey)
    }
}
