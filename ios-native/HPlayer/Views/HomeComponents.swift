import SwiftUI

// MARK: - 数据

/// 首页里的一条媒体：文件本身加上匹配到的影片资料。
struct HomeMediaItem: Identifiable {
    let media: LibraryMedia
    let metadata: MediaMetadata?
    /// 文件名解析结果，排序和显示集数时反复用到，只算一次
    let parsed: MediaNameParser.ParsedName

    init(media: LibraryMedia, metadata: MediaMetadata?) {
        self.media = media
        self.metadata = metadata
        parsed = MediaNameParser.parse(media.name)
    }

    var id: String { media.id }
    var title: String { metadata?.title ?? (parsed.title.isEmpty ? media.name : parsed.title) }
    var year: String { metadata?.year ?? "" }
    var rating: String { metadata?.rating ?? "" }
    var posterURL: String { metadata?.posterURL ?? media.thumbnail }
    var backgroundURL: String { metadata?.backgroundURL ?? "" }
    var isCloud: Bool { media.localURL == nil }
    var isSeries: Bool { metadata?.isSeries == true }
    var sourceLabel: String { isCloud ? "115 网盘" : "本地视频" }

    var countryLabel: String {
        guard let country = metadata?.country.components(separatedBy: ",").first else { return "" }
        return ["China": "中国", "Japan": "日本", "United States": "美国", "Canada": "加拿大", "South Korea": "韩国"][country] ?? country
    }

    /// S01E04 这样的季集标记，没有季数时为空
    var episodeLabel: String? {
        guard let season = parsed.season, let episode = parsed.episode else { return nil }
        return "S\(String(format: "%02d", season))E\(String(format: "%02d", episode))"
    }

    /// 分集列表里的标题：第 4 集
    var episodeTitle: String {
        if let episode = parsed.episode { return "第 \(episode) 集" }
        return parsed.title.isEmpty ? media.name : parsed.title
    }

    /// 海报底部的小字：集数和大小
    var caption: String {
        let size = formatSize(media.size)
        if let episodeLabel { return size.isEmpty ? episodeLabel : "\(episodeLabel)  \(size)" }
        return size
    }
}

/// 同一部剧的所有集，首页合并成一张海报。
struct SeriesGroup: Identifiable {
    let id: String
    let metadata: MediaMetadata
    /// 已按季、集排好
    let episodes: [HomeMediaItem]

    var title: String { metadata.title }
    var year: String { metadata.year }
    var rating: String { metadata.rating }
    var posterURL: String { metadata.posterURL.isEmpty ? (episodes.first?.media.thumbnail ?? "") : metadata.posterURL }
    var backgroundURL: String { metadata.backgroundURL.isEmpty ? posterURL : metadata.backgroundURL }
    var countLabel: String { "\(episodes.count) 集" }

    var sourceLabel: String {
        let cloud = episodes.contains { $0.isCloud }
        let local = episodes.contains { !$0.isCloud }
        if cloud && local { return "本地 + 115" }
        return cloud ? "115 网盘" : "本地视频"
    }

    var detailText: String {
        year.isEmpty ? sourceLabel : "\(year) · \(sourceLabel)"
    }

    /// 出现过的季，没有季数的文件算第 1 季
    var seasons: [Int] {
        Array(Set(episodes.map { $0.parsed.season ?? 1 })).sorted()
    }
}

/// 同一演员的影片合集（至少两部）
struct PerformerGroup: Identifiable {
    /// 归一化后的名字：写法只差空格、全半角的算同一个人
    let id: String
    /// 显示用的名字
    let name: String
    let items: [HomeMediaItem]
    var posterURL: String { collectionItems.first?.posterURL ?? "" }

    /// The actor id is authoritative. This also repairs a stale or malformed
    /// cached group instead of letting another actor's work leak into the page.
    var collectionItems: [HomeMediaItem] {
        items.filter { item in
            item.metadata?.performers?.contains {
                PerformerName.key($0) == id
            } == true
        }
    }
}

/// 首页一次刷新用到的全部分组，body 里只算一遍。
struct HomeSnapshot {
    let items: [HomeMediaItem]
    let movies: [HomeMediaItem]
    let series: [SeriesGroup]
    let unmatched: [HomeMediaItem]
    let featured: [HomeMediaItem]
    let performers: [PerformerGroup]

    /// `hiddenFeatured`：用户标记过「不在精选中显示」的资料编号。
    init(items: [HomeMediaItem], hiddenFeatured: Set<String> = []) {
        self.items = items
        let matched = items.filter { $0.metadata?.hasUsablePoster == true }
        movies = matched.filter { $0.metadata?.isSeries == false }
        var byPerformer: [String: (name: String, items: [HomeMediaItem])] = [:]
        var seenWork = Set<String>()
        for item in movies {
            guard let metadata = item.metadata, seenWork.insert(metadata.imdbID).inserted else { continue }
            var seenInWork = Set<String>()
            for raw in metadata.performers ?? [] {
                let key = PerformerName.key(raw)
                guard !key.isEmpty, seenInWork.insert(key).inserted else { continue }
                let shown = PerformerName.display(raw)
                var entry = byPerformer[key] ?? (shown, [])
                if PerformerName.prefersDisplay(shown, over: entry.name) {
                    entry.name = shown
                }
                entry.items.append(item)
                byPerformer[key] = entry
            }
        }
        performers = byPerformer.filter { $0.value.items.count >= 2 }
            .map { PerformerGroup(id: $0.key, name: $0.value.name, items: $0.value.items) }
            .filter { $0.collectionItems.count >= 2 }
            .sorted {
                let left = $0.collectionItems.count
                let right = $1.collectionItems.count
                return left != right ? left > right : $0.name < $1.name
            }
        let matchedIDs = Set(matched.map(\.id))
        unmatched = items.filter { !matchedIDs.contains($0.id) }
        let groups = HomeLibrary.seriesGroups(matched)
        series = groups

        // 精选：每部影片只出现一次，剧集用第一集代表。
        // 有横版背景图的排在前面（只有竖版海报的会被硬裁成横幅，很难看），
        // 用户标记过「不在精选中显示」的跳过；全被标记了就不套用，免得首页被当成没有影片。
        let episodesByID = Dictionary(groups.compactMap { group in group.episodes.first.map { (group.id, $0) } },
                                      uniquingKeysWith: { first, _ in first })
        func pick(skipping hidden: Set<String>) -> [HomeMediaItem] {
            var seen = Set<String>()
            var landscape: [HomeMediaItem] = []
            var portrait: [HomeMediaItem] = []
            for item in matched {
                guard let metadata = item.metadata, seen.insert(metadata.imdbID).inserted,
                      !hidden.contains(metadata.imdbID) else { continue }
                let representative = metadata.isSeries ? (episodesByID[metadata.imdbID] ?? item) : item
                if metadata.backgroundURL.isEmpty { portrait.append(representative) } else { landscape.append(representative) }
                if landscape.count == 6 { break }
            }
            return Array((landscape + portrait).prefix(6))
        }
        let picks = pick(skipping: hiddenFeatured)
        featured = picks.isEmpty && !hiddenFeatured.isEmpty ? pick(skipping: []) : picks
    }

}

@MainActor
enum HomeLibrary {
    /// 首页媒体库：导入的本地视频加上当前账号加入首页的 115 文件
    static func media(local: LocalMediaStore, cloud: MediaLibraryStore, appState: AppState) -> [LibraryMedia] {
        local.files.map(LibraryMedia.init(local:)) + cloud.media(for: appState)
    }

    static func items(_ media: [LibraryMedia], metadata: [String: MediaMetadata]) -> [HomeMediaItem] {
        media.map { HomeMediaItem(media: $0, metadata: metadata[$0.id]) }
    }

    static func snapshot(local: LocalMediaStore, cloud: MediaLibraryStore, metadata: MediaMetadataStore, appState: AppState) -> HomeSnapshot {
        HomeSnapshot(items: items(media(local: local, cloud: cloud, appState: appState), metadata: metadata.metadataByMediaID))
    }

    nonisolated static func seriesGroups(_ items: [HomeMediaItem]) -> [SeriesGroup] {
        var order: [String] = []
        var buckets: [String: [HomeMediaItem]] = [:]
        for item in items {
            guard let metadata = item.metadata, metadata.isSeries else { continue }
            if buckets[metadata.imdbID] == nil { order.append(metadata.imdbID) }
            buckets[metadata.imdbID, default: []].append(item)
        }
        return order.compactMap { id in
            guard let episodes = buckets[id], let metadata = episodes.first?.metadata else { return nil }
            return SeriesGroup(id: id, metadata: metadata, episodes: episodes.sorted(by: episodeOrder))
        }
    }

    /// 先按季、再按集，没有集数的排在后面，最后按文件名
    nonisolated static func episodeOrder(_ a: HomeMediaItem, _ b: HomeMediaItem) -> Bool {
        let seasonA = a.parsed.season ?? 1
        let seasonB = b.parsed.season ?? 1
        if seasonA != seasonB { return seasonA < seasonB }
        let episodeA = a.parsed.episode ?? Int.max
        let episodeB = b.parsed.episode ?? Int.max
        if episodeA != episodeB { return episodeA < episodeB }
        return a.media.name.localizedStandardCompare(b.media.name) == .orderedAscending
    }

    /// 剧集按顺序连播；电影和其他视频沿用原来的整库列表
    nonisolated static func queue(for item: HomeMediaItem, in items: [HomeMediaItem]) -> PlaybackQueue {
        let list: [HomeMediaItem]
        if let metadata = item.metadata, metadata.isSeries {
            list = items.filter { $0.metadata?.imdbID == metadata.imdbID }.sorted(by: episodeOrder)
        } else {
            list = items
        }
        return PlaybackQueue(source: item.media.source, items: list.map { $0.media.source })
    }
}

/// 打开「匹配封面」：单个文件，或者一整部剧的所有集
struct MatchRequest: Identifiable, Hashable {
    let id = UUID()
    let file: LibraryMedia
    let current: MediaMetadata?
    let targets: [LibraryMedia]

    init(item: HomeMediaItem) {
        file = item.media
        current = item.metadata
        targets = [item.media]
    }

    init?(group: SeriesGroup) {
        guard let first = group.episodes.first else { return nil }
        file = first.media
        current = group.metadata
        targets = group.episodes.map(\.media)
    }

    static func == (lhs: MatchRequest, rhs: MatchRequest) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// 从首页 / 片库根页压入公共导航栈的二级页面路由。
enum HomeRoute: Hashable {
    case match(MatchRequest)
    case cloudBrowser(Crumb?, returnDepth: Int)
    case magnetPlayer(String)
}

/// 首页「继续观看」的一张卡片：普通播放记录或者磁力记录
struct ContinueEntry: Identifiable {
    enum Target {
        case recent(RecentItem)
        case magnet(MagnetHistoryItem)
    }

    let id: String
    let target: Target
    let title: String
    let subtitle: String
    let tag: String
    let artworkURL: String
    let progress: Double?
    let date: Date
    /// 能在首页媒体库里找到的话，播放时沿用媒体库的连播列表
    let libraryItem: HomeMediaItem?
}

func playbackTimeText(_ value: Double) -> String {
    guard value.isFinite, value >= 0 else { return "00:00" }
    let seconds = Int(value)
    return seconds >= 3600
        ? String(format: "%d:%02d:%02d", seconds / 3600, (seconds / 60) % 60, seconds % 60)
        : String(format: "%02d:%02d", seconds / 60, seconds % 60)
}

/// 继续观看与播放历史的时间：固定简体中文 + 24 小时制时间，不受 App 默认区域影响。
/// 示例：今天 14:30、昨天 22:08、前天 19:45、11月18日 09:15、2025年12月31日 08:05。
enum WatchedTimeText {
    static func text(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let clock = clockText(date, calendar: calendar)
        if calendar.isDate(date, inSameDayAs: now) { return "今天 \(clock)" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(date, inSameDayAs: yesterday) {
            return "昨天 \(clock)"
        }
        if let dayBeforeYesterday = calendar.date(byAdding: .day, value: -2, to: now),
           calendar.isDate(date, inSameDayAs: dayBeforeYesterday) {
            return "前天 \(clock)"
        }
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        let nowYear = calendar.component(.year, from: now)
        if let year = comps.year, let month = comps.month, let day = comps.day {
            if year == nowYear {
                return "\(month)月\(day)日 \(clock)"
            }
            return "\(year)年\(month)月\(day)日 \(clock)"
        }
        return clock
    }

    private static func clockText(_ date: Date, calendar: Calendar) -> String {
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", comps.hour ?? 0, comps.minute ?? 0)
    }
}

// MARK: - 海报与卡片

extension View {
    /// 压在图片上的小标签：近黑半透明底、4pt 圆角，白字或琥珀字在任何画面上都清楚。
    /// 新代码直接用 `TagBadge(style: .onArtwork)`。
    func glassBadge() -> some View {
        self.background(Theme.badgeScrim,
                        in: RoundedRectangle(cornerRadius: Theme.Radius.badge, style: .continuous))
    }
}

struct RatingBadge: View {
    let rating: String

    var body: some View {
        TagBadge(text: rating, style: .onArtwork, foreground: Theme.ratingOnArtwork)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("评分 \(rating)")
    }
}

struct SourceBadge: View {
    let isCloud: Bool

    var body: some View {
        Image(appIconNamed: isCloud ? AppIcon.cloud.name : AppIcon.device.name)
            .font(Theme.Typo.badge)
            .foregroundStyle(Theme.paper)
            .frame(width: 22, height: 18)
            .glassBadge()
            .accessibilityHidden(true)
    }
}

struct EpisodeCountBadge: View {
    let text: String

    var body: some View {
        TagBadge(text: text, style: .onArtwork)
    }
}

/// 2:3 海报图，底部可以压一行小字
struct PosterArtwork: View {
    let urlString: String
    let title: String
    var width: CGFloat = 105
    var caption = ""
    var alignment: Alignment = .center
    var fallbackURLString = ""

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            ArtworkView(urlString: urlString, fallbackURLString: fallbackURLString, title: title)
                .scaledToFill()
                .frame(width: width, height: width * 1.5, alignment: alignment)
                .clipped()
                // 横版封面按高度铺满后，宽度是卡片的两倍多。clipped 只裁掉画面，不裁点击区域：
                // 伸出卡片的那一截仍然接得住点击，会盖在左边相邻的卡片上，点左边那张打开的就是右边那张。
                // 图片自己不接收点击，点击区域由卡片外框的 contentShape 决定。
                .allowsHitTesting(false)

            if !caption.isEmpty {
                LinearGradient(colors: [.clear, .black.opacity(Theme.Opacity.heavy)], startPoint: .center, endPoint: .bottom)
                Text(caption)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(10)
            }
        }
        .frame(width: width, height: width * 1.5)
        .contentShape(Rectangle())
        .coverEdge()
    }
}

/// 电影或单个视频的海报，点一下直接播放
struct PosterCard: View {
    let item: HomeMediaItem
    var width: CGFloat = 105
    let onPlay: () -> Void
    let onDelete: () -> Void
    let onMatch: () -> Void
    var onDeleteCloud: (() -> Void)? = nil

    var body: some View {
        Button(action: onPlay) {
            VStack(alignment: .leading, spacing: 7) {
                PosterArtwork(urlString: item.posterURL, title: item.title, width: width,
                              alignment: item.metadata?.isWideJacket == true ? .trailing : .center)

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.scaled(13, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(item.year.isEmpty ? item.sourceLabel : "\(item.year) · \(item.sourceLabel)")
                        .font(.scaled(11))
                        .secondaryTextStyle()
                        .lineLimit(1)
                }
                .frame(width: width, alignment: .leading)
            }
        }
        .buttonStyle(PosterButtonStyle())
        .accessibilityIdentifier("home.poster.\(item.metadata?.imdbID ?? item.id)")
        .contextMenu {
            Button("播放", icon: AppIcon.play.name, action: onPlay)
            Button("匹配封面", icon: AppIcon.poster.name, action: onMatch)
            if item.isCloud {
                Section {
                    Button("从媒体库移除", icon: AppIcon.remove.name, action: onDelete)
                    if let onDeleteCloud {
                        Button("删除 115 网盘影片", icon: AppIcon.trash.name, role: .destructive, action: onDeleteCloud)
                    }
                }
            } else {
                Button("删除本地文件", icon: AppIcon.trash.name, role: .destructive, action: onDelete)
            }
        }
    }
}

/// 一部剧的海报，角标显示集数
struct SeriesPosterCard: View {
    let group: SeriesGroup
    var width: CGFloat = 105

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            PosterArtwork(urlString: group.posterURL, title: group.title, width: width)
                .overlay(alignment: .topLeading) {
                    EpisodeCountBadge(text: group.countLabel).padding(6)
                }
                .overlay(alignment: .topTrailing) {
                    if !group.rating.isEmpty {
                        RatingBadge(rating: group.rating).padding(6)
                    }
                }

            VStack(alignment: .leading, spacing: 2) {
                Text(group.title)
                    .font(.scaled(13, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(group.detailText)
                    .font(.scaled(11))
                    .secondaryTextStyle()
                    .lineLimit(1)
            }
            .frame(width: width, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("home.series.\(group.id)")
    }
}

/// 「继续观看」卡片：16:9 画面、玻璃角标和玻璃进度条
struct ContinueCard: View {
    let entry: ContinueEntry
    var width: CGFloat = 208
    private var height: CGFloat { width / Theme.shelfVideoAspect }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ContinueArtworkView(entry: entry, width: width, height: height)
                .allowsHitTesting(false)
                .overlay(alignment: .bottomLeading) {
                    Image(appIconNamed: AppIcon.play.name)
                        .font(.scaled(10, weight: .semibold))
                        .foregroundStyle(Theme.onPrimary)
                        .frame(width: 26, height: 26)
                        .background(Theme.gold, in: Circle())
                        .padding(10)
                }
                .overlay(alignment: .bottomLeading) {
                    if let progress = entry.progress {
                        GeometryReader { proxy in
                            Rectangle().fill(.white.opacity(Theme.Opacity.faint))
                                .overlay(alignment: .leading) {
                                    Rectangle().fill(Theme.accent)
                                        .frame(width: proxy.size.width * min(max(progress, 0), 1))
                                }
                        }
                        .frame(height: 3)
                    }
                }
                .coverEdge()
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title).font(.scaled(13, weight: .medium)).lineLimit(1)
                Text(entry.subtitle).font(.scaled(11)).secondaryTextStyle().lineLimit(1)
            }
            .frame(width: width, alignment: .leading)
        }
        .frame(width: width)
        .contentShape(Rectangle())
    }
}

struct ContinueHistoryView: View {
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    #if DEBUG
    @Environment(\.testReducedMotion) private var testReducedMotion
    #endif
    private var reduceMotion: Bool {
        #if DEBUG
        return systemReduceMotion || testReducedMotion
        #else
        return systemReduceMotion
        #endif
    }
    let entries: [ContinueEntry]
    let onOpen: (ContinueEntry) -> Void
    let onRemove: (ContinueEntry) -> Void

    @State private var confirmClear = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("最近播放").font(.subheadline.weight(.semibold))
                    Spacer()
                    Text("\(entries.count) 条记录").font(.caption).foregroundStyle(.secondary)
                }
                if entries.isEmpty {
                    EmptyStateView(icon: AppIcon.clock.name, title: "还没有播放记录", message: "开始播放后，会在这里记住你的进度。")
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(entries) { entry in
                            VStack(spacing: 0) {
                                if entry.id != entries.first?.id { Divider().padding(.horizontal, 12) }
                                historyRow(entry)
                            }
                            .transition(reduceMotion ? .identity : .asymmetric(insertion: .opacity, removal: .opacity.combined(with: .move(edge: .trailing))))
                        }
                    }
                    .surfaceCard()
                    .transition(reduceMotion ? .identity : .opacity)
                }
            }
            .frame(maxWidth: 680).frame(maxWidth: .infinity)
            .padding(.horizontal, Theme.contentInset).padding(.vertical, 18)
            .animation(reduceMotion ? nil : Motion.smooth, value: entries.map(\.id))
        }
        .background(Theme.pageBackground.ignoresSafeArea())
        // 首页「全部」进来的列表页保留底部标签栏（和系统音乐、App Store 一样）：
        // 收起再升起会让标签栏先消失、返回时再冒出来。
        .navigationTitle("继续观看")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .designScreen("continue")
        .toolbar { ToolbarItem(placement: .topBarTrailing) {
            // 「…」是菜单，清空放在菜单里；确认框挂在这个按钮上，从按钮弹出。
            // 以前点「…」直接弹确认框，又挂在整页上，iOS 26 会把它当成指向页面中间的气泡，盖住标题和第一行
            Menu {
                Button("清空继续观看", icon: AppIcon.trash.name, role: .destructive) { confirmClear = true }
            } label: {
                NavigationIcon(.more)
            }
            .accessibilityLabel("历史选项")
            .accessibilityIdentifier("continue.more")
            .disabled(entries.isEmpty)
            .alert("清空继续观看记录？", isPresented: $confirmClear) {
                Button("清空记录", role: .destructive) { entries.forEach(onRemove) }
                Button("取消", role: .cancel) {}
            } message: {
                Text("只清除观看进度，不影响影片和网盘文件。")
            }
        } }
    }

    private func historyRow(_ entry: ContinueEntry) -> some View {
        HStack(spacing: 0) {
            Button { onOpen(entry) } label: {
                HStack(spacing: 11) {
                    ContinueArtworkView(entry: entry, width: 106, height: 68)
                        .overlay(alignment: .bottomLeading) {
                            if let progress = validProgress(entry.progress) {
                                GeometryReader { proxy in
                                    Rectangle().fill(.white.opacity(Theme.Opacity.medium))
                                        .overlay(alignment: .leading) {
                                            Rectangle().fill(Theme.primaryAction)
                                                .frame(width: proxy.size.width * progress)
                                                .animation(reduceMotion ? nil : Motion.smooth, value: progress)
                                        }
                                }.frame(height: 4)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control))
                    VStack(alignment: .leading, spacing: 5) {
                        Text(entry.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(entry.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        if let progress = validProgress(entry.progress) {
                            HStack(spacing: 5) {
                                Text("观看进度").foregroundStyle(.secondary)
                                Text("\(Int((progress * 100).rounded()))%")
                                    .foregroundStyle(Theme.accent).fontWeight(.semibold)
                                    .rollingNumber()
                            }.font(.caption2)
                            .animation(reduceMotion ? nil : Motion.smooth, value: progress)
                        } else {
                            Text("暂无进度").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("继续播放 \(entry.title)，\(entry.subtitle)")
            .accessibilityValue(validProgress(entry.progress).map { "观看进度 \(Int(($0 * 100).rounded()))%" } ?? "暂无进度")
            Menu {
                Button("从继续观看移除", icon: AppIcon.remove.name, role: .destructive) { onRemove(entry) }
            } label: {
                Image(appIconNamed: AppIcon.more.name).foregroundStyle(.secondary)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("\(entry.title) 的更多选项")
            .accessibilityIdentifier("history.more.\(entry.id)")
        }
        .padding(.leading, 12).padding(.trailing, 3).padding(.vertical, 14)
    }

    private func validProgress(_ value: Double?) -> Double? {
        guard let value, value.isFinite else { return nil }
        return min(max(value, 0), 1)
    }
}

/// 「全部」页面：三列海报网格
struct PosterGridScreen<Item: Identifiable, Cell: View>: View {
    let title: String
    let items: [Item]
    var eyebrow = "In your library"
    var subtitle = ""
    let cell: (Item, CGFloat) -> Cell

    init(title: String, items: [Item], @ViewBuilder cell: @escaping (Item, CGFloat) -> Cell) {
        self.title = title
        self.items = items
        self.cell = cell
    }

    var body: some View {
        GeometryReader { proxy in
            let spacing: CGFloat = 14
            let available = max(proxy.size.width - 36, 200)
            let columns = max(3, Int((available + spacing) / (130 + spacing)))
            let width = floor((available - spacing * CGFloat(columns - 1)) / CGFloat(columns))
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    PageIntroduction(eyebrow: title == "电影" ? "Movies" : title == "剧集" ? "Series" : eyebrow,
                                     title: title, subtitle: subtitle.isEmpty ? "\(items.count) \(title == "剧集" ? "部剧集" : "部作品") · 来自你的片库" : subtitle, showsTitle: false)
                LazyVGrid(
                    columns: Array(repeating: GridItem(.fixed(width), spacing: spacing, alignment: .top), count: columns),
                    alignment: .leading,
                    spacing: 22
                ) {
                    // 不做逐个浮现：整页进入时一起出现，避免第二行晚一拍才冒出来
                    ForEach(items) { item in
                        cell(item, width)
                    }
                }
                }
                .padding(.horizontal, Theme.contentInset)
                .padding(.top, 18)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
        }
        .background(Theme.pageBackground.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .designScreen(title == "电影" ? "movies" : title == "剧集" ? "series" : "person")
    }
}

/// 按下海报时轻微缩小，松手回弹。
struct PosterButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            // 整张卡片（含封面和标题之间的空隙）就是点击区域，且不会超出卡片：
            // 铺满裁剪的图片伸出去的部分不能抢相邻卡片的点击。
            .contentShape(Rectangle())
            .scaleEffect(!reduceMotion && configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(reduceMotion ? nil : Motion.snappy, value: configuration.isPressed)
    }
}

/// 网络图片；加载失败时先试备用地址，再用品牌色画一张「空白海报」。
/// maxPixel 是按显示尺寸缩小后的最长边（见 ArtworkSize），越小解码越快、内存越省。
/// 图还在下载时只留一块不显眼的底色，不画「空白海报」：否则每张图出现前都会闪一下蓝色字母图。
struct ArtworkView: View {
    enum Loading {
        /// 一块不显眼的底色（海报、列表缩略图）
        case neutral
        /// 什么都不画，露出后面的内容（横幅、虚化背景本来就有底）
        case clear
    }

    let urlString: String
    var fallbackURLString = ""
    let title: String
    var letterSize: CGFloat = 52
    var maxPixel = ArtworkSize.poster
    var loading: Loading = .neutral
    /// 加载失败、或根本没有图片地址时是否画「空白海报」。虚化背景不需要。
    var drawsFallback = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        PipelineImage(url: Self.url(urlString), maxPixel: maxPixel) { phase in
            switch phase {
            case .loaded(let image):
                artwork(image).transition(ArtworkReveal.insertion(reduceMotion: reduceMotion))
            case .loading:
                loadingView.transition(ArtworkReveal.placeholder)
            case .failed:
                secondaryArtwork.transition(.opacity)
            }
        }
        // 换了地址就整个重建，第一帧直接从内存缓存取新图，不会先留着上一张。
        .id(urlString)
    }

    private static func url(_ value: String) -> URL? {
        value.isEmpty ? nil : URL(string: value)
    }

    private func artwork(_ image: UIImage) -> some View {
        Image(uiImage: image).resizable()
            .accessibilityLabel(title)
            .accessibilityIdentifier("home.artwork.\(title)")
    }

    @ViewBuilder private var loadingView: some View {
        switch loading {
        case .neutral: Theme.surfaceRaised
        case .clear: Color.clear
        }
    }

    @ViewBuilder private var secondaryArtwork: some View {
        if !fallbackURLString.isEmpty, fallbackURLString != urlString, let url = Self.url(fallbackURLString) {
            PipelineImage(url: url, maxPixel: maxPixel) { phase in
                switch phase {
                case .loaded(let image): artwork(image)
                case .loading: loadingView
                case .failed: fallback
                }
            }
        } else { fallback }
    }

    @ViewBuilder private var fallback: some View {
        if drawsFallback {
            PosterPlaceholder(title: title, letterSize: letterSize)
        } else {
            Color.clear
        }
    }
}

/// 封面从网络取回后的出场：淡入的同时从 1.06 倍轻轻落回原尺寸，像照片慢慢对上焦。
/// 只有真正联网取回的图才有这段动画——内存缓存里已有的图在第一帧就直接显示，
/// 过渡只在 PipelineImage 的 withAnimation 里生效。打开「减弱动态效果」时只淡入。
enum ArtworkReveal {
    static let duration: Double = 0.5
    static let animation = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: duration)

    static func insertion(reduceMotion: Bool) -> AnyTransition {
        let reveal: AnyTransition = reduceMotion
            ? .opacity
            : .modifier(active: ArtworkRevealEffect(progress: 0), identity: ArtworkRevealEffect(progress: 1))
        return .asymmetric(insertion: reveal, removal: .identity)
    }

    /// 底色等新图完全显出来以后再撤：两者同时淡出淡入时，中途会透出卡片后面的黑底，看起来像闪了一下。
    static let placeholder: AnyTransition = .asymmetric(
        insertion: .identity,
        removal: .opacity.animation(.easeOut(duration: 0.2).delay(duration * 0.7))
    )
}

struct ArtworkRevealEffect: ViewModifier {
    let progress: Double

    func body(content: Content) -> some View {
        content
            .opacity(progress)
            .scaleEffect(1 + 0.06 * (1 - progress))
    }
}

extension View {
    /// 列表里第 index 张卡片出现时，提前把后面 count 张的封面取回来。
    /// 低优先级、最多两路并发，不和屏幕上正在显示的封面抢带宽；已经在内存里或已经在排队的不会重复取。
    /// maxPixel 必须和卡片显示时用的一致，缓存才对得上（海报都是 ArtworkSize.poster）。
    func prefetchArtwork<Item>(after index: Int, in items: [Item], count: Int = 9,
                               maxPixel: Int = ArtworkSize.poster,
                               address: @escaping (Item) -> String) -> some View {
        onAppear {
            guard !InterfacePreview.active else { return }
            let start = index + 1
            guard start < items.count else { return }
            let requests = items[start..<min(items.count, start + count)].compactMap { item -> ImageRequest? in
                let value = address(item)
                guard !value.isEmpty, let url = URL(string: value) else { return nil }
                return ImageRequest(url: url, maxPixel: maxPixel)
            }
            ImagePipeline.shared.prefetchAhead(requests)
        }
    }
}

/// 没有封面时画的「海报」：按片名挑一组固定的深色渐变，左下角用衬线黑体写片名，
/// 和原型里的占位海报一样；同一个片名永远是同一组颜色。
struct PosterPlaceholder: View {
    let title: String
    var letterSize: CGFloat = 52

    private static let palettes: [(UInt32, UInt32, UInt32)] = [
        (0x1F3B4D, 0x0B141B, 0xFFC478), (0x3A1E2E, 0x120A10, 0xFF7A6B), (0x24324A, 0x0A0E16, 0x9DB8FF),
        (0x5A6B70, 0x1B2124, 0xF2EBDD), (0x5B3A1C, 0x160E07, 0xFFB55C), (0x132A52, 0x060B16, 0x5FA8FF),
        (0x2E4A2A, 0x0D150C, 0xE9D27A), (0x4A2C4F, 0x140B16, 0xF09BD0), (0x1E4A4A, 0x081414, 0x9EE6D2),
    ]

    private var palette: (UInt32, UInt32, UInt32) {
        let seed = title.unicodeScalars.reduce(5381) { ($0 &* 33) &+ Int($1.value) }
        return Self.palettes[Int(seed.magnitude % UInt(Self.palettes.count))]
    }

    var body: some View {
        let colors = palette
        ZStack(alignment: .bottomLeading) {
            LinearGradient(
                colors: [Color(uiColor: UIColor(hex: colors.0)), Color(uiColor: UIColor(hex: colors.1))],
                startPoint: .top, endPoint: .bottom
            )
            RadialGradient(
                colors: [Color(uiColor: UIColor(hex: colors.2)).opacity(0.6), .clear],
                center: UnitPoint(x: 0.7, y: 0.22), startRadius: 0, endRadius: 150
            )
            if letterSize > 4 {
                Text(title.isEmpty ? " " : title)
                    .font(.display(max(12, letterSize * 0.32)))
                    .foregroundStyle(.white.opacity(Theme.Opacity.solid))
                    .lineLimit(3)
                    .minimumScaleFactor(0.6)
                    .padding(9)
            }
        }
        // 占位海报上的片名只是装饰，旁边的标题文字才是给读屏和自动化测试看的。
        .accessibilityHidden(true)
    }
}

// MARK: - 首页图片预取

enum HomeArtwork {
    /// 横幅那一页用的图：没有横版背景图就用海报
    static func heroURL(_ item: HomeMediaItem) -> String {
        item.backgroundURL.isEmpty ? item.posterURL : item.backgroundURL
    }

    /// 首页马上会用到的图片，按用到的先后排好：
    /// 横幅大图和背景小图（当前页最先，再往两边），然后是每个货架开头的海报。
    /// 滑动横幅、横向翻货架时图片已经在内存里，第一帧就是封面。
    static func prefetchRequests(_ library: HomeSnapshot, selection: Int = 0, shelfLimit: Int = 14) -> [ImageRequest] {
        var requests: [ImageRequest] = []
        var seen = Set<ImageRequest>()
        func add(_ value: String, _ maxPixel: Int) {
            guard !value.isEmpty, let url = URL(string: value) else { return }
            let request = ImageRequest(url: url, maxPixel: maxPixel)
            if seen.insert(request).inserted { requests.append(request) }
        }
        let featured = library.featured
        let order = featured.indices.sorted { (abs($0 - selection), $0) < (abs($1 - selection), $1) }
        for index in order {
            let value = heroURL(featured[index])
            add(value, ArtworkSize.hero)
            add(value, ArtworkSize.backdrop)
        }
        // 电影货架是横卡：有横版背景图先取它
        for item in library.movies.prefix(shelfLimit) {
            add(item.backgroundURL.isEmpty ? item.posterURL : item.backgroundURL, ArtworkSize.poster)
        }
        for group in library.performers.prefix(shelfLimit) { add(group.posterURL, ArtworkSize.poster) }
        for group in library.series.prefix(shelfLimit) { add(group.posterURL, ArtworkSize.poster) }
        return requests
    }
}

// MARK: - 首页卡片

// 首页顶部的氛围色是当前轮播图的取色，见 HomeAmbientTint.swift 里的 HomeAmbientBackdrop。

extension View {
    /// 首页列表里的卡片：半透明磨砂，透出下面精选图的颜色
    func translucentCard(cornerRadius: CGFloat = 22) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return self
            .background(Theme.surface, in: shape)
            .overlay { shape.strokeBorder(Theme.hairline, lineWidth: 0.5) }
    }
}
