import AVFoundation
import Foundation
import Libmpv
import MediaPlayer
import SwiftUI
import UIKit

/// 115 无损音乐播放引擎：
/// - 底层采用纯音频模式 `MPVEngine`（`vo=null`, `vid=no`），原生解码 FLAC / APE / WAV / ALAC / DSD / WV / Opus / MP3；
/// - 网络流复用 `Direct115Client.originalStream` + `LocalStreamProxy`（Apple TLS、Range 断点续传、`-1005` 重试、直链自动续签）；
/// - 完整支持后台播放、锁屏封面与进度、AirPods / 蓝牙线控、耳机拔出暂停、定时关闭及与视频播放器互斥。
@MainActor
final class MusicPlaybackEngine: ObservableObject {
    static let shared = MusicPlaybackEngine()

    private static let repeatModeKey = "hplayer.music.repeatMode"

    @Published private(set) var queue: [MusicTrack] = []
    @Published private(set) var currentIndex: Int?
    @Published private(set) var currentTrack: MusicTrack?
    @Published private(set) var isPlaying = false
    @Published private(set) var isLoading = false
    @Published private(set) var isBuffering = false
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var bufferedUntil: Double = 0
    @Published private(set) var liveAudioSpec: MusicAudioSpec?
    @Published private(set) var errorMessage = ""
    @Published private(set) var lyrics: [MusicLyricLine] = []
    @Published private(set) var isLoadingLyrics = false
    @Published var repeatMode: MusicRepeatMode {
        didSet {
            UserDefaults.standard.set(repeatMode.rawValue, forKey: Self.repeatModeKey)
        }
    }
    @Published private(set) var sleepTimer: MusicSleepTimerOption = .off
    @Published private(set) var sleepRemainingSeconds: Int?

    private weak var appState: AppState?
    private let libraryStore: MusicLibraryStore
    private var engine: MPVEngine?
    private var playbackGeneration: UInt64 = 0
    private var loadTask: Task<Void, Never>?
    private var metadataTask: Task<Void, Never>?
    private var prefetchTask: Task<Void, Never>?
    private var sleepTimerTask: Task<Void, Never>?
    private var currentStreamURL: URL?

    // 实时解码属性聚合缓存
    private var rawCodecName = ""
    private var rawSampleRate = 0
    private var rawSampleFormat = ""
    private var rawChannels = 0
    private var rawBitrateBps: Double = 0
    private var embeddedTitle = ""
    private var embeddedArtist = ""
    private var embeddedAlbum = ""

    private var lastPublishedTime: Double = -10
    private var isPausedInEngine = true
    private var isOpeningStream = false
    private var pausedByInterruption = false
    private var backgroundTransitionTaskID: UIBackgroundTaskIdentifier = .invalid
    private var remoteCommandsInstalled = false
    private var observersInstalled = false
    private var nowPlayingArtwork: MPMediaItemArtwork?
    private var nowPlayingArtworkURL: String?

    init(libraryStore: MusicLibraryStore? = nil) {
        self.libraryStore = libraryStore ?? .shared
        let savedMode = UserDefaults.standard.string(forKey: Self.repeatModeKey)
            .flatMap(MusicRepeatMode.init(rawValue:)) ?? .sequence
        self.repeatMode = savedMode
        installNotificationObservers()
    }

    // MARK: 播放入口与队列操作

    func bind(appState: AppState) {
        self.appState = appState
    }

    func play(track: MusicTrack, in tracks: [MusicTrack]? = nil, appState: AppState? = nil) {
        if let appState { self.appState = appState }
        if let tracks, !tracks.isEmpty {
            queue = tracks
            if let idx = tracks.firstIndex(where: { $0.pickCode == track.pickCode }) {
                currentIndex = idx
            } else {
                queue.insert(track, at: 0)
                currentIndex = 0
            }
        } else if let idx = queue.firstIndex(where: { $0.pickCode == track.pickCode }) {
            currentIndex = idx
        } else {
            queue = [track]
            currentIndex = 0
        }
        startCurrentTrack(forceRefreshURL: false)
    }

    func playAll(_ tracks: [MusicTrack], shuffled: Bool = false, appState: AppState? = nil) {
        guard !tracks.isEmpty else { return }
        if let appState { self.appState = appState }
        if shuffled {
            repeatMode = .shuffle
            let randomIndex = Int.random(in: 0..<tracks.count)
            queue = tracks
            currentIndex = randomIndex
        } else {
            if repeatMode != .sequence { repeatMode = .sequence }
            queue = tracks
            currentIndex = 0
        }
        startCurrentTrack(forceRefreshURL: false)
    }

    func insertNext(_ track: MusicTrack, appState: AppState? = nil) {
        if let appState { self.appState = appState }
        guard currentTrack != nil, let index = currentIndex else {
            play(track: track, in: [track], appState: appState)
            return
        }
        if let existing = queue.firstIndex(where: { $0.pickCode == track.pickCode }) {
            if existing == index { return }
            let removed = queue.remove(at: existing)
            let adjustedCurrent = existing < index ? index - 1 : index
            currentIndex = adjustedCurrent
            let insertAt = min(adjustedCurrent + 1, queue.count)
            queue.insert(removed, at: insertAt)
        } else {
            let insertAt = min(index + 1, queue.count)
            queue.insert(track, at: insertAt)
        }
    }

    func appendToQueue(_ track: MusicTrack, appState: AppState? = nil) {
        if let appState { self.appState = appState }
        guard currentTrack != nil else {
            play(track: track, in: [track], appState: appState)
            return
        }
        if !queue.contains(where: { $0.pickCode == track.pickCode }) {
            queue.append(track)
        }
    }

    func jumpToQueueIndex(_ index: Int) {
        guard queue.indices.contains(index) else { return }
        currentIndex = index
        startCurrentTrack(forceRefreshURL: false)
    }

    /// 拖动排序只更新待播顺序，正在播放的音频及其进度保持不变。
    func moveQueueItems(from offsets: IndexSet, to destination: Int) {
        guard let track = currentTrack, !offsets.isEmpty,
              offsets.allSatisfy(queue.indices.contains), (0...queue.count).contains(destination) else { return }
        queue.move(fromOffsets: offsets, toOffset: destination)
        currentIndex = queue.firstIndex { $0.id == track.id }
    }

    func removeFromQueue(at index: Int) {
        guard queue.indices.contains(index) else { return }
        let wasCurrent = (index == currentIndex)
        queue.remove(at: index)
        if queue.isEmpty {
            stop()
            return
        }
        if wasCurrent {
            currentIndex = min(index, queue.count - 1)
            startCurrentTrack(forceRefreshURL: false)
        } else if let current = currentIndex, index < current {
            currentIndex = current - 1
        }
    }

    func clearQueue() {
        stop()
    }

    // MARK: 播放控制

    func togglePlayPause() {
        guard currentTrack != nil else { return }
        if isLoading { return }
        if !errorMessage.isEmpty {
            retryCurrentTrack()
            return
        }
        if isPlaying {
            pause()
        } else {
            resume()
        }
    }

    func resume() {
        guard currentTrack != nil else { return }
        if engine == nil {
            startCurrentTrack(forceRefreshURL: false)
            return
        }
        pausedByInterruption = false
        installRemoteCommandsIfNeeded()
        UIApplication.shared.beginReceivingRemoteControlEvents()
        engine?.setAsync("pause", false)
        isPausedInEngine = false
        isPlaying = true
        updateNowPlayingInfo()
        activateAudioSession(forceCategory: true) { [weak self] in
            self?.updateNowPlayingInfo()
        }
    }

    func pause() {
        pausedByInterruption = false
        pausePlayback(keepingInterruptionFlag: false)
    }

    private func pausePlayback(keepingInterruptionFlag: Bool) {
        if !keepingInterruptionFlag {
            pausedByInterruption = false
        }
        engine?.setAsync("pause", true)
        isPausedInEngine = true
        isPlaying = false
        updateNowPlayingInfo()
    }

    func stop() {
        playbackGeneration &+= 1
        loadTask?.cancel()
        loadTask = nil
        metadataTask?.cancel()
        metadataTask = nil
        prefetchTask?.cancel()
        prefetchTask = nil
        cancelSleepTimer()
        endBackgroundTransitionTask()
        pausedByInterruption = false

        engine?.postCommand(["stop"])
        isPausedInEngine = true
        isPlaying = false
        isLoading = false
        isBuffering = false
        isOpeningStream = false
        currentTime = 0
        duration = 0
        bufferedUntil = 0
        currentTrack = nil
        currentIndex = nil
        queue = []
        lyrics = []
        liveAudioSpec = nil
        errorMessage = ""
        nowPlayingArtwork = nil
        nowPlayingArtworkURL = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        UIApplication.shared.endReceivingRemoteControlEvents()
        PlayerAudioSession.deactivate(notifyOthers: true)
    }

    func retryCurrentTrack() {
        guard currentTrack != nil else { return }
        startCurrentTrack(forceRefreshURL: true)
    }

    func seek(to seconds: Double) {
        guard engine != nil else { return }
        let clamped = max(0, duration > 0 ? min(seconds, duration) : seconds)
        currentTime = clamped
        lastPublishedTime = clamped
        engine?.postCommand(["seek", String(format: "%.3f", clamped), "absolute"])
        updateNowPlayingInfo()
    }

    func next(userInitiated: Bool = true) {
        guard !queue.isEmpty else { return }
        if !userInitiated && sleepTimer == .endOfTrack {
            cancelSleepTimer()
            pause()
            return
        }
        if !userInitiated && repeatMode == .repeatOne {
            seek(to: 0)
            resume()
            return
        }
        guard let current = currentIndex else {
            currentIndex = 0
            startCurrentTrack(forceRefreshURL: false)
            return
        }
        if repeatMode == .shuffle, queue.count > 1 {
            var nextIdx = current
            for _ in 0..<6 {
                let candidate = Int.random(in: 0..<queue.count)
                if candidate != current {
                    nextIdx = candidate
                    break
                }
            }
            currentIndex = nextIdx
        } else {
            currentIndex = (current + 1) % queue.count
        }
        startCurrentTrack(forceRefreshURL: false)
    }

    func previous() {
        guard !queue.isEmpty else { return }
        if currentTime > 3.5 {
            seek(to: 0)
            if !isPlaying { resume() }
            return
        }
        guard let current = currentIndex else {
            currentIndex = 0
            startCurrentTrack(forceRefreshURL: false)
            return
        }
        if repeatMode == .shuffle, queue.count > 1 {
            var prevIdx = current
            for _ in 0..<6 {
                let candidate = Int.random(in: 0..<queue.count)
                if candidate != current {
                    prevIdx = candidate
                    break
                }
            }
            currentIndex = prevIdx
        } else {
            currentIndex = (current - 1 + queue.count) % queue.count
        }
        startCurrentTrack(forceRefreshURL: false)
    }

    func cycleRepeatMode() {
        Haptics.select()
        repeatMode = repeatMode.next
    }

    func reloadLyricsAndArtwork() {
        guard let track = currentTrack else { return }
        loadLyricsAndArtwork(for: track, generation: playbackGeneration, force: true)
    }

    // MARK: 定时关闭

    func setSleepTimer(_ option: MusicSleepTimerOption) {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        sleepTimer = option
        switch option {
        case .off, .endOfTrack:
            sleepRemainingSeconds = nil
        case .minutes(let minutes):
            let total = max(1, minutes) * 60
            sleepRemainingSeconds = total
            sleepTimerTask = Task { [weak self] in
                var remaining = total
                while remaining > 0 {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    guard !Task.isCancelled, let self else { return }
                    remaining -= 1
                    self.sleepRemainingSeconds = remaining
                }
                guard !Task.isCancelled, let self else { return }
                self.sleepTimer = .off
                self.sleepRemainingSeconds = nil
                self.pause()
            }
        }
    }

    func cancelSleepTimer() {
        setSleepTimer(.off)
    }

    // MARK: 核心加载与流解析

    private func startCurrentTrack(forceRefreshURL: Bool) {
        guard let index = currentIndex, queue.indices.contains(index) else { return }
        // 若曲库里已补充更新（封面/标签），取最新版
        let rawTrack = queue[index]
        let track = libraryStore.track(for: rawTrack.pickCode) ?? rawTrack
        queue[index] = track

        playbackGeneration &+= 1
        let gen = playbackGeneration
        loadTask?.cancel()
        metadataTask?.cancel()
        prefetchTask?.cancel()

        currentTrack = track
        currentTime = 0
        lastPublishedTime = -10
        duration = track.duration ?? 0
        bufferedUntil = 0
        errorMessage = ""
        isLoading = true
        isBuffering = true
        isOpeningStream = true
        isPlaying = false
        pausedByInterruption = false
        liveAudioSpec = track.audioSpec
        lyrics = []
        resetRawTrackMetadata()

        if track.artworkURL != nowPlayingArtworkURL {
            nowPlayingArtwork = nil
            nowPlayingArtworkURL = nil
        }

        libraryStore.recordRecentPlay(track.pickCode)
        installRemoteCommandsIfNeeded()
        UIApplication.shared.beginReceivingRemoteControlEvents()
        updateNowPlayingInfo()
        activateAudioSession(forceCategory: true) { [weak self] in
            self?.updateNowPlayingInfo()
        }
        if let existingArtwork = track.artworkURL, !existingArtwork.isEmpty {
            loadNowPlayingArtworkImage(urlString: existingArtwork, generation: gen)
        }
        #if DEBUG
        if InterfacePreview.active {
            // 用本地静音 WAV 验证真实解码、拖动和切歌，界面测试不向 115 发送模拟账号。
            lyrics = MusicLRCParser.parse("""
                [00:00.00]沿着银河缓慢航行
                [00:30.00]星光落进海面
                [01:00.00]远处传来回声
                [01:10.00]月色静静铺开
                [01:20.00]穿过无声的云层
                [01:30.00]在黎明之前相遇
                [01:40.00]看见远方的灯塔
                [01:50.00]和归途的星光
                """)
            if let url = InterfacePreview.musicURL, let mpv = ensureEngine() {
                mpv.setAsync("pause", false)
                isPausedInEngine = false
                mpv.postCommand(["loadfile", url.path, "replace"])
            } else {
                isLoading = false
                isBuffering = false
                errorMessage = "无法打开测试音频"
            }
            return
        }
        #endif
        loadLyricsAndArtwork(for: track, generation: gen, force: false)

        loadTask = Task { [weak self] in
            guard let self else { return }
            await self.resolveAndLoad(track: track, generation: gen, forceRefreshURL: forceRefreshURL)
        }
    }

    private func resolveAndLoad(track: MusicTrack, generation: UInt64, forceRefreshURL: Bool) async {
        beginBackgroundTransitionTask()
        guard let appState = self.appState, let client = appState.directClient() else {
            guard generation == playbackGeneration else { return }
            endBackgroundTransitionTask()
            isLoading = false
            isBuffering = false
            isOpeningStream = false
            errorMessage = "请先登录 115 网盘后再播放无损音乐"
            return
        }

        do {
            let resolved = try await client.originalStream(pickCode: track.pickCode, useCache: !forceRefreshURL)
            guard generation == playbackGeneration, !Task.isCancelled else { return }

            let pickCode = track.pickCode
            let proxyURL = await LocalStreamProxy.shared.localURL(
                for: resolved.url,
                headers: resolved.headers,
                streamID: "music-\(pickCode)",
                renewStream: { [weak appState] in
                    guard let freshClient = await MainActor.run(body: { appState?.directClient() }) else {
                        throw APIError.server("115 登录已失效")
                    }
                    let refreshed = try await freshClient.originalStream(pickCode: pickCode, useCache: false)
                    return LocalStreamProxy.RenewedUpstream(url: refreshed.url, headers: refreshed.headers)
                }
            )
            guard generation == playbackGeneration, !Task.isCancelled else { return }

            let targetURL = proxyURL ?? resolved.url
            currentStreamURL = targetURL
            let mpv = ensureEngine()
            guard let mpv else {
                endBackgroundTransitionTask()
                isLoading = false
                isBuffering = false
                isOpeningStream = false
                errorMessage = "音频播放内核初始化失败，请重试"
                return
            }

            mpv.setAsync("pause", false)
            isPausedInEngine = false
            mpv.postCommand(["loadfile", targetURL.absoluteString, "replace"])
            scheduleNextTrackPrefetch(generation: generation)
        } catch is CancellationError {
            return
        } catch {
            guard generation == playbackGeneration else { return }
            endBackgroundTransitionTask()
            isLoading = false
            isBuffering = false
            isOpeningStream = false
            isPlaying = false
            errorMessage = error.userMessage
        }
    }

    private func scheduleNextTrackPrefetch(generation: UInt64) {
        guard queue.count > 1, let current = currentIndex else { return }
        let nextIndex = (current + 1) % queue.count
        guard nextIndex != current, queue.indices.contains(nextIndex) else { return }
        let nextTrack = queue[nextIndex]
        prefetchTask = Task(priority: .utility) { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled, let self else { return }
            let stillSame = await MainActor.run { self.playbackGeneration == generation }
            guard stillSame, let client = await MainActor.run(body: { self.appState?.directClient() }) else { return }
            _ = try? await client.originalStream(pickCode: nextTrack.pickCode, useCache: true)
            if nextTrack.artworkURL == nil,
               let artwork = await MusicMetadataService.shared.fetchArtworkURL(for: nextTrack) {
                await MainActor.run {
                    guard self.playbackGeneration == generation, !Task.isCancelled else { return }
                    self.libraryStore.applyArtwork(artwork, toTrackPickCode: nextTrack.pickCode)
                }
            }
        }
    }

    // MARK: 歌词与封面加载

    private func loadLyricsAndArtwork(for track: MusicTrack, generation: UInt64, force: Bool) {
        isLoadingLyrics = true
        let client = appState?.directClient()
        metadataTask = Task { [weak self] in
            guard let self else { return }
            let lyricsTask = Task { await MusicMetadataService.shared.fetchLyrics(for: track, client: client, forceRefresh: force) }
            let artworkTask = Task { await MusicMetadataService.shared.fetchArtworkURL(for: track, force: force) }
            let (fetchedLyrics, fetchedArtwork) = await withTaskCancellationHandler {
                let lyrics = await lyricsTask.value
                let artwork = await artworkTask.value
                return (lyrics, artwork)
            } onCancel: {
                lyricsTask.cancel()
                artworkTask.cancel()
            }
            guard !Task.isCancelled else { return }

            await MainActor.run {
                guard self.playbackGeneration == generation else { return }
                self.lyrics = fetchedLyrics
                self.isLoadingLyrics = false
                if let fetchedArtwork, !fetchedArtwork.isEmpty {
                    self.libraryStore.applyArtwork(fetchedArtwork, toTrackPickCode: track.pickCode)
                    if var active = self.currentTrack, active.pickCode == track.pickCode {
                        active.artworkURL = fetchedArtwork
                        self.currentTrack = active
                        if let idx = self.currentIndex, self.queue.indices.contains(idx) {
                            self.queue[idx] = active
                        }
                    }
                    self.loadNowPlayingArtworkImage(urlString: fetchedArtwork, generation: generation)
                } else if let existing = track.artworkURL, !existing.isEmpty {
                    self.loadNowPlayingArtworkImage(urlString: existing, generation: generation)
                }
            }
        }
    }

    private func loadNowPlayingArtworkImage(urlString: String, generation: UInt64) {
        guard nowPlayingArtworkURL != urlString, let url = URL(string: urlString) else { return }
        Task(priority: .utility) { [weak self] in
            guard let image = await ImagePipeline.shared.image(url, maxPixel: ArtworkSize.poster) else { return }
            await MainActor.run {
                guard let self, self.playbackGeneration == generation else { return }
                self.nowPlayingArtworkURL = urlString
                self.nowPlayingArtwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                self.updateNowPlayingInfo()
            }
        }
    }

    // MARK: MPV 纯音频内核与事件处理

    /// 纯音频内核配置：
    /// 显式开启 `audio-exclusive=yes`，避免 libmpv 的 `ao_audiounit` 在 iOS 上默认附带
    /// `AVAudioSessionCategoryOptionMixWithOthers`（混音会导致与其他 App 声音重叠并隐藏锁屏控制界面）。
    static let engineAudioOptions: [(String, String)] = [
        ("vo", "null"),
        ("vid", "no"),
        ("audio-display", "no"),
        ("audio-exclusive", "yes"),
        ("cache", "yes"),
        ("cache-secs", "120"),
        ("demuxer-max-bytes", "67108864"),
        ("demuxer-max-back-bytes", "33554432"),
        ("demuxer-readahead-secs", "60"),
        ("tls-verify", "no"),
        ("keep-open", "no"),
        ("audio-client-name", "HPlayer"),
        ("network-timeout", "30"),
    ]

    private func ensureEngine() -> MPVEngine? {
        if let engine { return engine }
        guard let created = MPVEngine(audioOptions: Self.engineAudioOptions) else { return nil }
        created.onEvent = { [weak self] event in
            self?.handleEngineEvent(event)
        }
        let observed: [(String, mpv_format)] = [
            ("time-pos", MPV_FORMAT_DOUBLE),
            ("duration", MPV_FORMAT_DOUBLE),
            ("pause", MPV_FORMAT_FLAG),
            ("paused-for-cache", MPV_FORMAT_FLAG),
            ("demuxer-cache-time", MPV_FORMAT_DOUBLE),
            ("audio-codec-name", MPV_FORMAT_STRING),
            ("audio-params/samplerate", MPV_FORMAT_INT64),
            ("audio-params/format", MPV_FORMAT_STRING),
            ("audio-params/channel-count", MPV_FORMAT_INT64),
            ("audio-bitrate", MPV_FORMAT_DOUBLE),
            ("metadata/by-key/title", MPV_FORMAT_STRING),
            ("metadata/by-key/artist", MPV_FORMAT_STRING),
            ("metadata/by-key/album", MPV_FORMAT_STRING),
        ]
        for (name, format) in observed {
            created.observe(name, format)
        }
        engine = created
        return created
    }

    private func handleEngineEvent(_ event: MPVEngine.Event) {
        switch event {
        case .startFile:
            isLoading = true
            isOpeningStream = true
        case .fileLoaded:
            endBackgroundTransitionTask()
            isLoading = false
            isOpeningStream = false
            isBuffering = false
            isPlaying = !isPausedInEngine
            updateNowPlayingInfo()
            activateAudioSession(forceCategory: false) { [weak self] in
                self?.updateNowPlayingInfo()
            }
        case .playbackRestart:
            endBackgroundTransitionTask()
            isLoading = false
            isBuffering = false
            isPlaying = !isPausedInEngine
            updateNowPlayingInfo()
            activateAudioSession(forceCategory: false) { [weak self] in
                self?.updateNowPlayingInfo()
            }
        case .endFile(let reason, let message):
            let stopped = Int32(bitPattern: MPV_END_FILE_REASON_STOP.rawValue)
            let failed = Int32(bitPattern: MPV_END_FILE_REASON_ERROR.rawValue)
            let eof = Int32(bitPattern: MPV_END_FILE_REASON_EOF.rawValue)
            guard reason != stopped else { return }
            guard loadTask == nil || !isOpeningStream else { return }
            if reason == eof {
                next(userInitiated: false)
            } else if reason == failed {
                isLoading = false
                isBuffering = false
                isOpeningStream = false
                isPlaying = false
                let proxyNote = LocalStreamProxy.shared.problem
                if !proxyNote.isEmpty {
                    errorMessage = "音频流中断：\(proxyNote)"
                } else if let message, !message.isEmpty {
                    errorMessage = "音频播放失败：\(message)"
                } else {
                    errorMessage = "音频无法播放，请检查 115 登录状态或重试"
                }
            }
        case .property(let name, let value):
            handleProperty(name, value)
        case .log:
            break
        }
    }

    private func handleProperty(_ name: String, _ value: MPVEngine.Value) {
        switch name {
        case "time-pos":
            if case .double(let seconds) = value, seconds.isFinite, seconds >= 0 {
                if abs(seconds - lastPublishedTime) >= 0.25 || seconds < 0.3 {
                    lastPublishedTime = seconds
                    currentTime = seconds
                }
            }
        case "duration":
            if case .double(let seconds) = value, seconds.isFinite, seconds > 0 {
                duration = seconds
                if let code = currentTrack?.pickCode {
                    libraryStore.updatePlaybackMetadata(pickCode: code, duration: seconds)
                }
                updateNowPlayingInfo()
            }
        case "pause":
            if case .flag(let paused) = value {
                isPausedInEngine = paused
                if !isLoading {
                    isPlaying = !paused
                }
                updateNowPlayingInfo()
            }
        case "paused-for-cache":
            if case .flag(let waiting) = value {
                isBuffering = waiting
                updateNowPlayingInfo()
            }
        case "demuxer-cache-time":
            if case .double(let cached) = value, cached.isFinite, cached >= 0 {
                if abs(cached - bufferedUntil) >= 0.5 {
                    bufferedUntil = cached
                }
            }
        case "audio-codec-name":
            if case .string(let text) = value {
                rawCodecName = text
                refreshLiveAudioSpec()
            }
        case "audio-params/samplerate":
            if case .int(let hz) = value, hz > 0 {
                rawSampleRate = Int(hz)
                refreshLiveAudioSpec()
            }
        case "audio-params/format":
            if case .string(let fmt) = value {
                rawSampleFormat = fmt
                refreshLiveAudioSpec()
            }
        case "audio-params/channel-count":
            if case .int(let ch) = value, ch > 0 {
                rawChannels = Int(ch)
                refreshLiveAudioSpec()
            }
        case "audio-bitrate":
            if case .double(let bps) = value, bps.isFinite, bps > 0 {
                rawBitrateBps = bps
                refreshLiveAudioSpec()
            }
        case "metadata/by-key/title":
            if case .string(let text) = value {
                embeddedTitle = text.trimmingCharacters(in: .whitespacesAndNewlines)
                applyEmbeddedMetadataIfHelpful()
            }
        case "metadata/by-key/artist":
            if case .string(let text) = value {
                embeddedArtist = text.trimmingCharacters(in: .whitespacesAndNewlines)
                applyEmbeddedMetadataIfHelpful()
            }
        case "metadata/by-key/album":
            if case .string(let text) = value {
                embeddedAlbum = text.trimmingCharacters(in: .whitespacesAndNewlines)
                applyEmbeddedMetadataIfHelpful()
            }
        default:
            break
        }
    }

    private func resetRawTrackMetadata() {
        rawCodecName = ""
        rawSampleRate = 0
        rawSampleFormat = ""
        rawChannels = 0
        rawBitrateBps = 0
        embeddedTitle = ""
        embeddedArtist = ""
        embeddedAlbum = ""
    }

    private func refreshLiveAudioSpec() {
        guard let track = currentTrack else { return }
        let codec = MusicAudioSpec.normalizedCodecName(rawCodecName, fallbackExtension: track.fileExtension)
        guard !codec.isEmpty || rawSampleRate > 0 else { return }
        let bitDepth = MusicAudioSpec.inferBitDepth(fromSampleFormat: rawSampleFormat, codec: codec)
        let kbps = rawBitrateBps > 0 ? Int((rawBitrateBps / 1000.0).rounded()) : nil
        let spec = MusicAudioSpec(
            codec: codec,
            sampleRate: rawSampleRate,
            bitDepth: bitDepth,
            bitrateKbps: kbps,
            channels: rawChannels > 0 ? rawChannels : nil
        )
        guard spec != liveAudioSpec else { return }
        liveAudioSpec = spec
        libraryStore.updatePlaybackMetadata(pickCode: track.pickCode, spec: spec)
        if var active = currentTrack, active.pickCode == track.pickCode {
            active.audioSpec = spec
            currentTrack = active
        }
    }

    private func applyEmbeddedMetadataIfHelpful() {
        guard var track = currentTrack else { return }
        var changed = false
        if !embeddedTitle.isEmpty && embeddedTitle != track.title {
            track.title = embeddedTitle
            changed = true
        }
        if !embeddedArtist.isEmpty && (track.artist.isEmpty || track.artist != embeddedArtist) {
            track.artist = embeddedArtist
            changed = true
        }
        if !embeddedAlbum.isEmpty && (track.album.isEmpty || track.album != embeddedAlbum) {
            track.album = embeddedAlbum
            changed = true
        }
        guard changed else { return }
        currentTrack = track
        if let idx = currentIndex, queue.indices.contains(idx), queue[idx].pickCode == track.pickCode {
            queue[idx] = track
        }
        libraryStore.updatePlaybackMetadata(
            pickCode: track.pickCode,
            title: embeddedTitle.isEmpty ? nil : embeddedTitle,
            artist: embeddedArtist.isEmpty ? nil : embeddedArtist,
            album: embeddedAlbum.isEmpty ? nil : embeddedAlbum
        )
        updateNowPlayingInfo()
    }

    // MARK: 音频会话与锁屏控制中心

    private func activateAudioSession(forceCategory: Bool = true, then activated: (@MainActor @Sendable () -> Void)? = nil) {
        PlayerAudioSession.activateForMusic(forceCategory: forceCategory, then: activated)
    }

    private func beginBackgroundTransitionTask() {
        guard backgroundTransitionTaskID == .invalid else { return }
        backgroundTransitionTaskID = UIApplication.shared.beginBackgroundTask(withName: "HPlayerMusicTransition") { [weak self] in
            Task { @MainActor in self?.endBackgroundTransitionTask() }
        }
    }

    private func endBackgroundTransitionTask() {
        guard backgroundTransitionTaskID != .invalid else { return }
        let taskID = backgroundTransitionTaskID
        backgroundTransitionTaskID = .invalid
        UIApplication.shared.endBackgroundTask(taskID)
    }

    private func installRemoteCommandsIfNeeded() {
        guard !remoteCommandsInstalled else { return }
        remoteCommandsInstalled = true
        UIApplication.shared.beginReceivingRemoteControlEvents()
        let center = MPRemoteCommandCenter.shared()

        center.skipForwardCommand.isEnabled = false
        center.skipBackwardCommand.isEnabled = false
        center.seekForwardCommand.isEnabled = false
        center.seekBackwardCommand.isEnabled = false

        center.playCommand.isEnabled = true
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }

        center.pauseCommand.isEnabled = true
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }

        center.togglePlayPauseCommand.isEnabled = true
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.togglePlayPause() }
            return .success
        }

        center.nextTrackCommand.isEnabled = true
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next(userInitiated: true) }
            return .success
        }

        center.previousTrackCommand.isEnabled = true
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }

        center.changePlaybackPositionCommand.isEnabled = true
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let positionEvent = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            Task { @MainActor in self?.seek(to: positionEvent.positionTime) }
            return .success
        }
    }

    static func makeNowPlayingInfo(
        track: MusicTrack,
        currentTime: Double,
        duration: Double,
        isPlaying: Bool,
        isBuffering: Bool,
        queueCount: Int,
        currentIndex: Int?,
        artwork: MPMediaItemArtwork?
    ) -> [String: Any] {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: track.displayArtist,
            MPMediaItemPropertyAlbumTitle: track.displayAlbum,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
            MPNowPlayingInfoPropertyIsLiveStream: false,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: max(0, currentTime),
            MPNowPlayingInfoPropertyPlaybackRate: (isPlaying && !isBuffering) ? 1.0 : 0.0,
        ]
        if duration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = duration
        }
        if queueCount > 0 {
            info[MPNowPlayingInfoPropertyPlaybackQueueCount] = queueCount
        }
        if let currentIndex, currentIndex >= 0 {
            info[MPNowPlayingInfoPropertyPlaybackQueueIndex] = currentIndex
        }
        if let artwork {
            info[MPMediaItemPropertyArtwork] = artwork
        }
        return info
    }

    private func updateNowPlayingInfo() {
        guard let track = currentTrack else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = Self.makeNowPlayingInfo(
            track: track,
            currentTime: currentTime,
            duration: duration,
            isPlaying: isPlaying,
            isBuffering: isBuffering,
            queueCount: queue.count,
            currentIndex: currentIndex,
            artwork: nowPlayingArtwork
        )
    }

    private func installNotificationObservers() {
        guard !observersInstalled else { return }
        observersInstalled = true
        let center = NotificationCenter.default

        center.addObserver(forName: .hplayerVideoPlaybackWillStart, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                if self?.isPlaying == true {
                    self?.pause()
                }
            }
        }

        center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: raw),
                  reason == .oldDeviceUnavailable else { return }
            Task { @MainActor in
                if self?.isPlaying == true {
                    self?.pause()
                }
            }
        }

        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            guard let rawType = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: rawType) else { return }
            let wasSuspended = (note.userInfo?[AVAudioSessionInterruptionWasSuspendedKey] as? Bool) == true
            let rawOpt = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt
            Task { @MainActor in
                guard let self else { return }
                switch type {
                case .began:
                    guard !wasSuspended else { return }
                    if self.isPlaying {
                        self.pausedByInterruption = true
                        self.pausePlayback(keepingInterruptionFlag: true)
                    }
                case .ended:
                    let shouldResume = self.pausedByInterruption
                    self.pausedByInterruption = false
                    if shouldResume, let rawOpt {
                        let opts = AVAudioSession.InterruptionOptions(rawValue: rawOpt)
                        if opts.contains(.shouldResume), self.currentTrack != nil {
                            self.resume()
                        }
                    }
                @unknown default:
                    break
                }
            }
        }

        center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.currentTrack != nil else { return }
                self.activateAudioSession(forceCategory: true) { [weak self] in
                    self?.updateNowPlayingInfo()
                }
            }
        }
    }

    // MARK: 格式化工具

    static func formatClock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded(.down))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }
}
