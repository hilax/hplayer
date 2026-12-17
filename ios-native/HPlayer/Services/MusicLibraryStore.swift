import CryptoKit
import Foundation

/// 音乐库记住的 115 扫描来源目录，方便一键重新扫描同步新增曲目。
struct MusicSavedFolder: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let name: String
}

/// 音乐库曲目排序方式。
enum MusicSortOrder: String, CaseIterable, Identifiable {
    case defaultOrder
    case title
    case artist
    case sizeDescending
    case recentlyAdded

    var id: String { rawValue }

    var title: String {
        switch self {
        case .defaultOrder: return "默认顺序"
        case .title: return "曲名 A-Z"
        case .artist: return "歌手 A-Z"
        case .sizeDescending: return "音质体积优先"
        case .recentlyAdded: return "最新入库"
        }
    }
}

/// 115 无损音乐库持久化存储：按 115 账号编号隔离，采用 Application Support 下的独立 JSON 落盘。
@MainActor
final class MusicLibraryStore: ObservableObject {
    static let shared = MusicLibraryStore(directory: InterfacePreview.active
        ? FileManager.default.temporaryDirectory.appendingPathComponent("InterfaceCatalogMusic", isDirectory: true)
        : nil)

    private struct Snapshot: Codable {
        var tracks: [MusicTrack]
        var favorites: Set<String>
        var recentPickCodes: [String]
        var scannedFolders: [MusicSavedFolder]
    }

    @Published private(set) var accountID: String?
    @Published private(set) var tracks: [MusicTrack] = []
    @Published private(set) var favorites: Set<String> = []
    @Published private(set) var recentPickCodes: [String] = []
    @Published private(set) var scannedFolders: [MusicSavedFolder] = []
    @Published private(set) var revision: Int = 0

    private let baseDirectory: URL
    private var pickCodeIndex: [String: Int] = [:]
    private var saveTask: Task<Void, Never>?
    private static let ioQueue = DispatchQueue(label: "app.hplayer.music.library.io", qos: .utility)

    init(directory: URL? = nil) {
        if let directory {
            self.baseDirectory = directory
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.baseDirectory = support.appendingPathComponent("HPlayerMusic", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: self.baseDirectory, withIntermediateDirectories: true)
    }

    // MARK: 账号切换与加载

    func selectAccount(_ newAccountID: String?) {
        let normalized = newAccountID.flatMap { $0.isEmpty ? nil : $0 }
        guard accountID != normalized else { return }
        flush()
        accountID = normalized
        tracks = []
        favorites = []
        recentPickCodes = []
        scannedFolders = []
        pickCodeIndex = [:]

        guard let normalized else {
            revision += 1
            return
        }
        Self.ioQueue.sync {}
        let url = fileURL(for: normalized)
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(Snapshot.self, from: data) {
            tracks = decoded.tracks
            favorites = decoded.favorites
            recentPickCodes = decoded.recentPickCodes
            scannedFolders = decoded.scannedFolders
            rebuildIndex()
        }
        revision += 1
    }

    // MARK: 统计与聚合

    var losslessCount: Int {
        tracks.reduce(0) { $0 + ($1.isLossless ? 1 : 0) }
    }

    var totalSizeBytes: Int {
        tracks.reduce(0) { $0 + max(0, $1.size) }
    }

    var favoriteTracks: [MusicTrack] {
        tracks.filter { favorites.contains($0.pickCode) }
    }

    var recentTracks: [MusicTrack] {
        recentPickCodes.compactMap { track(for: $0) }
    }

    var albums: [MusicAlbumGroup] {
        var grouped: [String: [MusicTrack]] = [:]
        var order: [String] = []
        for track in tracks {
            let key = track.albumGroupID
            if grouped[key] == nil { order.append(key) }
            grouped[key, default: []].append(track)
        }
        return order.compactMap { key -> MusicAlbumGroup? in
            guard let list = grouped[key], let first = list.first else { return nil }
            let sorted = list.sorted { lhs, rhs in
                switch (lhs.trackNumber, rhs.trackNumber) {
                case let (a?, b?) where a != b: return a < b
                case (.some, .none): return true
                case (.none, .some): return false
                default: return lhs.fileName.localizedStandardCompare(rhs.fileName) == .orderedAscending
                }
            }
            let artwork = sorted.compactMap(\.artworkURL).first(where: { !$0.isEmpty })
            let artistName = sorted.first(where: { !$0.artist.isEmpty })?.artist ?? first.displayArtist
            return MusicAlbumGroup(
                id: key,
                title: first.displayAlbum,
                artist: artistName,
                artworkURL: artwork,
                tracks: sorted
            )
        }
        .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    var artists: [MusicArtistGroup] {
        var grouped: [String: [MusicTrack]] = [:]
        for track in tracks {
            let key = track.displayArtist
            grouped[key, default: []].append(track)
        }
        return grouped.map { name, list in
            let albumKeys = Set(list.map(\.albumGroupID))
            let artwork = list.compactMap(\.artworkURL).first(where: { !$0.isEmpty })
            let sorted = list.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            return MusicArtistGroup(
                id: name.lowercased(),
                name: name,
                artworkURL: artwork,
                tracks: sorted,
                albumCount: albumKeys.count
            )
        }
        .sorted { lhs, rhs in
            if lhs.name == "未知歌手" { return false }
            if rhs.name == "未知歌手" { return true }
            if lhs.tracks.count != rhs.tracks.count { return lhs.tracks.count > rhs.tracks.count }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    func track(for pickCode: String) -> MusicTrack? {
        guard let idx = pickCodeIndex[pickCode], idx < tracks.count, tracks[idx].pickCode == pickCode else {
            return tracks.first { $0.pickCode == pickCode }
        }
        return tracks[idx]
    }

    func contains(pickCode: String) -> Bool {
        pickCodeIndex[pickCode] != nil
    }

    func isFavorite(_ pickCode: String) -> Bool {
        favorites.contains(pickCode)
    }

    func filteredTracks(query: String, sort: MusicSortOrder, onlyFavorites: Bool = false) -> [MusicTrack] {
        let base = onlyFavorites ? favoriteTracks : tracks
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matched: [MusicTrack]
        if keyword.isEmpty {
            matched = base
        } else {
            matched = base.filter { track in
                track.title.localizedCaseInsensitiveContains(keyword)
                    || track.artist.localizedCaseInsensitiveContains(keyword)
                    || track.album.localizedCaseInsensitiveContains(keyword)
                    || track.folderName.localizedCaseInsensitiveContains(keyword)
                    || track.formatBadge.localizedCaseInsensitiveContains(keyword)
            }
        }
        switch sort {
        case .defaultOrder:
            return matched
        case .title:
            return matched.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .artist:
            return matched.sorted { lhs, rhs in
                let order = lhs.displayArtist.localizedStandardCompare(rhs.displayArtist)
                if order == .orderedSame {
                    return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
                }
                return order == .orderedAscending
            }
        case .sizeDescending:
            return matched.sorted { lhs, rhs in
                if lhs.isLossless != rhs.isLossless { return lhs.isLossless }
                if lhs.size != rhs.size { return lhs.size > rhs.size }
                return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
            }
        case .recentlyAdded:
            return Array(matched.reversed())
        }
    }

    // MARK: 增删改与元数据写回

    /// 增量合并新扫描或手动加入的曲目，保留已匹配的封面、播放时长、实时音频规格与内嵌标签。
    @discardableResult
    func upsert(_ incoming: [MusicTrack], replacingFolders folders: [MusicSavedFolder]? = nil) -> Int {
        guard accountID != nil else { return 0 }
        var addedCount = 0
        var changed = false

        for item in incoming where !item.pickCode.isEmpty {
            if let index = pickCodeIndex[item.pickCode], index < tracks.count, tracks[index].pickCode == item.pickCode {
                var merged = tracks[index]
                merged.fileName = item.fileName
                if !item.folderName.isEmpty { merged.folderName = item.folderName }
                if let lrc = item.lrcPickCode, !lrc.isEmpty { merged.lrcPickCode = lrc }
                if merged.artworkURL == nil, let art = item.artworkURL { merged.artworkURL = art }
                if merged.duration == nil, let dur = item.duration { merged.duration = dur }
                if merged.audioSpec == nil, let spec = item.audioSpec { merged.audioSpec = spec }
                if merged != tracks[index] {
                    tracks[index] = merged
                    changed = true
                }
            } else {
                pickCodeIndex[item.pickCode] = tracks.count
                tracks.append(item)
                addedCount += 1
                changed = true
            }
        }

        if let folders, !folders.isEmpty {
            var existing = scannedFolders
            for folder in folders where !existing.contains(where: { $0.id == folder.id }) {
                existing.append(folder)
                changed = true
            }
            scannedFolders = existing
        }

        if changed {
            revision += 1
            scheduleSave()
        }
        return addedCount
    }

    /// 从网盘直接播放的歌曲可能尚未入库，收藏时一并保存曲目，否则「喜欢」里找不到。
    func toggleFavorite(track: MusicTrack) {
        if !contains(pickCode: track.id) { upsert([track]) }
        toggleFavorite(track.id)
    }

    func toggleFavorite(_ pickCode: String) {
        guard accountID != nil, !pickCode.isEmpty else { return }
        if favorites.contains(pickCode) {
            favorites.remove(pickCode)
        } else {
            favorites.insert(pickCode)
        }
        revision += 1
        scheduleSave()
    }

    func recordRecentPlay(_ pickCode: String) {
        guard accountID != nil, !pickCode.isEmpty else { return }
        recentPickCodes.removeAll { $0 == pickCode }
        recentPickCodes.insert(pickCode, at: 0)
        if recentPickCodes.count > 40 {
            recentPickCodes = Array(recentPickCodes.prefix(40))
        }
        scheduleSave()
    }

    func clearRecentPlays() {
        recentPickCodes.removeAll()
        scheduleSave()
    }

    /// 播放过程中 mpv 解析出内嵌音频标签、时长和真实采样率/位深后写回曲库。
    func updatePlaybackMetadata(
        pickCode: String,
        title: String? = nil,
        artist: String? = nil,
        album: String? = nil,
        duration: Double? = nil,
        spec: MusicAudioSpec? = nil
    ) {
        guard let index = pickCodeIndex[pickCode], index < tracks.count, tracks[index].pickCode == pickCode else { return }
        var track = tracks[index]
        var changed = false
        if let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty, track.title != title {
            track.title = title
            changed = true
        }
        if let artist = artist?.trimmingCharacters(in: .whitespacesAndNewlines), !artist.isEmpty, track.artist != artist {
            track.artist = artist
            changed = true
        }
        if let album = album?.trimmingCharacters(in: .whitespacesAndNewlines), !album.isEmpty, track.album != album {
            track.album = album
            changed = true
        }
        if let duration, duration.isFinite, duration > 1, abs((track.duration ?? 0) - duration) > 0.5 {
            track.duration = duration
            changed = true
        }
        if let spec, track.audioSpec != spec {
            track.audioSpec = spec
            changed = true
        }
        guard changed else { return }
        tracks[index] = track
        revision += 1
        scheduleSave()
    }

    /// 批量给同一张专辑的曲目同步刮削到的高清封面，减少重复网络请求。
    func applyArtwork(_ urlString: String, toTrackPickCode pickCode: String, propagateToAlbum: Bool = true) {
        guard !urlString.isEmpty, let index = pickCodeIndex[pickCode], index < tracks.count else { return }
        let targetAlbumID = tracks[index].albumGroupID
        var changed = false
        if tracks[index].artworkURL != urlString {
            tracks[index].artworkURL = urlString
            changed = true
        }
        if propagateToAlbum, tracks[index].displayAlbum != "未知专辑" {
            for i in tracks.indices where tracks[i].albumGroupID == targetAlbumID && (tracks[i].artworkURL?.isEmpty ?? true) {
                tracks[i].artworkURL = urlString
                changed = true
            }
        }
        if changed {
            revision += 1
            scheduleSave()
        }
    }

    func remove(pickCodes: Set<String>) {
        guard !pickCodes.isEmpty else { return }
        let before = tracks.count
        tracks.removeAll { pickCodes.contains($0.pickCode) }
        favorites.subtract(pickCodes)
        recentPickCodes.removeAll { pickCodes.contains($0) }
        guard tracks.count != before else { return }
        rebuildIndex()
        revision += 1
        scheduleSave()
    }

    func clearLibrary() {
        tracks = []
        favorites = []
        recentPickCodes = []
        scannedFolders = []
        pickCodeIndex = [:]
        revision += 1
        flush()
    }

    // MARK: 磁盘持久化

    private func rebuildIndex() {
        pickCodeIndex = Dictionary(
            tracks.enumerated().map { ($0.element.pickCode, $0.offset) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    private func fileURL(for accountID: String) -> URL {
        let digest = SHA256.hash(data: Data(accountID.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
        return baseDirectory.appendingPathComponent("library-\(digest).json")
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    func flush() {
        saveTask?.cancel()
        saveTask = nil
        guard let accountID else { return }
        let snapshot = Snapshot(
            tracks: tracks,
            favorites: favorites,
            recentPickCodes: recentPickCodes,
            scannedFolders: scannedFolders
        )
        let destination = fileURL(for: accountID)
        Self.ioQueue.async {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? data.write(to: destination, options: .atomic)
        }
    }
}
