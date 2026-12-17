import AVKit
import SwiftUI
import UIKit

/// 方形专辑封面组件：优先走 HPlayer 统一的 ImagePipeline（Nuke 两级缓存），
/// 无封面时展示克制的石墨唱片占位块（符合放映厅 3.0 视觉体系）。
struct MusicArtworkView: View {
    let urlString: String?
    var cornerRadius: CGFloat = Theme.Radius.poster
    var iconSize: CGFloat = 20
    var maxPixel: Int = ArtworkSize.poster

    private var url: URL? {
        guard let urlString, !urlString.isEmpty else { return nil }
        return URL(string: urlString)
    }

    var body: some View {
        ZStack {
            Theme.surfaceRaised
            if let url {
                PipelineImage(url: url, maxPixel: maxPixel) { phase in
                    switch phase {
                    case .loaded(let image):
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    case .loading:
                        placeholder
                    case .failed:
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: Theme.Stroke.hairline)
        }
    }

    private var placeholder: some View {
        ZStack {
            Theme.surfaceRaised
            Image(icon: .audio)
                .font(.system(size: iconSize, weight: Theme.iconWeight))
                .foregroundStyle(Theme.textTertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 系统原生 AirPlay 音频路由选择器，用于把无损音乐隔空投送到 HomePod / 音箱 / 蓝牙设备。
struct MusicAirPlayPicker: UIViewRepresentable {
    var tintColor: UIColor = UIColor(Theme.paper)
    var activeTintColor: UIColor = Theme.HUD.playerAccentUIColor

    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = tintColor
        picker.activeTintColor = activeTintColor
        picker.prioritizesVideoDevices = false
        picker.backgroundColor = .clear
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = tintColor
        uiView.activeTintColor = activeTintColor
    }
}

/// 全局悬浮迷你音乐播放条：仅在存在当前播放曲目且搜索浮层未打开时显示。
/// 顶部带 2pt 琥珀细进度线，点击卡片展开全屏「正在播放」页。
struct MusicMiniPlayerBar: View {
    @ObservedObject var player: MusicPlaybackEngine
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let track = player.currentTrack {
            let progress = player.duration > 0 ? min(max(player.currentTime / player.duration, 0), 1) : 0
            HStack(spacing: Theme.Space.md) {
                Button {
                    Haptics.tap()
                    player.nowPlayingPresented = true
                } label: {
                    HStack(spacing: Theme.Space.md) {
                        MusicArtworkView(
                            urlString: track.artworkURL,
                            cornerRadius: Theme.Radius.poster,
                            iconSize: 16,
                            maxPixel: 240
                        )
                        .frame(width: 40, height: 40)

                        VStack(alignment: .leading, spacing: Theme.Space.hair) {
                            Text(track.title)
                                .font(Theme.Typo.row.weight(.semibold))
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                            HStack(spacing: Theme.Space.xs) {
                                if track.isHiRes {
                                    Text("Hi-Res")
                                        .font(Theme.Typo.badge)
                                        .foregroundStyle(Theme.accent)
                                } else if track.isLossless {
                                    Text(track.formatBadge)
                                        .font(Theme.Typo.badge)
                                        .foregroundStyle(Theme.accent)
                                }
                                Text(track.displayArtist)
                                    .font(Theme.Typo.caption)
                                    .foregroundStyle(Theme.textSecondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("music.miniPlayer.open")

                HStack(spacing: 0) {
                    Button {
                        Haptics.tap()
                        player.togglePlayPause()
                    } label: {
                        Group {
                            if player.isLoading || player.isBuffering {
                                ProgressView()
                                    .tint(Theme.textPrimary)
                            } else {
                                Image(icon: player.isPlaying ? .pause : .play)
                                    .font(.scaled(18, weight: Theme.iconWeight))
                                    .foregroundStyle(Theme.textPrimary)
                            }
                        }
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable(scale: 0.9))
                    .accessibilityLabel(player.isPlaying ? "暂停" : "播放")
                    .accessibilityIdentifier("music.miniPlayer.playPause")

                    Button {
                        Haptics.tap()
                        player.next(userInitiated: true)
                    } label: {
                        Image(icon: .next)
                            .font(.scaled(18, weight: Theme.iconWeight))
                            .foregroundStyle(Theme.textPrimary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable(scale: 0.9))
                    .disabled(player.queue.count <= 1)
                    .opacity(player.queue.count <= 1 ? 0.45 : 1)
                    .accessibilityLabel("下一首")
                    .accessibilityIdentifier("music.miniPlayer.next")
                }
            }
            .padding(.leading, Theme.Space.md)
            .padding(.trailing, Theme.Space.xs)
            .frame(height: 58)
            .overlay(alignment: .top) {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(Theme.track.opacity(0.6))
                        Rectangle()
                            .fill(Theme.accent)
                            .frame(width: max(0, proxy.size.width * progress))
                            .animation(reduceMotion ? nil : .linear(duration: 0.25), value: progress)
                    }
                }
                .frame(height: 2)
                .clipped()
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .floatingSurface(cornerRadius: Theme.Radius.card)
            .contextMenu {
                Button {
                    player.nowPlayingPresented = true
                } label: {
                    Label("打开正在播放", image: AppIcon.nowPlaying.name)
                }
                Button(role: .destructive) {
                    player.stop()
                } label: {
                    Label("停止播放", image: AppIcon.stop.name)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("music.miniPlayer")
        }
    }
}
