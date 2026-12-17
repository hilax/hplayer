import SwiftUI

/// 应用的一级页面。前四个是底部标签（系统原生 TabView，iOS 26 上是悬浮的 Liquid Glass 标签栏）：
/// 首页 / 磁力 / 网盘 / 我的（2.0：片库并入首页频道，磁力升为一级 Tab）。
/// `search` 是从各页搜索入口进入的全屏搜索，不在标签栏上。
enum HomeSection: Hashable, CaseIterable {
    case home, magnet, cloud, mine, search

    static let tabs: [HomeSection] = [.home, .magnet, .cloud, .mine]

    var title: String {
        switch self {
        case .home: return "首页"
        case .magnet: return "磁力"
        case .cloud: return "网盘"
        case .mine: return "我的"
        case .search: return "搜索"
        }
    }

    var icon: AppIcon {
        switch self {
        case .home: return .home
        case .magnet: return .magnet
        case .cloud: return .cloud
        case .mine: return .mine
        case .search: return .search
        }
    }

    var identifier: String {
        switch self {
        case .home: return "tab.home"
        case .magnet: return "tab.magnet"
        case .cloud: return "tab.cloud"
        case .mine: return "tab.mine"
        case .search: return "tab.search"
        }
    }
}

// MARK: - 一级页面共用的导航路径

/// TabView 是导航栈的根页面：内容和系统标签栏一起进出，不再分别恢复标签栏。
/// 网盘仍保留有类型的目录路径，供面包屑和「在网盘中查看」使用。
final class HomeNavigation: ObservableObject {
    @Published var path = NavigationPath() {
        didSet {
            if let depth = musicReturnDepth, path.count <= depth { musicReturnDepth = nil }
        }
    }

    // 播放器可能从首页、搜索、专辑或多级网盘目录进入。结束播放时只退回到入口。
    private var musicReturnDepth: Int?
    var showsMusicPlayer: Bool { musicReturnDepth != nil }

    func openMusicPlayer() {
        guard !showsMusicPlayer else { return }
        musicReturnDepth = path.count
        path.append(MusicRoute.nowPlaying)
    }

    func closeMusicPlayer() {
        guard let depth = musicReturnDepth, path.count > depth else { return }
        path.removeLast(path.count - depth)
    }

    private var cloudHistory: [CloudRoute] = []

    var cloudRoutes: [CloudRoute] {
        // 保留完整记录，只按当前深度读取；取消侧滑、恢复原路径时面包屑也能恢复。
        Array(cloudHistory.prefix(path.count))
    }

    func setCloudRoutes(_ routes: [CloudRoute]) {
        cloudHistory = routes
        path = NavigationPath(routes)
    }
}

// MARK: - 首页频道

/// 首页顶部的频道：推荐（混合精选与货架）、动漫（在线番剧）、音乐、片库（115 + 本地，四行筛选海报墙）、橘汁（在线影视）、Jable、MissAV。
enum HomeChannel: String, Hashable, CaseIterable, Identifiable {
    /// 顺序就是频道条从左到右：推荐、动漫、音乐、片库、橘汁、Jable、MissAV
    case recommend, anime, music, library, juzhi, jable, missav

    var id: String { rawValue }

    var title: String {
        switch self {
        case .recommend: return "推荐"
        case .library: return "片库"
        case .anime: return "动漫"
        case .music: return "音乐"
        case .juzhi: return "橘汁"
        case .jable: return "Jable"
        case .missav: return "MissAV"
        }
    }
}

/// 频道条：选中项加粗 + 下方 18×3 的光轨，在频道之间滑动。
struct HomeChannelBar: View {
    @Binding var selection: HomeChannel
    @Namespace private var underline
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var viewportWidth: CGFloat = 0
    @State private var contentWidth: CGFloat = 0

    var body: some View {
        let overflows = contentWidth > viewportWidth + 1 && viewportWidth > 0
        // 频道多了一屏放不下：左右滑内容换频道时，频道条跟着把选中的那个滚到看得见的位置
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: viewportWidth >= 320 ? Theme.Space.md : Theme.Space.sm) {
                    ForEach(HomeChannel.allCases) { channel in
                        let selected = channel == selection
                        Button {
                            guard !selected else { return }
                            Haptics.select()
                            withAnimation(reduceMotion ? nil : Motion.snappy) { selection = channel }
                        } label: {
                            Text(channel.title)
                                .font(.scaled(selected ? 19 : 15, weight: selected ? .bold : .medium))
                                .heroForeground(secondary: !selected)
                                .frame(height: 40)
                                .overlay(alignment: .bottom) {
                                    if selected {
                                        Capsule()
                                            .fill(Theme.prismGradient)
                                            .frame(width: 18, height: 3)
                                            .matchedGeometryEffect(id: "home.channel.underline", in: underline)
                                            .offset(y: -1)
                                    }
                                }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("home.channel.\(channel.rawValue)")
                        .id(channel)
                    }
                }
                .padding(.trailing, 4)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("home.channels")
                .background {
                    GeometryReader { proxy in
                        Color.clear.preference(key: ChannelBarWidthKey.self, value: proxy.size.width)
                    }
                }
            }
            .background {
                GeometryReader { proxy in
                    Color.clear.preference(key: ChannelBarViewportKey.self, value: proxy.size.width)
                }
            }
            .onPreferenceChange(ChannelBarWidthKey.self) { contentWidth = $0 }
            .onPreferenceChange(ChannelBarViewportKey.self) { viewportWidth = $0 }
            .mask {
                if overflows {
                    HStack(spacing: 0) {
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: 14)
                    }
                } else {
                    Color.black
                }
            }
            .onAppear { reader.scrollTo(selection, anchor: .center) }
            .onChange(of: selection) { value in
                withAnimation(reduceMotion ? nil : Motion.snappy) { reader.scrollTo(value, anchor: .center) }
            }
        }
    }
}

private struct ChannelBarWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

private struct ChannelBarViewportKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}
