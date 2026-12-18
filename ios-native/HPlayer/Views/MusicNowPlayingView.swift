import SwiftUI

struct MusicNowPlayingView: View {
    @ObservedObject private var player = MusicPlaybackEngine.shared
    @ObservedObject private var store = MusicLibraryStore.shared
    @EnvironmentObject private var navigation: HomeNavigation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showsLyrics = false
    @State private var showsQueue = false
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
                let compact = proxy.size.height < 620
                let inset: CGFloat = compact ? 18 : 24
                Group {
                    if proxy.size.width > proxy.size.height && proxy.size.width >= 560 {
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
                            VStack(spacing: Theme.Space.md) {
                                stage(track).frame(height: min(proxy.size.width - 2 * inset, 340))
                                controls(track, compact: true)
                            }
                        }
                    } else {
                        VStack(spacing: 0) {
                            stage(track)
                            controls(track, compact: compact)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: 480)
                    }
                }
                .padding(.horizontal, inset)
                .padding(.top, Theme.Space.sm)
                .padding(.bottom, compact ? 0 : Theme.Space.sm)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .foregroundStyle(Theme.paper)
        .background(MusicBackdrop())
        .musicNavigationBar("正在播放")
        .modifier(MusicQueueSheet(isPresented: $showsQueue))
        .toolbar {
            if let track = player.currentTrack {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 2) {
                        Text(track.title)
                            .font(Theme.Typo.headline)
                        Text(track.displayArtist)
                            .font(Theme.Typo.meta)
                            .foregroundStyle(Theme.textSecondaryOnArtwork)
                    }
                    .lineLimit(1)
                    .foregroundStyle(Theme.paper)
                    .dynamicTypeSize(...DynamicTypeSize.large)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("music.player.title")
                }
                ToolbarItem(placement: .primaryAction) {
                    let liked = store.isFavorite(track.id)
                    Button {
                        Haptics.select()
                        store.toggleFavorite(track: track)
                    } label: {
                        NavigationIcon(liked ? .heartFill : .heart)
                            .foregroundStyle(liked ? Theme.HUD.playerAccent : Theme.paper)
                    }
                    .accessibilityLabel(liked ? "取消喜欢" : "喜欢这首歌")
                    .accessibilityIdentifier("music.player.favorite")
                }
            }
        }
    }

    private func toggleLyrics() {
        Haptics.select()
        withAnimation(reduceMotion ? nil : Motion.smooth) { showsLyrics.toggle() }
    }

    private func stage(_ track: MusicTrack) -> some View {
        GeometryReader { proxy in
            let height = proxy.size.height
            let caption = height >= 270
            let side = max(0, min(proxy.size.width * 0.91, height - (caption ? 86 : 0), 390))
            ZStack {
                if showsLyrics {
                    MusicLyricsView(player: player, time: displayedTime)
                        .id(track.id)
                        .transition(.opacity)
                } else {
                    Button(action: toggleLyrics) {
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            MusicVinylView(track: track, playing: player.isPlaying && !player.isBuffering)
                                .id(track.id)
                                .frame(width: side, height: side)
                            if caption {
                                Spacer(minLength: Theme.Space.md)
                                VStack(spacing: Theme.Space.sm) {
                                    Text(currentLine ?? track.displayAlbum)
                                        .font(Theme.Typo.body.weight(.medium))
                                        .multilineTextAlignment(.center)
                                        .lineLimit(2)
                                        .minimumScaleFactor(0.85)
                                    HStack(spacing: Theme.Space.xs) {
                                        Image(icon: .lyrics)
                                        Text("查看歌词")
                                    }
                                    .font(Theme.Typo.caption)
                                    .foregroundStyle(Theme.textTertiaryOnArtwork)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.bottom, Theme.Space.sm)
                            }
                            Spacer(minLength: 0)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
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

    private var currentLine: String? {
        guard let index = MusicLRCParser.activeLineIndex(at: displayedTime, in: player.lyrics),
              player.lyrics.indices.contains(index) else { return nil }
        return player.lyrics[index].text
    }

    private func controls(_ track: MusicTrack, compact: Bool) -> some View {
        VStack(spacing: compact ? 8 : 22) {
            if !player.errorMessage.isEmpty {
                HStack(spacing: Theme.Space.sm) {
                    Image(icon: .alert).foregroundStyle(Theme.HUD.playerAccent)
                    Text(player.errorMessage)
                        .font(Theme.Typo.caption)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                    Button("重试") { player.retryCurrentTrack() }
                        .font(Theme.Typo.button)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .padding(.horizontal, Theme.Space.md)
                .background(Theme.paper.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.Radius.control))
            }
            progressScrubber(track)
            transportControls(compact: compact)
            utilities
        }
    }

    private func progressScrubber(_ track: MusicTrack) -> some View {
        let trackID = track.id
        let total = max(0, player.duration)
        let current = max(0, min(total, displayedTime))
        let progress = total > 0 ? current / total : 0
        let buffered = total > 0 ? min(1, max(0, player.bufferedUntil / total)) : 0
        let dragging = scrub?.trackID == trackID
        let diameter: CGFloat = dragging ? 14 : 7
        return VStack(spacing: -6) {
            GeometryReader { geo in
                let width = max(1, geo.size.width)
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.paper.opacity(0.14))
                    Capsule().fill(Theme.paper.opacity(0.15)).frame(width: width * buffered)
                    Capsule().fill(Theme.paper).frame(width: width * progress)
                }
                .frame(height: dragging ? 5 : 2)
                .overlay(alignment: .leading) {
                    Circle()
                        .fill(Theme.paper)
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
            HStack(spacing: Theme.Space.sm) {
                Text(MusicPlaybackEngine.formatClock(current))
                Spacer(minLength: 0)
                Text(track.qualitySummary(player.liveAudioSpec))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .accessibilityIdentifier("music.player.qualityBadge")
                Spacer(minLength: 0)
                Text(total > 0 ? MusicPlaybackEngine.formatClock(total) : "--:--")
            }
            .font(Theme.Typo.caption.monospacedDigit())
            .foregroundStyle(dragging ? Theme.paper : Theme.textSecondaryOnArtwork)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("播放进度")
        .accessibilityValue("\(MusicPlaybackEngine.formatClock(current))，共 \(MusicPlaybackEngine.formatClock(total))，\(track.qualitySummary(player.liveAudioSpec))")
        .accessibilityAdjustableAction { direction in
            guard total > 0 else { return }
            player.seek(to: min(total, max(0, current + (direction == .increment ? 10 : -10))))
        }
        .accessibilityIdentifier("music.player.progress")
    }

    private func transportControls(compact: Bool) -> some View {
        HStack(spacing: 0) {
            control(player.repeatMode.icon, "切换播放模式", "mode",
                    active: player.repeatMode != .sequence) {
                player.cycleRepeatMode()
                HUD.show(player.repeatMode.title, .neutral)
            }
            .accessibilityValue(player.repeatMode.title)
            Spacer(minLength: 0)
            control(.previous, "上一首", "previous", size: Theme.Music.skipIcon, bright: true) {
                Haptics.tap()
                player.previous()
            }
            Spacer(minLength: 0)
            Button {
                Haptics.tap()
                player.togglePlayPause()
            } label: {
                Group {
                    if player.isLoading || player.isBuffering {
                        ProgressView().tint(Theme.paper)
                    } else {
                        Image(icon: player.isPlaying ? .pause : .play)
                            .font(compact ? Theme.Music.compactPlay : Theme.Music.play)
                    }
                }
                .frame(width: 64, height: compact ? 50 : 62)
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable(scale: 0.91))
            .accessibilityLabel(player.isPlaying ? "暂停" : "播放")
            .accessibilityIdentifier("music.player.playPause")
            Spacer(minLength: 0)
            control(.next, "下一首", "next", size: Theme.Music.skipIcon, bright: true) {
                Haptics.tap()
                player.next()
            }
            Spacer(minLength: 0)
            control(.playlist, "待播列表", "queue", size: Theme.Music.modeIcon) { showsQueue = true }
                .accessibilityValue("\(player.queue.count) 首")
        }
        .padding(.horizontal, -8)
    }

    private var utilities: some View {
        HStack(spacing: 0) {
            control(.device, "播放设备", "devices", size: Theme.Music.smallIcon) { navigation.path.append(MusicRoute.devices) }
            Spacer(minLength: 0)
            control(showsLyrics ? .record : .lyrics, showsLyrics ? "返回唱片" : "查看歌词",
                    "lyricsToggle", size: Theme.Music.smallIcon, active: showsLyrics, action: toggleLyrics)
            Spacer(minLength: 0)
            control(.sleepTimer, "定时关闭", "sleep", size: Theme.Music.smallIcon, active: player.sleepTimer != .off) {
                navigation.path.append(MusicRoute.sleepTimer)
            }
            .overlay(alignment: .bottom) {
                if player.sleepTimer != .off {
                    Text(sleepText).font(Theme.Typo.badge.monospacedDigit())
                        .foregroundStyle(Theme.HUD.playerAccent)
                        .offset(y: 3)
                        .allowsHitTesting(false)
                }
            }
            .accessibilityValue(player.sleepTimer.title)
            Spacer(minLength: 0)
            control(.more, "歌曲选项", "more") { navigation.path.append(MusicRoute.options) }
        }
        .padding(.horizontal, -8)
    }

    private func control(_ icon: AppIcon, _ label: String, _ id: String, size: CGFloat = Theme.Music.modeIcon,
                         bright: Bool = false, active: Bool = false,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(icon: icon)
                .font(.system(size: size, weight: Theme.iconWeight))
                .foregroundStyle(active ? Theme.HUD.playerAccent : bright ? Theme.paper : Theme.textSecondaryOnArtwork)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable(scale: 0.92))
        .accessibilityLabel(label)
        .accessibilityIdentifier("music.player.\(id)")
    }

    private var sleepText: String {
        switch player.sleepTimer {
        case .off: return ""
        case .endOfTrack: return "本曲后"
        case .minutes: return MusicPlaybackEngine.formatClock(Double(player.sleepRemainingSeconds ?? 0))
        }
    }
}

extension MusicTrack {
    func qualitySummary(_ live: MusicAudioSpec?, compact: Bool = false) -> String {
        let spec = live ?? audioSpec
        let tier = spec?.tierLabel ?? (isHiRes ? "Hi-Res" : isLossless ? "无损" : "")
        let detail = compact ? "" : spec?.technicalSummary.components(separatedBy: " · ").first ?? ""
        return [tier == formatBadge ? "" : tier, formatBadge, detail]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

extension MusicRepeatMode {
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
            ProgressView("正在匹配歌词…").tint(Theme.paper)
        } else if player.lyrics.isEmpty {
            ViewThatFits(in: .vertical) {
                VStack(spacing: Theme.Space.md) {
                    Image(icon: .lyrics).font(Theme.Typo.detailTitle)
                    Text("暂无同步歌词").font(Theme.Typo.headline)
                    Text("可以在音频所在的网盘目录放入同名 .lrc 文件。")
                        .font(Theme.Typo.meta)
                        .foregroundStyle(Theme.textSecondaryOnArtwork)
                    retry
                }
                .multilineTextAlignment(.center)
                retry
            }
        } else {
            GeometryReader { geometry in
                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        LazyVStack(spacing: Theme.Space.xs) {
                            ForEach(player.lyrics) { line in
                                let active = line.id == index
                                Button {
                                    Haptics.select()
                                    player.seek(to: line.time)
                                    withAnimation(reduceMotion ? nil : Motion.smooth) {
                                        proxy.scrollTo(line.id, anchor: .center)
                                    }
                                } label: {
                                    VStack(spacing: Theme.Space.xs) {
                                        Text(line.text)
                                            .font(Theme.Music.lyric.weight(active ? .semibold : .regular))
                                            .foregroundStyle(active ? Theme.paper : Theme.textTertiaryOnArtwork)
                                        if let translation = line.translation, !translation.isEmpty {
                                            Text(translation)
                                                .font(Theme.Typo.row)
                                                .foregroundStyle(active ? Theme.textSecondaryOnArtwork : Theme.paper.opacity(0.45))
                                        }
                                    }
                                    .multilineTextAlignment(.center)
                                    .padding(.vertical, Theme.Space.sm)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(active ? .isSelected : [])
                                .accessibilityIdentifier("music.lyric.\(line.id)")
                                .id(line.id)
                            }
                        }
                        // 给首尾两句也留出滚到中心的距离。
                        .padding(.vertical, max(0, geometry.size.height / 2 - 22))
                    }
                    .mask(LinearGradient(stops: [.init(color: .clear, location: 0),
                                                 .init(color: .black, location: 0.14),
                                                 .init(color: .black, location: 0.86),
                                                 .init(color: .clear, location: 1)],
                                          startPoint: .top, endPoint: .bottom))
                    .onAppear { proxy.scrollTo(index ?? 0, anchor: .center) }
                    .onChange(of: index) { next in
                        withAnimation(reduceMotion ? nil : Motion.smooth) {
                            proxy.scrollTo(next ?? 0, anchor: .center)
                        }
                    }
                }
            }
        }
    }

    private var retry: some View {
        Button("重新匹配歌词") { player.reloadLyricsAndArtwork() }
            .font(Theme.Typo.button)
            .foregroundStyle(Theme.HUD.playerAccent)
            .frame(minHeight: 44)
    }
}
