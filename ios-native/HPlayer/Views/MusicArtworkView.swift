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
        Theme.surfaceRaised
            .overlay {
                if let url {
                    PipelineImage(url: url, maxPixel: maxPixel) { phase in
                        if case .loaded(let image) = phase {
                            Image(uiImage: image).resizable().scaledToFill()
                        } else {
                            placeholder
                        }
                    }
                } else {
                    placeholder
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Theme.hairline, lineWidth: Theme.Stroke.hairline)
            }
    }

    @ViewBuilder private var placeholder: some View {
        if iconSize >= 24 {
            MusicRecord().scaleEffect(0.82)
        } else {
            Image(icon: .musicNote)
                .font(.system(size: iconSize, weight: Theme.iconWeight))
                .foregroundStyle(Theme.textTertiary)
                .accessibilityHidden(true)
        }
    }
}

/// 扫描前和缺失封面时的唱片，随容器缩放，无需额外网络请求。
struct MusicRecord: View {
    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            func disc(_ fraction: CGFloat) -> Path {
                let radius = side * fraction / 2
                return Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius,
                                              width: radius * 2, height: radius * 2))
            }
            context.fill(disc(1), with: .color(Theme.ink))
            context.stroke(disc(0.99), with: .color(Theme.paper.opacity(Theme.Opacity.soft)), lineWidth: side * 0.006)
            for n in 0..<24 {
                let strong = n.isMultiple(of: 6)
                let stroke = Theme.paper.opacity(strong ? Theme.Opacity.faint : Theme.Opacity.hint)
                context.stroke(disc(0.93 - CGFloat(n) * 0.024), with: .color(stroke), lineWidth: side * 0.005)
            }
            for angle in [30.0, 210.0] {
                var glint = Path()
                glint.addArc(center: center, radius: side * 0.33,
                             startAngle: .degrees(angle), endAngle: .degrees(angle + 18), clockwise: false)
                context.stroke(glint, with: .color(Theme.paper.opacity(Theme.Opacity.hint)), lineWidth: side * 0.27)
            }
            context.fill(disc(0.32), with: .color(Theme.accentFill))
            context.stroke(disc(0.27), with: .color(Theme.ink.opacity(Theme.Opacity.medium)), lineWidth: side * 0.005)
            context.fill(disc(0.05), with: .color(Theme.ink))
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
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
/// 左侧的封面和播放进度环一起进入「正在播放」，右侧直接控制播放。
struct MusicMiniPlayerBar: View {
    @EnvironmentObject private var navigation: HomeNavigation
    @ObservedObject var player: MusicPlaybackEngine
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let track = player.currentTrack {
            let progress = player.duration > 0 ? min(max(player.currentTime / player.duration, 0), 1) : 0
            HStack(spacing: Theme.Space.md) {
                Button {
                    Haptics.tap()
                    navigation.openMusicPlayer()
                } label: {
                    HStack(spacing: Theme.Space.md) {
                        MusicArtworkView(
                            urlString: track.artworkURL,
                            cornerRadius: Theme.Radius.poster,
                            iconSize: 16,
                            maxPixel: 240
                        )
                        .frame(width: 36, height: 36)
                        .clipShape(Circle())
                        .frame(width: 44, height: 44)
                        .overlay {
                            Circle().strokeBorder(Theme.track, lineWidth: 2)
                            Circle().inset(by: 1).trim(from: 0, to: progress)
                                .stroke(Theme.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                                .animation(reduceMotion ? nil : .linear(duration: 0.25), value: progress)
                        }

                        VStack(alignment: .leading, spacing: Theme.Space.hair) {
                            Text(track.title)
                                .font(Theme.Typo.row.weight(.semibold))
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                            HStack(spacing: Theme.Space.xs) {
                                if track.isHiRes {
                                    Text("Hi-Res")
                                        .font(Theme.Typo.badge)
                                        .foregroundStyle(Theme.accentAlt)
                                } else if track.isLossless {
                                    Text(track.formatBadge)
                                        .font(Theme.Typo.badge)
                                        .foregroundStyle(Theme.accentAlt)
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
            .padding(.leading, Theme.Space.sm)
            .padding(.trailing, Theme.Space.md)
            .frame(minHeight: 60)
            .glassCapsule()
            .contextMenu {
                Button {
                    navigation.openMusicPlayer()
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
