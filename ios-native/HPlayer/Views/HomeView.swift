import SwiftUI

/// 不触发 SwiftUI 订阅的共享 Store 引用：供首页、片库等页面在用户点击删除、匹配、导入时调用，
/// 避免扫描或匹配高频更新底层 Store 时，把整个首页和各频道反复整页重绘。
struct LibraryStoreRefs {
    let mediaLibrary: MediaLibraryStore
    let localStore: LocalMediaStore
    let metadataStore: MediaMetadataStore
    let scanner: CloudLibraryScanner
    let batchCleanup: CloudBatchCleanup
}

private struct LibraryStoreRefsKey: EnvironmentKey {
    static let defaultValue: LibraryStoreRefs? = nil
}

extension EnvironmentValues {
    var libraryStoreRefs: LibraryStoreRefs? {
        get { self[LibraryStoreRefsKey.self] }
        set { self[LibraryStoreRefsKey.self] = newValue }
    }
}

/// 持有首页共用的各个 Store 生命周期，本身不包含任何 `@Published` 属性，
/// 因此扫描进度、入库列表、封面匹配高频变化时，不会把顶层 `HomeView` 和整个 `TabView` 连带重绘。
@MainActor
private final class HomeStoreBag: ObservableObject {
    let appState: AppState
    let recents: RecentStore
    let mediaLibrary: MediaLibraryStore
    let localStore: LocalMediaStore
    let metadataStore: MediaMetadataStore
    let scanner: CloudLibraryScanner
    let batchCleanup: CloudBatchCleanup
    let accountInfo: P115AccountInfoStore
    let navigation: HomeNavigation
    let rootBar: RootNavigationBarState
    let librarySnapshots: LibrarySnapshotStore
    let searchKeyboard: SearchKeyboardCoordinator
    let musicSearchKeyboard: SearchKeyboardCoordinator

    init(appState: AppState, library: MediaLibraryStore?, local: LocalMediaStore?,
         metadata: MediaMetadataStore?, recents: RecentStore?,
         accountInfo: P115AccountInfoStore?, navigation: HomeNavigation?) {
        self.appState = appState
        self.recents = recents ?? RecentStore.shared
        let resolvedLibrary = library ?? MediaLibraryStore()
        self.mediaLibrary = resolvedLibrary
        self.localStore = local ?? LocalMediaStore()
        self.metadataStore = metadata ?? MediaMetadataStore(concurrency: 3, restoring: true, performerLookup: { code, contentID in
            await MetadataSearch.shared.performers(for: code, contentID: contentID)
        })
        let resolvedScanner = CloudLibraryScanner()
        self.scanner = resolvedScanner
        self.batchCleanup = CloudBatchCleanup(
            appState: appState,
            library: resolvedLibrary,
            scanner: resolvedScanner,
            recents: recents ?? RecentStore.shared
        )
        self.accountInfo = accountInfo ?? P115AccountInfoStore()
        self.navigation = navigation ?? HomeNavigation()
        self.rootBar = RootNavigationBarState()
        self.librarySnapshots = LibrarySnapshotStore()
        self.searchKeyboard = SearchKeyboardCoordinator()
        self.musicSearchKeyboard = SearchKeyboardCoordinator()
    }

    var storeRefs: LibraryStoreRefs {
        LibraryStoreRefs(
            mediaLibrary: mediaLibrary,
            localStore: localStore,
            metadataStore: metadataStore,
            scanner: scanner,
            batchCleanup: batchCleanup
        )
    }
}

struct HomeView: View {
    @StateObject private var stores: HomeStoreBag
    @Environment(\.colorScheme) private var colorScheme
    /// 当前标签（系统原生 TabView 的选中项）。
    @State private var selection: HomeSection = .home
    /// 搜索是盖在标签页上面的全屏页，不占标签位；打开过以后保持存活（搜索词还在）。
    @State private var searchOpen = false
    @State private var searchCreated = false
    /// 音乐频道专用全屏搜索浮层：与推荐 / 动漫频道保持一致的出现和键盘过渡方式，不走导航推入。
    @State private var musicSearchOpen = false
    @State private var musicSearchCreated = false
    private let searchInitiallyVisible: Bool
    /// 首页分类入口带过来的筛选；片库读取后会清空。
    @State private var catalogPreset: CatalogPreset?
    /// 首页当前频道：推荐 / 动漫 / 音乐 / 片库 / 橘汁 / Jable / MissAV。
    @State private var channel: HomeChannel = .recommend

    /// init 会在上层页面每次刷新时被重新调用，这里不做任何读盘或联网，
    /// 恢复工作放到 HomeLibraryCoordinator.restoreOnce，只执行一次。
    private let sourceStatus: P115Status?
    private let sourceQuota: QuotaResponse?
    private let initialSearch: String
    private let searchFiles: [P115File]

    init(appState: AppState, initialSection: HomeSection = .home, initialChannel: HomeChannel = .recommend,
         library: MediaLibraryStore? = nil, local: LocalMediaStore? = nil,
         metadata: MediaMetadataStore? = nil, recents: RecentStore? = nil,
         accountInfo: P115AccountInfoStore? = nil, navigation: HomeNavigation? = nil,
         sourceStatus: P115Status? = nil, sourceQuota: QuotaResponse? = nil,
         initialSearch: String = "", searchFiles: [P115File] = []) {
        _stores = StateObject(wrappedValue: HomeStoreBag(
            appState: appState, library: library, local: local, metadata: metadata,
            recents: recents, accountInfo: accountInfo, navigation: navigation
        ))
        _selection = State(initialValue: initialSection == .search ? .home : initialSection)
        _searchOpen = State(initialValue: initialSection == .search)
        _searchCreated = State(initialValue: initialSection == .search)
        self.searchInitiallyVisible = initialSection == .search
        _channel = State(initialValue: initialChannel)
        self.sourceStatus = sourceStatus
        self.sourceQuota = sourceQuota
        self.initialSearch = initialSearch
        self.searchFiles = searchFiles
    }

    var body: some View {
        tabs
            .background {
                HomeLibraryCoordinator(
                    appState: stores.appState,
                    recents: stores.recents,
                    mediaLibrary: stores.mediaLibrary,
                    localStore: stores.localStore,
                    metadataStore: stores.metadataStore,
                    scanner: stores.scanner,
                    batchCleanup: stores.batchCleanup,
                    accountInfo: stores.accountInfo,
                    navigation: stores.navigation,
                    librarySnapshots: stores.librarySnapshots,
                    selection: selection,
                    sourceStatus: sourceStatus,
                    sourceQuota: sourceQuota
                )
            }
            .environmentObject(stores.recents)
            .environmentObject(stores.mediaLibrary)
            .environmentObject(stores.localStore)
            .environmentObject(stores.metadataStore)
            .environmentObject(stores.scanner)
            .environmentObject(stores.accountInfo)
            .environmentObject(stores.librarySnapshots)
            .environmentObject(stores.navigation)
            .environment(\.libraryStoreRefs, stores.storeRefs)
            .tint(Theme.accent)
    }

    /// 系统原生 TabView：iOS 26 上标签栏是悬浮的 Liquid Glass 胶囊，可以左右拖动切换；
    /// 选中色用应用的琥珀色，图标用统一图标表。去过的页面系统会保留（滚动位置不丢）。
    /// 搜索不在标签栏上，是盖在整个 TabView（含标签栏）上面的全屏页。
    private var tabs: some View {
        let anySearchOpen = searchOpen || musicSearchOpen
        return ZStack {
            HomeNavigationShell(navigation: stores.navigation, rootBar: stores.rootBar,
                                librarySnapshots: stores.librarySnapshots,
                                storeRefs: stores.storeRefs,
                                searchOpen: anySearchOpen, cloudSelected: selection == .cloud) {
                tabPages
            }
            .accessibilityHidden(anySearchOpen)

            if searchCreated {
                HomeSearchShell(
                    isOpen: searchOpen,
                    initiallyVisible: searchInitiallyVisible,
                    initialQuery: initialSearch,
                    initialResults: searchFiles,
                    stores: stores,
                    onClose: { closeSearch() }
                )
                .ignoresSafeArea()
                .allowsHitTesting(searchOpen)
                .accessibilityHidden(!searchOpen)
                .zIndex(1)
            }

            if musicSearchCreated {
                HomeMusicSearchShell(
                    isOpen: musicSearchOpen,
                    stores: stores,
                    onClose: { closeMusicSearch() }
                )
                .ignoresSafeArea()
                .allowsHitTesting(musicSearchOpen)
                .accessibilityHidden(!musicSearchOpen)
                .zIndex(1)
            }

            MusicPlayerOverlayHost(
                navigation: stores.navigation,
                hidden: anySearchOpen
            )
            .zIndex(2)
        }
        .background(Theme.pageBackground.ignoresSafeArea())
        // 全应用的 HUD 提示（包括磁力「后台继续」准备好的提示）出现在这里
        .hudHost(.page)
    }

    /// 整个原生标签容器属于同一个根页面。二级页盖住整个容器，返回时连同胶囊栏一起回来。
    private var tabPages: some View {
        TabView(selection: $selection) {
            ForEach(HomeSection.tabs, id: \.self) { section in
                page(for: section)
                    // 搜索页打开时键盘弹出，底下的页面不该跟着键盘改变尺寸：
                    // 不然从搜索页返回、键盘收起时，片库、网盘会跟着弹回去。
                    // 「我的」里有带输入框的二级页，需要保留键盘避让，所以不包括它。
                    .ignoresSafeArea(keyboardRegions(for: section), edges: .bottom)
                    .tabItem {
                        // 系统 TabView 会把标签栏里所有符号自动换成实心款（四个图标都是实心的）。
                        // 关掉它，由图标表决定：没选中是线框，选中才是实心，和应用其余图标一致。
                        // 选中的图标由系统染成主题琥珀色；没选中的图标 iOS 26 不允许改颜色，
                        // 所以用预先染成主题次要灰（和原来自绘标签栏一样）的图片。
                        Label {
                            Text(section.title)
                        } icon: {
                            if selection == section {
                                Image(appIconNamed: section.icon.activeName)
                            } else {
                                Image(uiImage: Self.restingTabIcon(section.icon, scheme: colorScheme))
                            }
                        }
                        .environment(\.symbolVariants, .none)
                    }
                    .tag(section)
            }
        }
        // Prism Noir：选中的标签用主文字色（深色模式为白），不用强调色。
        .tint(Theme.textPrimary)
        // 键盘只该让上面的搜索页避让：TabView 自己（连同悬浮的标签栏）整体不跟着键盘缩小，
        // 否则搜索页弹出、收起键盘时，底下的页面和标签栏会被顶起来再落下去。
        // 各页里带输入框的二级页（「我的」里的设置）由它们自己的页面处理键盘避让。
        .ignoresSafeArea(.keyboard, edges: .bottom)
    }

    /// 没选中标签的图标：线框款，预先染成主题的次要文字灰（浅色 / 深色各一套）。
    private static func restingTabIcon(_ icon: AppIcon, scheme: ColorScheme) -> UIImage {
        let traits = UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light)
        let color = Theme.textSecondaryUIColor.resolvedColor(with: traits)
        guard let image = UIImage(named: icon.name) else { return UIImage() }
        return image.withTintColor(color, renderingMode: .alwaysOriginal)
    }

    private func keyboardRegions(for section: HomeSection) -> SafeAreaRegions {
        section == .mine ? [] : .keyboard
    }

    private func openSearch() {
        musicSearchOpen = false
        searchCreated = true
        searchOpen = true
    }

    private func closeSearch() {
        searchOpen = false
    }

    private func openMusicSearch() {
        searchOpen = false
        musicSearchCreated = true
        musicSearchOpen = true
    }

    private func closeMusicSearch() {
        musicSearchOpen = false
    }

    @ViewBuilder
    private func page(for section: HomeSection) -> some View {
        switch section {
        case .home:
            // 推荐 / 动漫 / 音乐 / 片库 / 橘汁 / Jable / MissAV：左右滑动切换，频道条和搜索框是固定头部（见 HomeChannelsView）
            HomeChannelsView(channel: $channel, catalogPreset: $catalogPreset,
                             onSearch: { openSearch() },
                             onMusicSearch: { openMusicSearch() },
                             onBrowseLibrary: { selection = .cloud })
        case .magnet:
            MagnetTab()
        case .cloud:
            CloudTab(onSearch: { openSearch() })
        case .mine:
            SettingsView()
        case .search:
            EmptyView()
        }
    }
}

/// 独立导航壳：仅观察 `HomeNavigation`，路由以外的后台扫描/匹配状态变化绝不触发导航栈重算。
private struct HomeNavigationShell<Content: View>: View {
    @ObservedObject var navigation: HomeNavigation
    @Environment(\.colorScheme) private var scheme
    @State private var musicContentScheme: ColorScheme?
    let rootBar: RootNavigationBarState
    let librarySnapshots: LibrarySnapshotStore
    let storeRefs: LibraryStoreRefs
    let searchOpen: Bool
    let cloudSelected: Bool
    @ViewBuilder var content: () -> Content

    /// 只有网盘根页和文件夹共享右上角菜单，账号、离线、文件详情等页面使用自己的导航栏。
    private var activeDirectory: Crumb? {
        guard cloudSelected, !navigation.showsMusicPlayer else { return nil }
        if navigation.path.isEmpty { return Crumb(cid: "0", name: "网盘") }
        let routes = navigation.cloudRoutes
        guard routes.count == navigation.path.count, case .folder(let folder) = routes.last else { return nil }
        return folder
    }

    var body: some View {
        NavigationStack(path: $navigation.path) {
            content()
                // 一级页面的导航栏一直显示但隐形，推入二级页时不会整条滑偏（见 rootNavigationBar）
                .environment(\.rootNavigationBarState, rootBar)
                .rootNavigationBar(rootBar, depth: navigation.path.count)
                .navigationDestination(for: PerformerListRoute.self) { _ in
                    PerformerGridView(groups: librarySnapshots.home.performers)
                }
                .navigationDestination(for: PerformerRoute.self) { route in
                    if let group = librarySnapshots.home.performers.first(where: { $0.id == route.id }) {
                        PerformerCollectionView(group: group).id(route.id)
                    } else {
                        EmptyStateView(icon: AppIcon.people.name, title: "演员合集已更新", message: "返回后重新进入演员合集。")
                    }
                }
                .navigationDestination(for: AnimeDetailRoute.self) { route in
                    AnimeDetailView(animeId: route.animeId).id(route.animeId)
                }
                .navigationDestination(for: AnimeBrowseRoute.self) { route in
                    AnimeBrowseView(route: route)
                }
                .navigationDestination(for: AnimeScheduleRoute.self) { _ in
                    AnimeScheduleCalendarView()
                }
                .navigationDestination(for: JuzhiDetailRoute.self) { route in
                    JuzhiDetailView(route: route).id(route.dramaId)
                }
                .navigationDestination(for: JuzhiBrowseRoute.self) { route in
                    JuzhiBrowseView(route: route)
                }
                .navigationDestination(for: JableRoute.self) { route in
                    JableDetailView(route: route)
                }
                .navigationDestination(for: MissAVRoute.self) { route in
                    MissAVDetailView(route: route)
                }
                .navigationDestination(for: JableBrowseRoute.self) { route in
                    JableBrowseView(route: route)
                }
                .navigationDestination(for: MissAVBrowseRoute.self) { route in
                    MissAVBrowseView(route: route)
                }
                .navigationDestination(for: HomeRoute.self) { route in
                    switch route {
                    case .match(let request):
                        MetadataMatchView(
                            file: request.file,
                            current: request.current,
                            onMatch: { metadata in
                                for target in request.targets {
                                    await storeRefs.metadataStore.match(metadata, to: target)
                                }
                            },
                            onClear: request.current == nil ? nil : { () async -> Void in
                                for target in request.targets {
                                    await storeRefs.metadataStore.unmatch(target)
                                }
                            }
                        )
                    case .cloudBrowser(let folder, let returnDepth):
                        HomeCloudBrowser(
                            folder: folder,
                            onOpenDir: { crumb in
                                navigation.path.append(HomeRoute.cloudBrowser(crumb, returnDepth: returnDepth))
                            },
                            onDone: {
                                let removeCount = max(0, navigation.path.count - returnDepth)
                                if removeCount > 0 { navigation.path.removeLast(removeCount) }
                            }
                        )
                    case .magnetPlayer(let initial):
                        MagnetPlayerView(initialMagnet: initial)
                    }
                }
                // 程序化路径的目标注册在整个 TabView 的外层，网盘根页退场后仍可解析。
                .navigationDestination(for: CloudRoute.self) { route in
                    CloudTab(route: route)
                        .environment(\.rootNavigationBarState, rootBar)
                }
                .navigationDestination(for: DirectoryPushRoute.self) { route in
                    route.destinationView
                }
                .navigationDestination(for: MusicRoute.self) { route in
                    route.destination
                }
                .navigationDestination(for: MineRoute.self) { route in
                    switch route {
                    case .watchlist:
                        AnimeWatchlistView()
                    case .tasks:
                        AnimeTasksView()
                    case .coinRecords:
                        AnimeCoinRecordsView()
                    case .signCalendar:
                        AnimeSignInCalendarView()
                    case .messages:
                        AnimeMessagesView()
                    case .signIn(let mode):
                        AnimeSignInSheet(startWith: mode, modal: false)
                    case .page(.offline):
                        OfflineTasksView()
                    case .page(.batchCleanup(let folder)):
                        CloudBatchCleanupView(initialFolder: folder)
                    case .page(.downloads):
                        DownloadsView()
                    case .page(.recycleBin):
                        RecycleBinView()
                    case .page(.localVideos):
                        LocalVideosView()
                    }
                }
        }
        // 导航栏按键（返回键和右上角按钮）统一用主题的导航栏按键色
        .navigationButtonTint()
        // 播放页的深蓝顶栏需要浅色状态栏，曲库和推入的面板仍沿用进入时的外观。
        .environment(\.colorScheme, musicContentScheme ?? scheme)
        .preferredColorScheme(musicContentScheme == nil ? nil : .dark)
        .onChange(of: navigation.showsMusicPlayer) { active in
            musicContentScheme = active ? scheme : nil
        }
        .overlay(alignment: .top) {
            if #available(iOS 26.0, *), let activeDirectory {
                DirectoryNavigationOverlay(state: rootBar, folder: activeDirectory)
            }
        }
        // 仅在根标签页或搜索浮层打开时忽略底部键盘避让，避免 TabView 跳动；
        // 推入的二级表单页（添加离线、登录/注册、凭证、匹配封面等）保留原生键盘避让。
        .ignoresSafeArea(searchOpen || navigation.path.isEmpty ? .keyboard : [], edges: .bottom)
    }
}

/// 独立搜索浮层宿主：只在搜索被打开创建后才观察 `librarySnapshots`。
private struct HomeSearchShell: View {
    let isOpen: Bool
    let initiallyVisible: Bool
    let initialQuery: String
    let initialResults: [P115File]
    let stores: HomeStoreBag
    @ObservedObject private var librarySnapshots: LibrarySnapshotStore
    let onClose: () -> Void

    init(isOpen: Bool, initiallyVisible: Bool, initialQuery: String, initialResults: [P115File],
         stores: HomeStoreBag, onClose: @escaping () -> Void) {
        self.isOpen = isOpen
        self.initiallyVisible = initiallyVisible
        self.initialQuery = initialQuery
        self.initialResults = initialResults
        self.stores = stores
        _librarySnapshots = ObservedObject(wrappedValue: stores.librarySnapshots)
        self.onClose = onClose
    }

    var body: some View {
        SearchOverlayHost(isOpen: isOpen,
                          initiallyVisible: initiallyVisible,
                          coordinator: stores.searchKeyboard) {
            SearchTab(initialQuery: initialQuery,
                      initialResults: initialResults,
                      isActive: isOpen,
                      library: librarySnapshots.ready ? librarySnapshots.home : nil,
                      keyboard: stores.searchKeyboard,
                      onClose: onClose)
                .environmentObject(stores.appState)
                .environmentObject(stores.recents)
                .environmentObject(stores.mediaLibrary)
                .environmentObject(stores.localStore)
                .environmentObject(stores.metadataStore)
                .environmentObject(stores.librarySnapshots)
                .tint(Theme.accent)
        }
    }
}

/// 音乐频道独立搜索浮层宿主：与推荐 / 动漫频道一样盖在全屏并随系统键盘同步淡入淡出。
private struct HomeMusicSearchShell: View {
    let isOpen: Bool
    let stores: HomeStoreBag
    let onClose: () -> Void
    @ObservedObject private var navigation: HomeNavigation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var path = NavigationPath()

    init(isOpen: Bool, stores: HomeStoreBag, onClose: @escaping () -> Void) {
        self.isOpen = isOpen
        self.stores = stores
        self.onClose = onClose
        _navigation = ObservedObject(wrappedValue: stores.navigation)
    }

    var body: some View {
        SearchOverlayHost(isOpen: isOpen,
                          initiallyVisible: false,
                          coordinator: stores.musicSearchKeyboard) {
            NavigationStack(path: $path) {
                MusicSearchView(
                    isActive: isOpen,
                    externalKeyboard: stores.musicSearchKeyboard,
                    onClose: {
                        if !path.isEmpty { path = NavigationPath() }
                        onClose()
                    }
                )
                .rootNavigationBar(.transparent, depth: path.count)
                .navigationDestination(for: MusicRoute.self) { route in
                    route.destination
                }
            }
            .navigationButtonTint()
            .environmentObject(stores.appState)
            .environmentObject(stores.navigation)
            .tint(Theme.accent)
        }
        .onChange(of: path.count) { count in
            if count > 0 {
                stores.musicSearchKeyboard.resignField()
            }
        }
        .onChange(of: navigation.showsMusicPlayer) { active in
            guard active, isOpen else { return }
            stores.musicSearchKeyboard.close(reduceMotion: reduceMotion)
            if !path.isEmpty { path = NavigationPath() }
            onClose()
        }
        .onChange(of: isOpen) { open in
            if !open, !path.isEmpty {
                path = NavigationPath()
            }
        }
    }
}

/// 零尺寸后台协调视图：集中订阅扫描、入库、封面匹配、播放记录与场景切换，驱动快照重建和元数据同步。
/// 因为它的 body 只是 Color.clear，高频状态变化只会局部触发这里，绝不连带重绘 TabView 和首页各频道。
private struct HomeLibraryCoordinator: View {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(SukebeiSettings.enabledKey) private var sukebeiEnabled = false
    @AppStorage(AdultMetadataSettings.enabledKey) private var adultMatching = false

    @ObservedObject var appState: AppState
    @ObservedObject var recents: RecentStore
    @ObservedObject var mediaLibrary: MediaLibraryStore
    @ObservedObject var localStore: LocalMediaStore
    @ObservedObject var metadataStore: MediaMetadataStore
    @ObservedObject var scanner: CloudLibraryScanner
    let batchCleanup: CloudBatchCleanup
    @ObservedObject var accountInfo: P115AccountInfoStore
    let navigation: HomeNavigation
    @ObservedObject var librarySnapshots: LibrarySnapshotStore
    @ObservedObject private var featuredStore = FeaturedStore.shared

    let selection: HomeSection
    let sourceStatus: P115Status?
    let sourceQuota: QuotaResponse?

    @State private var restored = false

    var body: some View {
        Color.clear
            .onAppear(perform: restoreOnce)
            .task(id: sukebeiEnabled, priority: .utility) {
                guard sukebeiEnabled, !InterfacePreview.active else { return }
                await MagnetAggregator.shared.prewarmFreshLatest { code in
                    guard !Task.isCancelled, SukebeiSettings.isEnabled,
                          let url = await MagnetCoverFallback.shared.url(for: code),
                          !Task.isCancelled, SukebeiSettings.isEnabled else { return }
                    ImagePipeline.shared.prefetchAhead([ImageRequest(url: url, maxPixel: 800)])
                }
            }
            .task(id: appState.sessionID) {
                batchCleanup.syncSession()
                if MusicLibraryStore.shared.accountID != appState.libraryAccountID {
                    MusicCloudScanner.shared.reset()
                    if MusicPlaybackEngine.shared.currentTrack != nil { MusicPlaybackEngine.shared.stop() }
                    MusicLibraryStore.shared.selectAccount(appState.libraryAccountID)
                }
                MusicPlaybackEngine.shared.bind(appState: appState)
                await refreshAccountInfo()
            }
            .onChange(of: selection) { section in
                navigation.setCloudRoutes([])
                if section == .cloud || section == .mine { Task { await refreshAccountInfo() } }
            }
            .onChange(of: scenePhase) { phase in
                if phase == .active { Task { await refreshAccountInfo() } }
                updateDownloads(for: phase)
            }
            .task(id: syncInput) {
                guard !InterfacePreview.active else { return }
                await metadataStore.waitUntilRestored()
                guard !Task.isCancelled else { return }
                if scanner.accountID != appState.libraryAccountID {
                    metadataStore.pause()
                    scanner.selectAccount(appState.libraryAccountID)
                    mediaLibrary.add(scanner.discoveredFiles, for: appState)
                }
                let files = libraryFiles
                // 新扫进来的文件名先在后台线程预解析，再回到主线程 hydrate / sync，避免主线程连续跑正则掉帧
                await metadataStore.prewarmNames(files.map(\.name), priority: scanner.phase == .running ? .utility : .userInitiated)
                guard !Task.isCancelled else { return }
                metadataStore.hydrate(files: files)
                if scenePhase == .background {
                    scanner.pause()
                    metadataStore.pause()
                    mediaLibrary.flush()
                } else {
                    metadataStore.sync(files: files)
                }
            }
            .task(id: snapshotKey) {
                // 先等封面缓存恢复完，第一屏直接带封面，不会先出现一屏没封面的画面。
                await metadataStore.waitUntilRestored()
                guard !Task.isCancelled else { return }
                let scanning = scanner.phase == .running
                // 扫描文件夹/全盘时每页都会递增 revision：扫描期间拉长防抖并用低优先级后台线程重建，
                // 暂停或完成后立刻按 0.3s 快速刷新最终片库，消除浏览首页频道时的周期性掉帧。
                await librarySnapshots.rebuild(
                    files: libraryFiles,
                    matches: metadataStore.metadataByMediaID,
                    hiddenFeatured: featuredStore.hidden,
                    debounce: scanning ? 3.5 : 0.3,
                    backgroundPriority: scanning ? .utility : .userInitiated
                )
            }
            // 按记录的先后排序：重看旧片、记录满 30 条后再看新片时条数不变，所以要比较整串 id，不能只看条数
            .task(id: CatalogEntriesKey(revision: librarySnapshots.revision, recents: recents.items.map(\.id))) {
                await librarySnapshots.rebuildEntries(recents: recents.items)
            }
            .onChange(of: adultMatching) { enabled in
                metadataStore.pause()
                let files = libraryFiles
                guard scenePhase != .background else {
                    metadataStore.hydrate(files: files)
                    return
                }
                if enabled { metadataStore.retryFailed(files: files) }
                else { metadataStore.sync(files: files) }
            }
    }

    private func configureDownloads() {
        guard !InterfacePreview.active else { return }
        let manager = DownloadManager.shared
        manager.media = localStore
        let state = appState
        manager.requestProvider = { [weak state] item in
            guard let state, let client = state.directClient() else {
                throw APIError.server("请先登录 115")
            }
            let resolved = try await client.originalStream(pickCode: item.pickCode)
            return client.downloadRequest(for: resolved)
        }
    }

    private func updateDownloads(for phase: ScenePhase) {
        guard !InterfacePreview.active else { return }
        switch phase {
        case .background:
            DownloadManager.shared.sceneDidEnterBackground()
        case .active:
            DownloadManager.shared.sceneDidBecomeActive()
        default:
            break
        }
    }

    private func restoreOnce() {
        configureDownloads()
        guard !restored else { return }
        if InterfacePreview.active {
            metadataStore.finishRestoring()
            return
        }
        restored = true
        scanner.selectAccount(appState.libraryAccountID)
        // 扫描检查点先于首页恢复，避免上次退出时的最后一批文件遗漏。
        mediaLibrary.add(scanner.discoveredFiles, for: appState)
        // 片名解析在后台线程做完再回来恢复封面，主线程不被整个片库的解析拖住。
        let files = HomeLibrary.media(local: localStore, cloud: mediaLibrary, appState: appState)
        Task { await metadataStore.restore(files: files) }
    }

    private func refreshAccountInfo() async {
        if InterfacePreview.active {
            accountInfo.seed(session: appState.sessionID, status: sourceStatus, quota: sourceQuota)
            return
        }
        await accountInfo.refreshIfNeeded(session: appState.sessionID, client: appState.directClient())
    }

    private var libraryFiles: [LibraryMedia] {
        HomeLibrary.media(local: localStore, cloud: mediaLibrary, appState: appState)
    }

    private var snapshotKey: LibrarySnapshotKey {
        let scanning = scanner.phase == .running
        return LibrarySnapshotKey(
            local: localStore.files.count,
            cloudRevision: scanning ? mediaLibrary.revision / 5 : mediaLibrary.revision,
            metadataRevision: metadataStore.revision,
            account: appState.libraryAccountID,
            hiddenFeatured: featuredStore.hidden,
            scanning: scanning
        )
    }

    /// Keep scanning/matching alive when moving between tabs; coalesce scan batches.
    private var syncInput: LibrarySyncInput {
        let count = localStore.files.count + mediaLibrary.files(for: appState).count
        return LibrarySyncInput(count: scanner.phase == .running ? count / 300 : count,
                                accountID: appState.libraryAccountID,
                                background: scenePhase == .background, scanning: scanner.phase == .running)
    }
}

private struct LibrarySyncInput: Equatable {
    let count: Int
    let accountID: String?
    let background: Bool
    let scanning: Bool
}

private struct LibrarySnapshotKey: Equatable {
    let local: Int
    let cloudRevision: Int
    let metadataRevision: Int
    let account: String?
    let hiddenFeatured: Set<String>
    let scanning: Bool
}

private struct CatalogEntriesKey: Equatable {
    let revision: Int
    let recents: [String]
}

/// 独立的音乐迷你播放条：仅在局部订阅 `MusicPlaybackEngine`，
/// 避免音频进度每 0.25s 更新时连带触发整个 `HomeView` 和 4 个主标签重绘。
private struct MusicPlayerOverlayHost: View {
    @ObservedObject var navigation: HomeNavigation
    let hidden: Bool
    @ObservedObject private var player = MusicPlaybackEngine.shared

    var body: some View {
        VStack {
            Spacer(minLength: 0)
            if !hidden, !navigation.showsMusicPlayer, player.currentTrack != nil {
                MusicMiniPlayerBar(player: player)
                    .padding(.horizontal, Theme.contentInset)
                    .padding(.bottom, navigation.path.isEmpty ? 64 : 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(Motion.snappy, value: player.currentTrack?.pickCode)
        .onChange(of: player.currentTrack?.pickCode) { code in
            if code == nil { navigation.closeMusicPlayer() }
        }
    }
}
