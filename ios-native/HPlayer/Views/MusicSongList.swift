import Combine
import SwiftUI

/// 频道、搜索、喜欢和专辑详情始终从当前可见列表建立播放队列。
struct MusicSongList: View {
    let tracks: [MusicTrack]
    var sort: Binding<MusicSortOrder>?
    @EnvironmentObject private var navigation: HomeNavigation
    @EnvironmentObject private var appState: AppState
    @ObservedObject private var store = MusicLibraryStore.shared
    @State private var currentID: String?
    private let player = MusicPlaybackEngine.shared

    var body: some View {
        LazyVStack(spacing: Theme.Space.sm) {
            HStack(spacing: Theme.Space.xs) {
                Button {
                    playAll(shuffled: false)
                } label: {
                    HStack(spacing: Theme.Space.sm) {
                        Image(icon: .play)
                            .font(.scaled(13, weight: .semibold))
                            .foregroundStyle(Theme.onPrimary)
                            .frame(width: 30, height: 30)
                            .background(Theme.primaryAction, in: Circle())
                            .accessibilityHidden(true)
                        Text("播放全部")
                            .font(Theme.Typo.section)
                        Text("\(tracks.count)")
                            .font(Theme.Typo.meta.monospacedDigit())
                            .foregroundStyle(Theme.textTertiary)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.pressable(scale: 0.96))
                .accessibilityIdentifier("music.playAll")
                Spacer(minLength: 0)
                BarIconButton(icon: .shuffle, label: "随机播放", identifier: "music.shuffleAll") {
                    playAll(shuffled: true)
                }
                if let sort {
                    Menu {
                        Picker("排序方式", selection: sort) {
                            ForEach(MusicSortOrder.allCases) { order in
                                Text(order.title).tag(order)
                            }
                        }
                    } label: {
                        Image(icon: .sort)
                            .font(.scaled(18, weight: Theme.iconWeight))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("排序方式")
                    .accessibilityValue(sort.wrappedValue.title)
                    .accessibilityIdentifier("music.sort")
                }
            }
            .foregroundStyle(Theme.textPrimary)
            .disabled(tracks.isEmpty)

            ForEach(tracks) { track in
                let current = track.id == currentID
                let favorite = store.isFavorite(track.id)
                HStack(spacing: Theme.Space.xs) {
                    Button {
                        Haptics.tap()
                        if player.currentTrack?.id != track.id {
                            player.play(track: track, in: tracks, appState: appState)
                        }
                        navigation.openMusicPlayer()
                    } label: {
                        MusicTrackLabel(track: track, current: current, favorite: favorite)
                    }
                    .buttonStyle(.pressable(scale: 0.985))
                    .accessibilityIdentifier("music.track.\(track.id)")
                    Menu {
                        Button {
                            player.insertNext(track, appState: appState)
                            HUD.show("已设为下一首播放", .success)
                        } label: {
                            Label("下一首播放", icon: .next)
                        }
                        .disabled(current)
                        Button {
                            player.appendToQueue(track, appState: appState)
                            HUD.show("已加入待播列表", .success)
                        } label: {
                            Label("加入待播列表", icon: .playlist)
                        }
                        .disabled(player.queue.contains { $0.id == track.id })
                        Button {
                            Haptics.select()
                            store.toggleFavorite(track.id)
                        } label: {
                            Label(favorite ? "取消喜欢" : "喜欢", icon: favorite ? .heartFill : .heart)
                        }
                        Divider()
                        Button(role: .destructive) {
                            store.remove(pickCodes: [track.id])
                            HUD.show("已从音乐库移除", .neutral)
                        } label: {
                            Label("从音乐库移除", icon: .remove)
                        }
                    } label: {
                        Image(icon: .more)
                            .font(.scaled(17, weight: Theme.iconWeight))
                            .foregroundStyle(Theme.textSecondary)
                            .frame(width: 44, height: 48)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("\(track.title) 的更多操作")
                    .accessibilityIdentifier("music.track.menu.\(track.id)")
                }
            }
        }
        .padding(.horizontal, Theme.contentInset)
        .onReceive(player.$currentTrack.map { $0?.id }.removeDuplicates()) { currentID = $0 }
    }

    private func playAll(shuffled: Bool) {
        guard !tracks.isEmpty else { return }
        Haptics.tap()
        player.playAll(tracks, shuffled: shuffled, appState: appState)
        navigation.openMusicPlayer()
    }
}

struct MusicTrackLabel: View {
    let track: MusicTrack
    let current: Bool
    var favorite = false

    var body: some View {
        HStack(spacing: Theme.Space.md) {
            MusicArtworkView(urlString: track.artworkURL, iconSize: 16, maxPixel: 180)
                .frame(width: 48, height: 48)
                .overlay {
                    if current {
                        RoundedRectangle(cornerRadius: Theme.Radius.poster, style: .continuous)
                            .fill(Theme.ink.opacity(Theme.Opacity.strong))
                        Image(icon: .nowPlaying)
                            .font(.scaled(18, weight: Theme.iconWeight))
                            .foregroundStyle(Theme.HUD.playerAccent)
                    }
                }
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                HStack(spacing: Theme.Space.xs) {
                    Text(track.title)
                        .font(Theme.Typo.row.weight(current ? .semibold : .medium))
                        .foregroundStyle(current ? Theme.accentAlt : Theme.textPrimary)
                        .lineLimit(1)
                    if favorite {
                        Image(icon: .heartFill)
                            .font(Theme.Typo.badge)
                            .foregroundStyle(Theme.accent)
                            .accessibilityLabel("已喜欢")
                    }
                }
                HStack(spacing: Theme.Space.sm) {
                    TagBadge(text: track.isHiRes ? "Hi-Res" : track.formatBadge, style: .outline,
                             foreground: track.isLossless ? Theme.accentAlt : Theme.textSecondary)
                        .fixedSize()
                    Text(track.subtitleLine == track.formatBadge ? track.displayArtist : track.subtitleLine)
                        .font(Theme.Typo.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if let duration = track.duration, duration > 0 {
                Text(MusicPlaybackEngine.formatClock(duration))
                    .font(Theme.Typo.caption.monospacedDigit())
                    .foregroundStyle(Theme.textTertiary)
            }
        }
        .frame(minHeight: 56)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(current ? .isSelected : [])
    }
}

struct MusicCollectionView: View {
    let collection: MusicCollection
    @ObservedObject private var store = MusicLibraryStore.shared

    var body: some View {
        ScrollView {
            LazyVStack(spacing: Theme.Space.lg) {
                switch collection {
                case .recent:
                    songs(store.recentTracks)
                case .added:
                    songs(store.filteredTracks(query: "", sort: .recentlyAdded))
                case .album(let id):
                    if let album = store.albums.first(where: { $0.id == id }) {
                        MusicArtworkView(urlString: album.artworkURL, cornerRadius: Theme.Radius.card, iconSize: 44)
                            .frame(width: 200, height: 200)
                        heading(album.title, subtitle: "\(album.artist) · \(album.tracks.count) 首 · \(formatCapacity(album.totalSize))")
                        songs(album.tracks)
                    } else {
                        unavailable
                    }
                case .artist(let id):
                    if let artist = store.artists.first(where: { $0.id == id }) {
                        MusicArtworkView(urlString: artist.artworkURL, iconSize: 32)
                            .frame(width: 132, height: 132)
                            .clipShape(Circle())
                        heading(artist.name, subtitle: "\(artist.albumCount) 张专辑 · \(artist.tracks.count) 首歌曲")
                        songs(artist.tracks)
                    } else {
                        unavailable
                    }
                }
                MusicBottomInset()
            }
            .padding(.top, Theme.Space.md)
        }
        .background(Theme.pageBackground.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }

    private var title: String {
        switch collection {
        case .recent: return "最近播放"
        case .added: return "最近添加"
        case .album: return "专辑"
        case .artist: return "歌手"
        }
    }

    private func heading(_ title: String, subtitle: String) -> some View {
        VStack(spacing: Theme.Space.xs) {
            Text(title).font(Theme.Typo.detailTitle).foregroundStyle(Theme.textPrimary)
            Text(subtitle).font(Theme.Typo.meta.monospacedDigit()).foregroundStyle(Theme.textSecondary)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, Theme.contentInset)
    }

    @ViewBuilder private func songs(_ tracks: [MusicTrack]) -> some View {
        if tracks.isEmpty { unavailable } else { MusicSongList(tracks: tracks) }
    }

    private var unavailable: some View {
        EmptyStateView(icon: AppIcon.musicNote.name, title: "暂无歌曲", message: "返回音乐库查看最新列表。")
    }
}
