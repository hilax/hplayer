import SwiftUI

/// 播放页与它推入的列表、设备页共用一片深蓝背景，导航栏和状态栏保持同色。
struct MusicBackdrop: View {
    var body: some View {
        GeometryReader { geometry in
            LinearGradient(colors: Theme.Music.background,
                           startPoint: .top, endPoint: .bottom)
                .overlay {
                    RadialGradient(colors: [Theme.Music.glow.opacity(0.76), .clear],
                                   center: UnitPoint(x: 0.5, y: 0.35), startRadius: 0,
                                   endRadius: geometry.size.height * 0.46)
                        .mask(LinearGradient(stops: [.init(color: .clear, location: 0.10),
                                                    .init(color: .black, location: 0.26)],
                                             startPoint: .top, endPoint: .bottom))
                }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension View {
    func musicNavigationBar(_ title: String) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Theme.Music.sky, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
    }
}

/// 固定纹路和光斑，仅让唱片中心的封面随播放转动。暂停、进入后台或开启减弱动态效果时停帧。
struct MusicVinylView: View {
    let track: MusicTrack
    var playing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var elapsed: TimeInterval = 0
    @State private var started = Date()

    private var spinning: Bool { playing && !reduceMotion && scenePhase == .active }

    var body: some View {
        ZStack {
            Circle()
                .fill(Theme.Music.vinyl)
                .overlay {
                    Canvas { context, size in
                        let radius = size.width / 2
                        for n in 0..<38 {
                            let inset = radius * (0.026 + 0.0086 * CGFloat(n))
                            let ring = CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset)
                            let alpha = n.isMultiple(of: 6) ? 0.13 : 0.055
                            context.stroke(Path(ellipseIn: ring), with: .color(.white.opacity(alpha)), lineWidth: 0.75)
                        }
                    }
                }
                .overlay {
                    let shine = Theme.Music.reflection
                    Circle().fill(AngularGradient(
                        colors: [.clear, shine.opacity(0.09), shine.opacity(0.30), shine.opacity(0.04),
                                 .clear, .clear, shine.opacity(0.05), shine.opacity(0.24),
                                 shine.opacity(0.08), .clear, .clear],
                        center: .center, angle: .degrees(-91)))
                }
                .overlay(Circle().strokeBorder(Theme.paper.opacity(0.14), lineWidth: 1))
                .shadow(color: .black.opacity(0.33), radius: 18, y: 12)
            TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !spinning)) { timeline in
                let time = elapsed + (spinning ? max(0, timeline.date.timeIntervalSince(started)) : 0)
                label
                    .rotationEffect(.degrees(time.truncatingRemainder(dividingBy: 32) * 360 / 32))
            }
            .overlay(Circle().strokeBorder(.black.opacity(0.32), lineWidth: 4))
            .overlay(Circle().strokeBorder(Theme.paper.opacity(0.22), lineWidth: 1))
            .scaleEffect(0.64)
        }
        .aspectRatio(1, contentMode: .fit)
        .onAppear { started = Date() }
        .onChange(of: spinning) { active in
            if active { started = Date() }
            else { elapsed += max(0, Date().timeIntervalSince(started)) }
        }
        .accessibilityHidden(true)
    }

    private var label: some View {
        Circle()
            .fill(LinearGradient(colors: [Theme.HUD.playerAccent, Theme.Music.labelShadow],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay {
                Circle().strokeBorder(Theme.ink.opacity(0.28), lineWidth: 1).scaleEffect(0.86)
                Circle().fill(Theme.ink).scaleEffect(0.095)
                if let artwork = track.artworkURL, let url = URL(string: artwork) {
                    PipelineImage(url: url, maxPixel: ArtworkSize.poster) { phase in
                        if case .loaded(let image) = phase {
                            Image(uiImage: image).resizable().scaledToFill()
                        }
                    }
                }
            }
            .clipShape(Circle())
    }
}

/// 面板由导航栈推入。顶部保留唱片的一部分，短屏和超大字号优先留出内容空间。
struct MusicPlayerPanel<Content: View>: View {
    let title: String
    let track: MusicTrack?
    @ViewBuilder var content: () -> Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        GeometryReader { geometry in
            let reveal = geometry.size.height < 550 || typeSize.isAccessibilitySize
                ? 12 : min(130, geometry.size.height * 0.17)
            let size = min(geometry.size.width * 0.80, 360)
            VStack(spacing: 0) {
                Color.clear.frame(height: reveal)
                    .overlay(alignment: .top) {
                        if let track, reveal > 12 {
                            MusicVinylView(track: track)
                                .frame(width: size, height: size)
                                .offset(y: reveal * 0.18)
                        }
                    }
                    .clipped()
                    .allowsHitTesting(false)
                content()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .background(Theme.pageBackground)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.sheet, style: .continuous))
                    .background(Theme.pageBackground.padding(.top, Theme.Radius.sheet).ignoresSafeArea(edges: .bottom))
            }
        }
        .background(MusicBackdrop())
        .musicNavigationBar(title)
    }
}
