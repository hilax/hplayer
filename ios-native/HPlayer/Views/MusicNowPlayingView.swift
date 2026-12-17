import SwiftUI

/// 沉浸式无损音乐「正在播放」全屏页：
/// 始终暗场深色显示（与视频播放页一致），支持唱片封面与同步滚动 LRC 歌词一键切换、
/// 实时 Hi-Res/无损采样率位深显示、精确进度拖动、循环/随机切换、AirPlay 投送、定时关闭与待播清单。
struct MusicNowPlayingView: View {
    @ObservedObject var player: MusicPlaybackEngine
    @ObservedObject var libraryStore: MusicLibraryStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var showsLyrics = false
    @State private var showsQueueSheet = false
    @State private var showsSleepSheet = false
    @State private var isDraggingSlider = false
    @State private var draggedTime: Double = 0

    private var displayedTime: Double {
        isDraggingSlider ? draggedTime : player.currentTime
    }

    var body: some View {
        ZStack {
            backdrop
            if let track = player.currentTrack {
                VStack(spacing: 0) {
                    grabberAndHeader(track)
                    Spacer(minLength: Theme.Space.sm)
                    centerStage(track)
                    Spacer(minLength: Theme.Space.md)
                    trackIdentityRow(track)
                    if !player.errorMessage.isEmpty {
                        errorBanner
                            .padding(.top, Theme.Space.sm)
                    }
                    progressScrubber
                        .padding(.top, Theme.Space.lg)
                    transportControls
                        .padding(.top, Theme.Space.xl)
                    bottomUtilityBar
                        .padding(.top, Theme.Space.xl)
                        .padding(.bottom, Theme.Space.lg)
                }
                .padding(.horizontal, Theme.Space.xl)
            } else {
                EmptyStateView(
                    icon: AppIcon.audio.name,
                    title: "暂无播放曲目",
                    message: "从 115 音乐库或网盘文件夹选择一首音频即可开始播放。",
                    actionTitle: "关闭",
                    action: { dismiss() }
                )
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showsQueueSheet) {
            MusicQueueSheet(player: player, libraryStore: libraryStore)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showsSleepSheet) {
            MusicSleepTimerSheet(player: player)
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
    }

    // MARK: 暗场背景

    private var backdrop: some View {
        ZStack {
            Theme.playerBackground.ignoresSafeArea()
            if let artwork = player.currentTrack?.artworkURL, let url = URL(string: artwork) {
                PipelineImage(url: url, maxPixel: ArtworkSize.backdrop) { phase in
                    if case .loaded(let img) = phase {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                            .blur(radius: 56)
                            .opacity(0.28)
                    } else {
                        Color.clear
                    }
                }
                .ignoresSafeArea()
            }
            LinearGradient(
                colors: [
                    Theme.ink.opacity(0.35),
                    Theme.ink.opacity(0.75),
                    Theme.ink.opacity(0.96),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        }
    }

    // MARK: 顶栏

    private func grabberAndHeader(_ track: MusicTrack) -> some View {
        VStack(spacing: Theme.Space.md) {
            Capsule()
                .fill(Theme.paper.opacity(Theme.Opacity.soft))
                .frame(width: 38, height: 4)
                .padding(.top, Theme.Space.sm)

            HStack(spacing: Theme.Space.sm) {
                Button {
                    Haptics.tap()
                    dismiss()
                } label: {
                    Image(icon: .collapse)
                        .font(.scaled(18, weight: Theme.iconWeight))
                        .foregroundStyle(Theme.paper)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressable(scale: 0.9))
                .accessibilityLabel("收起播放器")
                .accessibilityIdentifier("music.player.close")

                Spacer(minLength: 0)

                VStack(spacing: Theme.Space.hair) {
                    Text("115 无损音乐")
                        .font(Theme.Typo.badge)
                        .foregroundStyle(Theme.textTertiaryOnArtwork)
                    Text(track.displayAlbum)
                        .font(Theme.Typo.meta.weight(.medium))
                        .foregroundStyle(Theme.textSecondaryOnArtwork)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                Menu {
                    Button {
                        player.reloadLyricsAndArtwork()
                    } label: {
                        Label("重新匹配歌词与封面", image: AppIcon.refresh.name)
                    }
                    Button {
                        showsSleepSheet = true
                    } label: {
                        Label("定时关闭", image: AppIcon.sleepTimer.name)
                    }
                    Button(role: .destructive) {
                        player.stop()
                        dismiss()
                    } label: {
                        Label("停止并清空队列", image: AppIcon.stop.name)
                    }
                } label: {
                    Image(icon: .more)
                        .font(.scaled(18, weight: Theme.iconWeight))
                        .foregroundStyle(Theme.paper)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("更多选项")
            }
        }
    }

    // MARK: 唱片封面 / 滚动歌词主舞台

    @ViewBuilder
    private func centerStage(_ track: MusicTrack) -> some View {
        if showsLyrics {
            lyricsStage
                .transition(.opacity)
        } else {
            artworkStage(track)
                .transition(.opacity)
        }
    }

    private func artworkStage(_ track: MusicTrack) -> some View {
        VStack(spacing: Theme.Space.lg) {
            Button {
                Haptics.select()
                withAnimation(reduceMotion ? nil : Motion.smooth) {
                    showsLyrics = true
                }
            } label: {
                MusicArtworkView(
                    urlString: track.artworkURL,
                    cornerRadius: Theme.Radius.card,
                    iconSize: 48,
                    maxPixel: ArtworkSize.poster
                )
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: 320, maxHeight: 320)
                .scaleEffect(player.isPlaying || reduceMotion ? 1.0 : 0.92)
                .animation(reduceMotion ? nil : Motion.smooth, value: player.isPlaying)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("点击切换歌词视图")

            audioQualityCapsule(track)
        }
        .frame(maxWidth: .infinity)
    }

    private func audioQualityCapsule(_ track: MusicTrack) -> some View {
        let spec = player.liveAudioSpec ?? track.audioSpec
        let tier = spec?.tierLabel ?? (track.isHiRes ? "Hi-Res" : (track.isLossless ? "无损" : track.formatBadge))
        let format = spec?.codec.isEmpty == false ? spec!.codec : track.formatBadge
        let tech = spec?.technicalSummary ?? ""
        let highlight = (spec?.isHiRes == true) || track.isLossless

        return HStack(spacing: Theme.Space.sm) {
            if !tier.isEmpty {
                Text(tier)
                    .font(Theme.Typo.badge)
                    .foregroundStyle(highlight ? Theme.onAccentFill : Theme.paper)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(highlight ? Theme.HUD.playerAccent : Theme.paper.opacity(Theme.Opacity.faint),
                                in: RoundedRectangle(cornerRadius: Theme.Radius.badge, style: .continuous))
            }
            Text(tech.isEmpty ? "\(format) · \(formatSize(track.size))" : "\(format) · \(tech)")
                .font(Theme.Typo.caption.monospacedDigit())
                .foregroundStyle(Theme.textSecondaryOnArtwork)
                .lineLimit(1)
        }
        .padding(.horizontal, Theme.Space.md)
        .padding(.vertical, 6)
        .background(Theme.paper.opacity(Theme.Opacity.hint), in: Capsule())
        .overlay {
            Capsule().strokeBorder(Theme.paper.opacity(Theme.Opacity.faint), lineWidth: Theme.Stroke.hairline)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("music.player.qualityBadge")
    }

    private var lyricsStage: some View {
        let activeIdx = MusicLRCParser.activeLineIndex(at: displayedTime, in: player.lyrics)
        return VStack(spacing: Theme.Space.sm) {
            if player.isLoadingLyrics {
                VStack(spacing: Theme.Space.md) {
                    ProgressView().tint(Theme.HUD.playerAccent)
                    Text("正在匹配同步歌词…")
                        .font(Theme.Typo.meta)
                        .foregroundStyle(Theme.textSecondaryOnArtwork)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if player.lyrics.isEmpty {
                VStack(spacing: Theme.Space.md) {
                    Image(icon: .textStyle)
                        .font(.scaled(28, weight: Theme.iconWeight))
                        .foregroundStyle(Theme.textTertiaryOnArtwork)
                    Text("暂未匹配到同步歌词")
                        .font(Theme.Typo.row.weight(.medium))
                        .foregroundStyle(Theme.textSecondaryOnArtwork)
                    Text("可在 115 同目录放置同名 .lrc 文件，或稍后重试联网匹配")
                        .font(Theme.Typo.caption)
                        .foregroundStyle(Theme.textTertiaryOnArtwork)
                        .multilineTextAlignment(.center)
                    Button("重新搜索歌词") {
                        player.reloadLyricsAndArtwork()
                    }
                    .font(Theme.Typo.meta.weight(.semibold))
                    .foregroundStyle(Theme.HUD.playerAccent)
                    .padding(.horizontal, Theme.Space.lg)
                    .frame(height: 36)
                    .background(Theme.paper.opacity(Theme.Opacity.hint), in: Capsule())
                }
                .padding(.horizontal, Theme.Space.lg)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: Theme.Space.lg) {
                            Color.clear.frame(height: 24)
                            ForEach(player.lyrics) { line in
                                let isActive = (line.id == activeIdx)
                                Button {
                                    Haptics.select()
                                    player.seek(to: line.time)
                                } label: {
                                    VStack(alignment: .leading, spacing: Theme.Space.xs) {
                                        Text(line.text)
                                            .font(isActive ? Theme.Typo.detailTitle : Theme.Typo.headline)
                                            .foregroundStyle(isActive ? Theme.paper : Theme.paper.opacity(0.36))
                                        if let trans = line.translation, !trans.isEmpty {
                                            Text(trans)
                                                .font(Theme.Typo.meta)
                                                .foregroundStyle(isActive ? Theme.HUD.playerAccent : Theme.paper.opacity(0.26))
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .id(line.id)
                            }
                            Color.clear.frame(height: 80)
                        }
                    }
                    .onChange(of: activeIdx) { nextIdx in
                        guard let nextIdx else { return }
                        withAnimation(reduceMotion ? nil : Motion.smooth) {
                            proxy.scrollTo(nextIdx, anchor: .center)
                        }
                    }
                    .onAppear {
                        if let activeIdx {
                            proxy.scrollTo(activeIdx, anchor: .center)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 280, maxHeight: 360)
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(reduceMotion ? nil : Motion.smooth) {
                showsLyrics = false
            }
        }
    }

    // MARK: 歌曲标题与喜欢按钮

    private func trackIdentityRow(_ track: MusicTrack) -> some View {
        let isFav = libraryStore.isFavorite(track.pickCode)
        return HStack(spacing: Theme.Space.md) {
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Text(track.title)
                    .font(Theme.Typo.detailTitle)
                    .foregroundStyle(Theme.paper)
                    .lineLimit(2)
                Text(track.displayArtist)
                    .font(Theme.Typo.row)
                    .foregroundStyle(Theme.textSecondaryOnArtwork)
                    .lineLimit(1)
            }
            Spacer(minLength: Theme.Space.sm)
            Button {
                Haptics.select()
                libraryStore.toggleFavorite(track.pickCode)
            } label: {
                Image(icon: isFav ? .heartFill : .heart)
                    .font(.scaled(22, weight: Theme.iconWeight))
                    .foregroundStyle(isFav ? Theme.HUD.playerAccent : Theme.textSecondaryOnArtwork)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.pressable(scale: 0.88))
            .accessibilityLabel(isFav ? "取消喜欢" : "喜欢这首歌")
            .accessibilityIdentifier("music.player.favorite")
        }
    }

    private var errorBanner: some View {
        HStack(spacing: Theme.Space.sm) {
            Image(icon: .alert)
                .font(.scaled(14, weight: Theme.iconWeight))
                .foregroundStyle(Theme.warning)
            Text(player.errorMessage)
                .font(Theme.Typo.caption)
                .foregroundStyle(Theme.paper)
                .lineLimit(2)
            Spacer(minLength: 0)
            Button("重试") {
                player.retryCurrentTrack()
            }
            .font(Theme.Typo.caption.weight(.semibold))
            .foregroundStyle(Theme.HUD.playerAccent)
        }
        .padding(.horizontal, Theme.Space.md)
        .padding(.vertical, Theme.Space.sm)
        .background(Theme.paper.opacity(Theme.Opacity.hint), in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
    }

    // MARK: 精密进度拖动条

    private var progressScrubber: some View {
        let total = max(player.duration, 0)
        let current = total > 0 ? min(max(displayedTime, 0), total) : 0
        let progress = total > 0 ? current / total : 0
        let buffered = total > 0 ? min(max(player.bufferedUntil / total, 0), 1) : 0

        return VStack(spacing: Theme.Space.sm) {
            GeometryReader { geo in
                let width = max(geo.size.width, 1)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Theme.paper.opacity(Theme.Opacity.faint))
                        .frame(height: isDraggingSlider ? 6 : 4)
                    if buffered > progress {
                        Capsule()
                            .fill(Theme.paper.opacity(Theme.Opacity.soft))
                            .frame(width: width * buffered, height: isDraggingSlider ? 6 : 4)
                    }
                    Capsule()
                        .fill(Theme.HUD.playerAccent)
                        .frame(width: width * progress, height: isDraggingSlider ? 6 : 4)
                    Circle()
                        .fill(Theme.paper)
                        .frame(width: isDraggingSlider ? 16 : 12, height: isDraggingSlider ? 16 : 12)
                        .offset(x: max(0, min(width - 12, width * progress - 6)))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard total > 0 else { return }
                            if !isDraggingSlider { isDraggingSlider = true }
                            let ratio = min(max(value.location.x / width, 0), 1)
                            draggedTime = ratio * total
                        }
                        .onEnded { value in
                            guard total > 0 else {
                                isDraggingSlider = false
                                return
                            }
                            let ratio = min(max(value.location.x / width, 0), 1)
                            let target = ratio * total
                            draggedTime = target
                            isDraggingSlider = false
                            player.seek(to: target)
                        }
                )
            }
            .frame(height: 28)

            HStack {
                Text(MusicPlaybackEngine.formatClock(current))
                Spacer()
                Text(total > 0 ? MusicPlaybackEngine.formatClock(total) : "--:--")
            }
            .font(Theme.Typo.caption.monospacedDigit())
            .foregroundStyle(Theme.textTertiaryOnArtwork)
        }
    }

    // MARK: 播控按键区

    private var transportControls: some View {
        HStack(spacing: 0) {
            Button {
                player.cycleRepeatMode()
            } label: {
                VStack(spacing: 2) {
                    Image(icon: repeatModeIcon)
                        .font(.scaled(18, weight: Theme.iconWeight))
                        .foregroundStyle(player.repeatMode == .sequence ? Theme.textSecondaryOnArtwork : Theme.HUD.playerAccent)
                    Text(player.repeatMode.shortLabel)
                        .font(Theme.Typo.badge)
                        .foregroundStyle(player.repeatMode == .sequence ? Theme.textTertiaryOnArtwork : Theme.HUD.playerAccent)
                }
                .frame(width: 52, height: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable(scale: 0.9))
            .accessibilityLabel("切换播放模式：\(player.repeatMode.title)")

            Spacer(minLength: 0)

            Button {
                Haptics.tap()
                player.previous()
            } label: {
                Image(icon: .previous)
                    .font(.scaled(26, weight: Theme.iconWeight))
                    .foregroundStyle(Theme.paper)
                    .frame(width: 52, height: 52)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.pressable(scale: 0.9))
            .disabled(player.queue.isEmpty)
            .accessibilityLabel("上一首")

            Spacer(minLength: 0)

            Button {
                Haptics.tap()
                player.togglePlayPause()
            } label: {
                ZStack {
                    Circle()
                        .fill(Theme.paper)
                        .frame(width: 68, height: 68)
                    if player.isLoading || player.isBuffering {
                        ProgressView()
                            .tint(Theme.ink)
                    } else {
                        Image(icon: player.isPlaying ? .pause : .play)
                            .font(.scaled(26, weight: .semibold))
                            .foregroundStyle(Theme.ink)
                    }
                }
            }
            .buttonStyle(.pressable(scale: 0.92))
            .accessibilityLabel(player.isPlaying ? "暂停" : "播放")
            .accessibilityIdentifier("music.player.playPause")

            Spacer(minLength: 0)

            Button {
                Haptics.tap()
                player.next(userInitiated: true)
            } label: {
                Image(icon: .next)
                    .font(.scaled(26, weight: Theme.iconWeight))
                    .foregroundStyle(Theme.paper)
                    .frame(width: 52, height: 52)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.pressable(scale: 0.9))
            .disabled(player.queue.isEmpty)
            .accessibilityLabel("下一首")

            Spacer(minLength: 0)

            Button {
                Haptics.tap()
                showsQueueSheet = true
            } label: {
                VStack(spacing: 2) {
                    Image(icon: .playlist)
                        .font(.scaled(18, weight: Theme.iconWeight))
                        .foregroundStyle(Theme.textSecondaryOnArtwork)
                    Text("\(player.queue.count)")
                        .font(Theme.Typo.badge.monospacedDigit())
                        .foregroundStyle(Theme.textTertiaryOnArtwork)
                }
                .frame(width: 52, height: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable(scale: 0.9))
            .accessibilityLabel("待播列表，共 \(player.queue.count) 首")
            .accessibilityIdentifier("music.player.queue")
        }
    }

    private var repeatModeIcon: AppIcon {
        switch player.repeatMode {
        case .sequence: return .autoPlayNext
        case .repeatOne: return .refresh
        case .shuffle: return .sparkles
        }
    }

    // MARK: 底部工具行（歌词、AirPlay、定时关闭）

    private var bottomUtilityBar: some View {
        HStack {
            Button {
                Haptics.select()
                withAnimation(reduceMotion ? nil : Motion.smooth) {
                    showsLyrics.toggle()
                }
            } label: {
                HStack(spacing: Theme.Space.xs) {
                    Image(icon: .textStyle)
                        .font(.scaled(16, weight: Theme.iconWeight))
                    Text("歌词")
                        .font(Theme.Typo.meta.weight(.medium))
                }
                .foregroundStyle(showsLyrics ? Theme.HUD.playerAccent : Theme.textSecondaryOnArtwork)
                .frame(minWidth: 64, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable(scale: 0.92))
            .accessibilityIdentifier("music.player.lyricsToggle")

            Spacer()

            MusicAirPlayPicker()
                .frame(width: 44, height: 44)
                .accessibilityLabel("隔空播放")

            Spacer()

            Button {
                Haptics.tap()
                showsSleepSheet = true
            } label: {
                HStack(spacing: Theme.Space.xs) {
                    Image(icon: .sleepTimer)
                        .font(.scaled(16, weight: Theme.iconWeight))
                    Text(sleepStatusText)
                        .font(Theme.Typo.meta.weight(.medium).monospacedDigit())
                }
                .foregroundStyle(player.sleepTimer == .off ? Theme.textSecondaryOnArtwork : Theme.HUD.playerAccent)
                .frame(minWidth: 64, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable(scale: 0.92))
        }
    }

    private var sleepStatusText: String {
        switch player.sleepTimer {
        case .off:
            return "定时"
        case .endOfTrack:
            return "本曲后"
        case .minutes:
            if let remaining = player.sleepRemainingSeconds {
                return MusicPlaybackEngine.formatClock(Double(remaining))
            }
            return "定时"
        }
    }
}

// MARK: - 待播列表 Sheet

private struct MusicQueueSheet: View {
    @ObservedObject var player: MusicPlaybackEngine
    @ObservedObject var libraryStore: MusicLibraryStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(Array(player.queue.enumerated()), id: \.element.pickCode) { index, track in
                    let isCurrent = (index == player.currentIndex)
                    Button {
                        Haptics.tap()
                        player.jumpToQueueIndex(index)
                    } label: {
                        HStack(spacing: Theme.Space.md) {
                            MusicArtworkView(urlString: track.artworkURL, cornerRadius: Theme.Radius.badge, iconSize: 14, maxPixel: 160)
                                .frame(width: 40, height: 40)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(track.title)
                                    .font(Theme.Typo.row.weight(isCurrent ? .semibold : .regular))
                                    .foregroundStyle(isCurrent ? Theme.accent : Theme.textPrimary)
                                    .lineLimit(1)
                                HStack(spacing: Theme.Space.xs) {
                                    Text(track.formatBadge)
                                        .font(Theme.Typo.badge)
                                        .foregroundStyle(track.isLossless ? Theme.accent : Theme.textTertiary)
                                    Text(track.displayArtist)
                                        .font(Theme.Typo.caption)
                                        .foregroundStyle(Theme.textSecondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer(minLength: 0)
                            if isCurrent {
                                Image(icon: .nowPlaying)
                                    .font(.scaled(16, weight: Theme.iconWeight))
                                    .foregroundStyle(Theme.accent)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            player.removeFromQueue(at: index)
                        } label: {
                            Text("移除")
                        }
                    }
                    .listRowBackground(isCurrent ? Theme.tileTint : Theme.surface)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Theme.pageBackground.ignoresSafeArea())
            .navigationTitle("待播列表（\(player.queue.count)）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("清空") {
                        player.clearQueue()
                        dismiss()
                    }
                    .disabled(player.queue.isEmpty)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .navigationButtonTint()
    }
}

// MARK: - 定时关闭 Sheet

private struct MusicSleepTimerSheet: View {
    @ObservedObject var player: MusicPlaybackEngine
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(MusicSleepTimerOption.presets) { option in
                    let selected = (player.sleepTimer == option)
                    Button {
                        Haptics.select()
                        player.setSleepTimer(option)
                        dismiss()
                    } label: {
                        HStack {
                            Text(option.title)
                                .font(Theme.Typo.row)
                                .foregroundStyle(Theme.textPrimary)
                            Spacer()
                            if selected {
                                Image(icon: .check)
                                    .font(.scaled(15, weight: .semibold))
                                    .foregroundStyle(Theme.accent)
                            }
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Theme.surface)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Theme.pageBackground.ignoresSafeArea())
            .navigationTitle("定时关闭")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .navigationButtonTint()
    }
}
