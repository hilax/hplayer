import SwiftUI

struct Crumb: Hashable {
    let cid: String
    let name: String
}

/// 目录里文件的排序依据
enum FileSortKey: String, CaseIterable, Identifiable {
    case name
    case size
    case date

    var id: String { rawValue }

    var title: String {
        switch self {
        case .name: return "名称"
        case .size: return "大小"
        case .date: return "日期"
        }
    }
}

/// 目录页操作动作：起名走居中 `.alert`、目标目录与文件信息走右推整页、批量/入库删除保留确认面板。
enum DirectorySheet: Identifiable {
    case newFolder
    case rename(P115File)
    case delete([P115File])
    case destination([P115File], FileDestinationMode)
    case info(P115File)
    case extract(P115File)

    var id: String {
        switch self {
        case .newFolder:
            return "new-folder"
        case .rename(let file):
            return "rename|" + file.id
        case .delete(let files):
            return "delete|" + files.map { $0.id }.joined(separator: ",")
        case .destination(let files, let mode):
            return "destination|" + mode.rawValue + "|" + files.map { $0.id }.joined(separator: ",")
        case .info(let file):
            return "info|" + file.id
        case .extract(let file):
            return "extract|" + file.id
        }
    }
}

/// 压入公共导航栈的目录二级页面路由（移动/复制到、文件信息、在线解压）。
struct DirectoryPushRoute: Identifiable, Hashable {
    enum Kind {
        case destination(
            client: Direct115Client?,
            files: [P115File],
            sourceFolderID: String,
            trail: [Crumb],
            mode: FileDestinationMode,
            preloadedFolders: [P115File]?,
            onConfirm: (FileDestinationMode, Crumb) -> Void
        )
        case info(
            file: P115File,
            client: Direct115Client?,
            inLibrary: Bool,
            onPlay: (() -> Void)?,
            onExtract: (() -> Void)?,
            onRename: (String) -> Void,
            onDownload: (() -> Void)?,
            preloaded: Direct115FileInfo?
        )
        case extract(
            file: P115File,
            client: Direct115Client?,
            currentFolderID: String,
            currentFolderName: String,
            onDidExtract: () -> Void,
            onOpenFolder: ((Crumb) -> Void)?
        )
    }

    let id = UUID()
    let kind: Kind

    static func == (lhs: DirectoryPushRoute, rhs: DirectoryPushRoute) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    @ViewBuilder
    var destinationView: some View {
        switch kind {
        case let .destination(client, files, sourceFolderID, trail, mode, preloadedFolders, onConfirm):
            FolderPickerSheet(
                client: client,
                files: files,
                sourceFolderID: sourceFolderID,
                trail: trail,
                mode: mode,
                preloadedFolders: preloadedFolders,
                onConfirm: onConfirm
            )
        case let .info(file, client, inLibrary, onPlay, onExtract, onRename, onDownload, preloaded):
            FileInfoSheet(
                file: file,
                client: client,
                inLibrary: inLibrary,
                onPlay: onPlay,
                onExtract: onExtract,
                onRename: onRename,
                onDownload: onDownload,
                preloaded: preloaded
            )
        case let .extract(file, client, currentFolderID, currentFolderName, onDidExtract, onOpenFolder):
            CloudArchiveExtractView(
                file: file,
                client: client,
                currentFolderID: currentFolderID,
                currentFolderName: currentFolderName,
                onDidExtract: onDidExtract,
                onOpenFolder: onOpenFolder
            )
        }
    }
}

/// 目录页「更多」菜单里能打开的二级页面
enum ManagementPage: Hashable {
    case offline
    case batchCleanup(Crumb? = nil)
    case recycleBin
    case downloads
    /// 本机视频（「我的」页入口，含正在下载）
    case localVideos
}

/// 多选模式仍使用系统导航栏，保留原生全选和完成按钮。
struct DirectorySelectionToolbar: ToolbarContent {
    let title: String
    let allSelected: Bool
    let toggleAll: () -> Void
    let finish: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Text(title)
                .font(.headline)
                .accessibilityIdentifier("library.selectionTitle")
        }
        ToolbarItem(placement: .topBarLeading) {
            Button(allSelected ? "全不选" : "全选", action: toggleAll)
        }
        ToolbarItem(placement: .confirmationAction) {
            Button("完成", action: finish).fontWeight(.semibold)
        }
    }
}

/// 进出目录时两个页面会短暂共存，按目录取当前菜单，避免点到上一页的操作。
struct DirectoryToolbar {
    let owner: UUID
    let selection: DirectorySelectionToolbar?
    let onSearch: (() -> Void)?
    let menuContent: AnyView
}

/// iOS 26 会在推入和弹出时分别模糊两页的菜单图标。只创建一个菜单，切换目录时只替换内容。
@available(iOS 26.0, *)
struct DirectoryNavigationOverlay: View {
    @ObservedObject var state: RootNavigationBarState
    let folder: Crumb
    @EnvironmentObject private var appState: AppState
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let toolbar = state.directoryToolbars[folder.cid]
        if appState.isAuthenticated && toolbar?.selection == nil {
            Color.clear
                .frame(height: 44)
                .allowsHitTesting(false)
                .overlay {
                    if folder.cid != "0" {
                        Text(folder.name)
                            .font(.headline)
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                            .padding(.horizontal, 76)
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityIdentifier("library.folderTitle")
                            .allowsHitTesting(false)
                            .transition(.opacity)
                    }
                }
                .overlay(alignment: .trailing) {
                    HStack(spacing: 0) {
                        if let search = toolbar?.onSearch {
                            Button(action: search) {
                                NavigationIcon.menuImage(.search, scale: displayScale)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel("搜索网盘")
                            .accessibilityIdentifier("cloud.search")
                        }
                        Menu {
                            toolbar?.menuContent
                        } label: {
                            NavigationIcon.menuImage(.more, scale: displayScale)
                                .frame(width: 44, height: 44)
                                .contentShape(Circle())
                        }
                        .glassCircle()
                        .allowsHitTesting(toolbar != nil)
                        .accessibilityLabel("更多")
                        .accessibilityIdentifier("library.menu")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.navigationButton)
                    .frame(width: 88, alignment: .trailing)
                    .padding(.trailing, Theme.contentInset)
                    .transaction { $0.animation = nil }
                }
        }
    }
}

struct DirectoryView: View {
    let cid: String
    /// 从网盘根目录到当前目录的路径，用来画面包屑；为空时不显示
    var trail: [Crumb] = []
    /// 点面包屑里的上级目录，参数是它在 trail 里的位置
    var onJump: ((Int) -> Void)? = nil
    let onOpenDir: (Crumb) -> Void
    let onPlay: (P115File, [P115File]) -> Void
    var onImported: (() -> Void)? = nil
    /// 网盘页里的目录开启完整的文件管理（新建、重命名、移动、复制、删除、信息、下载）；
    /// 导入流程里的目录选择保持原样，只能选视频。
    var management = false
    /// 菜单里的离线下载、回收站、下载管理由上一层的导航栈打开
    var onOpenPage: ((ManagementPage) -> Void)? = nil
    var onShowMusicPlayer: (() -> Void)?
    /// 文件信息 / 移动复制由外层公共导航栈推入（避免 TabView 根页内 `navigationDestination(isPresented:)` 失效）
    var onPushRoute: ((DirectoryPushRoute) -> Void)? = nil
    /// 网盘标签根页：不显示导航栏，列表顶上是页面标题、rootHeader（账号条、快捷入口）和「全部文件」，
    /// 下面直接是根目录的文件。nil 时是普通的目录页。
    var rootTitle: String? = nil
    var rootHeader: AnyView? = nil
    var onSearch: (() -> Void)? = nil
    private var isRoot: Bool { rootTitle != nil }
    /// 只接管网盘标签的目录。导入选择器和独立预览仍用本页工具栏。
    private var usesDirectoryOverlay: Bool {
        if #available(iOS 26.0, *) { return management && rootBar != nil }
        return false
    }
    @State private var toolbarOwner = UUID()
    @Environment(\.displayScale) private var displayScale
    /// 旧系统的根页自绘标题栏，进入子页时同步收起它的菜单。
    private let showsRootMenu: Bool

    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var mediaLibrary: MediaLibraryStore
    @Environment(\.libraryStoreRefs) private var storeRefs
    /// 一级页面导航栏的状态：根目录多选时要正常的系统导航栏
    @Environment(\.rootNavigationBarState) private var rootBar
    @AppStorage("hplayer.library.sortKey") private var sortKey: FileSortKey = .name
    @AppStorage("hplayer.library.sortAscending") private var ascending = true
    @AppStorage("hplayer.library.foldersFirst") private var foldersFirst = true
    /// 管理模式下可以显示全部类型的文件，默认显示文件夹、视频、音频和压缩包
    @AppStorage("hplayer.library.showAllFiles") private var showAllFiles = false
    /// 删除时是否同时清理资料库，记住用户上次的选择
    @AppStorage("hplayer.files.removeFromLibrary") private var removeFromLibrary = false
    /// 目录里读到的全部内容
    @State private var listed: [P115File] = []
    /// 目录里的内容（默认只保留文件夹和视频）
    @State private var files: [P115File] = []
    /// 按当前排序方式排好的列表，界面显示这个
    @State private var items: [P115File] = []
    @State private var loading = true
    @State private var error = ""
    @State private var addedToHome = false
    @State private var selecting = false
    @State private var selection: Set<String> = []
    @State private var loadRequestID = UUID()
    @State private var loadedSessionID: UUID?
    @State private var sheet: DirectorySheet?
    @State private var namePrompt: NamePromptRequest?
    @State private var renameTarget: P115File?
    @State private var singleDeleteFile: P115File?
    @State private var deleteBatchFiles: [P115File]?
    @State private var localPushRoute: DirectoryPushRoute?
    @State private var didApplyInitialSheet = false
    /// 正在进行的网盘操作；非空时界面显示进度并挡住重复点击
    @State private var operation: String?
    /// 操作失败的原因
    @State private var problem: String?
    /// 操作完成后的轻提示
    /// 根页的大标题已经滚出屏幕：顶部换成紧凑标题栏
    @State private var titleAway = false
    private let previewInfo: Direct115FileInfo?

    init(cid: String, trail: [Crumb] = [], onJump: ((Int) -> Void)? = nil,
         onOpenDir: @escaping (Crumb) -> Void, onPlay: @escaping (P115File, [P115File]) -> Void,
         onImported: (() -> Void)? = nil, management: Bool = false,
         onOpenPage: ((ManagementPage) -> Void)? = nil, onShowMusicPlayer: (() -> Void)? = nil,
         onPushRoute: ((DirectoryPushRoute) -> Void)? = nil,
         initialFiles: [P115File]? = nil, initialSelection: Set<String>? = nil,
         initialSheet: DirectorySheet? = nil, initialInfo: Direct115FileInfo? = nil,
         rootTitle: String? = nil, rootHeader: AnyView? = nil, onSearch: (() -> Void)? = nil,
         showsRootMenu: Bool = true) {
        self.showsRootMenu = showsRootMenu
        self.onShowMusicPlayer = onShowMusicPlayer
        self.rootTitle = rootTitle; self.rootHeader = rootHeader; self.onSearch = onSearch
        self.cid = cid; self.trail = trail; self.onJump = onJump
        self.onOpenDir = onOpenDir; self.onPlay = onPlay; self.onImported = onImported
        self.management = management; self.onOpenPage = onOpenPage; self.onPushRoute = onPushRoute
        self.previewInfo = initialInfo
        _listed = State(initialValue: initialFiles ?? [])
        _files = State(initialValue: initialFiles ?? [])
        _items = State(initialValue: initialFiles ?? [])
        _loading = State(initialValue: initialFiles == nil)
        _selecting = State(initialValue: initialSelection != nil)
        _selection = State(initialValue: initialSelection ?? [])
        _sheet = State(initialValue: initialSheet)
    }

    var body: some View {
        content
            .background(Theme.pageBackground.ignoresSafeArea())
            .designScreen(selecting ? "files-select" : (isRoot ? "library" : "files"))
            // 根页用自己的标题栏，系统导航栏是隐形的（HomeView 统一处理）；进入选择模式时换回正常导航栏（全选 / 完成）
            .toolbar(.visible, for: .navigationBar)
            .onAppear {
                if isRoot { rootBar?.showsSystemBar = selecting }
                if usesDirectoryOverlay { rootBar?.directoryToolbars[cid] = directoryToolbar }
            }
            .onDisappear {
                if isRoot { rootBar?.showsSystemBar = false }
                if rootBar?.directoryToolbars[cid]?.owner == toolbarOwner {
                    rootBar?.directoryToolbars[cid] = nil
                }
            }
            .onChange(of: selecting) { value in if isRoot { rootBar?.showsSystemBar = value } }
            .onChange(of: toolbarState) { _ in
                if rootBar?.directoryToolbars[cid]?.owner == toolbarOwner {
                    rootBar?.directoryToolbars[cid] = directoryToolbar
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(selecting)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                // 非选择模式下，「加入首页」和「选择」都在右上角的更多菜单里
                bottomBar
            }
            .task(id: "\(cid)|\(appState.sessionID.uuidString)") {
                // 已经加载过这个账号的目录（切标签、从子目录返回）时静默刷新，不再整页转圈
                if !InterfacePreview.active || InterfacePreview.simulatesFastListing(cid) {
                    await load(silent: loadedSessionID == appState.sessionID)
                }
            }
            .toolbar { toolbarItems }
            .onChange(of: sortKey) { _ in applySort() }
            .onChange(of: ascending) { _ in applySort() }
            .onChange(of: foldersFirst) { _ in applySort() }
            .onChange(of: showAllFiles) { _ in applyVisibility() }
            .overlay(alignment: .top) {
                if isRoot && !selecting, let rootTitle {
                    CompactTitleBar(title: rootTitle, visible: titleAway) {
                        if !usesDirectoryOverlay { rootActions(compact: true) }
                    }
                }
            }
            .hudProgress(operation)
            .onChange(of: sheet?.id) { _ in
                if let pending = sheet {
                    sheet = nil
                    dispatchAction(pending)
                }
            }
            .onAppear {
                if !didApplyInitialSheet, let pending = sheet {
                    didApplyInitialSheet = true
                    sheet = nil
                    dispatchAction(pending)
                }
            }
            .namePromptAlert(request: $namePrompt) { _, value in
                if let file = renameTarget {
                    renameTarget = nil
                    rename(file, to: value)
                } else {
                    createFolder(value)
                }
            }
            .alert(
                singleDeleteFile.map { "删除「\($0.name)」？" } ?? "",
                isPresented: Binding(get: { singleDeleteFile != nil }, set: { if !$0 { singleDeleteFile = nil } }),
                presenting: singleDeleteFile
            ) { file in
                Button("移入回收站", role: .destructive) {
                    singleDeleteFile = nil
                    delete([file])
                }
                .accessibilityIdentifier("library.delete.confirm")
                Button("取消", role: .cancel) { singleDeleteFile = nil }
                    .accessibilityIdentifier("library.delete.cancel")
            } message: { file in
                Text(file.isDir
                     ? "文件夹及其中的文件会移入 115 回收站，可在回收站中还原。"
                     : "文件会移入 115 回收站，可在回收站中还原。")
            }
            .sheet(isPresented: Binding(
                get: { deleteBatchFiles != nil },
                set: { if !$0 { deleteBatchFiles = nil } }
            )) {
                if let chosen = deleteBatchFiles {
                    DeleteConfirmSheet(files: chosen, libraryVideoCount: affectedLibraryCount(chosen),
                                       removeFromLibrary: $removeFromLibrary) {
                        delete(chosen)
                    }
                }
            }
            .navigationDestination(isPresented: Binding(
                get: { localPushRoute != nil },
                set: { if !$0 { localPushRoute = nil } }
            )) {
                if let route = localPushRoute {
                    route.destinationView
                }
            }
            .alert("已加入首页媒体库", isPresented: $addedToHome) {
                Button("好", role: .cancel) { }
            } message: {
                Text("首页会自动匹配这些视频的海报，点击海报即可在线播放。")
            }
            .alert("操作没有完成", isPresented: problemBinding) {
                Button("好", role: .cancel) { }
            } message: {
                Text(problem ?? "")
            }
    }

    private var showsStatus: Bool {
        loading || !error.isEmpty || items.isEmpty
    }

    /// 根页在加载、出错、空目录时也保留顶上的标题、账号条和快捷入口
    @ViewBuilder
    private var content: some View {
        if isRoot && !selecting && showsStatus {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.lg) {
                    rootTitleBar
                    rootHeaderBlock
                    statusContent
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 320)
                }
                .padding(.horizontal, Theme.contentInset)
                .padding(.top, Theme.Space.xs)
            }
            .scrollIndicators(.hidden)
            .refreshable { await load(silent: true) }
        } else {
            // 从进场第一帧就保留同一个 List，避免加载完成后更换导航栏关联的滚动视图。
            fileList
                .allowsHitTesting(!showsStatus)
                .accessibilityHidden(showsStatus)
                .overlay {
                    if showsStatus { statusContent }
                }
        }
    }

    @ViewBuilder
    private var statusContent: some View {
        if loading {
            ProgressView()
                .accessibilityIdentifier("library.loading")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if !error.isEmpty {
            EmptyStateView(
                icon: AppIcon.alert.name,
                title: "目录加载失败",
                message: error,
                actionTitle: "重试",
                action: { Task { await load() } }
            )
        } else {
            emptyFolder
        }
    }

    private var problemBinding: Binding<Bool> {
        Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })
    }

    @ViewBuilder
    private var emptyFolder: some View {
        if management {
            EmptyStateView(
                icon: AppIcon.folder.name,
                title: "这个文件夹是空的",
                message: showAllFiles ? "可以从右上角的菜单新建文件夹。" : "这里没有视频、音频、压缩包或子文件夹。可以从右上角的菜单新建文件夹，或显示全部类型的文件。",
                actionTitle: "新建文件夹",
                action: { sheet = .newFolder }
            )
        } else {
            EmptyStateView(
                icon: AppIcon.folder.name,
                title: "这个文件夹是空的",
                message: "这里没有视频或子文件夹。"
            )
        }
    }

    // MARK: 列表

    /// 当前显示的条目：导入流程的选择模式里只留可以选的视频
    private var visibleItems: [P115File] {
        guard !showsStatus else { return [] }
        if selecting && !management { return items.filter { $0.isVideo && !$0.pickCode.isEmpty } }
        return items
    }

    private var fileList: some View {
        let libraryCodes: Set<String> = management && !showsStatus ? mediaLibrary.pickCodes(for: appState) : []
        let rows = Array(visibleItems.enumerated())
        return List {
            if isRoot && !selecting {
                // 大标题单独一行：它滚出屏幕（或被列表回收）时，顶部换成紧凑标题栏
                rootTitleBar
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: Theme.Space.xs, leading: Theme.contentInset, bottom: 0, trailing: Theme.contentInset))
            }
            if !showsStatus {
                listHeader
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: Theme.Space.sm, leading: Theme.contentInset, bottom: Theme.Space.sm, trailing: Theme.contentInset))
            }

            ForEach(rows, id: \.element.id) { index, file in
                fileRow(file, index: index, inLibrary: libraryCodes.contains(file.pickCode))
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .refreshable { await load(silent: true) }
    }

    @ViewBuilder
    private func fileRow(_ file: P115File, index: Int, inLibrary: Bool) -> some View {
        let selected = selection.contains(file.id)
        HStack(spacing: 0) {
            Button {
                tap(file)
            } label: {
                FileRow(file: file, selecting: selecting, selected: selected, inLibrary: inLibrary)
            }
            .buttonStyle(.pressable(scale: 0.98))
            .accessibilityIdentifier("library.file.\(file.id)")
            .accessibilityAddTraits(selected ? AccessibilityTraits.isSelected : AccessibilityTraits())
            if management && !selecting && !file.isDir {
                rowMenu(file)
            }
        }
        .reveal(index, id: file.id)
        .contextMenu {
            if management && !selecting { rowActions(file) }
        }
        .listRowBackground(selected ? Theme.tileTint : Color.clear)
        // 不画分隔线：缩略图本身就是节奏，行与行之间靠留白分开
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top: Theme.Space.sm - 2, leading: Theme.contentInset, bottom: Theme.Space.sm - 2, trailing: Theme.contentInset))
    }

    private func rowMenu(_ file: P115File) -> some View {
        Menu {
            rowActions(file)
        } label: {
            Image(appIconNamed: AppIcon.more.name)
                .font(.scaled(16, weight: .semibold))
                .foregroundStyle(Theme.textTertiary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("文件菜单")
        .accessibilityIdentifier("library.rowMenu.\(file.id)")
    }

    /// 单个文件或文件夹的操作，行右侧的菜单和长按菜单共用
    @ViewBuilder
    private func rowActions(_ file: P115File) -> some View {
        if file.isArchive && !file.pickCode.isEmpty {
            Button {
                sheet = .extract(file)
            } label: {
                Label("在线解压", image: AppIcon.archive.name)
            }
        }
        Button {
            sheet = .rename(file)
        } label: {
            Label("重命名", image: AppIcon.rename.name)
        }
        Button {
            sheet = .destination([file], .move)
        } label: {
            Label("移动到…", image: AppIcon.moveTo.name)
        }
        Button {
            sheet = .destination([file], .copy)
        } label: {
            Label("复制到…", image: AppIcon.copy.name)
        }
        if !file.isDir {
            Button {
                download([file])
            } label: {
                Label("下载到手机", image: AppIcon.download.name)
            }
        }
        if file.isVideo && !file.pickCode.isEmpty {
            Button {
                addToHome([file])
            } label: {
                Label("加入首页", image: AppIcon.addToLibrary.name)
            }
        }
        if file.isAudio && !file.pickCode.isEmpty {
            Button {
                playAudio(file)
            } label: {
                Label("播放音乐", image: AppIcon.play.name)
            }
            Button {
                addToMusicLibrary([file])
            } label: {
                Label("加入 115 音乐库", image: AppIcon.audio.name)
            }
        }
        Button {
            sheet = .info(file)
        } label: {
            Label("信息", image: AppIcon.info.name)
        }
        Button(role: .destructive) {
            sheet = .delete([file])
        } label: {
            Label("删除", image: AppIcon.trash.name)
        }
    }

    // MARK: 面包屑与排序

    private var listHeader: some View {
        VStack(alignment: .leading, spacing: Theme.Space.md) {
            if isRoot && !selecting { rootHeaderBlock }
            if trail.count > 1 { breadcrumb }
            summaryLine
        }
    }

    /// 根页的大标题行：34pt 粗体标题，右边搜索和更多
    @ViewBuilder
    private var rootTitleBar: some View {
        if let rootTitle {
            ScreenTitleBar(title: rootTitle) {
                if usesDirectoryOverlay {
                    Color.clear.frame(width: 88, height: 44).allowsHitTesting(false)
                } else {
                    rootActions(compact: false)
                }
            }
            .padding(.horizontal, -Theme.contentInset)
            .scrolledAway($titleAway)
        }
    }

    /// 标题行右侧的搜索和更多；紧凑标题栏里用另一组标识，避免和大标题里的重复
    @ViewBuilder
    private func rootActions(compact: Bool) -> some View {
        if let onSearch {
            BarIconButton(icon: .search, label: "搜索网盘",
                          identifier: compact ? "cloud.search.compact" : "cloud.search", action: onSearch)
        }
        if showsRootMenu {
            Menu {
                menuContent
            } label: {
                Image(appIconNamed: AppIcon.more.name)
                    .font(.scaled(20, weight: Theme.iconWeight))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("更多")
            .accessibilityIdentifier(compact ? "library.menu.compact" : "library.menu")
            .transition(.identity)
        } else {
            Color.clear.frame(width: 44, height: 44)
        }
    }

    /// 根页标题下面：账号条和快捷入口，再下面是「全部文件」栏目标题
    @ViewBuilder
    private var rootHeaderBlock: some View {
        if isRoot {
            VStack(alignment: .leading, spacing: Theme.Space.xl) {
                if let rootHeader { rootHeader }
                Text("全部文件")
                    .font(Theme.Typo.section)
                    .foregroundStyle(Theme.textPrimary)
                    .accessibilityAddTraits(.isHeader)
            }
        }
    }

    private var summaryText: String {
        let folders = items.filter { $0.isDir }.count
        let videos = items.filter { $0.isVideo }.count
        let audios = items.filter { $0.isAudio }.count
        let archives = items.filter { $0.isArchive }.count
        let others = items.count - folders - videos - audios - archives
        var parts = ["\(folders) 个文件夹", "\(videos) 个视频"]
        if audios > 0 { parts.append("\(audios) 个音频") }
        if archives > 0 { parts.append("\(archives) 个压缩包") }
        if others > 0 { parts.append("\(others) 个其他文件") }
        return "\(items.count) 项 · " + parts.joined(separator: "，")
    }

    /// 「8 项 · 3 个文件夹，5 个视频」和排序方式；点排序方式换一种，再点当前的就反向
    private var summaryLine: some View {
        HStack(spacing: 8) {
            Text(summaryText)
                .font(Theme.Typo.caption.monospacedDigit())
                .foregroundStyle(Theme.textTertiary)
                .lineLimit(1)
                .accessibilityIdentifier("library.summary")
            Spacer(minLength: 8)
            Menu {
                sortOptions
            } label: {
                HStack(spacing: 4) {
                    Text(sortKey.title)
                    Image(appIconNamed: ascending ? AppIcon.sortAscending.name : AppIcon.sortDescending.name)
                        .font(.caption2.weight(.bold))
                }
                .font(.scaled(13, weight: .medium))
                .foregroundStyle(Theme.accent)
                .frame(minHeight: 32)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("排序方式")
            .accessibilityIdentifier("library.sort")
        }
    }

    @ViewBuilder
    private var sortOptions: some View {
        ForEach(FileSortKey.allCases) { key in
            Button {
                chooseSort(key)
            } label: {
                if key == sortKey {
                    Label("\(key.title) \(ascending ? "↑" : "↓")", image: AppIcon.check.name)
                } else {
                    Text(key.title)
                }
            }
        }
        Toggle("文件夹置顶", isOn: $foldersFirst)
    }

    private var breadcrumb: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 4) {
                ForEach(Array(trail.enumerated()), id: \.offset) { index, crumb in
                    if index > 0 {
                        Image(appIconNamed: AppIcon.forward.name)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.tertiary)
                    }
                    if index == trail.count - 1 {
                        Text(crumb.name)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                            .lineLimit(1)
                            .padding(.horizontal, 10)
                            .frame(maxWidth: 180)
                            .frame(height: 28)
                            .background(Theme.tileTint, in: Capsule())
                            .accessibilityIdentifier("library.crumb.\(crumb.cid)")
                    } else {
                        Button {
                            onJump?(index)
                        } label: {
                            Text(crumb.name)
                                .font(.footnote)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .padding(.horizontal, 10)
                                .frame(maxWidth: 160)
                                .frame(height: 28)
                                .background(Theme.surfaceRaised, in: Capsule())
                        }
                        .buttonStyle(.pressable(scale: 0.94))
                        .disabled(onJump == nil)
                        .accessibilityIdentifier("library.crumb.\(crumb.cid)")
                    }
                }
            }
        }
        .scrollIndicators(.hidden)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("路径")
    }

    private func tap(_ file: P115File) {
        guard currentAccountOwnsFiles else { return }
        if selecting {
            toggleSelection(file)
        } else if file.isDir {
            onOpenDir(Crumb(cid: file.id, name: file.name))
        } else if file.isVideo {
            onPlay(file, items.filter { !$0.isDir && $0.isVideo && !$0.pickCode.isEmpty })
        } else if file.isAudio && !file.pickCode.isEmpty {
            playAudio(file)
        } else if management && file.isArchive && !file.pickCode.isEmpty {
            sheet = .extract(file)
        } else {
            sheet = .info(file)
        }
    }

    private var currentFolderTitle: String {
        if cid == "0" { return "115 网盘" }
        return trail.last?.name ?? ""
    }

    private func audioTracks(from sourceFiles: [P115File]) -> [MusicTrack] {
        var lrcByBase: [String: String] = [:]
        for entry in listed where entry.isLyricsFile && !entry.pickCode.isEmpty {
            let base = MusicFileNameParser.stripExtension(entry.name)
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            if !base.isEmpty { lrcByBase[base] = entry.pickCode }
        }
        let folder = currentFolderTitle
        return sourceFiles.filter { $0.isAudio && !$0.pickCode.isEmpty }.map { audio in
            let base = MusicFileNameParser.stripExtension(audio.name)
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            return MusicTrack(file: audio, folderName: folder, lrcPickCode: lrcByBase[base])
        }
    }

    private func playAudio(_ file: P115File) {
        let directoryTracks = audioTracks(from: items)
        guard let target = directoryTracks.first(where: { $0.pickCode == file.pickCode }) else { return }
        MusicLibraryStore.shared.selectAccount(appState.libraryAccountID)
        MusicPlaybackEngine.shared.play(track: target, in: directoryTracks, appState: appState)
        onShowMusicPlayer?()
    }

    private func addToMusicLibrary(_ audioFiles: [P115File]) {
        guard currentAccountOwnsFiles else { return }
        let tracks = audioTracks(from: audioFiles)
        guard !tracks.isEmpty else { return }
        MusicLibraryStore.shared.selectAccount(appState.libraryAccountID)
        let savedFolder = cid == "0" ? nil : [MusicSavedFolder(id: cid, name: currentFolderTitle)]
        let added = MusicLibraryStore.shared.upsert(tracks, replacingFolders: savedFolder)
        HUD.show(added > 0 ? "已把 \(added) 首音频加入 115 音乐库" : "这些音频已在 115 音乐库中", .success)
    }

    // MARK: 顶栏

    @ToolbarContentBuilder
    private var toolbarItems: some ToolbarContent {
        if selecting {
            if !isRoot || !usesDirectoryOverlay { selectionToolbar }
        } else if !isRoot {
            if usesDirectoryOverlay {
                // 保留系统返回键和 navigationTitle 的导航语义。标题在居中位置绘制，避免从玻璃圆钮下穿过。
                ToolbarItem(placement: .principal) {
                    Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
                }
            } else {
                ToolbarItem(id: "library.directory.more", placement: .primaryAction) {
                    Menu { menuContent } label: {
                        NavigationIcon.menuImage(.more, scale: displayScale)
                    }
                    .accessibilityLabel("更多")
                    .accessibilityIdentifier("library.menu")
                }
            }
        }
    }

    private var selectionToolbar: DirectorySelectionToolbar {
        DirectorySelectionToolbar(
            title: selectionTitle, allSelected: allSelected, toggleAll: toggleSelectAll, finish: exitSelection
        )
    }

    private var directoryToolbar: DirectoryToolbar {
        DirectoryToolbar(owner: toolbarOwner, selection: selecting ? selectionToolbar : nil,
                         onSearch: isRoot ? onSearch : nil, menuContent: AnyView(menuContent))
    }

    /// 只在外层按钮显示的内容或可用性变化时更新。滚动、缩略图加载不替换菜单。
    private struct ToolbarState: Equatable {
        let loading: Bool
        let ready: Bool
        let empty: Bool
        let hasVideo: Bool
        let hasAudio: Bool
        let selection: String?
        let allSelected: Bool
        let sortKey: FileSortKey
        let ascending: Bool
        let foldersFirst: Bool
        let showAllFiles: Bool
    }

    private var toolbarState: ToolbarState? {
        guard usesDirectoryOverlay else { return nil }
        return ToolbarState(loading: loading, ready: currentAccountOwnsFiles, empty: items.isEmpty,
                            hasVideo: hasImportableVideo, hasAudio: hasImportableAudio,
                            selection: selecting ? selectionTitle : nil,
                            allSelected: selecting && allSelected, sortKey: sortKey, ascending: ascending,
                            foldersFirst: foldersFirst, showAllFiles: showAllFiles)
    }

    private var hasImportableVideo: Bool {
        files.contains { $0.isVideo && !$0.pickCode.isEmpty }
    }

    private var hasImportableAudio: Bool {
        files.contains { $0.isAudio && !$0.pickCode.isEmpty }
    }

    private var selectionTitle: String {
        if !management { return "选择视频" }
        return selection.isEmpty ? "选择项目" : "已选 \(selection.count) 项"
    }

    @ViewBuilder
    private var menuContent: some View {
        let directoryReady = !loading && currentAccountOwnsFiles
        if management {
            Button {
                sheet = .newFolder
            } label: {
                Label("新建文件夹", image: AppIcon.newFolder.name)
            }
            .disabled(!directoryReady)
        }
        Button {
            startSelecting()
        } label: {
            Label("选择", image: AppIcon.success.name)
        }
        .disabled(!directoryReady || items.isEmpty)
        if management {
            Menu {
                sortOptions
            } label: {
                Label("排序方式", image: AppIcon.sort.name)
            }
            Section {
                Button {
                    onOpenPage?(.offline)
                } label: {
                    Label("离线下载", image: AppIcon.cloudDownload.name)
                }
                Button {
                    let currentFolder = cid == "0" ? nil : (trail.last ?? Crumb(cid: cid, name: "当前文件夹"))
                    onOpenPage?(.batchCleanup(currentFolder))
                } label: {
                    Label("批量清理", image: AppIcon.sparkles.name)
                }
                Button {
                    onOpenPage?(.recycleBin)
                } label: {
                    Label("回收站", image: AppIcon.recycleBin.name)
                }
            }
            Section {
                Toggle("显示全部文件类型", isOn: $showAllFiles)
            }
        }
        Section {
            Button {
                addAllToHome()
            } label: {
                Label(management ? "把此文件夹加入首页" : "加入首页", image: AppIcon.addToLibrary.name)
            }
            .disabled(!directoryReady || !hasImportableVideo)
            if management && hasImportableAudio {
                Button {
                    addToMusicLibrary(files)
                } label: {
                    Label("把此文件夹音频加入音乐库", image: AppIcon.audio.name)
                }
                .disabled(!directoryReady)
            }
            if management {
                Button {
                    Task { await load(silent: true) }
                } label: {
                    Label("刷新", image: AppIcon.refresh.name)
                }
                .disabled(loading)
            }
        }
    }

    // MARK: 选择模式

    private var selectedItems: [P115File] {
        items.filter { selection.contains($0.id) }
    }

    private var selectedVideos: [P115File] {
        items.filter { selection.contains($0.id) && !$0.isDir && $0.isVideo && !$0.pickCode.isEmpty }
    }

    private var allSelected: Bool {
        let eligible = visibleItems
        return !eligible.isEmpty && selection.count == eligible.count
    }

    @ViewBuilder
    private var bottomBar: some View {
        if selecting {
            if management { dock } else { selectionBar }
        }
    }

    /// 管理模式的底部操作栏
    private var dock: some View {
        let chosen = selectedItems
        let single = chosen.count == 1
        return FileActionDock(
            summary: FileSelectionSummary(chosen),
            busy: operation != nil,
            canRename: single,
            canInspect: single,
            canDownload: chosen.contains { !$0.isDir && !$0.pickCode.isEmpty },
            canAddToHome: chosen.contains { $0.isVideo && !$0.pickCode.isEmpty },
            onMove: { sheet = .destination(chosen, .move) },
            onCopy: { sheet = .destination(chosen, .copy) },
            onRename: { if let file = chosen.first { sheet = .rename(file) } },
            onInfo: { if let file = chosen.first { sheet = .info(file) } },
            onDownload: { download(chosen) },
            onAddToHome: { addToHome(chosen.filter { $0.isVideo && !$0.pickCode.isEmpty }) },
            onDelete: { sheet = .delete(chosen) }
        )
    }

    /// 导入流程的底部操作栏
    private var selectionBar: some View {
        VStack(spacing: 10) {
            if onImported == nil {
                Button { playSelected() } label: { Label("播放所选 · \(selectedVideos.count) 项", image: AppIcon.play.name) }
                    .buttonStyle(PrimaryActionStyle()).disabled(selectedVideos.isEmpty)
            }
            Button(action: addSelectedToHome) { Label("加入首页", image: AppIcon.add.name) }
                .buttonStyle(SecondaryActionStyle()).disabled(selectedVideos.isEmpty)
            Text("按当前列表顺序连续播放所选视频。")
                .font(.caption2).foregroundStyle(.secondary)
        }.padding(.horizontal, Theme.contentInset).padding(.vertical, 12)
            .background(Theme.pageBackground)
    }

    private func startSelecting() {
        selection = []
        withAnimation(Motion.snappy) { selecting = true }
    }

    private func exitSelection() {
        withAnimation(Motion.snappy) { selecting = false }
        selection = []
    }

    private func toggleSelection(_ file: P115File) {
        if selection.contains(file.id) {
            selection.remove(file.id)
        } else {
            selection.insert(file.id)
        }
        Haptics.select()
    }

    private func toggleSelectAll() {
        selection = allSelected ? [] : Set(visibleItems.map { $0.id })
    }

    private func playSelected() {
        guard currentAccountOwnsFiles else { return }
        let videos = selectedVideos
        guard let first = videos.first else { return }
        exitSelection()
        onPlay(first, videos)
    }

    private func addSelectedToHome() {
        guard currentAccountOwnsFiles else { return }
        let videos = selectedVideos
        guard !videos.isEmpty else { return }
        mediaLibrary.add(videos, for: appState)
        exitSelection()
        finishImport()
    }

    private func addAllToHome() {
        guard currentAccountOwnsFiles else { return }
        mediaLibrary.add(files, for: appState)
        finishImport()
    }

    private func finishImport() {
        if let onImported { onImported() } else { addedToHome = true }
    }

    // MARK: 动作分发（弹窗 / 推入页 / 批量删除确认）

    private var previewFolders: [P115File]? {
        InterfacePreview.active ? listed.filter { $0.isDir } : nil
    }

    private func dispatchAction(_ current: DirectorySheet) {
        switch current {
        case .newFolder:
            renameTarget = nil
            namePrompt = NamePromptRequest(
                title: "新建文件夹",
                hint: "会创建在当前文件夹里面。",
                confirmTitle: "创建",
                placeholder: "文件夹名称"
            )
        case .rename(let file):
            renameTarget = file
            namePrompt = NamePromptRequest(
                title: "重命名",
                confirmTitle: "完成",
                placeholder: "新名称",
                initial: file.name
            )
        case .delete(let chosen):
            // 分级确认：单文件且未入库时用轻量居中 Alert；批量或涉及已入库视频切换开关时保留确认面板
            if chosen.count == 1, affectedLibraryCount(chosen) == 0, let only = chosen.first {
                singleDeleteFile = only
            } else {
                deleteBatchFiles = chosen
            }
        case .destination(let chosen, let mode):
            let route = DirectoryPushRoute(kind: .destination(
                client: appState.directClient(),
                files: chosen,
                sourceFolderID: cid,
                trail: trail,
                mode: mode,
                preloadedFolders: previewFolders,
                onConfirm: { chosenMode, destination in
                    transfer(chosen, mode: chosenMode, to: destination)
                }
            ))
            pushDirectoryRoute(route)
        case .info(let file):
            let route = DirectoryPushRoute(kind: .info(
                file: file,
                client: appState.directClient(),
                inLibrary: mediaLibrary.pickCodes(for: appState).contains(file.pickCode),
                onPlay: infoPlayAction(for: file),
                onExtract: infoExtractAction(for: file),
                onRename: { newName in rename(file, to: newName) },
                onDownload: infoDownloadAction(for: file),
                preloaded: previewInfo
            ))
            pushDirectoryRoute(route)
        case .extract(let file):
            let route = DirectoryPushRoute(kind: .extract(
                file: file,
                client: appState.directClient(),
                currentFolderID: cid,
                currentFolderName: currentFolderTitle,
                onDidExtract: {
                    Task { await load(silent: true) }
                },
                onOpenFolder: { targetCrumb in
                    onOpenDir(targetCrumb)
                }
            ))
            pushDirectoryRoute(route)
        }
    }

    private func pushDirectoryRoute(_ route: DirectoryPushRoute) {
        if let onPushRoute {
            onPushRoute(route)
        } else {
            localPushRoute = route
        }
    }

    private func infoPlayAction(for file: P115File) -> (() -> Void)? {
        guard file.isVideo, !file.pickCode.isEmpty else { return nil }
        return {
            onPlay(file, items.filter { !$0.isDir && $0.isVideo && !$0.pickCode.isEmpty })
        }
    }

    private func infoExtractAction(for file: P115File) -> (() -> Void)? {
        guard management, file.isArchive, !file.pickCode.isEmpty else { return nil }
        return {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                sheet = .extract(file)
            }
        }
    }

    private func infoDownloadAction(for file: P115File) -> (() -> Void)? {
        guard !file.isDir, !file.pickCode.isEmpty else { return nil }
        return {
            download([file])
        }
    }

    private func affectedLibraryCount(_ chosen: [P115File]) -> Int {
        LibraryFileSync.affectedVideos(chosen, library: mediaLibrary, appState: appState).count
    }

    // MARK: 文件管理操作

    /// 执行一个网盘操作：显示进度，成功后给出提示，失败时说明原因；最后悄悄刷新目录。
    private func runOperation(_ title: String, _ work: @escaping (Direct115Client) async throws -> String?) {
        guard operation == nil, currentAccountOwnsFiles, let client = appState.directClient() else { return }
        let sessionID = appState.sessionID
        operation = title
        Task {
            var done: String?
            var failure: String?
            do {
                done = try await work(client)
            } catch is CancellationError {
                failure = nil
            } catch {
                failure = error.userMessage
            }
            operation = nil
            guard sessionID == appState.sessionID else { return }
            if let failure {
                Haptics.warning()
                problem = failure
            } else {
                if selecting { exitSelection() }
                if let done { HUD.show(done, .success) } else { Haptics.success() }
            }
            await load(silent: true)
        }
    }

    private func createFolder(_ name: String) {
        let parent = cid
        runOperation("正在新建文件夹…") { client in
            let folder = try await client.createFolder(named: name, in: parent)
            return "已新建「\(folder.name)」"
        }
    }

    private func rename(_ file: P115File, to name: String) {
        guard name != file.name else { return }
        runOperation("正在重命名…") { client in
            let clean = try Direct115Client.validatedName(name)
            try await client.rename(file.id, to: clean)
            LibraryFileSync.didRename(file.replacing(name: clean), library: mediaLibrary, appState: appState)
            return "已重命名为「\(clean)」"
        }
    }

    private func transfer(_ chosen: [P115File], mode: FileDestinationMode, to destination: Crumb) {
        let ids = chosen.map { $0.id }
        let name = destination.name
        switch mode {
        case .move:
            runOperation("正在移动 \(chosen.count) 项…") { client in
                try await client.move(ids, to: destination.cid)
                LibraryFileSync.didMove(chosen, to: destination.cid, library: mediaLibrary, appState: appState)
                return "已移动到「\(name)」"
            }
        case .copy:
            runOperation("正在复制 \(chosen.count) 项…") { client in
                try await client.copy(ids, to: destination.cid)
                return "已复制到「\(name)」"
            }
        }
    }

    private func delete(_ chosen: [P115File]) {
        let alsoLibrary = removeFromLibrary
        runOperation("正在移入回收站…") { client in
            try await client.moveToRecycleBin(chosen.map { $0.id })
            let removed = LibraryFileSync.didDelete(chosen, removeFromLibrary: alsoLibrary, library: mediaLibrary,
                                                    recents: RecentStore.shared, scanner: storeRefs?.scanner, appState: appState)
            let deletedAudioCodes = Set(chosen.filter { $0.isAudio && !$0.pickCode.isEmpty }.map(\.pickCode))
            if !deletedAudioCodes.isEmpty {
                MusicLibraryStore.shared.remove(pickCodes: deletedAudioCodes)
            }
            if removed > 0 { return "已移入回收站，并从资料库移除 \(removed) 个视频" }
            return "已移入回收站"
        }
    }

    private func download(_ chosen: [P115File]) {
        let summary = DownloadManager.shared.enqueue(chosen, folderLabel: FileOperationText.pathLabel(trail))
        HUD.show(FileOperationText.downloadResult(summary), summary.added > 0 ? .success : .warning)
        if selecting { exitSelection() }
    }

    private func addToHome(_ videos: [P115File]) {
        guard currentAccountOwnsFiles, !videos.isEmpty else { return }
        mediaLibrary.add(videos, for: appState)
        HUD.show("已把 \(videos.count) 个视频加入首页", .success)
        if selecting { exitSelection() }
    }

    // MARK: 排序

    /// 点当前排序方式再点一次就反向；换一种方式时，名称从 A 到 Z，大小和日期从大到小、从新到旧。
    private func chooseSort(_ key: FileSortKey) {
        if key == sortKey {
            ascending.toggle()
        } else {
            sortKey = key
            ascending = key == .name
        }
    }

    private func applySort() {
        items = sortedFiles(files)
    }

    /// 管理模式默认显示文件夹、视频、音频与压缩包；开启「显示全部文件类型」时显示所有文件；导入流程只留文件夹和视频
    private func applyVisibility() {
        let showEverything = management && showAllFiles
        if showEverything {
            files = listed
        } else if management {
            files = listed.filter { $0.isDir || $0.isVideo || $0.isAudio || $0.isArchive }
        } else {
            files = listed.filter { $0.isDir || $0.isVideo }
        }
        items = sortedFiles(files)
        selection = selection.intersection(Set(items.map { $0.id }))
    }

    private func sortedFiles(_ source: [P115File]) -> [P115File] {
        let key = sortKey
        let isAscending = ascending
        let pinFolders = foldersFirst
        // 日期要从文本里解析，先算好一遍，排序时直接取
        let dates: [String: Date] = key == .date
            ? Dictionary(source.map { ($0.id, $0.updatedDate ?? Date.distantPast) }, uniquingKeysWith: { first, _ in first })
            : [:]

        return source.sorted { a, b in
            if pinFolders, a.isDir != b.isDir { return a.isDir }
            let order: ComparisonResult
            switch key {
            case .name:
                order = a.name.localizedStandardCompare(b.name)
            case .size:
                order = Self.compare(a.size, b.size)
            case .date:
                order = Self.compare(dates[a.id] ?? Date.distantPast, dates[b.id] ?? Date.distantPast)
            }
            if order == .orderedSame {
                // 大小、日期相同时按名称从 A 到 Z，顺序保持稳定
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
            return isAscending ? order == .orderedAscending : order == .orderedDescending
        }
    }

    private static func compare<T: Comparable>(_ lhs: T, _ rhs: T) -> ComparisonResult {
        if lhs < rhs { return .orderedAscending }
        if lhs > rhs { return .orderedDescending }
        return .orderedSame
    }

    // MARK: 加载

    private var currentAccountOwnsFiles: Bool {
        InterfacePreview.active || (appState.isAuthenticated && loadedSessionID == appState.sessionID)
    }

    private func directoryFiles(from client: Direct115Client) async throws -> [P115File] {
        #if DEBUG
        if InterfacePreview.simulatesFastListing(cid) { return try await InterfacePreview.fastListing(cid) }
        #endif
        return try await client.files(cid: cid)
    }

    /// `silent` 为 true 时不出现转圈，也不会因为失败把已有的列表换成错误页（操作之后的刷新、下拉刷新用）
    private func load(silent: Bool = false) async {
        let sessionID = appState.sessionID
        let requestID = UUID()
        loadRequestID = requestID
        if loadedSessionID != sessionID {
            listed = []; files = []; items = []; selection = []; selecting = false
            loadedSessionID = nil
        }
        guard appState.isAuthenticated, let direct = appState.directClient() else {
            loading = false
            error = "请先登录 115"
            return
        }
        let showsSpinner = !silent || loadedSessionID == nil
        if showsSpinner {
            loading = true
            error = ""
        }
        defer {
            if loadRequestID == requestID { loading = false }
        }
        do {
            let result = try await directoryFiles(from: direct)
            guard !Task.isCancelled, sessionID == appState.sessionID, requestID == loadRequestID else { return }
            listed = result
            applyVisibility()
            loadedSessionID = sessionID
            error = ""
            if !silent {
                selection = []
                selecting = false
            }
        } catch {
            guard !Task.isCancelled, sessionID == appState.sessionID, requestID == loadRequestID else { return }
            if showsSpinner { self.error = error.userMessage }
        }
    }
}

/// 115 文件行：左边是 96×54 的缩略图（视频用网盘截图，文件夹用金色线框文件夹），右边是名称和说明。
struct FileRow: View {
    let file: P115File
    var selecting = false
    var selected = false
    /// 这个视频已经在 HPlayer 资料库里
    var inLibrary = false

    private static let tileSize = CGSize(width: 96, height: 54)

    var body: some View {
        HStack(spacing: Theme.Space.md) {
            if selecting {
                CheckBadge(selected: selected, size: 24)
                    .transition(.scale.combined(with: .opacity))
            }

            thumbnail
                .frame(width: Self.tileSize.width, height: Self.tileSize.height)
                .coverEdge()

            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Text(file.name)
                    .font(Theme.Typo.row.weight(.medium))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(Theme.textPrimary)
                if !subtitle.isEmpty || inLibrary {
                    HStack(spacing: Theme.Space.sm) {
                        if !subtitle.isEmpty {
                            Text(subtitle)
                                .font(Theme.Typo.caption.monospacedDigit())
                                .foregroundStyle(Theme.textTertiary)
                                .lineLimit(1)
                        }
                        if inLibrary {
                            TagBadge(text: "已入库", style: .outline)
                                .fixedSize()
                        }
                    }
                }
            }

            Spacer(minLength: 0)
            if file.isDir && !selecting {
                Image(appIconNamed: AppIcon.forward.name)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.textMuted)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .animation(Motion.snappy, value: selecting)
    }

    private var subtitle: String {
        var parts: [String] = []
        let size = formatSize(file.size)
        if !file.isDir, !size.isEmpty { parts.append(size) }
        if let date = file.updatedDate { parts.append(Self.dayFormatter.string(from: date)) }
        return parts.joined(separator: "  ·  ")
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    @ViewBuilder
    private var thumbnail: some View {
        if file.isDir {
            // 文件夹用中性灰：琥珀只留给进度和「更新」
            Image(appIconNamed: AppIcon.folder.name)
                .font(.scaled(22, weight: Theme.iconWeight))
                .foregroundStyle(Theme.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.surfaceRaised)
        } else if let url = URL(string: file.thumbUrl), !file.thumbUrl.isEmpty {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    placeholder
                }
            }
        } else {
            placeholder
        }
    }

    private var placeholder: some View {
        ZStack {
            Theme.surfaceRaised
            Image(appIconNamed: placeholderIconName)
                .font(.scaled(18, weight: Theme.iconWeight))
                .foregroundStyle((file.isLosslessAudio || file.isArchive) ? Theme.accent : Theme.textSecondary)
        }
        .overlay(alignment: .bottomTrailing) {
            if file.isAudio && !file.audioFormatBadge.isEmpty {
                TagBadge(text: file.audioFormatBadge, style: file.isLosslessAudio ? .accent : .onArtwork)
                    .padding(Theme.Space.xs)
            } else if file.isArchive && !file.archiveFormatBadge.isEmpty {
                TagBadge(text: file.archiveFormatBadge, style: .accent)
                    .padding(Theme.Space.xs)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var placeholderIconName: String {
        if file.isVideo { return AppIcon.video.name }
        if file.isAudio { return AppIcon.audio.name }
        if file.isArchive { return AppIcon.archive.name }
        return AppIcon.file.name
    }
}
