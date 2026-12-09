import SwiftUI

// MARK: - 导航路由

struct JuzhiDetailRoute: Hashable {
    let dramaId: Int
    var title: String = ""
    var coverUrl: String = ""
    var fallbackCoverUrl: String = ""
    var remark: String = ""
    var subtitle: String = ""
    var previewCard: JuzhiVideoCard? = nil

    init(dramaId: Int,
         title: String = "",
         coverUrl: String = "",
         fallbackCoverUrl: String = "",
         remark: String = "",
         subtitle: String = "",
         previewCard: JuzhiVideoCard? = nil) {
        self.dramaId = dramaId
        self.title = title
        self.coverUrl = coverUrl
        self.fallbackCoverUrl = fallbackCoverUrl
        self.remark = remark
        self.subtitle = subtitle
        self.previewCard = previewCard
    }

    init(card: JuzhiVideoCard) {
        self.init(
            dramaId: card.id,
            title: card.name,
            coverUrl: card.coverUrl,
            fallbackCoverUrl: card.fallbackCoverUrl,
            remark: card.remark.trimmingCharacters(in: .whitespacesAndNewlines),
            subtitle: card.subtitleText,
            previewCard: card
        )
    }

    init(banner: JuzhiBanner) {
        self.init(
            dramaId: banner.videoId,
            title: banner.title,
            coverUrl: banner.coverUrl,
            fallbackCoverUrl: banner.fallbackCoverUrl,
            subtitle: banner.subtitle
        )
    }
}

/// 橘汁详情入口：对齐 `AnimeDetailLink` 与 Jable/MissAV 货架，统一使用 `NavigationLink(value:)` + `PosterButtonStyle()`，
/// 避免内嵌 `.contextMenu` 或 `.plain` 按钮样式导致按下无反馈与手势识别延迟。
private struct JuzhiDetailLink<Label: View>: View {
    let route: JuzhiDetailRoute
    @ViewBuilder var label: () -> Label

    var body: some View {
        NavigationLink(value: route) {
            label()
        }
        .buttonStyle(PosterButtonStyle())
        .accessibilityIdentifier("juzhi.poster.\(route.dramaId)")
    }
}

/// 主线程同步详情缓存：再次点进 5 分钟内看过的影片时第一帧直接渲染完整线路与选集，无需等待 actor 跳转或转圈。
@MainActor
private final class JuzhiDetailCache {
    static let shared = JuzhiDetailCache()

    private struct Entry {
        var detail: JuzhiVideoDetail
        var related: [JuzhiVideoCard]?
        var storedAt: Date
    }

    private var entries: [Int: Entry] = [:]
    private let ttl: TimeInterval = 5 * 60
    private let limit = 40

    private init() {}

    func detail(for id: Int) -> JuzhiVideoDetail? {
        guard let entry = entries[id], Date().timeIntervalSince(entry.storedAt) < ttl else {
            entries.removeValue(forKey: id)
            return nil
        }
        return entry.detail
    }

    func related(for id: Int) -> [JuzhiVideoCard]? {
        guard let entry = entries[id], Date().timeIntervalSince(entry.storedAt) < ttl else { return nil }
        return entry.related
    }

    func store(detail: JuzhiVideoDetail) {
        let existingRelated = entries[detail.id]?.related
        entries[detail.id] = Entry(detail: detail, related: existingRelated, storedAt: Date())
        if entries.count > limit,
           let oldestKey = entries.min(by: { $0.value.storedAt < $1.value.storedAt })?.key {
            entries.removeValue(forKey: oldestKey)
        }
    }

    func store(related: [JuzhiVideoCard], for id: Int) {
        guard var entry = entries[id] else { return }
        entry.related = related
        entries[id] = entry
    }

    func clear() {
        entries.removeAll()
    }
}

/// 列表页首屏与筛选项内存缓存：再次进入短剧/电影/排行列表时零等待首帧直接展示，避免重复等待网络。
@MainActor
private final class JuzhiBrowseCache {
    static let shared = JuzhiBrowseCache()

    struct PageKey: Hashable {
        let isRank: Bool
        let typeId: Int?
        let sort: JuzhiSortOption
        let rankId: Int?
    }

    private var pages: [PageKey: (items: [JuzhiVideoCard], storedAt: Date)] = [:]
    private var filters: [Int: (options: JuzhiFilterOptions, storedAt: Date)] = [:]
    private var rankTabsEntry: (tabs: [JuzhiRankTab], storedAt: Date)?

    private let pageTTL: TimeInterval = 5 * 60
    private let metaTTL: TimeInterval = 15 * 60
    private let pageLimit = 30

    private init() {}

    func items(for key: PageKey) -> [JuzhiVideoCard]? {
        guard let entry = pages[key], Date().timeIntervalSince(entry.storedAt) < pageTTL else {
            pages.removeValue(forKey: key)
            return nil
        }
        return entry.items
    }

    func store(items: [JuzhiVideoCard], for key: PageKey) {
        pages[key] = (items, Date())
        if pages.count > pageLimit,
           let oldest = pages.min(by: { $0.value.storedAt < $1.value.storedAt })?.key {
            pages.removeValue(forKey: oldest)
        }
    }

    func filters(for typeId: Int) -> JuzhiFilterOptions? {
        guard let entry = filters[typeId], Date().timeIntervalSince(entry.storedAt) < metaTTL else {
            filters.removeValue(forKey: typeId)
            return nil
        }
        return entry.options
    }

    func store(filters options: JuzhiFilterOptions, for typeId: Int) {
        filters[typeId] = (options, Date())
    }

    func rankTabs() -> [JuzhiRankTab]? {
        guard let entry = rankTabsEntry, Date().timeIntervalSince(entry.storedAt) < metaTTL else {
            rankTabsEntry = nil
            return nil
        }
        return entry.tabs
    }

    func store(rankTabs: [JuzhiRankTab]) {
        rankTabsEntry = (rankTabs, Date())
    }

    func clear() {
        pages.removeAll()
        filters.removeAll()
        rankTabsEntry = nil
    }
}

struct JuzhiBrowseRoute: Hashable {
    var typeId: Int?
    var title: String
    var sort: JuzhiSortOption = .defaultOrder
    var isRank: Bool = false

    static var ranking: JuzhiBrowseRoute {
        JuzhiBrowseRoute(typeId: nil, title: "热门排行", isRank: true)
    }
}

// MARK: - 橘汁频道首页数据

/// 橘汁频道首页状态：单例保存在内存中，切换首页频道回来直接展示；
/// 同时通过 `ChannelListCache` 缓存最近一次 `tag/list` 快照，冷启动先秒出封面再后台刷新。
@MainActor
final class JuzhiHomeStore: ObservableObject {
    static let shared = JuzhiHomeStore()

    @Published private(set) var carousels: [JuzhiBanner] = []
    @Published private(set) var sections: [JuzhiSection] = []
    @Published private(set) var categories: [JuzhiCategory] = []
    /// `tag/list` 未内置货架的分类（如短剧 / 漫剧 / 直播），滚到可见时按需拉取一行。
    @Published private(set) var extraShelves: [Int: [JuzhiVideoCard]] = [:]
    @Published private(set) var loadingExtra: Set<Int> = []
    @Published private(set) var failedExtra: Set<Int> = []
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?

    private var loadedAt: Date?
    private var restoredCache = false
    private let cacheKey = "juzhi.home.snapshot"
    private let freshAge: TimeInterval = 10 * 60

    private init() {}

    var hasContent: Bool {
        !carousels.isEmpty || !sections.isEmpty || !categories.isEmpty
    }

    /// 已有货架未覆盖的 VOD 分类（排除已在推荐 sections 中出现的 typeId，以及上游封面全部 403 失效的「直播」频道；
    /// 「直播」仍可在分类浏览页「全部频道」中手动切换访问）。
    var extraCategories: [JuzhiCategory] {
        let covered = Set(sections.compactMap(\.typeId))
        return categories.filter { category in
            !covered.contains(category.typeId) && category.typeId != 25 && !category.name.contains("直播")
        }
    }

    func loadIfNeeded() async {
        guard !InterfacePreview.active else { return }
        if !restoredCache && !hasContent {
            restoredCache = true
            if let cached = await ChannelListCache.loadWithAgeAsync(cacheKey, as: JuzhiHomeSnapshot.self),
               let first = cached.items.first {
                apply(first)
                if cached.age < freshAge {
                    loadedAt = Date().addingTimeInterval(-cached.age)
                    // 缓存命中时静默预热域名与二级 RSA 公钥，避免用户首次点击卡片才触发握手
                    Task(priority: .utility) { await JuzhiClient.shared.warmUp() }
                    return
                }
            }
        }
        guard !isLoading else { return }
        if let loadedAt, Date().timeIntervalSince(loadedAt) < freshAge, hasContent { return }
        await fetchHome(preserveExisting: hasContent)
    }

    func reload() async {
        guard !InterfacePreview.active else { return }
        loadedAt = nil
        extraShelves = [:]
        failedExtra = []
        JuzhiDetailCache.shared.clear()
        JuzhiBrowseCache.shared.clear()
        await JuzhiClient.shared.resetSession()
        await fetchHome(preserveExisting: hasContent)
    }

    private func fetchHome(preserveExisting: Bool) async {
        isLoading = true
        if !preserveExisting { errorMessage = nil }
        defer { isLoading = false }
        do {
            let snapshot = try await JuzhiClient.shared.fetchHome()
            apply(snapshot)
            errorMessage = nil
            loadedAt = Date()
            ChannelListCache.saveAsync([snapshot], key: cacheKey)
        } catch {
            if !hasContent {
                errorMessage = error.userMessage
            }
        }
    }

    func loadExtraShelf(_ typeId: Int, retry: Bool = false) async {
        guard !InterfacePreview.active, !loadingExtra.contains(typeId) else { return }
        if retry {
            failedExtra.remove(typeId)
            extraShelves.removeValue(forKey: typeId)
        } else {
            guard extraShelves[typeId] == nil, !failedExtra.contains(typeId) else { return }
        }
        loadingExtra.insert(typeId)
        defer { loadingExtra.remove(typeId) }
        do {
            let items = try await JuzhiClient.shared.fetchCategory(typeId: typeId, page: 1, pageSize: 12)
            extraShelves[typeId] = items
            failedExtra.remove(typeId)
        } catch {
            failedExtra.insert(typeId)
        }
    }

    private func apply(_ snapshot: JuzhiHomeSnapshot) {
        carousels = snapshot.carousels
        sections = snapshot.sections
        categories = snapshot.categories
    }
}

// MARK: - 橘汁频道首页

/// 首页「橘汁」频道（位于片库与 Jable 之间）：
/// 顶部 16:9 氛围轮播 → 快捷分类入口（剧集 / 电影 / 综艺 / 短剧 / 排行）
/// → 首组推荐三列海报网格（前 6 部）→ 其余推荐/外剧/分类横滑货架。
struct JuzhiTab: View {
    @Environment(\.channelPageInsets) private var insets
    @ObservedObject private var store = JuzhiHomeStore.shared

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    AmbientHeroSection(
                        slides: HomeSlide.juzhi(store.carousels),
                        reservesCarousel: true,
                        carouselLabel: "影视轮播",
                        carouselIdentifier: "juzhi.bannerPosition",
                        safeTop: insets.top,
                        width: proxy.size.width
                    ) {
                        EmptyView()
                    } hitArea: { slide in
                        bannerHitArea(slide)
                    }

                    shortcuts
                        .padding(.top, 16)

                    mainContent(width: proxy.size.width)
                }
                .tracksPageScroll()
            }
            .pageScrollContainer()
            .scrollIndicators(.hidden)
            .ignoresSafeArea(edges: .top)
            .refreshable {
                await store.reload()
            }
        }
        .background(Theme.pageBackground.ignoresSafeArea())
        .task { await store.loadIfNeeded() }
    }

    @ViewBuilder
    private func bannerHitArea(_ slide: HomeSlide) -> some View {
        if case .juzhi(let banner) = slide.content {
            NavigationLink(value: JuzhiDetailRoute(banner: banner)) {
                Color.clear.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(banner.title)
            .accessibilityIdentifier("juzhi.banner.\(banner.videoId)")
        }
    }

    private var shortcuts: some View {
        HStack(spacing: 4) {
            shortcutButton(title: "剧集", icon: .series, tint: ShortcutTint.blue, id: "series",
                           route: JuzhiBrowseRoute(typeId: resolvedTypeId(matching: "剧集", fallback: 21), title: "剧集"))
            shortcutButton(title: "电影", icon: .video, tint: ShortcutTint.orange, id: "movie",
                           route: JuzhiBrowseRoute(typeId: resolvedTypeId(matching: "电影", fallback: 20), title: "电影"))
            shortcutButton(title: "综艺", icon: .tv, tint: ShortcutTint.purple, id: "variety",
                           route: JuzhiBrowseRoute(typeId: resolvedTypeId(matching: "综艺", fallback: 22), title: "综艺"))
            shortcutButton(title: "短剧", icon: .bolt, tint: ShortcutTint.green, id: "short",
                           route: JuzhiBrowseRoute(typeId: resolvedTypeId(matching: "短剧", fallback: 24), title: "短剧"))
            shortcutButton(title: "排行", icon: .hot, tint: ShortcutTint.amber, id: "rank",
                           route: .ranking)
        }
        .padding(.horizontal, 10)
    }

    private func resolvedTypeId(matching name: String, fallback: Int) -> Int {
        store.categories.first(where: { $0.name.contains(name) })?.typeId ?? fallback
    }

    private func shortcutButton(title: String, icon: AppIcon, tint: Color, id: String, route: JuzhiBrowseRoute) -> some View {
        NavigationLink(value: route) {
            ChannelShortcutLabel(title: title, icon: icon, tint: tint)
        }
        .buttonStyle(.pressable(scale: 0.92))
        .accessibilityIdentifier("juzhi.shortcut.\(id)")
    }

    private func mainContent(width: CGFloat) -> some View {
        let spacing: CGFloat = 10
        let cardWidth = ((width - Theme.contentInset * 2 - spacing * 2) / 3).rounded(.down)
        // 懒加载货架（对齐 JableTab / MissAVTab）：滚到可见才构建并拉取底部额外分类，
        // 避免首屏点击卡片时被下方货架的视图重建与并发网络请求拖慢。
        return LazyVStack(alignment: .leading, spacing: Theme.Space.shelf) {
            if !store.hasContent && store.isLoading {
                gridSkeleton(title: "全网热播", cardWidth: cardWidth)
                shelfSkeleton(title: "电影推荐")
                shelfSkeleton(title: "动漫推荐")
            } else if !store.hasContent, let error = store.errorMessage {
                EmptyStateView(
                    icon: AppIcon.alert.name,
                    title: "橘汁频道没有加载出来",
                    message: error,
                    actionTitle: "重新加载"
                ) {
                    Task { await store.reload() }
                }
                .frame(maxWidth: .infinity, minHeight: 260)
            } else {
                if let primary = store.sections.first {
                    featuredGrid(primary, cardWidth: cardWidth, spacing: spacing)
                }

                ForEach(Array(store.sections.dropFirst())) { section in
                    horizontalShelf(
                        title: section.title,
                        identifier: "juzhi.shelf.\(section.id)",
                        items: section.items,
                        browseRoute: section.typeId.map { JuzhiBrowseRoute(typeId: $0, title: section.title) }
                    )
                }

                ForEach(store.extraCategories) { category in
                    extraCategoryShelf(category)
                }
            }
        }
        .padding(.horizontal, Theme.contentInset)
        .padding(.top, 20)
        .padding(.bottom, 40)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func featuredGrid(_ section: JuzhiSection, cardWidth: CGFloat, spacing: CGFloat) -> some View {
        let topItems = Array(section.items.prefix(6))
        let route = JuzhiBrowseRoute(typeId: section.typeId, title: section.title, sort: .hot)
        return VStack(alignment: .leading, spacing: 10) {
            ShelfHeader(title: section.title, identifier: "juzhi.shelf.featured", inset: 0) {
                NavigationLink(value: route) {
                    ShelfLinkLabel(text: "全部")
                        .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                }
                .buttonStyle(.pressable(scale: 0.92))
                .accessibilityIdentifier("juzhi.shelf.featured.all")
            }
            FixedGrid(items: topItems, columns: 3, spacing: spacing) { index, item in
                JuzhiDetailLink(route: JuzhiDetailRoute(card: item)) {
                    JuzhiPosterCard(item: item, width: cardWidth, rank: index + 1)
                }
                .reveal(index)
            }
            .onAppear {
                let urls = topItems.compactMap { URL(string: $0.coverUrl) }
                ImagePipeline.shared.prefetch(urls.map { ImageRequest(url: $0, maxPixel: ArtworkSize.poster) })
            }
        }
    }

    private func horizontalShelf(title: String,
                                 identifier: String,
                                 items: [JuzhiVideoCard],
                                 browseRoute: JuzhiBrowseRoute?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ShelfHeader(title: title, identifier: identifier, inset: 0) {
                if let browseRoute {
                    NavigationLink(value: browseRoute) {
                        ShelfLinkLabel(text: "全部")
                            .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                    }
                    .buttonStyle(.pressable(scale: 0.92))
                    .accessibilityIdentifier("\(identifier).all")
                }
            }
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        JuzhiDetailLink(route: JuzhiDetailRoute(card: item)) {
                            JuzhiPosterCard(item: item, width: 108)
                        }
                        .reveal(index, id: "\(identifier).\(item.id)")
                        .shelfCard()
                        .prefetchArtwork(after: index, in: items, count: 4) { $0.coverUrl }
                    }
                }
                .shelfContent()
                .padding(.vertical, 4)
            }
            .shelfScrolling()
            .padding(.horizontal, -Theme.contentInset)
            .scrollIndicators(.hidden)
        }
    }

    @ViewBuilder
    private func extraCategoryShelf(_ category: JuzhiCategory) -> some View {
        let identifier = "juzhi.cate.\(category.typeId)"
        let route = JuzhiBrowseRoute(typeId: category.typeId, title: category.name)
        if store.failedExtra.contains(category.typeId) {
            VStack(alignment: .leading, spacing: 8) {
                ShelfHeader(title: category.name, identifier: identifier, inset: 0) {
                    NavigationLink(value: route) {
                        ShelfLinkLabel(text: "全部")
                            .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                    }
                    .buttonStyle(.pressable(scale: 0.92))
                }
                Button {
                    Task { await store.loadExtraShelf(category.typeId, retry: true) }
                } label: {
                    HStack(spacing: 8) {
                        Image(icon: .refresh).iconStyle(size: 13, color: Theme.accent)
                        Text("没有加载出来，点按重试")
                            .font(.scaled(13))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
                }
                .buttonStyle(.pressable(scale: 0.98))
            }
        } else if let items = store.extraShelves[category.typeId] {
            if !items.isEmpty {
                horizontalShelf(title: category.name, identifier: identifier, items: items, browseRoute: route)
            }
        } else if store.loadingExtra.contains(category.typeId) {
            shelfSkeleton(title: category.name)
        } else {
            shelfSkeleton(title: category.name)
                .onAppear { Task { await store.loadExtraShelf(category.typeId) } }
        }
    }

    private func gridSkeleton(title: String, cardWidth: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ShelfHeader(title: title, inset: 0) { EmptyView() }
                .frame(minHeight: 44, alignment: .leading)
            HStack(alignment: .top, spacing: 10) {
                ForEach(0..<3, id: \.self) { _ in AnimePosterSkeleton(width: cardWidth) }
            }
            HStack(alignment: .top, spacing: 10) {
                ForEach(0..<3, id: \.self) { _ in AnimePosterSkeleton(width: cardWidth) }
            }
        }
        .allowsHitTesting(false)
        .accessibilityLabel("正在加载")
    }

    private func shelfSkeleton(title: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ShelfHeader(title: title, inset: 0) { EmptyView() }
                .frame(minHeight: 44, alignment: .leading)
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(0..<4, id: \.self) { _ in AnimePosterSkeleton(width: 108) }
                }
                .shelfContent()
                .padding(.vertical, 4)
            }
            .shelfScrolling()
            .padding(.horizontal, -Theme.contentInset)
            .scrollIndicators(.hidden)
            .allowsHitTesting(false)
        }
        .accessibilityLabel("正在加载")
    }
}

// MARK: - 竖版海报卡片

struct JuzhiPosterCard: View {
    let item: JuzhiVideoCard
    let width: CGFloat
    /// 可选排名（1 起）；前三名在副标题高亮展示
    var rank: Int? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PosterArtwork(urlString: item.coverUrl, title: item.name, width: width, fallbackURLString: item.fallbackCoverUrl)
                .allowsHitTesting(false)
                .overlay(alignment: .bottom) {
                    LinearGradient(colors: [.clear, .black.opacity(Theme.Opacity.strong)],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: 40)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.poster, style: .continuous))
                }
                .overlay(alignment: .bottomTrailing) {
                    if let remark = item.shortRemark {
                        Text(remark)
                            .font(.scaled(10, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .padding(.horizontal, 7)
                            .padding(.bottom, 5)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if item.isUpdating {
                        TagBadge(text: "更新", style: .accent)
                            .padding(Theme.Space.sm)
                    } else if let score = item.formattedStars, item.stars >= 6.0 {
                        TagBadge(text: score, style: .onArtwork)
                            .padding(Theme.Space.sm)
                    }
                }

            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.scaled(13, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if !subtitle.isEmpty {
                    let highlight = (rank ?? 99) <= 3
                    Text(subtitle)
                        .font(.scaled(11, weight: highlight ? .medium : .regular))
                        .foregroundStyle(highlight ? Theme.accent : Theme.textSecondary)
                        .lineLimit(1)
                }
            }
            .frame(width: width, alignment: .leading)
        }
        .frame(width: width, alignment: .top)
        .accessibilityElement(children: .combine)
    }

    private var subtitle: String {
        if let rank, rank <= 3 {
            return "热播第 \(rank) 名"
        }
        let meta = item.subtitleText
        if !meta.isEmpty { return meta }
        return item.shortRemark ?? ""
    }
}

// MARK: - 分类筛选与排行榜浏览页

@MainActor
private final class JuzhiBrowseModel: ObservableObject {
    let isRank: Bool
    @Published var selectedTypeId: Int?
    @Published var sort: JuzhiSortOption
    @Published var selectedClass = ""
    @Published var selectedArea = ""
    @Published var selectedYear = ""
    @Published var selectedLanguage = ""
    @Published private(set) var filterOptions = JuzhiFilterOptions()

    @Published private(set) var rankTabs: [JuzhiRankTab] = []
    @Published var selectedRankId: Int?

    @Published private(set) var items: [JuzhiVideoCard] = []
    @Published private(set) var isLoading = true
    @Published private(set) var hasLoadedOnce = false
    @Published private(set) var isLoadingMore = false
    @Published private(set) var hasMore = true
    @Published private(set) var errorMessage: String?

    private var page = 0
    private let pageSize = 21
    private var generation = 0
    private var startedInitialLoad = false
    private var seededFromShelf = false

    init(route: JuzhiBrowseRoute) {
        self.isRank = route.isRank
        self.selectedTypeId = route.typeId
        self.sort = route.sort

        if route.isRank {
            if let cachedTabs = JuzhiBrowseCache.shared.rankTabs(), !cachedTabs.isEmpty {
                self.rankTabs = cachedTabs
                self.selectedRankId = cachedTabs.first?.id
                let key = JuzhiBrowseCache.PageKey(isRank: true, typeId: nil, sort: route.sort, rankId: cachedTabs.first?.id)
                if let cachedItems = JuzhiBrowseCache.shared.items(for: key), !cachedItems.isEmpty {
                    self.items = cachedItems
                    self.page = 1
                    self.hasMore = cachedItems.count >= pageSize
                    self.hasLoadedOnce = true
                    self.isLoading = false
                }
            }
        } else {
            if let typeId = route.typeId, let cachedFilters = JuzhiBrowseCache.shared.filters(for: typeId) {
                self.filterOptions = cachedFilters
            }
            let key = JuzhiBrowseCache.PageKey(isRank: false, typeId: route.typeId, sort: route.sort, rankId: nil)
            if let cachedItems = JuzhiBrowseCache.shared.items(for: key), !cachedItems.isEmpty {
                self.items = cachedItems
                self.page = 1
                self.hasMore = cachedItems.count >= pageSize
                self.hasLoadedOnce = true
                self.isLoading = false
            } else if route.sort == .defaultOrder,
                      let typeId = route.typeId,
                      let shelfItems = JuzhiHomeStore.shared.extraShelves[typeId],
                      !shelfItems.isEmpty {
                // 首页额外货架（如短剧/漫剧）本身来自同一 category 首屏接口，先秒出这 12 部再静默补满完整首屏
                self.items = shelfItems
                self.seededFromShelf = true
                self.isLoading = true
            }
        }
    }

    var hasActiveFilters: Bool {
        !selectedClass.isEmpty || !selectedArea.isEmpty || !selectedYear.isEmpty || !selectedLanguage.isEmpty
    }

    private var currentCacheKey: JuzhiBrowseCache.PageKey? {
        guard !hasActiveFilters else { return nil }
        return JuzhiBrowseCache.PageKey(isRank: isRank, typeId: selectedTypeId, sort: sort, rankId: selectedRankId)
    }

    func loadInitialIfNeeded() async {
        guard !startedInitialLoad else { return }
        startedInitialLoad = true

        if isRank {
            if !hasLoadedOnce {
                await reload(preservingItems: !items.isEmpty)
            }
            return
        }

        // 筛选项与影片列表并行拉取，不再阻塞第一页卡片显示
        if filterOptions.isEmpty, selectedTypeId != nil {
            Task { await self.loadFiltersForCurrentType() }
        }
        if !hasLoadedOnce || seededFromShelf {
            seededFromShelf = false
            await reload(preservingItems: !items.isEmpty)
        }
    }

    func selectCategory(_ typeId: Int?) {
        guard selectedTypeId != typeId else { return }
        selectedTypeId = typeId
        selectedClass = ""
        selectedArea = ""
        selectedYear = ""
        selectedLanguage = ""
        if let typeId, let cached = JuzhiBrowseCache.shared.filters(for: typeId) {
            filterOptions = cached
        } else {
            filterOptions = JuzhiFilterOptions()
            if typeId != nil {
                Task { await self.loadFiltersForCurrentType() }
            }
        }
        applyCacheOrReload()
    }

    func selectSort(_ next: JuzhiSortOption) {
        guard sort != next else { return }
        sort = next
        applyCacheOrReload()
    }

    func selectRank(_ rankId: Int) {
        guard selectedRankId != rankId else { return }
        selectedRankId = rankId
        applyCacheOrReload()
    }

    func clearFilters() {
        selectedClass = ""
        selectedArea = ""
        selectedYear = ""
        selectedLanguage = ""
        applyCacheOrReload()
    }

    func applyFilterChange() {
        isLoading = true
        errorMessage = nil
        items = []
        Task { await reload() }
    }

    private func applyCacheOrReload() {
        if let key = currentCacheKey, let cached = JuzhiBrowseCache.shared.items(for: key), !cached.isEmpty {
            generation += 1
            items = cached
            page = 1
            hasMore = cached.count >= pageSize
            hasLoadedOnce = true
            isLoading = false
            errorMessage = nil
            return
        }
        // 同步先置 isLoading = true 并清空旧内容，避免 Task 尚未启动的空窗期闪现「没有找到相关影片」
        items = []
        errorMessage = nil
        isLoading = true
        Task { await reload() }
    }

    func reload(preservingItems: Bool = false) async {
        generation += 1
        let token = generation
        page = 0
        hasMore = true
        errorMessage = nil
        if !preservingItems { items = [] }
        isLoading = true
        defer { if generation == token { isLoading = false } }

        do {
            if isRank && selectedRankId == nil {
                await loadRankTabsIfNeeded()
            }
            let fresh = try await fetchPage(1)
            guard generation == token else { return }
            items = fresh
            page = 1
            hasMore = fresh.count >= pageSize
            hasLoadedOnce = true
            if let key = currentCacheKey, !fresh.isEmpty {
                JuzhiBrowseCache.shared.store(items: fresh, for: key)
            }
        } catch {
            guard generation == token else { return }
            hasLoadedOnce = true
            if items.isEmpty { errorMessage = error.userMessage }
        }
    }

    func loadMore() async {
        guard !isLoading, !isLoadingMore, hasMore else { return }
        let token = generation
        let nextPage = page + 1
        isLoadingMore = true
        defer { if generation == token { isLoadingMore = false } }
        do {
            let fresh = try await fetchPage(nextPage)
            guard generation == token else { return }
            var seen = Set(items.map(\.id))
            let appended = fresh.filter { seen.insert($0.id).inserted }
            items.append(contentsOf: appended)
            page = nextPage
            hasMore = fresh.count >= pageSize && !appended.isEmpty
        } catch {
            guard generation == token else { return }
            hasMore = false
        }
    }

    private func fetchPage(_ targetPage: Int) async throws -> [JuzhiVideoCard] {
        if isRank {
            guard let rankId = selectedRankId else { return [] }
            return try await JuzhiClient.shared.fetchRankList(rankId: rankId, page: targetPage, pageSize: pageSize)
        }
        return try await JuzhiClient.shared.fetchCategory(
            typeId: selectedTypeId,
            page: targetPage,
            pageSize: pageSize,
            orderBy: sort,
            vodClass: selectedClass,
            area: selectedArea,
            language: selectedLanguage,
            year: selectedYear
        )
    }

    private func loadRankTabsIfNeeded() async {
        guard rankTabs.isEmpty else { return }
        if let cached = JuzhiBrowseCache.shared.rankTabs(), !cached.isEmpty {
            rankTabs = cached
            if selectedRankId == nil { selectedRankId = cached.first?.id }
            return
        }
        if let tabs = try? await JuzhiClient.shared.fetchRankTabs(), !tabs.isEmpty {
            JuzhiBrowseCache.shared.store(rankTabs: tabs)
            rankTabs = tabs
            if selectedRankId == nil { selectedRankId = tabs.first?.id }
        }
    }

    private func loadFiltersForCurrentType() async {
        guard let typeId = selectedTypeId, typeId > 0 else {
            filterOptions = JuzhiFilterOptions()
            return
        }
        if let cached = JuzhiBrowseCache.shared.filters(for: typeId) {
            filterOptions = cached
            return
        }
        if let fetched = try? await JuzhiClient.shared.fetchTypeExtend(typeId: typeId) {
            JuzhiBrowseCache.shared.store(filters: fetched, for: typeId)
            if selectedTypeId == typeId {
                filterOptions = fetched
            }
        }
    }
}

struct JuzhiBrowseView: View {
    let route: JuzhiBrowseRoute
    @StateObject private var model: JuzhiBrowseModel
    @ObservedObject private var homeStore = JuzhiHomeStore.shared
    @Namespace private var rankNamespace
    @Namespace private var cateNamespace

    init(route: JuzhiBrowseRoute) {
        self.route = route
        _model = StateObject(wrappedValue: JuzhiBrowseModel(route: route))
    }

    var body: some View {
        GeometryReader { proxy in
            let spacing: CGFloat = 10
            let columnsCount = proxy.size.width > 680 ? 5 : 3
            let cardWidth = ((proxy.size.width - Theme.contentInset * 2 - spacing * CGFloat(columnsCount - 1)) / CGFloat(columnsCount)).rounded(.down)
            let gridColumns = Array(repeating: GridItem(.fixed(cardWidth), spacing: spacing, alignment: .top), count: columnsCount)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if model.isRank {
                        rankHeader
                    } else {
                        categoryHeader
                    }

                    if model.items.isEmpty && (model.isLoading || !model.hasLoadedOnce) {
                        LazyVGrid(columns: gridColumns, spacing: 16) {
                            ForEach(0..<(columnsCount * 3), id: \.self) { _ in
                                AnimePosterSkeleton(width: cardWidth)
                            }
                        }
                        .padding(.horizontal, Theme.contentInset)
                        .padding(.top, 8)
                        .allowsHitTesting(false)
                        .accessibilityLabel("正在加载影片列表")
                    } else if model.items.isEmpty, let error = model.errorMessage {
                        EmptyStateView(
                            icon: AppIcon.alert.name,
                            title: "列表没有加载出来",
                            message: error,
                            actionTitle: "重新加载"
                        ) {
                            Task { await model.reload() }
                        }
                        .frame(maxWidth: .infinity, minHeight: 280)
                    } else if model.items.isEmpty {
                        EmptyStateView(
                            icon: AppIcon.search.name,
                            title: "没有找到相关影片",
                            message: model.hasActiveFilters ? "试试放宽或清除筛选条件。" : "暂时没有内容。",
                            actionTitle: model.hasActiveFilters ? "清除筛选" : nil
                        ) {
                            model.clearFilters()
                        }
                        .frame(maxWidth: .infinity, minHeight: 280)
                    } else {
                        LazyVGrid(columns: gridColumns, spacing: 16) {
                            ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                                JuzhiDetailLink(route: JuzhiDetailRoute(card: item)) {
                                    JuzhiPosterCard(item: item, width: cardWidth, rank: model.isRank ? index + 1 : nil)
                                }
                                .onAppear {
                                    if index >= model.items.count - 6 {
                                        Task { await model.loadMore() }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, Theme.contentInset)
                        .padding(.top, 8)

                        footerView
                    }
                }
                .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
            .refreshable { await model.reload(preservingItems: true) }
        }
        .background(Theme.pageBackground.ignoresSafeArea())
        .navigationTitle(route.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .task {
            if route.typeId == nil && homeStore.categories.isEmpty {
                Task { await homeStore.loadIfNeeded() }
            }
            await model.loadInitialIfNeeded()
        }
    }

    private var rankHeader: some View {
        Group {
            if !model.rankTabs.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(model.rankTabs) { tab in
                            SelectionPill(
                                title: tab.name,
                                selected: model.selectedRankId == tab.id,
                                namespace: rankNamespace
                            ) {
                                Haptics.select()
                                model.selectRank(tab.id)
                            }
                        }
                    }
                    .padding(.horizontal, Theme.contentInset)
                    .padding(.vertical, 10)
                }
            }
        }
    }

    private var categoryHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 20) {
                ForEach(JuzhiSortOption.allCases) { option in
                    let selected = model.sort == option
                    Button {
                        guard !selected else { return }
                        Haptics.select()
                        model.selectSort(option)
                    } label: {
                        Text(option.title)
                            .font(.scaled(15, weight: selected ? .semibold : .regular))
                            .foregroundStyle(selected ? Theme.textPrimary : Theme.textTertiary)
                            .frame(minHeight: 40)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.pressable(scale: 0.96))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
                Spacer(minLength: 8)
                if model.hasActiveFilters {
                    Button {
                        Haptics.select()
                        model.clearFilters()
                    } label: {
                        Text("清除筛选")
                            .font(.scaled(12, weight: .medium))
                            .foregroundStyle(Theme.accent)
                            .frame(minHeight: 36)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, Theme.contentInset)
            .padding(.top, 2)

            if route.typeId == nil && !homeStore.categories.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        SelectionPill(title: "全部频道", selected: model.selectedTypeId == nil, namespace: cateNamespace) {
                            Haptics.select()
                            model.selectCategory(nil)
                        }
                        ForEach(homeStore.categories) { cat in
                            SelectionPill(title: cat.name, selected: model.selectedTypeId == cat.typeId, namespace: cateNamespace) {
                                Haptics.select()
                                model.selectCategory(cat.typeId)
                            }
                        }
                    }
                    .padding(.horizontal, Theme.contentInset)
                    .padding(.vertical, 2)
                }
            }

            if !model.filterOptions.classes.isEmpty {
                filterRow(allLabel: "全部类型", values: model.filterOptions.classes, selection: $model.selectedClass)
            }
            if !model.filterOptions.areas.isEmpty {
                filterRow(allLabel: "全部地区", values: model.filterOptions.areas, selection: $model.selectedArea)
            }
            if !model.filterOptions.years.isEmpty {
                filterRow(allLabel: "全部年份", values: Array(model.filterOptions.years.prefix(20)), selection: $model.selectedYear)
            }
            if !model.filterOptions.languages.isEmpty {
                filterRow(allLabel: "全部语言", values: model.filterOptions.languages, selection: $model.selectedLanguage)
            }
        }
        .padding(.bottom, 8)
    }

    private func filterRow(allLabel: String, values: [String], selection: Binding<String>) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                chip(title: allLabel, selected: selection.wrappedValue.isEmpty) {
                    guard !selection.wrappedValue.isEmpty else { return }
                    selection.wrappedValue = ""
                    model.applyFilterChange()
                }
                ForEach(values, id: \.self) { val in
                    chip(title: val, selected: selection.wrappedValue == val) {
                        guard selection.wrappedValue != val else { return }
                        selection.wrappedValue = val
                        model.applyFilterChange()
                    }
                }
            }
            .padding(.horizontal, Theme.contentInset)
            .padding(.vertical, 2)
        }
    }

    private func chip(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.select()
            action()
        } label: {
            Text(title)
                .font(.scaled(12.5, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Theme.accent : Theme.textSecondary)
                .padding(.horizontal, 11)
                .frame(height: 29)
                .background(selected ? Theme.accentWash : Theme.surface, in: Capsule())
                .overlay {
                    Capsule().strokeBorder(selected ? Theme.accent.opacity(0.4) : Theme.hairline,
                                           lineWidth: Theme.Stroke.hairline)
                }
        }
        .buttonStyle(.pressable(scale: 0.96))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private var footerView: some View {
        if model.isLoadingMore {
            HStack(spacing: 8) {
                ProgressView().tint(Theme.textSecondary)
                Text("正在加载更多…")
                    .font(.scaled(12))
                    .foregroundStyle(Theme.textTertiary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
        } else if !model.hasMore && !model.items.isEmpty {
            Text("已显示全部 \(model.items.count) 部")
                .font(.scaled(12))
                .foregroundStyle(Theme.textMuted)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 20)
        }
    }
}

// MARK: - 橘汁影片详情页

struct JuzhiDetailView: View {
    let route: JuzhiDetailRoute

    @EnvironmentObject private var appState: AppState
    @ObservedObject private var recents = RecentStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Namespace private var routeNamespace

    @State private var detail: JuzhiVideoDetail?
    @State private var related: [JuzhiVideoCard] = []
    @State private var selectedRouteIndex = 0
    @State private var activeEpisodeNumber: Int?
    @State private var isOverviewExpanded = false
    @State private var episodesExpanded = false
    @State private var isDescending = false
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var playingQueue: PlaybackQueue?

    private static let scrollSpace = "juzhi.detail.scroll"
    private let backdropHeight: CGFloat = 280

    init(route: JuzhiDetailRoute) {
        self.route = route
        let cached = JuzhiDetailCache.shared.detail(for: route.dramaId)
        let cachedRelated = JuzhiDetailCache.shared.related(for: route.dramaId) ?? []
        _detail = State(initialValue: cached)
        _related = State(initialValue: cachedRelated)
        _isLoading = State(initialValue: cached == nil)
        if let cached {
            let routeIdx = cached.resolvedRouteIndex(
                savedSource: JuzhiEpisodeRef.lastWatchedSource(for: cached.id),
                savedSourceName: JuzhiEpisodeRef.lastWatchedSourceName(for: cached.id)
            )
            _selectedRouteIndex = State(initialValue: routeIdx)
            let active = cached.routes.indices.contains(routeIdx) ? cached.routes[routeIdx] : cached.routes.first
            if let savedEp = JuzhiEpisodeRef.lastWatchedEpisode(for: cached.id),
               active?.episodes.contains(where: { $0.episode == savedEp }) == true {
                _activeEpisodeNumber = State(initialValue: savedEp)
            } else {
                _activeEpisodeNumber = State(initialValue: active?.episodes.first?.episode)
            }
        } else if !InterfacePreview.active {
            // 在导航推入动画（约 350ms）开始瞬间即发起 getDetail，.task 挂载后直接复用同一次在途请求
            let targetId = route.dramaId
            Task(priority: .userInitiated) {
                await JuzhiClient.shared.prefetchDetail(id: targetId)
            }
        }
    }

    private var hasPreviewHeader: Bool {
        !route.title.isEmpty || !route.coverUrl.isEmpty
    }

    private var effectiveTitle: String {
        if let detail, !detail.name.isEmpty { return detail.name }
        return route.title
    }

    private var effectiveCoverUrl: String {
        if let detail, !detail.coverUrl.isEmpty { return detail.coverUrl }
        return route.coverUrl
    }

    private var effectiveFallbackCoverUrl: String {
        if let detail {
            if !detail.fallbackCoverUrl.isEmpty { return detail.fallbackCoverUrl }
            if !detail.coverUrl.isEmpty, !route.coverUrl.isEmpty, route.coverUrl != detail.coverUrl {
                return route.coverUrl
            }
        }
        return route.fallbackCoverUrl
    }

    var body: some View {
        ZStack {
            Theme.pageBackground.ignoresSafeArea()

            if detail != nil || hasPreviewHeader {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        backdropView(urlString: effectiveCoverUrl,
                                     fallbackUrlString: effectiveFallbackCoverUrl,
                                     title: effectiveTitle)

                        VStack(alignment: .leading, spacing: Theme.Space.xl) {
                            if let detail {
                                headerView(detail)
                                primaryPlayButton(detail)
                                synopsisSection(detail)
                                routesAndEpisodesSection(detail)
                                relatedSection
                            } else {
                                previewHeaderView
                                if isLoading {
                                    detailLoadingPlayPlaceholder
                                    if let card = route.previewCard {
                                        synopsisBlock(synopsis: card.cleanBrief,
                                                      director: card.cleanDirector,
                                                      actor: card.cleanActor)
                                    }
                                    detailLoadingEpisodesPlaceholder
                                } else {
                                    EmptyStateView(
                                        icon: AppIcon.alert.name,
                                        title: "影片详情没有加载出来",
                                        message: errorMessage ?? "网络不太稳定，稍后再试。",
                                        actionTitle: "重新加载"
                                    ) {
                                        Task { await loadDetail(forceRefresh: true) }
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 220)
                                }
                            }
                        }
                        .padding(.horizontal, Theme.contentInset)
                        .padding(.top, -74)
                        .padding(.bottom, 40)
                    }
                }
                .coordinateSpace(name: Self.scrollSpace)
                .scrollIndicators(.hidden)
                .ignoresSafeArea(edges: .top)
            } else if isLoading {
                ProgressView()
                    .tint(Theme.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel("正在加载影片详情")
                    .accessibilityIdentifier("juzhi.detail.loading")
            } else {
                EmptyStateView(
                    icon: AppIcon.alert.name,
                    title: "影片详情没有加载出来",
                    message: errorMessage ?? "网络不太稳定，稍后再试。",
                    actionTitle: "重新加载"
                ) {
                    Task { await loadDetail(forceRefresh: true) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .modifier(TransparentNavigationBar())
        .task(id: route.dramaId) {
            await loadDetail()
        }
        .onChange(of: playingQueue == nil) { closed in
            if closed, let detail {
                restoreSelection(detail: detail)
            }
        }
        .playerWindow(item: $playingQueue) { queue in
            PlayerView(source: queue.source, playlist: queue.items)
                .environmentObject(appState)
        }
    }

    private func loadDetail(forceRefresh: Bool = false) async {
        errorMessage = nil
        let targetId = route.dramaId
        let loadedDetail: JuzhiVideoDetail
        if !forceRefresh, let cached = JuzhiDetailCache.shared.detail(for: targetId) {
            loadedDetail = cached
            if detail?.id != cached.id {
                detail = cached
                restoreSelection(detail: cached)
            }
            isLoading = false
        } else {
            if detail == nil { isLoading = true }
            do {
                let fetched = try await JuzhiClient.shared.fetchDetail(id: targetId, forceRefresh: forceRefresh)
                guard !Task.isCancelled else { return }
                JuzhiDetailCache.shared.store(detail: fetched)
                loadedDetail = fetched
                detail = fetched
                restoreSelection(detail: fetched)
                isLoading = false
            } catch {
                guard !Task.isCancelled else { return }
                if detail == nil { errorMessage = error.userMessage }
                isLoading = false
                return
            }
        }

        // 相关推荐延后到详情返回后再拉取，避免与核心 getDetail 并发竞争同一服务器连接
        if !forceRefresh, let cachedRelated = JuzhiDetailCache.shared.related(for: targetId) {
            related = cachedRelated
            return
        }
        if let rec = try? await JuzhiClient.shared.fetchRecommend(id: targetId, page: 1, pageSize: 12),
           !Task.isCancelled {
            let filtered = rec.filter { $0.id != loadedDetail.id }
            JuzhiDetailCache.shared.store(related: filtered, for: targetId)
            related = filtered
        }
    }

    private func restoreSelection(detail: JuzhiVideoDetail) {
        selectedRouteIndex = detail.resolvedRouteIndex(
            savedSource: JuzhiEpisodeRef.lastWatchedSource(for: detail.id),
            savedSourceName: JuzhiEpisodeRef.lastWatchedSourceName(for: detail.id)
        )
        let currentRoute = activeRoute(in: detail)
        if let savedEp = JuzhiEpisodeRef.lastWatchedEpisode(for: detail.id),
           currentRoute?.episodes.contains(where: { $0.episode == savedEp }) == true {
            activeEpisodeNumber = savedEp
        } else if let current = activeEpisodeNumber,
                  currentRoute?.episodes.contains(where: { $0.episode == current }) == true {
            // 保持当前选中的有效集数
        } else {
            activeEpisodeNumber = currentRoute?.episodes.first?.episode
        }
    }

    private func activeRoute(in detail: JuzhiVideoDetail) -> JuzhiPlayRoute? {
        guard !detail.routes.isEmpty else { return nil }
        return detail.routes.indices.contains(selectedRouteIndex) ? detail.routes[selectedRouteIndex] : detail.routes[0]
    }

    private func recentEntry(dramaId: Int, episode: Int) -> RecentItem? {
        recents.item(forKey: "juzhi|\(dramaId)|\(episode)")
    }

    private func startPlay(episode: JuzhiEpisode, in routeObj: JuzhiPlayRoute, detail: JuzhiVideoDetail) {
        Haptics.tap()
        activeEpisodeNumber = episode.episode
        let cover = detail.coverUrl.isEmpty ? route.coverUrl : detail.coverUrl
        let playlist = routeObj.playbackSources(dramaId: detail.id, dramaName: detail.name, coverUrl: cover)
        let currentRef = routeObj.episodeRef(for: episode, dramaId: detail.id, dramaName: detail.name, coverUrl: cover)
        playingQueue = PlaybackQueue(source: .juzhi(currentRef), items: playlist)
    }

    // MARK: - 背景与抬头

    private func backdropView(urlString: String, fallbackUrlString: String, title: String) -> some View {
        GeometryReader { proxy in
            let minY = proxy.frame(in: .named(Self.scrollSpace)).minY
            let stretch = max(minY, 0)
            let height = backdropHeight + stretch

            ZStack {
                Theme.pageBackground

                ArtworkView(urlString: urlString, fallbackURLString: fallbackUrlString, title: title, maxPixel: ArtworkSize.hero, loading: .clear, drawsFallback: false)
                    .scaledToFill()
                    .frame(width: proxy.size.width, height: height)
                    .clipped()
                    .mask {
                        LinearGradient(
                            stops: [
                                .init(color: .black, location: 0.25),
                                .init(color: .black.opacity(Theme.Opacity.soft), location: 0.72),
                                .init(color: .clear, location: 1 - 2 / height),
                                .init(color: .clear, location: 1),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }

                if colorScheme == .dark {
                    LinearGradient(
                        colors: [Color.black.opacity(Theme.Opacity.medium), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: min(116, height))
                    .frame(maxHeight: .infinity, alignment: .top)
                    .allowsHitTesting(false)
                }
            }
            .frame(width: proxy.size.width, height: height)
            .compositingGroup()
            .clipped()
            .offset(y: -stretch)
        }
        .frame(height: backdropHeight)
    }

    private var previewHeaderView: some View {
        let card = route.previewCard
        let remark = route.remark.trimmingCharacters(in: .whitespacesAndNewlines)
        let finished = card?.isFinished ?? (remark.contains("全") || remark.contains("完结"))
        let tags = card?.tags ?? []

        return HStack(alignment: .bottom, spacing: Theme.Space.lg) {
            PosterArtwork(urlString: route.coverUrl, title: route.title, width: 106, fallbackURLString: route.fallbackCoverUrl)
                .shadow(color: Color.black.opacity(Theme.Opacity.medium), radius: 12, x: 0, y: 6)

            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                if !remark.isEmpty {
                    TagBadge(text: remark, style: finished ? .neutral : .accent)
                }

                Text(route.title)
                    .font(Theme.Typo.detailTitle)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                    .contextMenu {
                        Button("复制片名", icon: AppIcon.copy.name) {
                            UIPasteboard.general.string = route.title
                        }
                    }

                if let card {
                    metaLine(score: card.formattedStars, year: card.year, area: card.area)
                } else if !route.subtitle.isEmpty {
                    Text(route.subtitle)
                        .font(Theme.Typo.meta.weight(.medium))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }

                if !tags.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(tags.prefix(3), id: \.self) { tag in
                            Text(tag)
                                .font(Theme.Typo.badge)
                                .foregroundStyle(Theme.textSecondary)
                                .padding(.horizontal, 8)
                                .frame(height: 22)
                                .background(Theme.surface, in: Capsule())
                                .overlay {
                                    Capsule().strokeBorder(Theme.hairline, lineWidth: Theme.Stroke.hairline)
                                }
                        }
                    }
                    .lineLimit(1)
                }
            }
            .padding(.bottom, Theme.Space.xs)
        }
    }

    private var detailLoadingPlayPlaceholder: some View {
        Capsule()
            .fill(Theme.surface)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .overlay {
                ProgressView()
                    .tint(Theme.textTertiary)
            }
            .accessibilityLabel("正在加载影片详情")
            .accessibilityIdentifier("juzhi.detail.loading")
    }

    private var detailLoadingEpisodesPlaceholder: some View {
        VStack(alignment: .leading, spacing: Theme.Space.md) {
            if route.previewCard?.cleanBrief.isEmpty ?? true {
                VStack(alignment: .leading, spacing: 8) {
                    RoundedRectangle(cornerRadius: Theme.Radius.badge, style: .continuous)
                        .fill(Theme.surface)
                        .frame(height: 12)
                    RoundedRectangle(cornerRadius: Theme.Radius.badge, style: .continuous)
                        .fill(Theme.surface)
                        .frame(width: 220, height: 12)
                }
            }

            HStack(spacing: 8) {
                ForEach(0..<5, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                        .fill(Theme.surface)
                        .frame(height: 40)
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func headerView(_ detail: JuzhiVideoDetail) -> some View {
        let remark = detail.remark.trimmingCharacters(in: .whitespacesAndNewlines)
        let finished = detail.isEnd || remark.contains("全") || remark.contains("完结")

        return HStack(alignment: .bottom, spacing: Theme.Space.lg) {
            PosterArtwork(urlString: effectiveCoverUrl, title: detail.name, width: 106, fallbackURLString: effectiveFallbackCoverUrl)
                .shadow(color: Color.black.opacity(Theme.Opacity.medium), radius: 12, x: 0, y: 6)

            VStack(alignment: .leading, spacing: Theme.Space.sm) {
                if !remark.isEmpty {
                    TagBadge(text: remark, style: finished ? .neutral : .accent)
                }

                Text(detail.name)
                    .font(Theme.Typo.detailTitle)
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                    .contextMenu {
                        Button("复制片名", icon: AppIcon.copy.name) {
                            UIPasteboard.general.string = detail.name
                        }
                    }

                metaLine(detail)

                if !detail.tags.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(detail.tags.prefix(3), id: \.self) { tag in
                            Text(tag)
                                .font(Theme.Typo.badge)
                                .foregroundStyle(Theme.textSecondary)
                                .padding(.horizontal, 8)
                                .frame(height: 22)
                                .background(Theme.surface, in: Capsule())
                                .overlay {
                                    Capsule().strokeBorder(Theme.hairline, lineWidth: Theme.Stroke.hairline)
                                }
                        }
                    }
                    .lineLimit(1)
                }
            }
            .padding(.bottom, Theme.Space.xs)
        }
    }

    @ViewBuilder
    private func metaLine(_ detail: JuzhiVideoDetail) -> some View {
        metaLine(score: detail.formattedStars, year: detail.year, area: detail.area)
    }

    @ViewBuilder
    private func metaLine(score: String?, year: Int, area: String) -> some View {
        let yearText = year > 0 ? "\(year)" : ""
        let cleanArea = area.trimmingCharacters(in: .whitespacesAndNewlines)
        let textParts = [yearText, cleanArea == "未知" ? "" : cleanArea].filter { !$0.isEmpty }

        if score != nil || !textParts.isEmpty {
            HStack(spacing: 6) {
                if let score {
                    HStack(spacing: 3) {
                        Image(icon: .rating)
                            .iconStyle(size: 11, color: Theme.rating)
                        Text(score)
                            .font(Theme.Typo.meta.weight(.semibold).monospacedDigit())
                    }
                    .foregroundStyle(Theme.rating)
                }
                if score != nil && !textParts.isEmpty {
                    Text("·").foregroundStyle(Theme.textMuted)
                }
                if !textParts.isEmpty {
                    Text(textParts.joined(separator: " · "))
                        .font(Theme.Typo.meta.weight(.medium))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
            }
        }
    }

    // MARK: - 主播放按钮

    @ViewBuilder
    private func primaryPlayButton(_ detail: JuzhiVideoDetail) -> some View {
        if let routeObj = activeRoute(in: detail),
           let target = routeObj.episodes.first(where: { $0.episode == activeEpisodeNumber }) ?? routeObj.episodes.first {
            let entry = recentEntry(dramaId: detail.id, episode: target.episode)
            let isContinuing = entry != nil
            let title: String = {
                if let pos = entry?.position, pos > 5 {
                    return "续播 \(target.displayName) · \(formatTime(pos))"
                }
                if isContinuing {
                    return "续播 \(target.displayName)"
                }
                return "播放 \(target.displayName)"
            }()

            Button {
                startPlay(episode: target, in: routeObj, detail: detail)
            } label: {
                Label(title, icon: .play)
                    .font(Theme.Typo.button)
                    .foregroundStyle(Theme.onPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                    .padding(.horizontal, Theme.Space.md)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(Theme.primaryAction, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.pressable(scale: 0.97))
            .accessibilityIdentifier("juzhi.detail.play")
        } else {
            Text("暂无可用播放线路")
                .font(Theme.Typo.button)
                .foregroundStyle(Theme.textTertiary)
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .background(Theme.surface, in: Capsule())
        }
    }

    // MARK: - 简介与演职信息

    @ViewBuilder
    private func synopsisSection(_ detail: JuzhiVideoDetail) -> some View {
        synopsisBlock(synopsis: detail.cleanSynopsis,
                      director: detail.cleanDirector,
                      actor: detail.cleanActor)
    }

    @ViewBuilder
    private func synopsisBlock(synopsis: String, director: String, actor: String) -> some View {
        if !synopsis.isEmpty || !director.isEmpty || !actor.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                if !synopsis.isEmpty {
                    Text(synopsis)
                        .font(.scaled(13.5))
                        .foregroundStyle(Theme.textSecondary)
                        .lineSpacing(4)
                        .lineLimit(isOverviewExpanded ? nil : 3)
                        .onTapGesture {
                            withAnimation(Motion.resolved(Motion.snappy, reduceMotion: reduceMotion)) {
                                isOverviewExpanded.toggle()
                            }
                        }
                }
                if isOverviewExpanded {
                    if !director.isEmpty {
                        Text("导演：\(director)")
                            .font(.scaled(12))
                            .foregroundStyle(Theme.textTertiary)
                    }
                    if !actor.isEmpty {
                        Text("主演：\(actor)")
                            .font(.scaled(12))
                            .foregroundStyle(Theme.textTertiary)
                    }
                }
                if synopsis.count > 68 || !director.isEmpty || !actor.isEmpty {
                    Button {
                        withAnimation(Motion.resolved(Motion.snappy, reduceMotion: reduceMotion)) {
                            isOverviewExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(isOverviewExpanded ? "收起简介" : "展开简介与演职表")
                            Image(icon: isOverviewExpanded ? .collapse : .expand)
                                .iconStyle(size: 11, color: Theme.textTertiary)
                        }
                        .font(.scaled(12, weight: .medium))
                        .foregroundStyle(Theme.textTertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - 多线路与选集

    @ViewBuilder
    private func routesAndEpisodesSection(_ detail: JuzhiVideoDetail) -> some View {
        if let routeObj = activeRoute(in: detail), !routeObj.episodes.isEmpty {
            let episodes = routeObj.episodes
            let currentID = activeEpisodeNumber.map(String.init) ?? String(episodes[0].episode)
            let shelfItems = episodes.map { ep -> EpisodeShelfItem in
                let entry = recentEntry(dramaId: detail.id, episode: ep.episode)
                let progress: Double? = (entry?.finished == true) ? 1.0 : entry?.progress
                let finished = entry?.finished == true || (progress ?? 0) >= 0.92
                let value: String
                if finished { value = "已看完" }
                else if let pos = entry?.position, pos > 5 { value = "看到 \(formatTime(pos))" }
                else { value = "" }
                return EpisodeShelfItem(
                    id: String(ep.episode),
                    shortTitle: ep.shortLabel,
                    accessibilityTitle: ep.displayName,
                    progress: progress,
                    accessibilityValue: value
                )
            }
            let summary: String = {
                let countText = detail.isEnd || detail.remark.contains("全") || detail.remark.contains("完结")
                    ? "共 \(episodes.count) 集"
                    : "更新至 \(episodes.count) 集"
                if detail.routes.count == 1 { return "\(routeObj.sourceName) · \(countText)" }
                return countText
            }()

            UnifiedEpisodeShelf(
                items: shelfItems,
                currentID: currentID,
                summary: summary,
                isExpanded: $episodesExpanded,
                isDescending: $isDescending,
                identifiers: EpisodeShelfIdentifiers(
                    toggle: "juzhi.episodes.all",
                    ascending: "juzhi.episodes.ascending",
                    descending: "juzhi.episodes.descending",
                    rangePrefix: "juzhi.episodes.range"
                ),
                caption: {
                    guard let epNum = activeEpisodeNumber,
                          let entry = recentEntry(dramaId: detail.id, episode: epNum) else { return nil }
                    if entry.finished == true { return "已看完" }
                    if let pos = entry.position, pos > 5 { return "看到 \(formatTime(pos))" }
                    return nil
                }(),
                onSelect: { item in
                    guard let epNum = Int(item.id),
                          let chosen = episodes.first(where: { $0.episode == epNum }) else { return }
                    startPlay(episode: chosen, in: routeObj, detail: detail)
                },
                topAccessory: {
                    if detail.routes.count > 1 {
                        ScrollViewReader { proxy in
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(Array(detail.routes.enumerated()), id: \.element.id) { index, item in
                                        SelectionPill(
                                            title: "\(item.sourceName) · \(item.episodes.count) 集",
                                            selected: index == selectedRouteIndex,
                                            namespace: routeNamespace
                                        ) {
                                            Haptics.select()
                                            withAnimation(Motion.resolved(Motion.snappy, reduceMotion: reduceMotion)) {
                                                selectedRouteIndex = index
                                            }
                                            JuzhiEpisodeRef.rememberRoute(dramaId: detail.id, source: item.source, sourceName: item.sourceName)
                                            if let current = activeEpisodeNumber,
                                               !item.episodes.contains(where: { $0.episode == current }) {
                                                activeEpisodeNumber = item.episodes.first?.episode
                                            }
                                        }
                                        .id(item.id)
                                    }
                                }
                            }
                            .onAppear {
                                if detail.routes.indices.contains(selectedRouteIndex) {
                                    proxy.scrollTo(detail.routes[selectedRouteIndex].id, anchor: .center)
                                }
                            }
                            .onChange(of: selectedRouteIndex) { newIndex in
                                guard detail.routes.indices.contains(newIndex) else { return }
                                withAnimation(Motion.resolved(Motion.snappy, reduceMotion: reduceMotion)) {
                                    proxy.scrollTo(detail.routes[newIndex].id, anchor: .center)
                                }
                            }
                        }
                    }
                }
            )
        }
    }

    // MARK: - 相关推荐

    @ViewBuilder
    private var relatedSection: some View {
        if !related.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ShelfHeader(title: "相关推荐", identifier: "juzhi.detail.related", inset: 0) { EmptyView() }
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(Array(related.enumerated()), id: \.element.id) { index, item in
                            JuzhiDetailLink(route: JuzhiDetailRoute(card: item)) {
                                JuzhiPosterCard(item: item, width: 104)
                            }
                            .shelfCard()
                            .prefetchArtwork(after: index, in: related, count: 4) { $0.coverUrl }
                        }
                    }
                    .shelfContent()
                    .padding(.vertical, 4)
                }
                .shelfScrolling()
                .padding(.horizontal, -Theme.contentInset)
                .scrollIndicators(.hidden)
            }
        }
    }

    private func formatTime(_ seconds: Double) -> String {
        let val = Int(max(0, seconds))
        let h = val / 3600
        let m = (val % 3600) / 60
        let s = val % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%02d:%02d", m, s)
    }
}
