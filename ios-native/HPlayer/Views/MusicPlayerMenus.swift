import SwiftUI

struct MusicQueueView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var player = MusicPlaybackEngine.shared
    @State private var confirmClear = false

    var body: some View {
        ScrollViewReader { reader in
            List {
                ForEach(player.queue) { track in
                    let current = track.id == player.currentTrack?.id
                    Button {
                        guard let index = player.queue.firstIndex(where: { $0.id == track.id }) else { return }
                        if !current { player.jumpToQueueIndex(index) }
                        dismiss()
                    } label: {
                        MusicTrackLabel(track: current ? player.currentTrack ?? track : track, current: current)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("music.queue.track.\(track.id)")
                    .listRowBackground(current ? Theme.tileTint : Theme.pageBackground)
                    .listRowSeparator(.hidden)
                    .swipeActions(edge: .trailing) {
                        Button("移除", role: .destructive) {
                            guard let index = player.queue.firstIndex(where: { $0.id == track.id }) else { return }
                            player.removeFromQueue(at: index)
                        }
                    }
                    .id(track.id)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .onAppear {
                if let id = player.currentTrack?.id { reader.scrollTo(id, anchor: .center) }
            }
        }
        .background(Theme.pageBackground.ignoresSafeArea())
        .navigationTitle("待播列表 · \(player.queue.count)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { confirmClear = true } label: { NavigationIcon(.trash) }
                    .accessibilityLabel("清空待播列表")
                    .accessibilityIdentifier("music.queue.clear")
            }
        }
        .alert("停止播放并清空待播列表？", isPresented: $confirmClear) {
            Button("清空", role: .destructive) { player.clearQueue() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("音乐库中的歌曲会保留。")
        }
    }
}

struct MusicSleepTimerView: View {
    @ObservedObject private var player = MusicPlaybackEngine.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            SettingsSection(title: "自动暂停播放") {
                ForEach(MusicSleepTimerOption.presets) { option in
                    let selected = option == player.sleepTimer
                    Button {
                        Haptics.select()
                        player.setSleepTimer(option)
                        dismiss()
                    } label: {
                        HStack(spacing: Theme.Space.md) {
                            Text(option.title)
                                .font(Theme.Typo.row.monospacedDigit())
                                .foregroundStyle(Theme.textPrimary)
                            Spacer()
                            if selected {
                                if let remaining = player.sleepRemainingSeconds {
                                    Text("剩余 \(MusicPlaybackEngine.formatClock(Double(remaining)))")
                                        .font(Theme.Typo.meta.monospacedDigit())
                                        .foregroundStyle(Theme.textSecondary)
                                }
                                Image(icon: .check)
                                    .font(Theme.Typo.button)
                                    .foregroundStyle(Theme.accentAlt)
                                    .accessibilityHidden(true)
                            }
                        }
                        .frame(minHeight: 52)
                        .padding(.horizontal, Theme.Space.lg)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable(scale: 0.985))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("music.sleep.\(option.id)")
                }
            }
            .padding(Theme.contentInset)
            .frame(maxWidth: 620)
        }
        .background(Theme.pageBackground.ignoresSafeArea())
        .navigationTitle("定时关闭")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct MusicOptionsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var player = MusicPlaybackEngine.shared
    @State private var confirmStop = false

    var body: some View {
        ScrollView {
            if let track = player.currentTrack {
                VStack(alignment: .leading, spacing: Theme.Space.xl) {
                    HStack(spacing: Theme.Space.md) {
                        MusicArtworkView(urlString: track.artworkURL, iconSize: 24, maxPixel: 300)
                            .frame(width: 80, height: 80)
                        VStack(alignment: .leading, spacing: Theme.Space.xs) {
                            Text(track.title).font(Theme.Typo.section).foregroundStyle(Theme.textPrimary)
                            Text(track.displayArtist).font(Theme.Typo.row).foregroundStyle(Theme.textSecondary)
                            MusicQualityLabel(track: track, spec: player.liveAudioSpec ?? track.audioSpec)
                        }
                        .lineLimit(1)
                    }
                    SettingsSection(title: "播放") {
                        NavigationLink(value: MusicRoute.queue) {
                            LibraryActionRow(symbol: AppIcon.playlist.name, title: "待播列表", value: "\(player.queue.count) 首")
                        }
                        NavigationLink(value: MusicRoute.sleepTimer) {
                            LibraryActionRow(symbol: AppIcon.sleepTimer.name, title: "定时关闭", value: player.sleepTimer.title)
                        }
                        Button {
                            player.reloadLyricsAndArtwork()
                            dismiss()
                        } label: {
                            LibraryActionRow(symbol: AppIcon.refresh.name, title: "重新匹配歌词与封面", showsChevron: false)
                        }
                    }
                    .buttonStyle(.pressable(scale: 0.985))
                    SettingsSection(title: "音频文件") {
                        LibraryActionRow(symbol: AppIcon.record.name, title: track.displayAlbum,
                                         subtitle: track.fileName, value: track.size > 0 ? formatSize(track.size) : "",
                                         showsChevron: false)
                    }
                    Button("停止播放并清空队列") { confirmStop = true }
                        .buttonStyle(ActionButtonStyle(kind: .secondaryDestructive))
                        .accessibilityIdentifier("music.options.stop")
                }
                .frame(maxWidth: 620)
                .padding(Theme.contentInset)
            }
        }
        .background(Theme.pageBackground.ignoresSafeArea())
        .navigationTitle("歌曲选项")
        .navigationBarTitleDisplayMode(.inline)
        .alert("停止播放并清空队列？", isPresented: $confirmStop) {
            Button("停止播放", role: .destructive) { player.stop() }
            Button("取消", role: .cancel) {}
        }
    }
}
