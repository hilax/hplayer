import SwiftUI

/// 播放页和歌曲选项共用系统底部面板，沿用打开它的页面的内容外观。
struct MusicQueueSheet: ViewModifier {
    @Binding var isPresented: Bool
    @Environment(\.colorScheme) private var scheme
    @State private var clearWhenDismissed = false

    func body(content: Content) -> some View {
        content.sheet(isPresented: $isPresented, onDismiss: {
            // 清空队列会弹出整个播放器，等面板收起后再触发导航返回。
            guard clearWhenDismissed else { return }
            clearWhenDismissed = false
            MusicPlaybackEngine.shared.clearQueue()
        }) {
            MusicQueueView {
                clearWhenDismissed = true
                isPresented = false
            }
            .preferredColorScheme(scheme)
            .presentationDetents([.fraction(0.78), .large])
            .designSheet()
        }
    }
}

private struct MusicQueueView: View {
    let onClearQueue: () -> Void
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var player = MusicPlaybackEngine.shared
    @ObservedObject private var store = MusicLibraryStore.shared
    @State private var history = false
    @State private var editing = false
    @State private var confirmClear = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Theme.Space.lg) {
                tab("当前播放", recent: false)
                tab("历史播放", recent: true)
                Spacer(minLength: 0)
                Button { confirmClear = true } label: {
                    Image(icon: .trash)
                        .font(.system(size: Theme.Music.smallIcon, weight: Theme.iconWeight))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .disabled(history && store.recentTracks.isEmpty)
                .accessibilityLabel(history ? "清空播放历史" : "清空待播列表")
                .accessibilityIdentifier(history ? "music.history.clear" : "music.queue.clear")
            }
            .buttonStyle(.plain)
            .padding(.leading, Theme.contentInset)
            .padding(.trailing, Theme.Space.xs)
            .padding(.top, Theme.Space.xl)
            .padding(.bottom, Theme.Space.sm)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)

            if history && store.recentTracks.isEmpty {
                Spacer()
                Text("暂无播放历史").font(Theme.Typo.row).foregroundStyle(Theme.textSecondary)
                Spacer()
            } else {
                tracks
            }
            if !history {
                actions
            }
        }
        .foregroundStyle(Theme.textPrimary)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Theme.pageBackground.ignoresSafeArea())
        .alert(history ? "清空播放历史？" : "停止播放并清空待播列表？", isPresented: $confirmClear) {
            Button("清空", role: .destructive) {
                if history { store.clearRecentPlays() } else { onClearQueue() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(history ? "只移除最近播放记录，歌曲和待播列表会保留。" : "音乐库中的歌曲会保留。")
        }
    }

    private func tab(_ title: String, recent: Bool) -> some View {
        let active = history == recent
        return Button {
            editing = false
            history = recent
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(title).font(Theme.Typo.body.weight(active ? .semibold : .regular))
                if !recent {
                    Text("\(player.queue.count)").font(Theme.Typo.caption.weight(.semibold)).baselineOffset(5)
                }
            }
            .foregroundStyle(active ? Theme.textPrimary : Theme.textSecondary)
            .lineLimit(1)
            .minimumScaleFactor(0.72)
            .frame(minHeight: 44)
            .overlay(alignment: .bottom) {
                if active { Capsule().fill(Theme.accent).frame(width: 20, height: 3) }
            }
        }
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier(recent ? "music.queue.history" : "music.queue.current")
    }

    private var tracks: some View {
        ScrollViewReader { reader in
            List {
                ForEach(history ? store.recentTracks : player.queue) { track in
                    let current = track.id == player.currentTrack?.id
                    row(current ? player.currentTrack ?? track : track, current: current)
                        .listRowInsets(EdgeInsets(top: 0, leading: Theme.contentInset, bottom: 0, trailing: 6))
                        .listRowBackground(current ? Theme.accentWash : Theme.pageBackground)
                        .listRowSeparator(.hidden)
                        .swipeActions(edge: .trailing) {
                            if !history && !editing {
                                Button("移除", role: .destructive) { remove(track) }
                            }
                        }
                        .moveDisabled(history || !editing)
                        .id(track.id)
                }
                .onMove(perform: player.moveQueueItems)
            }
            .listStyle(.plain)
            .environment(\.defaultMinListRowHeight, 50)
            .scrollContentBackground(.hidden)
            .environment(\.editMode, .constant(editing ? .active : .inactive))
            .task(id: history) {
                // 切换列表后等待 List 更新可见行，再定位正在播放的歌曲。
                await Task.yield()
                guard !Task.isCancelled else { return }
                if let id = history ? store.recentTracks.first?.id : player.currentTrack?.id {
                    reader.scrollTo(id, anchor: history ? .top : .center)
                }
            }
        }
    }

    private func row(_ track: MusicTrack, current: Bool) -> some View {
        HStack(spacing: Theme.Space.xs) {
            Button {
                if !current {
                    // 从播放历史重听其他歌曲时不替换原队列。
                    if history && !player.queue.contains(where: { $0.id == track.id }) {
                        player.insertNext(track)
                    }
                    if let index = player.queue.firstIndex(where: { $0.id == track.id }) {
                        player.jumpToQueueIndex(index)
                    }
                }
                dismiss()
            } label: {
                HStack(spacing: Theme.Space.sm) {
                    if current {
                        Image(icon: player.isPlaying ? .nowPlaying : .pause)
                            .font(Theme.Typo.row)
                            .accessibilityHidden(true)
                    }
                    (Text(track.title).font(Theme.Typo.row.weight(current ? .semibold : .regular))
                     + Text("  ·  " + track.displayArtist).font(Theme.Typo.meta)
                        .foregroundColor(current ? Theme.accentAlt : Theme.textSecondary))
                        .lineLimit(1)
                }
                .foregroundStyle(current ? Theme.accentAlt : Theme.textPrimary)
                .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                .contentShape(Rectangle())
            }
            .disabled(editing)
            .accessibilityIdentifier("music.\(history ? "history" : "queue").track.\(track.id)")
            .accessibilityAddTraits(current ? .isSelected : [])
            if !history && !editing {
                Button { remove(track) } label: {
                    Image(icon: .close)
                        .font(Theme.Typo.meta)
                        .foregroundStyle(Theme.textTertiary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("移除\(track.title)")
                .accessibilityIdentifier("music.queue.remove.\(track.id)")
            }
        }
        .buttonStyle(.plain)
    }

    private func remove(_ track: MusicTrack) {
        guard let index = player.queue.firstIndex(where: { $0.id == track.id }) else { return }
        if player.queue.count == 1 { confirmClear = true }
        else { player.removeFromQueue(at: index) }
    }

    private var actions: some View {
        HStack(spacing: Theme.Space.md) {
            Button {
                player.cycleRepeatMode()
            } label: {
                actionLabel(player.repeatMode.icon, player.repeatMode.title)
            }
            .accessibilityIdentifier("music.queue.mode")
            Button {
                editing.toggle()
            } label: {
                actionLabel(editing ? .check : .sort, editing ? "完成排序" : "调整顺序")
            }
            .disabled(player.queue.count < 2)
            .accessibilityIdentifier("music.queue.sort")
        }
        .buttonStyle(.pressable(scale: 0.97))
        .padding(.horizontal, Theme.contentInset)
        .padding(.vertical, Theme.Space.md)
        .background(Theme.pageBackground)
    }

    private func actionLabel(_ icon: AppIcon, _ title: String) -> some View {
        Label(title, icon: icon)
            .font(Theme.Typo.button)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.control))
    }
}

struct MusicSleepTimerView: View {
    @ObservedObject private var player = MusicPlaybackEngine.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        MusicPlayerPanel(title: "定时关闭", track: player.currentTrack) {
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
        }
    }
}

struct MusicOptionsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var player = MusicPlaybackEngine.shared
    @State private var confirmStop = false
    @State private var showsQueue = false

    var body: some View {
        MusicPlayerPanel(title: "歌曲选项", track: player.currentTrack) {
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
                            Button { showsQueue = true } label: {
                                LibraryActionRow(symbol: AppIcon.playlist.name, title: "待播列表", value: "\(player.queue.count) 首", showsChevron: false)
                            }
                            .accessibilityIdentifier("music.options.queue")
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
        }
        .modifier(MusicQueueSheet(isPresented: $showsQueue))
        .alert("停止播放并清空队列？", isPresented: $confirmStop) {
            Button("停止播放", role: .destructive) { player.stop() }
            Button("取消", role: .cancel) {}
        }
    }
}
