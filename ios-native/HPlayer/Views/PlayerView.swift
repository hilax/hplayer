import SwiftUI

struct PlayerView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dismissPlayerWindow) private var dismissPlayerWindow
    @StateObject private var playback = PlaybackController()
    @StateObject private var danmaku = DanmakuStore()
    @State private var current: PlaybackSource
    @State private var playlist: [PlaybackSource]
    @State private var loading = true
    @State private var error = ""
    @State private var directQualities: [Direct115Stream] = []
    @State private var directQualitiesFetchedAt: TimeInterval?
    @State private var directQualityListTask: Task<Void, Never>?
    @State private var delayedDirectQualityTask: Task<Void, Never>?
    @State private var directQualityListError: String?
    @State private var directQualityListID = UUID()
    /// 动漫这一集解析出的画质档位和请求头。current 始终保持集数引用不变，
    /// 换画质只重开流，不改 current——改了 id 就变，选集会认不出当前集，还会再触发一次加载。
    @State private var animeQualities: [PlaybackQualityItem] = []
    @State private var animeHeaders: [String: String] = [:]
    @State private var animeV1Context: AnimeV1PlaybackContext?
    /// 橘汁当前影片的完整播放源信息：详情页进来时命中内存缓存，从继续观看进来时后台拉取，用于画质菜单直接切换播放源。
    @State private var juzhiDetail: JuzhiVideoDetail?
    @State private var juzhiDetailDramaId: Int?
    @State private var juzhiDetailTask: Task<Void, Never>?
    @State private var juzhiDetailError: String?
    @State private var selectedQuality = ""
    @State private var selectedQualityID = ""
    @State private var visible = true
    @State private var requestID = UUID()
    @Environment(\.scenePhase) private var scenePhase
    @State private var historyAccount: Int?
    @State private var lastSavedAt = Date.distantPast

    init(source: PlaybackSource, playlist: [PlaybackSource] = []) {
        _current = State(initialValue: source)
        _playlist = State(initialValue: playlist.contains(source) ? playlist : [source])
    }

    var body: some View {
        PlaybackControlsView(
            playback: playback,
            title: current.title,
            loading: loading,
            loadingText: loadingText,
            error: error,
            items: playlist.map { PlaybackListItem(id: $0.id, title: $0.title, progress: RecentStore.shared.progress(for: $0)) },
            selectedID: current.id,
            qualities: qualityChoices,
            selectedQuality: selectedQuality,
            selectedQualityID: selectedQualityID,
            qualityStatus: qualityListStatus,
            qualityMenuTitle: juzhiRef == nil ? "画质" : "画质 · 播放源",
            portraitQualityMenuTitle: juzhiRef == nil ? "清晰度" : "画质 · 播放源",
            danmaku: hasDanmaku ? danmaku : nil,
            commentsVid: animeRef?.animeId,
            onSelect: { id in
                guard let selected = playlist.first(where: { $0.id == id }), selected != current else { return }
                saveProgress(force: true)
                playback.stop()
                resetDirectQualities()
                requestID = UUID()
                current = selected
            },
            onOpenQuality: {
                loadDirectQualities()
                if let juzhiRef {
                    loadJuzhiRoutes(for: juzhiRef, force: juzhiDetail == nil || juzhiDetailDramaId != juzhiRef.dramaId)
                }
            },
            onQuality: { id in requestQuality(id) },
            onRetry: {
                let source = current
                Task { await load(source, allowVerification: true) }
            },
            onResolveAirPlayStream: { await resolveAirPlayFallbackStream() },
            onClose: { if let dismissPlayerWindow { dismissPlayerWindow() } else { dismiss() } }
        )
        .task(id: current.id) {
            // 不等转屏：要播放地址与弹幕都是网络请求，不占主线程，和转屏同时进行；
            // load 里只有真正打开视频那一步才等转屏结束。
            if let animeRef {
                danmaku.configure(animeRef)
            } else if let juzhiRef {
                danmaku.configure(juzhiRef)
            } else {
                danmaku.configure(nil as AnimeEpisodeRef?)
            }
            // 暂停、换集、退出时截下的画面，存成这一集在「继续观看」里的封面（UI 测试不记）
            playback.resumeFrameKey = tracksHistory ? PlaybackFrameStore.key(for: current) : nil
            await load(current)
        }
        .onChange(of: playback.currentTime) { time in
            saveProgress(force: false)
            if hasDanmaku { danmaku.update(time: time) }
        }
        .onChange(of: playback.playing) { playing in
            if !playing, animeRef != nil { saveProgress(force: true) }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .background, animeRef != nil { saveProgress(force: true) }
        }
        .onChange(of: playback.hasPlayed) { started in
            if started, !loading, selectedQuality == "原画", directQualitiesFetchedAt == nil {
                scheduleDelayedDirectQualities()
            }
        }
        .onChange(of: appState.sessionID) { _ in
            guard case .p115 = current else { return }
            requestID = UUID()
            playback.stop()
            resetDirectQualities()
            loading = false
            error = "115 登录已变更，请重新打开视频"
        }
        .onDisappear {
            saveProgress(force: true)
            visible = false
            requestID = UUID()
            resetDirectQualities()
            juzhiDetailTask?.cancel()
            juzhiDetailTask = nil
            playback.stop()
        }
    }

    private var animeRef: AnimeEpisodeRef? {
        if case .anime(let ref) = current { return ref }
        return nil
    }

    private var juzhiRef: JuzhiEpisodeRef? {
        if case .juzhi(let ref) = current { return ref }
        return nil
    }

    private var hasDanmaku: Bool {
        animeRef != nil || juzhiRef != nil
    }

    /// UI 测试不写播放记录，免得下次启动从中间开始
    private var tracksHistory: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.environment["HPLAYER_UI_TEST_URL"] == nil
        #else
        return true
        #endif
    }

    /// 每 10 秒记一次看到的位置；切集和退出时立即记
    private func saveProgress(force: Bool) {
        guard tracksHistory, playback.duration > 0, let position = playback.confirmedTime else { return }
        guard force || Date().timeIntervalSince(lastSavedAt) >= 10 else { return }
        lastSavedAt = Date()
        if animeRef != nil, historyAccount != AnimeAccount.shared.historyAccountID { return }
        RecentStore.shared.savePosition(for: current, seconds: position, duration: playback.duration)
        if let historyAccount, animeRef != nil, let context = animeV1Context,
           let point = AnimeHistoryPoint(context: context, seconds: position, duration: playback.duration,
                                         ended: playback.ended, now: AnimeZhuqueClient.shared.currentTimestampMs) {
            AnimeHistorySync.shared.submit(point, account: historyAccount)
        }
    }

    private var loadingText: String {
        if case .anime = current { return "正在解析播放地址…" }
        if case .juzhi = current { return "正在解析橘汁播放线路…" }
        if case .jable = current { return "正在解析 Jable 视频…" }
        if case .missav = current { return "正在解析 MissAV 视频…" }
        return "正在准备播放…"
    }

    private var qualityChoices: [PlaybackChoice] {
        switch current {
        case .anime:
            if !animeQualities.isEmpty {
                return animeQualities.map { PlaybackChoice(id: "online-\($0.id)", title: $0.title) }
            }
            return selectedQuality.isEmpty ? [] : [PlaybackChoice(id: "online-default", title: selectedQuality)]
        case .p115:
            // 原画直接播放原文件，不依赖 115 的转码
            return [PlaybackChoice(id: "direct-original", title: "原画")]
                + directQualities.enumerated().map { PlaybackChoice(id: "direct-\($0.offset)", title: $0.element.title) }
        case .online(_, _, _, let qualities, _):
            if !qualities.isEmpty {
                return qualities.map { PlaybackChoice(id: "online-\($0.id)", title: $0.title) }
            } else if !selectedQuality.isEmpty {
                return [PlaybackChoice(id: "online-default", title: selectedQuality)]
            } else {
                return [PlaybackChoice(id: "online-default", title: "1080P 高清")]
            }
        case .juzhi(let ref):
            return Self.juzhiQualityChoices(
                for: ref,
                detail: juzhiDetail,
                selectedQuality: selectedQuality,
                selectedQualityID: selectedQualityID,
                liveResolution: currentJuzhiResolutionDetail
            )
        case .direct, .jable, .missav:
            return []
        }
    }

    private var currentJuzhiResolutionDetail: String {
        playback.videoBadges
            .filter { $0.hasSuffix("K") || $0.hasSuffix("P") || $0 == "HDR" }
            .joined(separator: " · ")
    }

    static func juzhiChoiceID(for route: JuzhiPlayRoute) -> String {
        juzhiChoiceID(source: route.source, sourceName: route.sourceName)
    }

    static func juzhiChoiceID(source: String, sourceName: String) -> String {
        "juzhi-\(sourceName)|\(source)"
    }

    /// 构造橘汁画质菜单中的播放源列表：保留线路顺序，过滤出包含当前集的可用播放源，并在当前源旁展示实时分辨率。
    static func juzhiQualityChoices(
        for ref: JuzhiEpisodeRef,
        detail: JuzhiVideoDetail?,
        selectedQuality: String,
        selectedQualityID: String,
        liveResolution: String = ""
    ) -> [PlaybackChoice] {
        if let detail, detail.id == ref.dramaId {
            let matched = detail.routesMatching(episode: ref)
            if !matched.isEmpty {
                return matched.map { entry in
                    let choiceID = juzhiChoiceID(for: entry.route)
                    let isCurrent = !selectedQualityID.isEmpty
                        ? choiceID == selectedQualityID
                        : entry.route.sourceName == selectedQuality
                    return PlaybackChoice(
                        id: choiceID,
                        title: entry.route.sourceName,
                        detail: isCurrent ? liveResolution : ""
                    )
                }
            }
        }
        let fallbackTitle = !selectedQuality.isEmpty
            ? selectedQuality
            : (ref.sourceCn.isEmpty ? ref.source : ref.sourceCn)
        guard !fallbackTitle.isEmpty else { return [] }
        let fallbackID = !selectedQualityID.isEmpty
            ? selectedQualityID
            : juzhiChoiceID(source: ref.source, sourceName: fallbackTitle)
        return [PlaybackChoice(id: fallbackID, title: fallbackTitle, detail: liveResolution)]
    }

    private var qualityListStatus: String? {
        switch current {
        case .p115:
            if directQualityListTask != nil { return "正在获取转码画质…" }
            if directQualityListError != nil { return "暂时无法获取转码画质" }
            return nil
        case .juzhi(let ref):
            if juzhiDetailTask != nil, juzhiDetail?.id != ref.dramaId { return "正在获取播放源…" }
            if juzhiDetailError != nil, juzhiDetail?.id != ref.dramaId { return "暂时无法获取其他播放源" }
            return nil
        default:
            return nil
        }
    }

    private var directQualitiesAreFresh: Bool {
        // 签名地址只在同一部视频、同一次登录里短时复用。上游拒绝时中转仍会自动刷新。
        guard let fetched = directQualitiesFetchedAt else { return false }
        return ProcessInfo.processInfo.systemUptime - fetched < 45
    }

    private func resetDirectQualities() {
        directQualityListID = UUID()
        delayedDirectQualityTask?.cancel()
        delayedDirectQualityTask = nil
        directQualityListTask?.cancel()
        directQualityListTask = nil
        directQualityListError = nil
        directQualitiesFetchedAt = nil
        directQualities = []
    }

    /// 首帧出画后延迟 4 秒再悄悄拉取 115 转码画质列表，避免与起播阶段的 115 接口/带宽争抢；
    /// 用户主动点开画质菜单时仍会立即拉取。
    private func scheduleDelayedDirectQualities() {
        delayedDirectQualityTask?.cancel()
        let request = directQualityListID
        let source = current
        let session = appState.sessionID
        delayedDirectQualityTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard visible, !Task.isCancelled, directQualityListID == request,
                  current == source, appState.sessionID == session,
                  selectedQuality == "原画", directQualitiesFetchedAt == nil else { return }
            delayedDirectQualityTask = nil
            loadDirectQualities()
        }
    }

    @discardableResult
    private func loadDirectQualities() -> Task<Void, Never>? {
        guard visible, !directQualitiesAreFresh, case .p115(_, let pickCode) = current,
              let client = appState.directClient() else { return nil }
        if let directQualityListTask { return directQualityListTask }
        let request = directQualityListID
        let source = current
        let session = appState.sessionID
        directQualityListError = nil
        let task = Task { @MainActor in
            let result: Result<[Direct115Stream], Error>
            do { result = .success(try await client.streams(pickCode: pickCode)) }
            catch { result = .failure(error) }
            guard visible, !Task.isCancelled, directQualityListID == request,
                  current == source, appState.sessionID == session else { return }
            directQualityListTask = nil
            switch result {
            case .success(let streams):
                directQualities = streams
                directQualitiesFetchedAt = ProcessInfo.processInfo.systemUptime
            case .failure(let error):
                directQualityListError = error.userMessage
            }
        }
        directQualityListTask = task
        return task
    }

    /// 记播放历史会让首页「继续观看」重新排一遍；放到播放页进场动画走完之后再记，
    /// 免得首页在后面整页重算，和打开播放页抢主线程。
    private func recordWhenPresented(_ source: PlaybackSource) {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard visible, current == source else { return }
            if animeRef != nil, historyAccount != AnimeAccount.shared.historyAccountID { return }
            RecentStore.shared.record(source)
            // 连同这一集所在的整份列表一起记下：从「继续观看」打开时选集里还有上一集、下一集
            RecentPlaylistStore.shared.remember(playlist, current: source,
                                                keep: Set(RecentStore.shared.items.map(RecentStore.key(of:))))
        }
    }

    private func loadJuzhiRoutes(for ref: JuzhiEpisodeRef, force: Bool) {
        guard visible else { return }
        if !force, juzhiDetailDramaId == ref.dramaId, juzhiDetail != nil { return }
        if !force, juzhiDetailDramaId == ref.dramaId, juzhiDetailTask != nil { return }
        juzhiDetailTask?.cancel()
        juzhiDetailDramaId = ref.dramaId
        juzhiDetailError = nil
        let targetDramaId = ref.dramaId
        juzhiDetailTask = Task { @MainActor in
            let result: Result<JuzhiVideoDetail, Error>
            do { result = .success(try await JuzhiClient.shared.fetchDetail(id: targetDramaId)) }
            catch { result = .failure(error) }
            guard visible, !Task.isCancelled, juzhiRef?.dramaId == targetDramaId else { return }
            juzhiDetailTask = nil
            switch result {
            case .success(let detail):
                juzhiDetail = detail
                juzhiDetailError = nil
                if let currentJuzhi = juzhiRef {
                    syncActiveJuzhiRouteMetadata(using: detail, currentRef: currentJuzhi)
                }
            case .failure(let error):
                juzhiDetailError = error.userMessage
            }
        }
    }

    /// 详情到达后，对齐当前在播线路的选中标识；若从旧记录进入仅有单集，顺便补全整条线路的选集列表。
    private func syncActiveJuzhiRouteMetadata(using detail: JuzhiVideoDetail, currentRef: JuzhiEpisodeRef) {
        let matchedRoute = detail.route(matchingSource: currentRef.source, sourceName: selectedQuality.isEmpty ? currentRef.sourceCn : selectedQuality)
            ?? detail.route(matchingSource: "", sourceName: selectedQuality)
        guard let route = matchedRoute else { return }
        if selectedQuality.isEmpty || selectedQuality == route.source {
            selectedQuality = route.sourceName
        }
        selectedQualityID = Self.juzhiChoiceID(for: route)
        if playlist.count <= 1, let matchedEpisode = route.episode(matching: currentRef) {
            let cover = detail.coverUrl.isEmpty ? currentRef.coverUrl : detail.coverUrl
            let fullPlaylist = route.playbackSources(
                dramaId: detail.id,
                dramaName: detail.name.isEmpty ? currentRef.dramaName : detail.name,
                coverUrl: cover
            )
            let alignedSource = PlaybackSource.juzhi(route.episodeRef(
                for: matchedEpisode,
                dramaId: detail.id,
                dramaName: detail.name.isEmpty ? currentRef.dramaName : detail.name,
                coverUrl: cover
            ))
            if fullPlaylist.contains(alignedSource) {
                playlist = fullPlaylist
            }
        }
    }

    private func load(_ source: PlaybackSource, allowVerification: Bool = false) async {
        guard visible, !Task.isCancelled, current == source else { return }
        let request = UUID()
        requestID = request
        let session = appState.sessionID
        var activeSource = source
        resetDirectQualities()
        loading = true; error = ""; animeQualities = []; animeHeaders = [:]; animeV1Context = nil; selectedQuality = ""; selectedQualityID = ""
        defer { if isCurrentRequest(request, source: activeSource, session: session) { loading = false } }
        historyAccount = AnimeAccount.shared.historyAccountID
        let resume = tracksHistory ? RecentStore.shared.position(for: source) : nil
        if tracksHistory { recordWhenPresented(source) }
        lastSavedAt = Date()
        do {
            switch source {
            case .direct(let title, let url):
                guard isCurrentRequest(request, source: activeSource, session: session), !Task.isCancelled else { return }
                #if DEBUG
                let use115Headers = ProcessInfo.processInfo.environment["HPLAYER_UI_TEST_115_HEADERS"] == "1"
                let testCookie = ProcessInfo.processInfo.environment["HPLAYER_UI_TEST_115_COOKIE"] ?? ""
                #else
                let use115Headers = false
                let testCookie = ""
                #endif
                await openAndReleaseWhenRevealed(request, source: activeSource, session: session) { hold in
                    playback.open(url, direct115: use115Headers, directCookie: testCookie, startTime: resume,
                                  title: title, deferAutoPlay: hold)
                }
            case .online(let title, let url, let headers, let qualities, let currentQuality):
                selectedQuality = !currentQuality.isEmpty ? currentQuality : (qualities.first?.title ?? "1080P 高清")
                guard isCurrentRequest(request, source: activeSource, session: session), !Task.isCancelled else { return }
                await openAndReleaseWhenRevealed(request, source: activeSource, session: session) { hold in
                    playback.open(url, customHeaders: headers, startTime: resume, streamID: activeSource.id, title: title, deferAutoPlay: hold)
                }
            case .anime(let ref):
                // 详情页记住最后看的一集：在播放器里切集、连播也算数
                ref.rememberAsLastWatched()
                let account = AnimeAccount.shared
                let access = AnimeQualityAccess(isVip: account.isSignedIn && account.displayIsVip, info: account.vipInfo)
                let resolved = try await AnimePlaybackResolver.shared.resolve(episode: ref, access: access)
                guard isCurrentRequest(request, source: activeSource, session: session), !Task.isCancelled else { return }
                animeQualities = resolved.qualities
                animeHeaders = resolved.headers
                animeV1Context = resolved.v1Context
                selectedQuality = resolved.qualityTitle
                let refresher: (() async throws -> URL)? = resolved.v1Context.map { ctx in
                    { try await AnimePlaybackResolver.shared.refreshV1StreamURL(context: ctx) }
                }
                await openAndReleaseWhenRevealed(request, source: activeSource, session: session) { hold in
                    let position = tracksHistory ? RecentStore.shared.position(for: source) : nil
                    playback.open(resolved.url, customHeaders: resolved.headers, startTime: position,
                                  refreshURL: refresher, streamID: resolved.streamID(for: ref.id),
                                  playlistRenew: resolved.format == "hls" ? refresher : nil,
                                  title: ref.episodeTitle, deferAutoPlay: hold)
                }
            case .juzhi(let ref):
                ref.rememberAsLastWatched()
                let initialRouteName = ref.sourceCn.isEmpty ? ref.source : ref.sourceCn
                selectedQuality = initialRouteName
                selectedQualityID = Self.juzhiChoiceID(source: ref.source, sourceName: initialRouteName)
                loadJuzhiRoutes(for: ref, force: false)
                let resolved = try await JuzhiClient.shared.resolvePlayback(for: ref)
                guard isCurrentRequest(request, source: activeSource, session: session), !Task.isCancelled else { return }
                selectedQuality = resolved.routeName
                selectedQualityID = Self.juzhiChoiceID(source: resolved.source, sourceName: resolved.routeName)
                // 若主线路不可播并自动回退到了其他可用线路，同步更新当前集与选集列表，确保后续切集和菜单状态一致。
                if resolved.source != ref.source {
                    JuzhiEpisodeRef.rememberRoute(dramaId: ref.dramaId, source: resolved.source, sourceName: resolved.routeName)
                    let resolvedDetail: JuzhiVideoDetail?
                    if let cached = juzhiDetail, cached.id == ref.dramaId {
                        resolvedDetail = cached
                    } else {
                        resolvedDetail = try? await JuzhiClient.shared.fetchDetail(id: ref.dramaId)
                        if let resolvedDetail, isCurrentRequest(request, source: activeSource, session: session) {
                            juzhiDetail = resolvedDetail
                            juzhiDetailDramaId = ref.dramaId
                        }
                    }
                    guard isCurrentRequest(request, source: activeSource, session: session), !Task.isCancelled else { return }
                    if let resolvedDetail,
                       let fallbackRoute = resolvedDetail.route(matchingSource: resolved.source, sourceName: resolved.routeName),
                       let fallbackEpisode = fallbackRoute.episode(matching: ref) {
                        let cover = resolvedDetail.coverUrl.isEmpty ? ref.coverUrl : resolvedDetail.coverUrl
                        let dramaName = resolvedDetail.name.isEmpty ? ref.dramaName : resolvedDetail.name
                        let updatedRef = fallbackRoute.episodeRef(for: fallbackEpisode, dramaId: resolvedDetail.id, dramaName: dramaName, coverUrl: cover)
                        let updatedSource = PlaybackSource.juzhi(updatedRef)
                        let updatedPlaylist = fallbackRoute.playbackSources(dramaId: resolvedDetail.id, dramaName: dramaName, coverUrl: cover)
                        activeSource = updatedSource
                        current = updatedSource
                        if updatedPlaylist.contains(updatedSource) {
                            playlist = updatedPlaylist
                        }
                        selectedQuality = fallbackRoute.sourceName
                        selectedQualityID = Self.juzhiChoiceID(for: fallbackRoute)
                        if tracksHistory { recordWhenPresented(updatedSource) }
                    }
                }
                await openAndReleaseWhenRevealed(request, source: activeSource, session: session) { hold in
                    playback.open(resolved.url, customHeaders: resolved.headers, startTime: resume,
                                  streamID: activeSource.id, title: activeSource.title, deferAutoPlay: hold)
                }
            case .jable(let ref):
                ref.rememberAsLastWatched()
                let jablePlayback = try await JableClient.shared.resolvePlayback(videoId: ref.videoId, allowVerification: allowVerification)
                guard isCurrentRequest(request, source: activeSource, session: session), !Task.isCancelled else { return }
                await openAndReleaseWhenRevealed(request, source: activeSource, session: session) { hold in
                    playback.open(jablePlayback.url, customHeaders: jablePlayback.headers, startTime: resume,
                                  streamID: activeSource.id, title: ref.title, subtitleIdentifier: ref.videoId, isAdultVideo: true, deferAutoPlay: hold)
                }
            case .missav(let ref):
                ref.rememberAsLastWatched()
                let missavPlayback = try await MissAVClient.shared.resolvePlayback(videoId: ref.videoId, allowVerification: allowVerification)
                guard isCurrentRequest(request, source: activeSource, session: session), !Task.isCancelled else { return }
                await openAndReleaseWhenRevealed(request, source: activeSource, session: session) { hold in
                    playback.open(missavPlayback.url, customHeaders: missavPlayback.headers, startTime: resume,
                                  streamID: activeSource.id, title: ref.title, subtitleIdentifier: ref.videoId, isAdultVideo: true, deferAutoPlay: hold)
                }
            case .p115(let title, let pickCode):
                guard let client = appState.directClient() else { throw APIError.server("请先登录 115") }
                selectedQuality = "原画"
                do {
                    let resolved = try await client.originalStream(pickCode: pickCode)
                    PlayerWindowController.shared.note("拿到原画地址")
                    guard isCurrentRequest(request, source: activeSource, session: session), !Task.isCancelled else { return }
                    let streamID = "p115:\(pickCode)"
                    let refresher = Self.originalRefresher(client, pickCode: pickCode)
                    let streamRefresher = Self.originalStreamRefresher(client, pickCode: pickCode)
                    // 拿到直链后立刻在后台单连接预热 115 CDN、片头字节与尾部索引（MP4 moov / MKV Cues），并与转屏动画并行交给内核解头解码首帧
                    LocalStreamProxy.shared.prewarm(
                        url: resolved.url,
                        headers: resolved.headers,
                        streamID: streamID,
                        resume: resume != nil,
                        renew: refresher,
                        renewStream: streamRefresher
                    )
                    await openAndReleaseWhenRevealed(request, source: activeSource, session: session) { hold in
                        playback.open(resolved.url, direct115: true, directCookie: resolved.cookie,
                                      customHeaders: resolved.headers, startTime: resume,
                                      refreshURL: refresher, refreshStream: streamRefresher,
                                      streamID: streamID, title: title,
                                      subtitleIdentifier: pickCode, deferAutoPlay: hold)
                    }
                    // 转码列表由首次播放事件延迟 4 秒或用户主动打开画质菜单触发。
                } catch {
                    guard isCurrentRequest(request, source: activeSource, session: session), !Task.isCancelled else { return }
                    loadDirectQualities()
                    throw APIError.server("原画无法打开：\(error.userMessage)。请重试或手动选择其他画质")
                }
            }
        } catch {
            if isCurrentRequest(request, source: activeSource, session: session), !Task.isCancelled {
                self.error = error.userMessage
            }
        }
    }

    /// 窗口仍在转屏淡入前就先异步交给内核建连、解头、缓冲并解码首帧（先暂挂不发声），
    /// 等窗口转好淡入那一刻立刻放开起播；已经转好（或重试、切集）时直接起播。
    private func openAndReleaseWhenRevealed(
        _ request: UUID,
        source: PlaybackSource,
        session: UUID,
        start: (Bool) -> Void
    ) async {
        let holdForReveal = PlayerWindowController.shared.needsRevealHold
        start(holdForReveal)
        if isCurrentRequest(request, source: source, session: session) {
            loading = false
        }
        guard holdForReveal else { return }
        await PlayerWindowController.shared.waitUntilRevealed()
        guard isCurrentRequest(request, source: source, session: session), !Task.isCancelled else { return }
        playback.releaseRevealHold()
    }

    /// 旧的同集加载、重试或画质请求也可能晚到；只有当前请求可以更新播放器。
    private func isCurrentRequest(_ request: UUID, source: PlaybackSource, session: UUID) -> Bool {
        guard visible, requestID == request, current == source else { return false }
        if case .p115 = source { return appState.sessionID == session }
        return true
    }

    private func requestQuality(_ id: String) {
        let source = current
        Task { _ = await switchQuality(id, source: source) }
    }

    /// 115 原画（常见为 MKV）不兼容原生 AirPlay 时，自动尝试拉取第一档转码 HLS 流供隔空播放使用。
    private func resolveAirPlayFallbackStream() async -> CastResolvedStream? {
        guard case .p115(_, let pickCode) = current,
              let client = appState.directClient() else { return nil }
        if !directQualitiesAreFresh, let task = loadDirectQualities() {
            await task.value
        }
        guard case .p115(_, let currentPickCode) = current, currentPickCode == pickCode,
              let chosen = directQualities.first else { return nil }
        let headers = PlaybackController.direct115Headers(cookie: client.cookie)
        let refresher = Self.streamRefresher(client, pickCode: pickCode, title: chosen.title)
        let proxyURL = await LocalStreamProxy.shared.localURL(
            for: chosen.url,
            headers: headers,
            streamID: "p115:\(pickCode):hls:\(chosen.title)",
            playlistRenew: refresher
        )
        return CastResolvedStream(
            url: proxyURL ?? chosen.url,
            headers: proxyURL == nil ? headers : [:],
            qualityNotice: "原画格式不支持隔空播放，已自动切换为 \(chosen.title)"
        )
    }

    /// 自动重连时换新的 115 原画地址：旧地址可能已过期，或者连接被 115 限制
    private static func originalRefresher(_ client: Direct115Client, pickCode: String) -> () async throws -> URL {
        { try await client.originalURL(pickCode: pickCode, useCache: false) }
    }

    /// 自动重连/中转换链时连同新颁发的 `Set-Cookie` 与绑定 UA 一并刷新，避免旧 Cookie 失效。
    private static func originalStreamRefresher(_ client: Direct115Client, pickCode: String) -> () async throws -> LocalStreamProxy.RenewedUpstream {
        {
            let resolved = try await client.originalStream(pickCode: pickCode, useCache: false)
            return LocalStreamProxy.RenewedUpstream(url: resolved.url, headers: resolved.headers)
        }
    }

    /// 自动重连时换新的 115 转码地址，按画质名称找回同一档
    private static func streamRefresher(_ client: Direct115Client, pickCode: String, title: String) -> () async throws -> URL {
        {
            let streams = try await client.streams(pickCode: pickCode)
            return try Direct115Stream.url(forQuality: title, in: streams)
        }
    }

    private func switchQuality(_ id: String, source: PlaybackSource) async -> UUID? {
        guard visible, !Task.isCancelled, current == source else { return nil }

        // 橘汁播放源切换：在画质菜单中直接选择其他播放源，解析后原地保留播放进度无缝切换，并同步更新选集队列与记忆线路。
        // JuzhiEpisodeRef.id 只含 dramaId 与 episode，更新 current 的 source/path 不会触发 .task(id: current.id) 重复加载。
        if case .juzhi(let ref) = source {
            guard let detail = juzhiDetail, detail.id == ref.dramaId else { return nil }
            let matched = detail.routesMatching(episode: ref)
            guard let target = matched.first(where: { Self.juzhiChoiceID(for: $0.route) == id }) else { return nil }
            let targetChoiceID = Self.juzhiChoiceID(for: target.route)
            if targetChoiceID == selectedQualityID, !loading, error.isEmpty, playback.error.isEmpty, playback.canRetryInPlace {
                return nil
            }

            let request = UUID()
            requestID = request
            let session = appState.sessionID
            let preservePosition = playback.canRetryInPlace
            let savedPosition = preservePosition || !tracksHistory ? nil : RecentStore.shared.position(for: source)
            let previousQuality = selectedQuality
            let previousQualityID = selectedQualityID
            var activeSource = source

            loading = true
            error = ""
            defer {
                if isCurrentRequest(request, source: activeSource, session: session) {
                    loading = false
                }
            }

            do {
                let resolved = try await JuzhiClient.shared.resolveStream(
                    source: target.episode.source,
                    sourceName: target.route.sourceName,
                    path: target.episode.path
                )
                guard isCurrentRequest(request, source: activeSource, session: session), !Task.isCancelled else { return nil }

                let cover = detail.coverUrl.isEmpty ? ref.coverUrl : detail.coverUrl
                let dramaName = detail.name.isEmpty ? ref.dramaName : detail.name
                let updatedRef = target.route.episodeRef(
                    for: target.episode,
                    dramaId: detail.id,
                    dramaName: dramaName,
                    coverUrl: cover
                )
                let updatedSource = PlaybackSource.juzhi(updatedRef)
                let updatedPlaylist = target.route.playbackSources(
                    dramaId: detail.id,
                    dramaName: dramaName,
                    coverUrl: cover
                )

                activeSource = updatedSource
                current = updatedSource
                if updatedPlaylist.contains(updatedSource) {
                    playlist = updatedPlaylist
                }
                selectedQuality = target.route.sourceName
                selectedQualityID = targetChoiceID

                updatedRef.rememberAsLastWatched()
                if tracksHistory {
                    RecentStore.shared.record(updatedSource)
                    RecentPlaylistStore.shared.remember(
                        playlist,
                        current: updatedSource,
                        keep: Set(RecentStore.shared.items.map(RecentStore.key(of:)))
                    )
                }

                playback.open(
                    resolved.url,
                    customHeaders: resolved.headers,
                    preservingPosition: preservePosition,
                    startTime: savedPosition,
                    streamID: activeSource.id,
                    title: updatedRef.episodeTitle
                )
                return request
            } catch {
                if isCurrentRequest(request, source: activeSource, session: session), !Task.isCancelled {
                    selectedQuality = previousQuality
                    selectedQualityID = previousQualityID
                    if playback.canRetryInPlace && playback.error.isEmpty {
                        playback.notice = "切换「\(target.route.sourceName)」失败：\(error.userMessage)"
                    } else {
                        self.error = error.userMessage
                    }
                }
                return nil
            }
        }

        // 动漫画质切换：v1 模式下按需向服务端重新兑换新画质地址（并保留当前播放进度及 4032 会员提示）；
        // 旧版模式直接切换预解析地址。current 不动，所以不会触发 .task(id:) 再加载一遍。
        if case .anime = source {
            guard let chosen = animeQualities.first(where: { "online-\($0.id)" == id }) else { return nil }
            if let ctx = animeV1Context {
                let targetCode = chosen.qualityCode ?? chosen.id
                if targetCode == ctx.activeQuality, !loading, error.isEmpty, playback.error.isEmpty, playback.canRetryInPlace {
                    return nil
                }
                let request = UUID()
                requestID = request
                let session = appState.sessionID
                let preservePosition = playback.canRetryInPlace
                let savedPosition = preservePosition || !tracksHistory ? nil : RecentStore.shared.position(for: source)
                loading = true; error = ""
                defer { if isCurrentRequest(request, source: source, session: session) { loading = false } }
                do {
                    let switched = try await AnimePlaybackResolver.shared.switchV1Quality(
                        to: targetCode,
                        context: ctx,
                        title: source.title
                    )
                    guard isCurrentRequest(request, source: source, session: session), !Task.isCancelled else { return nil }
                    animeV1Context = switched.v1Context
                    animeQualities = switched.qualities
                    animeHeaders = switched.headers
                    selectedQuality = switched.qualityTitle
                    let refresher: (() async throws -> URL)? = switched.v1Context.map { newCtx in
                        { try await AnimePlaybackResolver.shared.refreshV1StreamURL(context: newCtx) }
                    }
                    playback.open(
                        switched.url,
                        customHeaders: switched.headers,
                        preservingPosition: preservePosition,
                        startTime: savedPosition,
                        refreshURL: refresher,
                        streamID: switched.streamID(for: source.id),
                        playlistRenew: switched.format == "hls" ? refresher : nil
                    )
                    return request
                } catch {
                    if isCurrentRequest(request, source: source, session: session), !Task.isCancelled {
                        if playback.canRetryInPlace && playback.error.isEmpty {
                            playback.notice = error.userMessage
                        } else {
                            self.error = error.userMessage
                        }
                    }
                    return nil
                }
            }

            guard chosen.title != selectedQuality else { return nil }
            let request = UUID()
            requestID = request
            let session = appState.sessionID
            let preservePosition = playback.canRetryInPlace
            let savedPosition = preservePosition || !tracksHistory ? nil : RecentStore.shared.position(for: source)
            loading = true; error = ""
            defer { if isCurrentRequest(request, source: source, session: session) { loading = false } }
            selectedQuality = chosen.title
            playback.open(chosen.url, customHeaders: animeHeaders, preservingPosition: preservePosition, startTime: savedPosition, streamID: "\(source.id)|\(chosen.id)")
            return request
        }

        // 在线动漫画质切换
        if case .online(let title, _, let headers, let qualities, _) = source {
            guard let chosen = qualities.first(where: { "online-\($0.id)" == id }),
                  chosen.title != selectedQuality else { return nil }
            let request = UUID()
            requestID = request
            let session = appState.sessionID
            let preservePosition = playback.canRetryInPlace
            let savedPosition = preservePosition || !tracksHistory ? nil : RecentStore.shared.position(for: source)
            loading = true; error = ""
            defer { if isCurrentRequest(request, source: source, session: session) { loading = false } }
            selectedQuality = chosen.title
            let updatedSource = PlaybackSource.online(
                title: title,
                url: chosen.url,
                headers: headers,
                qualities: qualities,
                currentQuality: chosen.title
            )
            current = updatedSource
            playback.open(chosen.url, customHeaders: headers, preservingPosition: preservePosition, startTime: savedPosition, streamID: updatedSource.id)
            return request
        }

        guard case .p115(let title, let pickCode) = source,
              let client = appState.directClient() else { return nil }
        // 原画已经打开时无需重新发请求，也让尚在获取的转码菜单继续完成。
        if id == "direct-original", selectedQuality == "原画", !loading,
           error.isEmpty, playback.error.isEmpty, playback.canRetryInPlace { return nil }
        let requestedStream: Direct115Stream?
        if id == "direct-original" {
            requestedStream = nil
        } else {
            guard id.hasPrefix("direct-"), let index = Int(id.dropFirst(7)),
                  directQualities.indices.contains(index) else { return nil }
            requestedStream = directQualities[index]
        }
        let request = UUID()
        requestID = request
        let session = appState.sessionID
        let preservePosition = playback.canRetryInPlace
        let savedPosition = preservePosition || !tracksHistory ? nil : RecentStore.shared.position(for: source)
        loading = true; error = ""
        defer { if isCurrentRequest(request, source: source, session: session) { loading = false } }
        do {
            if let requestedStream {
                if let task = loadDirectQualities() { await task.value }
                guard isCurrentRequest(request, source: source, session: session), !Task.isCancelled else { return nil }
                guard directQualitiesAreFresh else { throw APIError.server(directQualityListError ?? "该画质暂不可用") }
                let url = try Direct115Stream.url(forQuality: requestedStream.title, in: directQualities)
                selectedQuality = requestedStream.title
                let refresher = Self.streamRefresher(client, pickCode: pickCode, title: requestedStream.title)
                playback.open(url, direct115: true, directCookie: client.cookie, preservingPosition: preservePosition, startTime: savedPosition,
                              refreshURL: refresher, streamID: "p115:\(pickCode):hls:\(requestedStream.title)", playlistRenew: refresher,
                              title: title, subtitleIdentifier: pickCode)
            } else {
                let resolved = try await client.originalStream(pickCode: pickCode)
                guard isCurrentRequest(request, source: source, session: session), !Task.isCancelled else { return nil }
                selectedQuality = "原画"
                playback.open(resolved.url, direct115: true, directCookie: resolved.cookie,
                              customHeaders: resolved.headers, preservingPosition: preservePosition, startTime: savedPosition,
                              refreshURL: Self.originalRefresher(client, pickCode: pickCode),
                              refreshStream: Self.originalStreamRefresher(client, pickCode: pickCode),
                              streamID: "p115:\(pickCode)", title: title, subtitleIdentifier: pickCode)
            }
            return request
        } catch {
            if isCurrentRequest(request, source: source, session: session), !Task.isCancelled {
                self.error = error.userMessage
            }
            return nil
        }
    }
}
