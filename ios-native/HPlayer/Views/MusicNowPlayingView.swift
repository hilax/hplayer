import SwiftUI

/// 与首页共用 NavigationStack。横屏时封面和播控并排，歌词与封面使用同一块空间。
struct MusicNowPlayingView: View {
    @ObservedObject private var player = MusicPlaybackEngine.shared
    @ObservedObject private var store = MusicLibraryStore.shared
    @EnvironmentObject private var navigation: HomeNavigation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showsLyrics = false
    @GestureState private var scrub: Scrub?

    private struct Scrub {
        let trackID: String
        let time: Double
    }

    private var displayedTime: Double {
        if let scrub, scrub.trackID == player.currentTrack?.id { return scrub.time }
        return player.currentTime
    }

    var body: some View {
        GeometryReader { proxy in
            if let track = player.currentTrack {
                let wide = proxy.size.width > proxy.size.height && proxy.size.width >= 560
                let compact = proxy.size.height < 640
                let inset = compact ? Theme.Space.lg : Theme.Space.section
                Group {
                    if wide {
                        HStack(spacing: Theme.Space.section) {
                            stage(track)
                            ViewThatFits(in: .vertical) {
                                controls(track, compact: compact).fixedSize(horizontal: false, vertical: true)
                                ScrollView { controls(track, compact: true) }
                            }
                            .frame(width: min(proxy.size.width * 0.48, 460))
                        }
                    } else if typeSize.isAccessibilitySize || proxy.size.height < 480 {
                        ScrollView {
                            VStack(spacing: Theme.Space.lg) {
                                stage(track).frame(height: min(proxy.size.width - 2 * inset, 300))
                                controls(track, compact: true)
                            }
                        }
                    } else {
                        VStack(spacing: compact ? Theme.Space.md : Theme.Space.xl) {
                            stage(track)
                            controls(track, compact: compact)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: 480)
                    }
                }
                .padding(.horizontal, inset)
                .padding(.vertical, compact ? Theme.Space.sm : Theme.Space.lg)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background { backdrop(track) }
            }
        }
        .background(Theme.pageBackground.ignoresSafeArea())
        .navigationTitle("正在播放")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { navigation.path.append(MusicRoute.options) } label: {
                    NavigationIcon(.more)
                }
                .accessibilityLabel("歌曲选项")
                .accessibilityIdentifier("music.player.more")
            }
        }
    }

    @ViewBuilder private func backdrop(_ track: MusicTrack) -> some View {
        if let artwork = track.artworkURL, let url = URL(string: artwork) {
            GeometryReader { proxy in
                PipelineImage(url: url, maxPixel: ArtworkSize.poster) { phase in
                    if case .loaded(let image) = phase {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: proxy.size.width, height: proxy.size.height)
                            .clipped()
                            .blur(radius: 64)
                            .opacity(Theme.Opacity.soft)
                            .mask(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom))
                    }
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func toggleLyrics() {
        Haptics.select()
        withAnimation(reduceMotion ? nil : Motion.smooth) { showsLyrics.toggle() }
    }

    private func stage(_ track: MusicTrack) -> some View {
        GeometryReader { proxy in
            let side = max(0, min(proxy.size.width, proxy.size.height, 440))
            ZStack {
                if showsLyrics {
                    MusicLyricsView(player: player, time: displayedTime)
                        .id(track.id)
                        .transition(.opacity)
                } else {
                    Button(action: toggleLyrics) {
                        MusicArtworkView(urlString: track.artworkURL, cornerRadius: Theme.Radius.sheet,
                                         iconSize: 48, maxPixel: ArtworkSize.poster)
                            .frame(width: side, height: side)
                            .scaleEffect(player.isPlaying || reduceMotion ? 1 : 0.94)
                            .animation(reduceMotion ? nil : Motion.smooth, value: player.isPlaying)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("查看歌词")
                    .accessibilityIdentifier("music.player.artwork")
                    .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func controls(_ track: MusicTrack, compact: Bool) -> some View {
        let gap = compact ? Theme.Space.sm : Theme.Space.xl
        return VStack(spacing: 0) {
            identity(track)
            if !player.errorMessage.isEmpty {
                errorBanner.padding(.top, Theme.Space.sm)
            }
            progressScrubber(track.id)
                .padding(.top, compact ? 0 : Theme.Space.sm)
            transportControls(compact: compact)
                .padding(.top, gap)
            utilities
                .padding(.top, gap)
        }
    }

    private func identity(_ track: MusicTrack) -> some View {
        let favorite = store.isFavorite(track.id)
        return VStack(alignment: .leading, spacing: Theme.Space.sm) {
            HStack(spacing: Theme.Space.md) {
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    Text(track.title)
                        .font(Theme.Typo.detailTitle)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(2)
                    Text(track.displayArtist + (track.displayAlbum == "未知专辑" ? "" : " · \(track.displayAlbum)"))
                        .font(Theme.Typo.row)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Button {
                    Haptics.select()
                    store.toggleFavorite(track: track)
                } label: {
                    Image(icon: favorite ? .heartFill : .heart)
                        .font(.scaled(21, weight: Theme.iconWeight))
                        .foregroundStyle(favorite ? Theme.accent : Theme.textPrimary)
                        .frame(width: 44, height: 44)
                        .background(favorite ? Theme.accentWash : Theme.tileTint, in: Circle())
                }
                .buttonStyle(.pressable(scale: 0.9))
                .accessibilityLabel(favorite ? "取消喜欢" : "喜欢这首歌")
                .accessibilityIdentifier("music.player.favorite")
            }
            MusicQualityLabel(track: track, spec: player.liveAudioSpec ?? track.audioSpec)
        }
    }

    private var errorBanner: some View {
        HStack(spacing: Theme.Space.sm) {
            Image(icon: .alert).foregroundStyle(Theme.warning)
            Text(player.errorMessage)
                .font(Theme.Typo.caption)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(2)
            Spacer(minLength: 0)
            Button("重试") { player.retryCurrentTrack() }
                .font(Theme.Typo.button)
                .frame(minWidth: 44, minHeight: 44)
        }
        .padding(.horizontal, Theme.Space.md)
        .background(Theme.tileTint, in: RoundedRectangle(cornerRadius: Theme.Radius.control))
    }

    private func progressScrubber(_ trackID: String) -> some View {
        let total = max(0, player.duration)
        let current = max(0, min(total, displayedTime))
        let progress = total > 0 ? current / total : 0
        let buffered = total > 0 ? min(1, max(0, player.bufferedUntil / total)) : 0
        let dragging = scrub?.trackID == trackID
        let diameter: CGFloat = dragging ? 16 : 10
        return VStack(spacing: 0) {
            GeometryReader { geo in
                let width = max(1, geo.size.width)
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.track)
                    Capsule().fill(Theme.ruleStrong).frame(width: width * buffered)
                    Capsule().fill(Theme.accent).frame(width: width * progress)
                }
                .frame(height: dragging ? 6 : 4)
                .overlay(alignment: .leading) {
                    Circle()
                        .fill(Theme.primaryAction)
                        .frame(width: diameter, height: diameter)
                        .offset(x: (width - diameter) * progress)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .updating($scrub) { value, state, _ in
                        guard total > 0, state == nil || state?.trackID == trackID else { return }
                        state = Scrub(trackID: trackID, time: min(max(0, value.location.x / width), 1) * total)
                    }
                    .onEnded { value in
                        guard total > 0, scrub?.trackID == player.currentTrack?.id else { return }
                        player.seek(to: min(max(0, value.location.x / width), 1) * total)
                    }
                )
            }
            .frame(height: 44)
            HStack {
                Text(MusicPlaybackEngine.formatClock(current))
                Spacer()
                Text(total > 0 ? MusicPlaybackEngine.formatClock(total) : "--:--")
            }
            .font(Theme.Typo.caption.monospacedDigit())
            .foregroundStyle(dragging ? Theme.accentAlt : Theme.textSecondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("播放进度")
        .accessibilityValue("\(MusicPlaybackEngine.formatClock(current))，共 \(MusicPlaybackEngine.formatClock(total))")
        .accessibilityAdjustableAction { direction in
            guard total > 0 else { return }
            player.seek(to: min(total, max(0, current + (direction == .increment ? 10 : -10))))
        }
        .accessibilityIdentifier("music.player.progress")
    }

    private func transportControls(compact: Bool) -> some View {
        HStack(spacing: 0) {
            BarIconButton(icon: player.repeatMode.icon, label: "切换播放模式",
                          identifier: "music.player.mode") {
                player.cycleRepeatMode()
                HUD.show(player.repeatMode.title, .neutral)
            }
            .foregroundStyle(player.repeatMode == .sequence ? Theme.textSecondary : Theme.accentAlt)
            .accessibilityValue(player.repeatMode.title)
            Spacer(minLength: 0)
            transportButton(.previous, label: "上一首", id: "previous") { player.previous() }
            Spacer(minLength: 0)
            Button {
                Haptics.tap()
                player.togglePlayPause()
            } label: {
                Circle()
                    .fill(Theme.primaryAction)
                    .frame(width: compact ? 60 : 72, height: compact ? 60 : 72)
                    .overlay {
                        if player.isLoading || player.isBuffering {
                            ProgressView().tint(Theme.onPrimary)
                        } else {
                            Image(icon: player.isPlaying ? .pause : .play)
                                .font(.scaled(27, weight: .semibold))
                                .foregroundStyle(Theme.onPrimary)
                        }
                    }
            }
            .buttonStyle(.pressable(scale: 0.93))
            .accessibilityLabel(player.isPlaying ? "暂停" : "播放")
            .accessibilityIdentifier("music.player.playPause")
            Spacer(minLength: 0)
            transportButton(.next, label: "下一首", id: "next") { player.next() }
            Spacer(minLength: 0)
            BarIconButton(icon: .playlist, label: "待播列表",
                          identifier: "music.player.queue") {
                navigation.path.append(MusicRoute.queue)
            }
            .accessibilityValue("\(player.queue.count) 首")
            .foregroundStyle(Theme.textSecondary)
        }
    }

    private func transportButton(_ icon: AppIcon, label: String, id: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(icon: icon)
                .font(.scaled(26, weight: Theme.iconWeight))
                .foregroundStyle(Theme.textPrimary)
                .frame(width: 48, height: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable(scale: 0.92))
        .accessibilityLabel(label)
        .accessibilityIdentifier("music.player.\(id)")
    }

    private var utilities: some View {
        HStack(spacing: 0) {
            Button(action: toggleLyrics) {
                utilityLabel(.lyrics, title: showsLyrics ? "封面" : "歌词", active: showsLyrics)
            }
            .accessibilityIdentifier("music.player.lyricsToggle")
            MusicAirPlayPicker(tintColor: Theme.textSecondaryUIColor)
                .frame(width: 52, height: 44)
                .accessibilityLabel("隔空播放")
                .accessibilityIdentifier("music.player.airplay")
            Button {
                navigation.path.append(MusicRoute.sleepTimer)
            } label: {
                utilityLabel(.sleepTimer, title: sleepText, active: player.sleepTimer != .off)
            }
            .accessibilityLabel("定时关闭")
            .accessibilityValue(player.sleepTimer.title)
            .accessibilityIdentifier("music.player.sleep")
        }
        .buttonStyle(.pressable(scale: 0.94))
        .padding(.vertical, Theme.Space.xs)
        .background(Theme.tileTint, in: Capsule())
    }

    private func utilityLabel(_ icon: AppIcon, title: String, active: Bool) -> some View {
        HStack(spacing: Theme.Space.sm) {
            Image(icon: icon).font(.scaled(17, weight: Theme.iconWeight))
                .accessibilityHidden(true)
            Text(title).font(Theme.Typo.meta.weight(.medium).monospacedDigit()).lineLimit(1)
        }
        .foregroundStyle(active ? Theme.accentAlt : Theme.textSecondary)
        .frame(maxWidth: .infinity, minHeight: 44)
        .contentShape(Rectangle())
    }

    private var sleepText: String {
        switch player.sleepTimer {
        case .off: return "定时"
        case .endOfTrack: return "本曲后"
        case .minutes: return MusicPlaybackEngine.formatClock(Double(player.sleepRemainingSeconds ?? 0))
        }
    }
}

private extension MusicRepeatMode {
    var icon: AppIcon {
        switch self {
        case .sequence: return .repeatAll
        case .repeatOne: return .repeatOne
        case .shuffle: return .shuffle
        }
    }
}

struct MusicQualityLabel: View {
    let track: MusicTrack
    let spec: MusicAudioSpec?

    var body: some View {
        let tier = spec?.tierLabel ?? (track.isHiRes ? "Hi-Res" : track.isLossless ? "无损" : "")
        let detail = spec?.technicalSummary ?? ""
        HStack(spacing: Theme.Space.sm) {
            if !tier.isEmpty, tier != track.formatBadge {
                TagBadge(text: tier, style: .outline, foreground: Theme.accentAlt)
            }
            Text([track.formatBadge, detail.isEmpty && track.size > 0 ? formatSize(track.size) : detail]
                .filter { !$0.isEmpty }.joined(separator: " · "))
                .font(Theme.Typo.caption.monospacedDigit())
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("music.player.qualityBadge")
    }
}

private struct MusicLyricsView: View {
    @ObservedObject var player: MusicPlaybackEngine
    let time: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let index = MusicLRCParser.activeLineIndex(at: time, in: player.lyrics)
        if player.isLoadingLyrics {
            ProgressView("正在匹配歌词…").tint(Theme.accent)
        } else if player.lyrics.isEmpty {
            ViewThatFits(in: .vertical) {
                VStack(spacing: Theme.Space.md) {
                    Image(icon: .lyrics).font(Theme.Typo.detailTitle)
                    Text("暂无同步歌词").font(Theme.Typo.headline)
                    Text("可以在音频所在的网盘目录放入同名 .lrc 文件。")
                        .font(Theme.Typo.meta)
                        .foregroundStyle(Theme.textSecondary)
                    retry
                }
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.textPrimary)
                retry
            }
        } else {
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: Theme.Space.sm) {
                        ForEach(player.lyrics) { line in
                            let active = line.id == index
                            Button {
                                Haptics.select()
                                player.seek(to: line.time)
                            } label: {
                                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                                    Text(line.text)
                                        .font(Theme.Typo.detailTitle)
                                        .foregroundStyle(active ? Theme.accentAlt : Theme.textSecondary)
                                    if let translation = line.translation, !translation.isEmpty {
                                        Text(translation)
                                            .font(Theme.Typo.row)
                                            .foregroundStyle(active ? Theme.textPrimary : Theme.textTertiary)
                                    }
                                }
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(active ? .isSelected : [])
                            .accessibilityIdentifier("music.lyric.\(line.id)")
                            .id(line.id)
                        }
                    }
                    .padding(.vertical, Theme.Space.section)
                }
                .onAppear {
                    if let index { proxy.scrollTo(index, anchor: .center) }
                }
                .onChange(of: index) { next in
                    withAnimation(reduceMotion ? nil : Motion.smooth) {
                        proxy.scrollTo(next ?? 0, anchor: .center)
                    }
                }
            }
        }
    }

    private var retry: some View {
        Button("重新匹配歌词") { player.reloadLyricsAndArtwork() }
            .font(Theme.Typo.button)
            .foregroundStyle(Theme.accentAlt)
            .frame(minHeight: 44)
    }
}
