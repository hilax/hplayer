import Combine
import SwiftUI

/// 音乐频道和搜索结果共用分类、排序和曲目操作。只在进入对应分类时聚合专辑、歌手。
private enum MusicCategory: String, CaseIterable {
    case tracks, albums, artists, favorites

    var title: String {
        switch self {
        case .tracks: return "歌曲"
        case .albums: return "专辑"
        case .artists: return "歌手"
        case .favorites: return "喜欢"
        }
    }

    var icon: AppIcon {
        switch self {
        case .tracks: return .musicNote
        case .albums: return .record
        case .artists: return .people
        case .favorites: return .heart
        }
    }
}

struct MusicBrowser: View {
    /// nil 代表首页频道，空字符串代表搜索页还没有输入。
    var query: String?
    @ObservedObject private var store = MusicLibraryStore.shared
    @State private var category = MusicCategory.tracks
    @AppStorage("hplayer.music.sort") private var sort = MusicSortOrder.defaultOrder
    private var keyword: String { (query ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        categories
        switch category {
        case .tracks, .favorites:
            if category == .tracks && query == nil {
                MusicShelf()
            }
            let songs = store.filteredTracks(query: keyword, sort: sort, onlyFavorites: category == .favorites)
            if songs.isEmpty {
                noResults
            } else {
                MusicSongList(tracks: songs, sort: $sort)
            }
        case .albums:
            albums
        case .artists:
            artists
        }
    }

    private var categories: some View {
        HStack(spacing: Theme.Space.sm) {
            ForEach(MusicCategory.allCases, id: \.self) { item in
                let selected = category == item
                Button {
                    Haptics.select()
                    category = item
                } label: {
                    HStack(spacing: Theme.Space.xs) {
                        Image(icon: item.icon)
                            .font(.scaled(14, weight: Theme.iconWeight))
                            .accessibilityHidden(true)
                        Text(item.title)
                            .font(Theme.Typo.meta.weight(selected ? .semibold : .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(selected ? Theme.onPrimary : Theme.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .background(selected ? Theme.primaryAction : Theme.tileTint, in: Capsule())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.pressable(scale: 0.96))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("music.segment.\(item.rawValue)")
            }
        }
        .padding(.horizontal, Theme.contentInset)
    }

    @ViewBuilder private var albums: some View {
        let groups = store.albums.filter {
            keyword.isEmpty || $0.title.localizedCaseInsensitiveContains(keyword) || $0.artist.localizedCaseInsensitiveContains(keyword)
        }
        if groups.isEmpty {
            noResults
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 220), spacing: Theme.Space.md)],
                      spacing: Theme.Space.xl) {
                ForEach(groups) { album in
                    NavigationLink(value: MusicRoute.collection(.album(album.id))) {
                        VStack(alignment: .leading, spacing: Theme.Space.sm) {
                            MusicArtworkView(urlString: album.artworkURL, cornerRadius: Theme.Radius.card, iconSize: 32)
                                .aspectRatio(1, contentMode: .fit)
                                .overlay(alignment: .bottomTrailing) {
                                    TagBadge(text: "\(album.tracks.count) 首")
                                        .padding(Theme.Space.sm)
                                }
                            MusicCaption(title: album.title, subtitle: album.artist)
                        }
                    }
                    .buttonStyle(.pressable(scale: 0.97))
                    .accessibilityIdentifier("music.album.\(album.id)")
                }
            }
            .padding(.horizontal, Theme.contentInset)
        }
    }

    @ViewBuilder private var artists: some View {
        let groups = store.artists.filter { keyword.isEmpty || $0.name.localizedCaseInsensitiveContains(keyword) }
        if groups.isEmpty {
            noResults
        } else {
            ForEach(groups) { artist in
                NavigationLink(value: MusicRoute.collection(.artist(artist.id))) {
                    HStack(spacing: Theme.Space.md) {
                        MusicArtworkView(urlString: artist.artworkURL, iconSize: 18, maxPixel: 200)
                            .clipShape(Circle())
                            .frame(width: 54, height: 54)
                        MusicCaption(title: artist.name, subtitle: "\(artist.albumCount) 张专辑 · \(artist.tracks.count) 首歌曲")
                        Spacer(minLength: 0)
                        Image(icon: .forward)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.textTertiary)
                    }
                    .padding(.horizontal, Theme.contentInset)
                    .frame(minHeight: 60)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.pressable(scale: 0.985))
                .accessibilityIdentifier("music.artist.\(artist.id)")
            }
        }
    }

    private var noResults: some View {
        let likes = keyword.isEmpty && category == .favorites
        return VStack(spacing: Theme.Space.md) {
            EmptyStateMark(likes ? .heart : .search, size: 88)
            Text(likes ? "还没有喜欢的歌曲" : "没有找到\(category.title)")
                .font(Theme.Typo.headline)
                .foregroundStyle(Theme.textPrimary)
            Text(likes ? "在播放页点亮爱心，歌曲就会出现在这里。" : "试试其他关键词或分类。")
                .font(Theme.Typo.meta)
                .foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.Space.section)
    }
}

struct MusicSearchView: View {
    var isActive = true
    var externalKeyboard: SearchKeyboardCoordinator? = nil
    var onClose: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss
    @StateObject private var ownedKeyboard = SearchKeyboardCoordinator()
    @State private var searchText = ""
    @ObservedObject private var store = MusicLibraryStore.shared

    private var keyboard: SearchKeyboardCoordinator { externalKeyboard ?? ownedKeyboard }
    private var query: String { searchText.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Theme.Space.md) {
                    if store.tracks.isEmpty {
                        Text("音乐库还是空的，请先在音乐频道添加歌曲。")
                            .font(Theme.Typo.row)
                            .foregroundStyle(Theme.textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, Theme.Space.section)
                    } else {
                        MusicBrowser(query: searchText)
                    }
                    if onClose != nil {
                        Color.clear.frame(height: Theme.Space.xl)
                    } else {
                        MusicBottomInset()
                    }
                }
                .padding(.top, Theme.Space.sm)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                SearchKeyboardInset(coordinator: keyboard)
            }
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .background(Theme.pageBackground.ignoresSafeArea())
        .onAppear {
            if externalKeyboard == nil {
                keyboard.handleStandaloneInitialAppearance(
                    isActive: isActive,
                    autoFocus: searchText.isEmpty && !store.tracks.isEmpty && !InterfacePreview.active,
                    reduceMotion: reduceMotion
                )
            }
        }
        .onChange(of: isActive) { active in
            if externalKeyboard == nil {
                if active {
                    keyboard.open(autoFocus: !InterfacePreview.active, reduceMotion: reduceMotion)
                } else {
                    keyboard.close(reduceMotion: reduceMotion)
                }
            }
        }
        .designScreen("music-search")
    }

    private var searchBar: some View {
        HStack(spacing: 2) {
            BarIconButton(icon: .back, label: "返回") {
                keyboard.close(reduceMotion: reduceMotion)
                if let onClose {
                    onClose()
                } else {
                    dismiss()
                }
            }
            .accessibilityIdentifier("music.search.back")
            HStack(spacing: 8) {
                Image(appIconNamed: AppIcon.search.name)
                    .font(.scaled(15, weight: Theme.iconWeight))
                    .foregroundStyle(Theme.textTertiary)
                SearchTextField(
                    text: $searchText,
                    placeholder: "搜索歌曲、歌手、专辑或格式",
                    identifier: "music.searchField",
                    coordinator: keyboard,
                    onSubmit: { keyboard.resignField() }
                )
                .frame(height: 28)
                if !searchText.isEmpty {
                    Button {
                        Haptics.tap()
                        searchText = ""
                        keyboard.focusField()
                    } label: {
                        Image(appIconNamed: AppIcon.clear.name)
                            .font(.scaled(15))
                            .foregroundStyle(Theme.textTertiary)
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable(scale: 0.85))
                    .accessibilityLabel("清除搜索")
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 40)
            .background(Theme.surface, in: Capsule())
            .animation(Motion.snappy, value: searchText.isEmpty)

            Button { keyboard.resignField() } label: {
                Text("搜索")
                    .font(.scaled(15, weight: .semibold))
                    .foregroundStyle(query.isEmpty ? Theme.textTertiary : Theme.accent)
                    .frame(minWidth: 48, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.pressable(scale: 0.92))
            .disabled(query.isEmpty)
            .accessibilityIdentifier("music.search.submit")
        }
        .padding(.leading, 4)
        .padding(.trailing, 6)
        .padding(.top, 2)
    }
}

private struct MusicCaption: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Text(title)
                .font(Theme.Typo.row.weight(.medium))
                .foregroundStyle(Theme.textPrimary)
            Text(subtitle)
                .font(Theme.Typo.caption.monospacedDigit())
                .foregroundStyle(Theme.textSecondary)
        }
        .lineLimit(1)
    }
}

private struct MusicShelf: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var navigation: HomeNavigation
    @ObservedObject private var store = MusicLibraryStore.shared

    var body: some View {
        let recent = store.recentTracks
        let added = recent.isEmpty
        let tracks = added ? Array(store.tracks.suffix(12).reversed()) : recent
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            ShelfHeader(title: added ? "最近添加" : "最近播放", identifier: "music.shelf") {
                NavigationLink(value: MusicRoute.collection(added ? .added : .recent)) {
                    ShelfLinkLabel(text: "全部")
                        .frame(minHeight: 44)
                }
                .accessibilityIdentifier("music.shelf.all")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: Theme.Space.md) {
                    ForEach(tracks.prefix(12)) { track in
                        Button {
                            Haptics.tap()
                            // 打开正在播放的歌曲时保留进度和原队列。
                            if MusicPlaybackEngine.shared.currentTrack?.id != track.id {
                                let list = added ? store.filteredTracks(query: "", sort: .recentlyAdded) : tracks
                                MusicPlaybackEngine.shared.play(track: track, in: list, appState: appState)
                            }
                            navigation.openMusicPlayer()
                        } label: {
                            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                                MusicArtworkView(urlString: track.artworkURL, cornerRadius: Theme.Radius.control,
                                                 iconSize: 26, maxPixel: 400)
                                    .frame(width: 124, height: 124)
                                    .overlay(alignment: .bottomTrailing) {
                                        Image(icon: .play)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(Theme.paper)
                                            .frame(width: 28, height: 28)
                                            .background(Theme.badgeScrim, in: Circle())
                                            .padding(Theme.Space.sm)
                                            .accessibilityHidden(true)
                                    }
                                MusicCaption(title: track.title, subtitle: track.displayArtist)
                            }
                            .frame(width: 124, alignment: .leading)
                        }
                        .buttonStyle(.pressable(scale: 0.97))
                        .accessibilityIdentifier("music.shelf.play.\(track.id)")
                    }
                }
                .padding(.horizontal, Theme.contentInset)
            }
        }
    }
}

/// 只在有无曲目发生变化时调整底部留白，避免整个列表随播放时钟重绘。
struct MusicBottomInset: View {
    var idleHeight: CGFloat = Theme.Space.xl
    @State private var visible = false

    var body: some View {
        Color.clear.frame(height: visible ? 96 : idleHeight)
            .onReceive(MusicPlaybackEngine.shared.$currentTrack.map { $0 != nil }.removeDuplicates()) {
                visible = $0
            }
    }
}
