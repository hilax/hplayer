import Foundation

/// 115 无损音乐递归扫描器：与视频库扫描器完全解耦，支持多选文件夹或全盘扫描，
/// 边扫边增量写入音乐库，同时自动关联同目录下的同名 `.lrc` 歌词文件。
@MainActor
final class MusicCloudScanner: ObservableObject {
    static let shared = MusicCloudScanner()

    enum Phase: Equatable {
        case idle
        case running
        case completed
        case failed
        case cancelled
    }

    struct Progress: Equatable {
        var scannedFolders = 0
        var discoveredFolders = 0
        var discoveredTracks = 0
        var losslessTracks = 0
    }

    typealias FetchPage = @Sendable (String, Int) async throws -> Direct115FilePage

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var progress = Progress()
    @Published private(set) var currentFolderName = ""
    @Published private(set) var scopeName = ""
    @Published private(set) var lastError = ""
    @Published private(set) var matchingArtworks = false
    private var artworkMatchTask: Task<Void, Never>?

    private let minimumRequestInterval: TimeInterval
    private let maximumAttempts: Int
    private let retryBaseDelay: TimeInterval
    private var task: Task<Void, Never>?
    private var generation: UInt64 = 0

    init(
        minimumRequestInterval: TimeInterval = 0.45,
        maximumAttempts: Int = 3,
        retryBaseDelay: TimeInterval = 0.8
    ) {
        self.minimumRequestInterval = max(0, minimumRequestInterval)
        self.maximumAttempts = max(1, maximumAttempts)
        self.retryBaseDelay = max(0, retryBaseDelay)
    }

    var isRunning: Bool { phase == .running }

    func cancel() {
        generation &+= 1
        task?.cancel()
        task = nil
        if phase == .running {
            phase = .cancelled
        }
    }

    func reset() {
        cancel()
        artworkMatchTask?.cancel()
        artworkMatchTask = nil
        matchingArtworks = false
        phase = .idle
        progress = Progress()
        currentFolderName = ""
        scopeName = ""
        lastError = ""
    }

    /// 文件夹扫描结束后即使选择页已退出，也能继续补全专辑封面。
    func matchMissingArtworks(in store: MusicLibraryStore,
                              completion: ((Int) -> Void)? = nil) {
        guard !matchingArtworks, let account = store.accountID else { return }
        let candidates = store.albums.lazy.filter { $0.artworkURL == nil }.compactMap { $0.tracks.first }
        let batch = Array(candidates.prefix(40))
        guard !batch.isEmpty else { completion?(0); return }
        matchingArtworks = true
        artworkMatchTask = Task { [weak self] in
            var matched = 0
            for track in batch {
                guard !Task.isCancelled, store.accountID == account else { break }
                guard let item = store.track(for: track.id), item.artworkURL?.isEmpty != false else { continue }
                let url = await MusicMetadataService.shared.fetchArtworkURL(for: track)
                guard !Task.isCancelled, store.accountID == account else { break }
                if let url, let current = store.track(for: track.id),
                   current.albumGroupID == track.albumGroupID, current.artworkURL?.isEmpty != false {
                    store.applyArtwork(url, toTrackPickCode: track.id)
                    matched += 1
                }
                try? await Task.sleep(nanoseconds: 180_000_000)
            }
            guard !Task.isCancelled else { return }
            self?.matchingArtworks = false
            self?.artworkMatchTask = nil
            if store.accountID == account { completion?(matched) }
        }
    }

    /// 开始扫描指定 115 文件夹列表（传空数组或包含 `"0"` 时扫描整个网盘）。
    func start(
        roots: [MusicSavedFolder],
        client: Direct115Client,
        store: MusicLibraryStore,
        onComplete: (@MainActor (Int) -> Void)? = nil
    ) {
        start(
            roots: roots,
            fetchPage: { cid, offset in
                try await client.filesPage(cid: cid, offset: offset, limit: 500)
            },
            onBatch: { batch in
                store.upsert(batch, replacingFolders: roots.filter { $0.id != "0" })
            },
            onComplete: onComplete
        )
    }

    /// 可注入假网络的扫描入口，便于单元测试验证遍历、去重、LRC 关联与重试。
    func start(
        roots: [MusicSavedFolder],
        fetchPage: @escaping FetchPage,
        onBatch: @escaping @MainActor ([MusicTrack]) -> Void,
        onComplete: (@MainActor (Int) -> Void)? = nil
    ) {
        cancel()
        generation &+= 1
        let token = generation

        let normalizedRoots: [MusicSavedFolder]
        if roots.isEmpty || roots.contains(where: { $0.id == "0" }) {
            normalizedRoots = [MusicSavedFolder(id: "0", name: "115 网盘")]
            scopeName = "整个 115 网盘"
        } else {
            var seen = Set<String>()
            let filtered = roots.filter { !$0.id.isEmpty && $0.id.allSatisfy(\.isNumber) && seen.insert($0.id).inserted }
            normalizedRoots = filtered.isEmpty ? [MusicSavedFolder(id: "0", name: "115 网盘")] : filtered
            if normalizedRoots.count == 1 {
                scopeName = normalizedRoots[0].name
            } else {
                scopeName = "\(normalizedRoots[0].name) 等 \(normalizedRoots.count) 个文件夹"
            }
        }

        progress = Progress(
            scannedFolders: 0,
            discoveredFolders: normalizedRoots.count,
            discoveredTracks: 0,
            losslessTracks: 0
        )
        currentFolderName = normalizedRoots.first?.name ?? ""
        lastError = ""
        phase = .running

        task = Task { [weak self] in
            guard let self else { return }
            await self.run(token: token, roots: normalizedRoots, fetchPage: fetchPage, onBatch: onBatch, onComplete: onComplete)
        }
    }

    private func run(
        token: UInt64,
        roots: [MusicSavedFolder],
        fetchPage: @escaping FetchPage,
        onBatch: @escaping @MainActor ([MusicTrack]) -> Void,
        onComplete: (@MainActor (Int) -> Void)?
    ) async {
        var queue: [MusicSavedFolder] = roots
        var seenFolders = Set(roots.map(\.id))
        var seenPickCodes = Set<String>()
        var lastRequestAt: Date?

        while !queue.isEmpty {
            guard generation == token, !Task.isCancelled else { return }
            let folder = queue.removeFirst()
            currentFolderName = folder.name

            var folderAudioFiles: [P115File] = []
            var folderLyricsByBaseName: [String: String] = [:]
            var offset = 0
            var previousSignature = ""

            while true {
                guard generation == token, !Task.isCancelled else { return }
                if let last = lastRequestAt, minimumRequestInterval > 0 {
                    let wait = minimumRequestInterval - Date().timeIntervalSince(last)
                    if wait > 0 {
                        try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                    }
                }
                guard generation == token, !Task.isCancelled else { return }

                let page: Direct115FilePage
                do {
                    page = try await fetchWithRetry(cid: folder.id, offset: offset, token: token, fetchPage: fetchPage)
                    // 切换账号或取消扫描后，迟到的网络响应不能再写入当前曲库。
                    guard generation == token, !Task.isCancelled else { return }
                    lastRequestAt = Date()
                } catch is CancellationError {
                    return
                } catch {
                    guard generation == token else { return }
                    lastError = error.userMessage
                    phase = .failed
                    return
                }

                let signature = page.files.map { "\($0.isDir ? "d" : "f"):\($0.id)" }.joined(separator: ",")
                if offset > 0 && !page.files.isEmpty && signature == previousSignature {
                    break
                }
                previousSignature = signature

                for file in page.files {
                    if file.isDir {
                        if !file.id.isEmpty, file.id.allSatisfy(\.isNumber), seenFolders.insert(file.id).inserted {
                            queue.append(MusicSavedFolder(id: file.id, name: file.name))
                            progress.discoveredFolders += 1
                        }
                    } else if file.isLyricsFile && !file.pickCode.isEmpty {
                        let base = MusicFileNameParser.stripExtension(file.name)
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                            .lowercased()
                        if !base.isEmpty {
                            folderLyricsByBaseName[base] = file.pickCode
                        }
                    } else if file.isAudio && !file.pickCode.isEmpty {
                        if seenPickCodes.insert(file.pickCode).inserted {
                            folderAudioFiles.append(file)
                        }
                    }
                }

                guard let next = page.nextOffset, next > offset, !page.files.isEmpty else { break }
                offset = next
            }

            if !folderAudioFiles.isEmpty {
                let batch = folderAudioFiles.map { file -> MusicTrack in
                    let base = MusicFileNameParser.stripExtension(file.name)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                        .lowercased()
                    let lrcCode = folderLyricsByBaseName[base]
                    return MusicTrack(file: file, folderName: folder.name, lrcPickCode: lrcCode)
                }
                progress.discoveredTracks += batch.count
                progress.losslessTracks += batch.filter(\.isLossless).count
                onBatch(batch)
            }
            progress.scannedFolders += 1
        }

        guard generation == token, !Task.isCancelled else { return }
        phase = .completed
        onComplete?(progress.discoveredTracks)
    }

    private func fetchWithRetry(
        cid: String,
        offset: Int,
        token: UInt64,
        fetchPage: @escaping FetchPage
    ) async throws -> Direct115FilePage {
        var lastError: Error = APIError.server("目录扫描失败")
        for attempt in 0..<maximumAttempts {
            guard generation == token, !Task.isCancelled else { throw CancellationError() }
            do {
                return try await fetchPage(cid, offset)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
                if attempt + 1 < maximumAttempts && retryBaseDelay > 0 {
                    let delay = retryBaseDelay * pow(2.0, Double(attempt))
                    try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                }
            }
        }
        throw lastError
    }
}
