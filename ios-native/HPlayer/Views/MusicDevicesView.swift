import AVFoundation
import MediaPlayer
import SwiftUI

/// 系统决定可用输出及其音量范围。设备切换后重新读取路由，不缓存蓝牙设备列表。
struct MusicDevicesView: View {
    @ObservedObject private var player = MusicPlaybackEngine.shared
    @State private var output = AVAudioSession.sharedInstance().currentRoute.outputs.first

    var body: some View {
        MusicPlayerPanel(title: "播放设备", track: player.currentTrack) {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.xl) {
                    HStack(spacing: Theme.Space.md) {
                        Image(icon: outputIcon)
                            .font(.system(size: Theme.Music.skipIcon, weight: Theme.iconWeight))
                            .frame(width: 56, height: 56)
                            .background(Theme.tileTint, in: Circle())
                        VStack(alignment: .leading, spacing: Theme.Space.xs) {
                            Text(outputName).font(Theme.Typo.section).lineLimit(2)
                            Text("当前播放设备").font(Theme.Typo.meta).foregroundStyle(Theme.textSecondary)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("music.devices.output")
                    }
                    HStack(spacing: Theme.Space.md) {
                        Image(icon: .volumeLow)
                        #if targetEnvironment(simulator)
                        // 模拟器不渲染 MPVolumeView，只显示系统报告的音量。
                        ProgressView(value: Double(AVAudioSession.sharedInstance().outputVolume))
                            .tint(Theme.accent)
                            .accessibilityLabel("播放音量")
                        #else
                        MusicSystemVolume()
                            .frame(height: 32)
                            .accessibilityLabel("播放音量")
                        #endif
                        Image(icon: .volumeHigh)
                    }
                    .frame(minHeight: 32)
                    .font(Theme.Typo.row.weight(Theme.iconWeight))
                    .foregroundStyle(Theme.textSecondary)
                    HStack(spacing: Theme.Space.md) {
                        NavigationLink(value: MusicRoute.options) {
                            tile("音源音质", value: sourceQuality)
                        }
                        .accessibilityIdentifier("music.devices.quality")
                        NavigationLink(value: MusicRoute.sleepTimer) {
                            tile("定时关闭", value: player.sleepTimer.title)
                        }
                        .accessibilityIdentifier("music.devices.timer")
                    }
                    .buttonStyle(.pressable(scale: 0.96))

                    VStack(alignment: .leading, spacing: Theme.Space.sm) {
                        Text("选择设备").font(Theme.Typo.section)
                        HStack(spacing: Theme.Space.md) {
                            Image(icon: .headphones)
                                .font(.system(size: Theme.Music.smallIcon, weight: Theme.iconWeight))
                            Text("AirPlay 与蓝牙").font(Theme.Typo.row)
                            Spacer()
                            MusicAirPlayPicker(tintColor: Theme.textPrimaryUIColor)
                                .frame(width: 48, height: 48)
                                .accessibilityLabel("选择音频输出设备")
                                .accessibilityIdentifier("music.player.airplay")
                        }
                        .padding(.leading, Theme.Space.lg)
                        .padding(.trailing, Theme.Space.xs)
                        .padding(.vertical, Theme.Space.xs)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.control))
                        Text("轻点右侧图标切换音频输出。使用蓝牙耳机前，请先在系统设置中连接。")
                            .font(Theme.Typo.meta)
                            .foregroundStyle(Theme.textSecondary)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .foregroundStyle(Theme.textPrimary)
                .frame(maxWidth: 620)
                .padding(.horizontal, Theme.contentInset)
                .padding(.vertical, Theme.Space.xl)
            }
        }
        .onAppear { refreshRoute() }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
            .receive(on: DispatchQueue.main)) { _ in refreshRoute() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            refreshRoute()
        }
    }

    private func tile(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            HStack {
                Text(title).font(Theme.Typo.row.weight(.semibold))
                Spacer(minLength: 0)
                Image(icon: .forward).font(Theme.Typo.caption).foregroundStyle(Theme.textTertiary)
            }
            Text(value).font(Theme.Typo.meta).foregroundStyle(Theme.textSecondary)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.Space.md)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.control))
    }

    private var sourceQuality: String {
        guard let track = player.currentTrack else { return "—" }
        return track.qualitySummary(player.liveAudioSpec, compact: true)
    }

    private func refreshRoute() {
        output = AVAudioSession.sharedInstance().currentRoute.outputs.first
    }

    private var outputName: String {
        guard let output else { return "系统音频输出" }
        if output.portType == .builtInSpeaker { return UIDevice.current.model + " 扬声器" }
        return output.portName
    }

    private var outputIcon: AppIcon {
        switch output?.portType {
        case .headphones, .bluetoothA2DP, .bluetoothLE, .bluetoothHFP: return .headphones
        case .airPlay: return .airplay
        case .builtInReceiver, .builtInSpeaker: return .device
        default: return .volumeHigh
        }
    }
}

private struct MusicSystemVolume: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let volume = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 240, height: 32))
        volume.tintColor = Theme.accentUIColor
        return volume
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}
