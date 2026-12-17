import SwiftUI

/// 115 网盘无损音乐库二级路由：从音乐库推入选择扫描目录、专辑详情或歌手详情。
enum MusicRoute: Hashable {
    case folderPicker
    case album(String)
    case artist(String)
}

/// 115 网盘无损音乐库主页面：
/// 支持多选 115 文件夹或全盘扫描无损音频（FLAC / APE / WAV / ALAC / DSD / WV / MP3 / M4A / Opus），
/// 按歌曲 / 专辑 / 歌手 / 喜欢浏览，自动匹配高清专辑封面与同步滚动歌词，直连 115 原文件流无损播放。
struct MusicLibraryView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var navigation: HomeNavigation
    @ObservedObject private var store = MusicLibraryStore.shared
    @ObservedObject private var scanner = MusicCloudScanner.shared
    @ObservedObject private var player = MusicPlaybackEngine.shared

    @State private var segment = "tracks"
    @State private var searchText = ""
    @State private var sortOrder: MusicSortOrder = .defaultOrder
    @State private var confirmClear = false
    @State private var matchingArtworks = false
    @State private var artworkMatchTask: Task<Void, Never>?

    private var filteredTracks: [MusicTrack] {
        store.filteredTracks(query: searchText, sort: sortOrder, onlyFavorites: segment == "favorites")
    }

    private var filteredAlbums: [MusicAlbumGroup] {
        let all = store.albums
        let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return all }
        return all.filter {
            $0.title.localizedCaseInsensitiveContains(keyword)
                || $0.artist.localizedCaseInsensitiveContains(keyword)
        }
    }

    private var filteredArtists: [MusicArtistGroup] {
        let all = store.artists
        let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else { return all }
        return all.filter { $0.name.localizedCaseInsensitiveContains(keyword) }
    }

    var body: some View {
        Group {
            if !appState.isAuthenticated {
                EmptyStateView(
                    icon: AppIcon.cloudLocked.name,
                    title: "登录 115 后使用无损音乐库",
                    message: "直接扫描并播放你 115 网盘里的 FLAC、APE、WAV、DSD 等无损音频，手机直连无需服务器。",
                    actionTitle: "登录 115",
                    action: { navigation.path.append(CloudRoute.login) }
                )
            } else if store.tracks.isEmpty && !scanner.isRunning {
                emptyLibraryView
            } else {
                populatedLibraryView
            }
        }
        .background(Theme.pageBackground.ignoresSafeArea())
        .navigationTitle("115 音乐库")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            if appState.isAuthenticated {
                ToolbarItem(placement: .primaryAction) {
                    topRightMenu
                }
            }
        }
        .onAppear {
            store.selectAccount(appState.libraryAccountID)
            player.bind(appState: appState)
        }
        .onChange(of: appState.sessionID) { _ in
            store.selectAccount(appState.libraryAccountID)
            player.bind(appState: appState)
        }
        .onDisappear {
            artworkMatchTask?.cancel()
            matchingArtworks = false
        }
        .alert("清空音乐库索引？", isPresented: $confirmClear) {
            Button("清空索引", role: .destructive) {
                store.clearLibrary()
                scanner.reset()
                HUD.show("已清空音乐库索引", .neutral)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("仅移除 HPlayer 本地的音乐列表记录，不会删除 115 网盘里的原音频文件。")
        }
        .accessibilityIdentifier("music.library")
    }

    // MARK: 顶栏菜单

    private var topRightMenu: some View {
        Menu {
            Button {
                navigation.path.append(MusicRoute.folderPicker)
            } label: {
                Label("选择 115 文件夹扫描", image: AppIcon.scan.name)
            }

            if !store.scannedFolders.isEmpty {
                Button {
                    startScan(roots: store.scannedFolders)
                } label: {
                    Label("重新扫描已选目录", image: AppIcon.refresh.name)
                }
                .disabled(scanner.isRunning)
            }

            Button {
                startScan(roots: [])
            } label: {
                Label("扫描整个 115 网盘", image: AppIcon.folder.name)
            }
            .disabled(scanner.isRunning)

            if !store.tracks.isEmpty {
                Section {
                    Menu {
                        ForEach(MusicSortOrder.allCases) { order in
                            Button {
                                sortOrder = order
                            } label: {
                                if sortOrder == order {
                                    Label(order.title, image: AppIcon.check.name)
                                } else {
                                    Text(order.title)
                                }
                            }
                        }
                    } label: {
                        Label("排序方式", image: AppIcon.sort.name)
                    }

                    Button {
                        matchMissingArtworks()
                    } label: {
                        Label(matchingArtworks ? "正在匹配封面…" : "匹配缺失专辑封面", image: AppIcon.posterBatch.name)
                    }
                    .disabled(matchingArtworks)
                }

                Section {
                    Button(role: .destructive) {
                        confirmClear = true
                    } label: {
                        Label("清空音乐库索引", image: AppIcon.trash.name)
                    }
                }
            }
        } label: {
            Image(icon: .more)
                .font(.scaled(18, weight: Theme.iconWeight))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("音乐库菜单")
        .accessibilityIdentifier("music.library.menu")
    }

    // MARK: 空状态引导

    private var emptyLibraryView: some View {
        ScrollView {
            VStack(spacing: Theme.Space.xl) {
                EmptyStateMark(.audio, size: 120)
                    .padding(.top, Theme.Space.section)

                VStack(spacing: Theme.Space.sm) {
                    Text("打造你的 115 无损音乐库")
                        .font(Theme.Typo.detailTitle)
                        .foregroundStyle(Theme.textPrimary)
                        .multilineTextAlignment(.center)
                    Text("直连播放 115 网盘中的 FLAC、APE、WAV、ALAC、DSD 与 MP3，支持后台熄屏播放、自动同步歌词与高清封面。")
                        .font(Theme.Typo.meta)
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                        .frame(maxWidth: 320)
                }

                VStack(spacing: Theme.Space.md) {
                    Button {
                        navigation.path.append(MusicRoute.folderPicker)
                    } label: {
                        HStack(spacing: Theme.Space.sm) {
                            Image(icon: .scan)
                                .font(.scaled(16, weight: Theme.iconWeight))
                            Text("选择 115 音乐文件夹")
                        }
                    }
                    .buttonStyle(PrimaryActionStyle())
                    .accessibilityIdentifier("music.empty.pickFolders")

                    Button("扫描整个网盘音频") {
                        startScan(roots: [])
                    }
                    .buttonStyle(SecondaryActionStyle())
                    .accessibilityIdentifier("music.empty.scanAll")
                }
                .frame(maxWidth: 320)

                ManagementBanner(text: "在「网盘」里直接点开任意无损音频文件也能立刻播放；在文件夹里放同名 .lrc 文件会自动优先加载本地歌词。")
                    .frame(maxWidth: 480)
            }
            .padding(.horizontal, Theme.contentInset)
            .padding(.bottom, 100)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
    }

    // MARK: 曲库主体

    private var populatedLibraryView: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.Space.lg) {
                if scanner.isRunning || scanner.phase == .failed {
                    scannerStatusCard
                }

                summaryAndActionsCard

                searchBar

                CountSegmentedControl(
                    segments: [
                        CountSegment(id: "tracks", title: "歌曲", count: store.tracks.count),
                        CountSegment(id: "albums", title: "专辑", count: store.albums.count),
                        CountSegment(id: "artists", title: "歌手", count: store.artists.count),
                        CountSegment(id: "favorites", title: "喜欢", count: store.favorites.count),
                    ],
                    selection: $segment,
                    identifierPrefix: "music.segment"
                )

                switch segment {
                case "albums":
                    albumsGrid
                case "artists":
                    artistsList
                default:
                    tracksList
                }
            }
            .padding(.horizontal, Theme.contentInset)
            .padding(.top, Theme.Space.md)
            .padding(.bottom, player.currentTrack != nil ? 120 : 40)
        }
        .scrollIndicators(.hidden)
    }

    // MARK: 扫描进度卡片

    private var scannerStatusCard: some View {
        VStack(alignment: .leading, spacing: Theme.Space.md) {
            HStack(spacing: Theme.Space.sm) {
                Image(icon: scanner.phase == .failed ? .alert : .scan)
                    .font(.scaled(16, weight: Theme.iconWeight))
                    .foregroundStyle(scanner.phase == .failed ? Theme.warning : Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(scanner.phase == .failed ? "扫描中断" : "正在扫描「\(scanner.scopeName)」")
                        .font(Theme.Typo.row.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    if scanner.phase == .failed {
                        Text(scanner.lastError)
                            .font(Theme.Typo.caption)
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(2)
                    } else {
                        Text("当前：\(scanner.currentFolderName) · 已发现 \(scanner.progress.discoveredTracks) 首（\(scanner.progress.losslessTracks) 首无损）")
                            .font(Theme.Typo.caption.monospacedDigit())
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if scanner.isRunning {
                    Button("停止") {
                        scanner.cancel()
                    }
                    .font(Theme.Typo.caption.weight(.semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.horizontal, Theme.Space.md)
                    .frame(height: 30)
                    .background(Theme.surfaceHigh, in: Capsule())
                } else {
                    Button("关闭") {
                        scanner.reset()
                    }
                    .font(Theme.Typo.caption.weight(.semibold))
                    .foregroundStyle(Theme.textSecondary)
                }
            }

            if scanner.isRunning {
                let total = max(scanner.progress.discoveredFolders, 1)
                ThinProgressBar(fraction: Double(scanner.progress.scannedFolders) / Double(total))
            }
        }
        .padding(Theme.Space.lg)
        .surfaceCard()
    }

    // MARK: 概览统计 + 全部播放 / 随机播放

    private var summaryAndActionsCard: some View {
        VStack(alignment: .leading, spacing: Theme.Space.md) {
            HStack(alignment: .firstTextBaseline) {
                HStack(spacing: Theme.Space.sm) {
                    Text("\(store.tracks.count) 首曲目")
                        .font(Theme.Typo.headline.monospacedDigit())
                        .foregroundStyle(Theme.textPrimary)
                    if store.losslessCount > 0 {
                        TagBadge(text: "\(store.losslessCount) 首无损", style: .accent)
                    }
                }
                Spacer(minLength: Theme.Space.sm)
                Text(formatCapacity(store.totalSizeBytes))
                    .font(Theme.Typo.caption.monospacedDigit())
                    .foregroundStyle(Theme.textTertiary)
            }

            HStack(spacing: Theme.Space.md) {
                Button {
                    let list = filteredTracks.isEmpty ? store.tracks : filteredTracks
                    player.playAll(list, shuffled: false, appState: appState)
                } label: {
                    HStack(spacing: Theme.Space.xs + 2) {
                        Image(icon: .play)
                            .font(.scaled(14, weight: .semibold))
                        Text("播放全部")
                    }
                }
                .buttonStyle(ActionButtonStyle(kind: .primary, minHeight: 44))
                .disabled(store.tracks.isEmpty)
                .accessibilityIdentifier("music.playAll")

                Button {
                    let list = filteredTracks.isEmpty ? store.tracks : filteredTracks
                    player.playAll(list, shuffled: true, appState: appState)
                } label: {
                    HStack(spacing: Theme.Space.xs + 2) {
                        Image(icon: .sparkles)
                            .font(.scaled(14, weight: Theme.iconWeight))
                        Text("随机播放")
                    }
                }
                .buttonStyle(ActionButtonStyle(kind: .secondary, minHeight: 44))
                .disabled(store.tracks.isEmpty)
                .accessibilityIdentifier("music.shuffleAll")
            }
        }
        .padding(Theme.Space.lg)
        .surfaceCard()
    }

    // MARK: 本地快速检索栏

    private var searchBar: some View {
        HStack(spacing: Theme.Space.sm) {
            Image(icon: .search)
                .font(.scaled(15, weight: Theme.iconWeight))
                .foregroundStyle(Theme.textTertiary)
            TextField("搜索曲名、歌手、专辑或格式（如 FLAC）", text: $searchText)
                .font(Theme.Typo.row)
                .foregroundStyle(Theme.textPrimary)
                .submitLabel(.search)
                .accessibilityIdentifier("music.searchField")
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(icon: .clear)
                        .font(.scaled(15, weight: Theme.iconWeight))
                        .foregroundStyle(Theme.textTertiary)
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, Theme.Space.md)
        .frame(height: 40)
        .fieldChrome(focused: !searchText.isEmpty)
    }

    // MARK: 歌曲列表

    @ViewBuilder
    private var tracksList: some View {
        let list = filteredTracks
        if list.isEmpty {
            VStack(spacing: Theme.Space.sm) {
                Text(segment == "favorites" ? "还没有喜欢的歌曲" : "没有找到匹配的歌曲")
                    .font(Theme.Typo.row.weight(.medium))
                    .foregroundStyle(Theme.textSecondary)
                Text(segment == "favorites" ? "在播放页或歌曲菜单中点亮爱心即可收藏到这里。" : "换个关键词，或点右上角菜单扫描更多 115 文件夹。")
                    .font(Theme.Typo.caption)
                    .foregroundStyle(Theme.textTertiary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Theme.Space.section)
        } else {
            LazyVStack(spacing: Theme.Space.sm) {
                ForEach(list) { track in
                    MusicTrackRow(
                        track: track,
                        isPlaying: player.currentTrack?.pickCode == track.pickCode,
                        isFavorite: store.isFavorite(track.pickCode),
                        onTap: {
                            Haptics.tap()
                            player.play(track: track, in: list, appState: appState)
                        },
                        onPlayNext: {
                            player.insertNext(track, appState: appState)
                            HUD.show("已设为下一首播放", .success)
                        },
                        onAppendQueue: {
                            player.appendToQueue(track, appState: appState)
                            HUD.show("已加入待播列表", .success)
                        },
                        onToggleFavorite: {
                            Haptics.select()
                            store.toggleFavorite(track.pickCode)
                        },
                        onRemove: {
                            store.remove(pickCodes: [track.pickCode])
                            HUD.show("已从音乐库移除", .neutral)
                        }
                    )
                }
            }
        }
    }

    // MARK: 专辑两列网格

    private var albumsGrid: some View {
        let list = filteredAlbums
        let columns = [
            GridItem(.flexible(), spacing: Theme.Space.md),
            GridItem(.flexible(), spacing: Theme.Space.md),
        ]
        return Group {
            if list.isEmpty {
                Text("暂无专辑")
                    .font(Theme.Typo.meta)
                    .foregroundStyle(Theme.textTertiary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Theme.Space.section)
            } else {
                LazyVGrid(columns: columns, spacing: Theme.Space.lg) {
                    ForEach(list) { album in
                        NavigationLink(value: MusicRoute.album(album.id)) {
                            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                                ZStack(alignment: .bottomTrailing) {
                                    MusicArtworkView(
                                        urlString: album.artworkURL,
                                        cornerRadius: Theme.Radius.card,
                                        iconSize: 32,
                                        maxPixel: 480
                                    )
                                    .aspectRatio(1, contentMode: .fit)

                                    if !album.primaryFormat.isEmpty {
                                        TagBadge(text: album.primaryFormat, style: .onArtwork)
                                            .padding(Theme.Space.sm)
                                    }
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(album.title)
                                        .font(Theme.Typo.row.weight(.semibold))
                                        .foregroundStyle(Theme.textPrimary)
                                        .lineLimit(1)
                                    Text("\(album.artist) · \(album.tracks.count) 首")
                                        .font(Theme.Typo.caption.monospacedDigit())
                                        .foregroundStyle(Theme.textTertiary)
                                        .lineLimit(1)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.pressable(scale: 0.97))
                    }
                }
            }
        }
    }

    // MARK: 歌手列表

    private var artistsList: some View {
        let list = filteredArtists
        return Group {
            if list.isEmpty {
                Text("暂无歌手信息")
                    .font(Theme.Typo.meta)
                    .foregroundStyle(Theme.textTertiary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Theme.Space.section)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { index, artist in
                        NavigationLink(value: MusicRoute.artist(artist.id)) {
                            HStack(spacing: Theme.Space.md) {
                                MusicArtworkView(
                                    urlString: artist.artworkURL,
                                    cornerRadius: 22,
                                    iconSize: 16,
                                    maxPixel: 180
                                )
                                .frame(width: 44, height: 44)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(artist.name)
                                        .font(Theme.Typo.row.weight(.medium))
                                        .foregroundStyle(Theme.textPrimary)
                                        .lineLimit(1)
                                    Text("\(artist.albumCount) 张专辑 · \(artist.tracks.count) 首曲目")
                                        .font(Theme.Typo.caption.monospacedDigit())
                                        .foregroundStyle(Theme.textTertiary)
                                }
                                Spacer(minLength: 0)
                                Image(icon: .forward)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Theme.textMuted)
                            }
                            .padding(.horizontal, Theme.Space.lg)
                            .frame(minHeight: 60)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.pressable(scale: 0.985))
                        if index < list.count - 1 {
                            RowDivider(leading: 72)
                        }
                    }
                }
                .surfaceCard()
            }
        }
    }

    // MARK: 动作

    private func startScan(roots: [MusicSavedFolder]) {
        guard let client = appState.directClient() else {
            HUD.show("请先登录 115 网盘", .warning)
            return
        }
        store.selectAccount(appState.libraryAccountID)
        scanner.start(roots: roots, client: client, store: store) { discovered in
            if discovered > 0 {
                HUD.show("扫描完成，共发现 \(discovered) 首音频", .success)
                matchMissingArtworks()
            } else {
                HUD.show("所选目录中未发现音频文件", .neutral)
            }
        }
    }

    private func matchMissingArtworks() {
        guard !matchingArtworks else { return }
        matchingArtworks = true
        let candidates = store.albums.filter { $0.artworkURL == nil }.compactMap { $0.tracks.first }
        guard !candidates.isEmpty else {
            matchingArtworks = false
            HUD.show("所有专辑均已匹配封面", .neutral)
            return
        }
        artworkMatchTask?.cancel()
        artworkMatchTask = Task {
            var matched = 0
            for track in candidates.prefix(40) {
                guard !Task.isCancelled else { break }
                if let url = await MusicMetadataService.shared.fetchArtworkURL(for: track) {
                    store.applyArtwork(url, toTrackPickCode: track.pickCode, propagateToAlbum: true)
                    matched += 1
                }
                try? await Task.sleep(nanoseconds: 180_000_000)
            }
            matchingArtworks = false
            if matched > 0 {
                HUD.show("已为 \(matched) 张专辑匹配高清封面", .success)
            }
        }
    }
}

// MARK: - 单曲行

struct MusicTrackRow: View {
    let track: MusicTrack
    let isPlaying: Bool
    let isFavorite: Bool
    let onTap: () -> Void
    let onPlayNext: () -> Void
    let onAppendQueue: () -> Void
    let onToggleFavorite: () -> Void
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: Theme.Space.md) {
            Button(action: onTap) {
                HStack(spacing: Theme.Space.md) {
                    ZStack {
                        MusicArtworkView(
                            urlString: track.artworkURL,
                            cornerRadius: Theme.Radius.poster,
                            iconSize: 18,
                            maxPixel: 200
                        )
                        if isPlaying {
                            RoundedRectangle(cornerRadius: Theme.Radius.poster, style: .continuous)
                                .fill(Theme.ink.opacity(Theme.Opacity.medium))
                            Image(icon: .nowPlaying)
                                .font(.scaled(18, weight: Theme.iconWeight))
                                .foregroundStyle(Theme.HUD.playerAccent)
                        }
                    }
                    .frame(width: 48, height: 48)

                    VStack(alignment: .leading, spacing: Theme.Space.xs) {
                        Text(track.title)
                            .font(Theme.Typo.row.weight(isPlaying ? .semibold : .medium))
                            .foregroundStyle(isPlaying ? Theme.accent : Theme.textPrimary)
                            .lineLimit(1)

                        HStack(spacing: Theme.Space.xs + 2) {
                            TagBadge(
                                text: track.isHiRes ? "Hi-Res" : track.formatBadge,
                                style: track.isLossless ? .accent : .outline
                            )
                            Text(track.subtitleLine)
                                .font(Theme.Typo.caption)
                                .foregroundStyle(Theme.textTertiary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: Theme.Space.xs)

                    VStack(alignment: .trailing, spacing: Theme.Space.xs) {
                        if let duration = track.duration, duration > 0 {
                            Text(MusicPlaybackEngine.formatClock(duration))
                                .font(Theme.Typo.caption.monospacedDigit())
                                .foregroundStyle(Theme.textSecondary)
                        } else if track.size > 0 {
                            Text(formatSize(track.size))
                                .font(Theme.Typo.caption.monospacedDigit())
                                .foregroundStyle(Theme.textTertiary)
                        }
                        if isFavorite {
                            Image(icon: .heartFill)
                                .font(.scaled(11, weight: Theme.iconWeight))
                                .foregroundStyle(Theme.accent)
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable(scale: 0.985))

            Menu {
                Button(action: onPlayNext) {
                    Label("下一首播放", image: AppIcon.skip.name)
                }
                Button(action: onAppendQueue) {
                    Label("加入待播列表", image: AppIcon.playlist.name)
                }
                Button(action: onToggleFavorite) {
                    Label(isFavorite ? "取消喜欢" : "喜欢", image: (isFavorite ? AppIcon.heartFill : AppIcon.heart).name)
                }
                Divider()
                Button(role: .destructive, action: onRemove) {
                    Label("从音乐库移除", image: AppIcon.remove.name)
                }
            } label: {
                Image(icon: .more)
                    .font(.scaled(16, weight: Theme.iconWeight))
                    .foregroundStyle(Theme.textTertiary)
                    .frame(width: 40, height: 48)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("更多操作")
        }
        .padding(.vertical, Theme.Space.xs)
        .padding(.leading, Theme.Space.sm)
        .padding(.trailing, Theme.Space.xs)
        .background(isPlaying ? Theme.accentWash : Theme.surface,
                    in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .strokeBorder(isPlaying ? Theme.accent.opacity(0.35) : Theme.hairline, lineWidth: Theme.Stroke.hairline)
        }
    }
}

// MARK: - 专辑详情页

struct MusicAlbumDetailView: View {
    let albumID: String
    @EnvironmentObject private var appState: AppState
    @ObservedObject private var store = MusicLibraryStore.shared
    @ObservedObject private var player = MusicPlaybackEngine.shared

    private var album: MusicAlbumGroup? {
        store.albums.first { $0.id == albumID }
    }

    var body: some View {
        Group {
            if let album {
                ScrollView {
                    VStack(spacing: Theme.Space.xl) {
                        VStack(spacing: Theme.Space.md) {
                            MusicArtworkView(
                                urlString: album.artworkURL,
                                cornerRadius: Theme.Radius.card,
                                iconSize: 44,
                                maxPixel: ArtworkSize.poster
                            )
                            .frame(width: 210, height: 210)

                            VStack(spacing: Theme.Space.xs) {
                                Text(album.title)
                                    .font(Theme.Typo.detailTitle)
                                    .foregroundStyle(Theme.textPrimary)
                                    .multilineTextAlignment(.center)
                                Text("\(album.artist) · \(album.tracks.count) 首 · \(formatCapacity(album.totalSize))")
                                    .font(Theme.Typo.meta.monospacedDigit())
                                    .foregroundStyle(Theme.textSecondary)
                            }

                            HStack(spacing: Theme.Space.md) {
                                Button {
                                    player.playAll(album.tracks, shuffled: false, appState: appState)
                                } label: {
                                    HStack(spacing: Theme.Space.xs + 2) {
                                        Image(icon: .play).font(.scaled(14, weight: .semibold))
                                        Text("播放专辑")
                                    }
                                }
                                .buttonStyle(ActionButtonStyle(kind: .primary, minHeight: 44))

                                Button {
                                    player.playAll(album.tracks, shuffled: true, appState: appState)
                                } label: {
                                    HStack(spacing: Theme.Space.xs + 2) {
                                        Image(icon: .sparkles).font(.scaled(14, weight: Theme.iconWeight))
                                        Text("随机")
                                    }
                                }
                                .buttonStyle(ActionButtonStyle(kind: .secondary, minHeight: 44))
                            }
                            .padding(.top, Theme.Space.xs)
                        }
                        .padding(.top, Theme.Space.sm)

                        LazyVStack(spacing: Theme.Space.sm) {
                            ForEach(album.tracks) { track in
                                MusicTrackRow(
                                    track: track,
                                    isPlaying: player.currentTrack?.pickCode == track.pickCode,
                                    isFavorite: store.isFavorite(track.pickCode),
                                    onTap: {
                                        Haptics.tap()
                                        player.play(track: track, in: album.tracks, appState: appState)
                                    },
                                    onPlayNext: {
                                        player.insertNext(track, appState: appState)
                                        HUD.show("已设为下一首播放", .success)
                                    },
                                    onAppendQueue: {
                                        player.appendToQueue(track, appState: appState)
                                        HUD.show("已加入待播列表", .success)
                                    },
                                    onToggleFavorite: {
                                        Haptics.select()
                                        store.toggleFavorite(track.pickCode)
                                    },
                                    onRemove: {
                                        store.remove(pickCodes: [track.pickCode])
                                    }
                                )
                            }
                        }
                    }
                    .padding(.horizontal, Theme.contentInset)
                    .padding(.bottom, player.currentTrack != nil ? 120 : 40)
                }
                .scrollIndicators(.hidden)
                .navigationTitle(album.title)
            } else {
                EmptyStateView(icon: AppIcon.audio.name, title: "专辑已更新", message: "返回音乐库查看最新列表。")
            }
        }
        .background(Theme.pageBackground.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }
}

// MARK: - 歌手详情页

struct MusicArtistDetailView: View {
    let artistID: String
    @EnvironmentObject private var appState: AppState
    @ObservedObject private var store = MusicLibraryStore.shared
    @ObservedObject private var player = MusicPlaybackEngine.shared

    private var artist: MusicArtistGroup? {
        store.artists.first { $0.id == artistID }
    }

    var body: some View {
        Group {
            if let artist {
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.Space.lg) {
                        HStack(spacing: Theme.Space.md) {
                            MusicArtworkView(urlString: artist.artworkURL, cornerRadius: 30, iconSize: 22, maxPixel: 240)
                                .frame(width: 60, height: 60)
                            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                                Text(artist.name)
                                    .font(Theme.Typo.detailTitle)
                                    .foregroundStyle(Theme.textPrimary)
                                Text("\(artist.albumCount) 张专辑 · \(artist.tracks.count) 首曲目")
                                    .font(Theme.Typo.meta.monospacedDigit())
                                    .foregroundStyle(Theme.textSecondary)
                            }
                            Spacer()
                        }
                        .padding(Theme.Space.lg)
                        .surfaceCard()

                        HStack(spacing: Theme.Space.md) {
                            Button {
                                player.playAll(artist.tracks, shuffled: false, appState: appState)
                            } label: {
                                HStack(spacing: Theme.Space.xs + 2) {
                                    Image(icon: .play).font(.scaled(14, weight: .semibold))
                                    Text("播放全部")
                                }
                            }
                            .buttonStyle(ActionButtonStyle(kind: .primary, minHeight: 44))

                            Button {
                                player.playAll(artist.tracks, shuffled: true, appState: appState)
                            } label: {
                                HStack(spacing: Theme.Space.xs + 2) {
                                    Image(icon: .sparkles).font(.scaled(14, weight: Theme.iconWeight))
                                    Text("随机播放")
                                }
                            }
                            .buttonStyle(ActionButtonStyle(kind: .secondary, minHeight: 44))
                        }

                        LazyVStack(spacing: Theme.Space.sm) {
                            ForEach(artist.tracks) { track in
                                MusicTrackRow(
                                    track: track,
                                    isPlaying: player.currentTrack?.pickCode == track.pickCode,
                                    isFavorite: store.isFavorite(track.pickCode),
                                    onTap: {
                                        Haptics.tap()
                                        player.play(track: track, in: artist.tracks, appState: appState)
                                    },
                                    onPlayNext: {
                                        player.insertNext(track, appState: appState)
                                        HUD.show("已设为下一首播放", .success)
                                    },
                                    onAppendQueue: {
                                        player.appendToQueue(track, appState: appState)
                                        HUD.show("已加入待播列表", .success)
                                    },
                                    onToggleFavorite: {
                                        Haptics.select()
                                        store.toggleFavorite(track.pickCode)
                                    },
                                    onRemove: {
                                        store.remove(pickCodes: [track.pickCode])
                                    }
                                )
                            }
                        }
                    }
                    .padding(.horizontal, Theme.contentInset)
                    .padding(.top, Theme.Space.md)
                    .padding(.bottom, player.currentTrack != nil ? 120 : 40)
                }
                .scrollIndicators(.hidden)
                .navigationTitle(artist.name)
            } else {
                EmptyStateView(icon: AppIcon.audio.name, title: "歌手信息已更新", message: "返回音乐库查看最新列表。")
            }
        }
        .background(Theme.pageBackground.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }
}

// MARK: - 音乐库扫描目录选择器桥接页

struct MusicFolderPickerView: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject private var store = MusicLibraryStore.shared
    @ObservedObject private var scanner = MusicCloudScanner.shared

    var body: some View {
        ScanFolderPicker(onSelectFolders: { targets in
            guard let client = appState.directClient() else {
                HUD.show("请先登录 115 网盘", .warning)
                return
            }
            let roots = targets.map { MusicSavedFolder(id: $0.id, name: $0.name) }
            store.selectAccount(appState.libraryAccountID)
            scanner.start(roots: roots, client: client, store: store) { discovered in
                if discovered > 0 {
                    HUD.show("扫描完成，共发现 \(discovered) 首音频", .success)
                } else {
                    HUD.show("所选目录中未发现音频文件", .neutral)
                }
            }
        }, copy: .musicScan)
    }
}
