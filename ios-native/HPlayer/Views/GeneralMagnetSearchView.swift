import SwiftUI
import UIKit

/// 单条磁力资源保存到 115 网盘的状态。
enum GeneralMagnetSaveStatus: Equatable {
    case idle
    case saving
    case saved
    case failed(String)
}

/// 全网磁力资源搜索页：支持搜歌曲（如周杰伦无损专辑）、电影、剧集、动漫等通用磁力，
/// 并支持单条一键保存到 115 网盘、多选批量保存、选择保存文件夹、复制链接或直接播放。
struct GeneralMagnetSearchView: View {
    let initialQuery: String
    let initialCategory: GeneralMagnetCategory

    init(initialQuery: String = "", initialCategory: GeneralMagnetCategory = .all) {
        self.initialQuery = initialQuery
        self.initialCategory = initialCategory
        _query = State(initialValue: initialQuery)
        _category = State(initialValue: initialCategory)
    }

    @EnvironmentObject private var appState: AppState
    @AppStorage("hplayer.offline.saveFolderID") private var savedFolderID = ""
    @AppStorage("hplayer.offline.saveFolderPath") private var savedFolderPath = ""

    @State private var query: String
    @State private var activeQuery = ""
    @State private var category: GeneralMagnetCategory
    @State private var sort: GeneralMagnetSort = .seeders

    @State private var results: [GeneralMagnetItem] = []
    @State private var isLoading = false
    @State private var isRefreshingMore = false
    @State private var errorMessage: String?
    @State private var hasSearched = false
    @State private var searchTask: Task<Void, Never>?

    @State private var history: [String] = GeneralMagnetSearchHistory.load()
    @State private var saveStates: [String: GeneralMagnetSaveStatus] = [:]
    @State private var isSelecting = false
    @State private var selectedHashes: Set<String> = []
    @State private var isBatchSaving = false

    @State private var showFolderPicker = false
    @State private var playLaunch: MagnetPlaybackRequest?
    @State private var didRunInitialSearch = false
    @FocusState private var searchFocused: Bool

    private static let quickSuggestions: [(label: String, query: String, category: GeneralMagnetCategory)] = [
        ("周杰伦 无损", "周杰伦", .audio),
        ("周杰伦 演唱会", "周杰伦 演唱会", .video),
        ("陈奕迅 FLAC", "陈奕迅 FLAC", .audio),
        ("流浪地球", "流浪地球", .video),
        ("鬼灭之刃", "鬼灭之刃", .anime),
        ("4K 纪录片", "纪录片 4K", .video),
    ]

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var detectedLink: MagnetLink? {
        MagnetLink.parse(trimmedQuery)
    }

    private var folderLabel: String {
        savedFolderPath.isEmpty ? "115 默认离线文件夹" : savedFolderPath
    }

    private var selectableItems: [GeneralMagnetItem] {
        results.filter { saveStates[$0.infoHash] != .saved }
    }

    var body: some View {
        VStack(spacing: 0) {
            searchHeader
            mainContent
            if isSelecting && appState.isAuthenticated {
                batchSelectionBar
            }
        }
        .background(Theme.pageBackground.ignoresSafeArea())
        .navigationTitle("全网磁力搜索")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if appState.isAuthenticated && !results.isEmpty && detectedLink == nil {
                    Button(isSelecting ? "完成" : "多选") {
                        Haptics.select()
                        withAnimation(Motion.snappy) {
                            isSelecting.toggle()
                            if !isSelecting { selectedHashes.removeAll() }
                        }
                    }
                    .font(.scaled(15, weight: .medium))
                    .foregroundStyle(Theme.accent)
                    .accessibilityIdentifier("magnet.resourceSearch.selectMode")
                }
            }
        }
        .navigationDestination(isPresented: $showFolderPicker) {
            SaveFolderPickerSheet(client: appState.directClient()) { id, path in
                savedFolderID = id
                savedFolderPath = path
            }
        }
        .magnetPlayer(item: $playLaunch)
        .magnetCloudReady(hashes: detectedLink.map { [$0.infoHash] } ?? results.map(\.infoHash)) { hash, mode in
            if let link = detectedLink, link.infoHash.lowercased() == hash {
                playLaunch = MagnetPlaybackRequest(magnet: link.uri, title: link.displayName ?? link.shortHash, mode: mode)
            } else if let item = results.first(where: { $0.infoHash == hash }) {
                playLaunch = MagnetPlaybackRequest(magnet: item.magnetURL, title: item.title, mode: mode)
            }
        }
        .designScreen("magnet-resource-search")
        .onAppear {
            guard !didRunInitialSearch else { return }
            didRunInitialSearch = true
            let trimmed = initialQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && MagnetLink.parse(trimmed) == nil {
                runSearch(trimmed)
            } else if trimmed.isEmpty {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    searchFocused = true
                }
            }
        }
        .onDisappear {
            searchTask?.cancel()
        }
        .onChange(of: category) { _ in
            if hasSearched && !activeQuery.isEmpty && detectedLink == nil {
                runSearch(activeQuery)
            }
        }
        .onChange(of: sort) { newSort in
            guard !results.isEmpty else { return }
            withAnimation(Motion.snappy) {
                results = GeneralMagnetSearchService.sortItems(results, by: newSort)
            }
        }
    }

    // MARK: - 顶部搜索与筛选栏

    private var searchHeader: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(appIconNamed: AppIcon.search.name)
                    .font(.scaled(15, weight: Theme.iconWeight))
                    .foregroundStyle(Theme.textSecondary)

                TextField("搜周杰伦歌曲、无损音乐、电影、动漫…", text: $query)
                    .font(Theme.Typo.row)
                    .tint(Theme.accent)
                    .submitLabel(.search)
                    .focused($searchFocused)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .onSubmit { submitSearch() }
                    .accessibilityIdentifier("magnet.resourceSearch.field")

                if !query.isEmpty {
                    Button {
                        clearQuery()
                    } label: {
                        Image(appIconNamed: AppIcon.clear.name)
                            .foregroundStyle(Theme.textTertiary)
                            .frame(width: 40, height: 40)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除关键词")
                } else {
                    PasteButton(payloadType: String.self) { strings in
                        guard let first = strings.first else { return }
                        let pasted = first.trimmingCharacters(in: .whitespacesAndNewlines)
                        Task { @MainActor in
                            query = pasted
                            if !pasted.isEmpty && MagnetLink.parse(pasted) == nil {
                                runSearch(pasted)
                            }
                        }
                    }
                    .labelStyle(.iconOnly)
                    .buttonBorderShape(.roundedRectangle(radius: Theme.Radius.chip))
                    .tint(Theme.surfaceHigh)
                    .foregroundStyle(Theme.textPrimary)
                    .controlSize(.small)
                }
            }
            .padding(.leading, Theme.Space.md + 2)
            .padding(.trailing, query.isEmpty ? 6 : 2)
            .frame(minHeight: 42)
            .background(Theme.surfaceRaised, in: Capsule())
            .overlay {
                Capsule().strokeBorder(searchFocused ? Theme.accent.opacity(0.6) : Theme.hairline, lineWidth: searchFocused ? 1 : 0.5)
            }

            if detectedLink == nil {
                HStack(spacing: 8) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(GeneralMagnetCategory.allCases) { option in
                                let selected = category == option
                                Button {
                                    guard !selected else { return }
                                    Haptics.select()
                                    withAnimation(Motion.snappy) { category = option }
                                } label: {
                                    Text(option.title)
                                        .font(.scaled(13, weight: selected ? .bold : .medium))
                                        .foregroundStyle(selected ? Theme.onPrimary : Theme.textSecondary)
                                        .padding(.horizontal, 12)
                                        .frame(minHeight: 32)
                                        .background(selected ? Theme.primaryAction : Theme.surfaceRaised, in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(selected ? .isSelected : [])
                                .accessibilityIdentifier("magnet.resourceSearch.category.\(option.rawValue)")
                            }
                        }
                    }

                    Menu {
                        ForEach(GeneralMagnetSort.allCases) { option in
                            Button {
                                guard sort != option else { return }
                                Haptics.select()
                                sort = option
                            } label: {
                                if sort == option {
                                    Label(option.title, image: AppIcon.check.name)
                                } else {
                                    Text(option.title)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(appIconNamed: AppIcon.sort.name)
                                .font(.scaled(13, weight: .semibold))
                            Text(sort.title)
                                .font(.scaled(12, weight: .medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(Theme.textPrimary)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 32)
                        .background(Theme.surfaceRaised, in: Capsule())
                        .overlay { Capsule().strokeBorder(Theme.hairline, lineWidth: 0.5) }
                    }
                    .accessibilityIdentifier("magnet.resourceSearch.sort")
                }
            }
        }
        .padding(.horizontal, Theme.contentInset)
        .padding(.top, 10)
        .padding(.bottom, 10)
        .background(Theme.pageBackground)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.hairline).frame(height: 0.5)
        }
    }

    // MARK: - 主内容区

    private var mainContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                saveDestinationBar

                if let link = detectedLink {
                    detectedLinkCard(link)
                } else if isLoading && results.isEmpty {
                    MagnetLoadingView(style: .list)
                        .padding(.top, 4)
                } else if let errorMessage, results.isEmpty {
                    MagnetErrorState(message: errorMessage) {
                        runSearch(activeQuery.isEmpty ? trimmedQuery : activeQuery, forceRefresh: true)
                    }
                } else if !hasSearched {
                    landingContent
                } else if results.isEmpty {
                    MagnetEmptyState(
                        icon: .search,
                        title: "未找到「\(activeQuery)」相关磁力",
                        message: "可以尝试精简关键词（例如只搜「周杰伦」或「Jay Chou」），或切换到「全部」分类重试。"
                    )
                } else {
                    resultHeaderRow
                    LazyVStack(spacing: 12) {
                        ForEach(results) { item in
                            GeneralMagnetResultCard(
                                item: item,
                                isAuthenticated: appState.isAuthenticated,
                                saveStatus: saveStates[item.infoHash] ?? .idle,
                                isSelecting: isSelecting,
                                isSelected: selectedHashes.contains(item.infoHash),
                                onToggleSelect: { toggleSelection(for: item) },
                                onSave115: { saveSingle(item) },
                                onPlay: { playItem(item) }
                            )
                        }
                    }
                }
            }
            .padding(.horizontal, Theme.contentInset)
            .padding(.top, 12)
            .padding(.bottom, isSelecting ? 20 : 36)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
    }

    // MARK: - 115 保存位置栏

    @ViewBuilder
    private var saveDestinationBar: some View {
        if appState.isAuthenticated {
            HStack(spacing: 10) {
                Image(appIconNamed: AppIcon.folder.name)
                    .font(.scaled(15, weight: .semibold))
                    .foregroundStyle(Theme.accent)

                VStack(alignment: .leading, spacing: 2) {
                    Text("115 保存位置")
                        .font(.caption2)
                        .foregroundStyle(Theme.textTertiary)
                    Text(folderLabel)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 6)

                if !savedFolderID.isEmpty {
                    Button("默认") {
                        Haptics.select()
                        savedFolderID = ""
                        savedFolderPath = ""
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.horizontal, 8)
                    .frame(minHeight: 30)
                    .background(Theme.surfaceRaised, in: Capsule())
                }

                Button("更改") {
                    Haptics.select()
                    showFolderPicker = true
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, 10)
                .frame(minHeight: 30)
                .background(Theme.accentWash, in: Capsule())
                .accessibilityIdentifier("magnet.resourceSearch.folder")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                    .strokeBorder(Theme.hairline, lineWidth: 0.5)
            }
        } else {
            DesignNotice(
                symbol: AppIcon.cloudLocked.name,
                text: "在「网盘」页登录 115 后，搜索结果可直接一键保存到 115 网盘；当前可复制磁力链接或直接磁力播放。",
                warning: false
            )
        }
    }

    // MARK: - 粘贴磁力链接识别卡片

    private func detectedLinkCard(_ link: MagnetLink) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if appState.isAuthenticated {
                let status = saveStates[link.infoHash.lowercased()] ?? .idle
                Button {
                    saveLinkDirectly(link)
                } label: {
                    HStack(spacing: 8) {
                        if status == .saving {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(appIconNamed: status == .saved ? AppIcon.cloudReady.name : AppIcon.cloudDownload.name)
                                .font(.scaled(15, weight: .semibold))
                        }
                        Text(saveButtonTitle(status))
                    }
                }
                .buttonStyle(MagnetActionStyle(prominent: status != .saved))
                .disabled(status == .saving || status == .saved)
            }

            MagnetLinkPanel(link: link) { mode in
                playLaunch = MagnetPlaybackRequest(magnet: link.uri, title: link.displayName ?? link.shortHash, mode: mode)
            }
        }
    }

    // MARK: - 初始发现页（历史 + 示例）

    private var landingContent: some View {
        VStack(alignment: .leading, spacing: 22) {
            if !history.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        MagnetSectionHeader(title: "最近搜索")
                        Spacer(minLength: 8)
                        Button {
                            Haptics.select()
                            GeneralMagnetSearchHistory.clear()
                            history = []
                        } label: {
                            HStack(spacing: 4) {
                                Image(appIconNamed: AppIcon.trash.name)
                                    .font(.scaled(12))
                                Text("清空")
                                    .font(.caption)
                            }
                            .foregroundStyle(Theme.textTertiary)
                            .frame(minHeight: 32)
                        }
                        .buttonStyle(.plain)
                    }

                    FlowChipGrid(items: history, id: \.self) { term in
                        Button {
                            Haptics.select()
                            query = term
                            runSearch(term)
                        } label: {
                            Text(term)
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(Theme.textPrimary)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 34)
                                .background(Theme.surface, in: Capsule())
                                .overlay { Capsule().strokeBorder(Theme.hairline, lineWidth: 0.5) }
                        }
                        .buttonStyle(.pressable(scale: 0.96))
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                MagnetSectionHeader(title: "试试这样搜", trailing: "支持中英文关键词")

                FlowChipGrid(items: Self.quickSuggestions, id: \.label) { entry in
                    Button {
                        Haptics.select()
                        query = entry.query
                        category = entry.category
                        runSearch(entry.query)
                    } label: {
                        HStack(spacing: 6) {
                            Image(appIconNamed: icon(for: entry.category).name)
                                .font(.scaled(12, weight: .semibold))
                                .foregroundStyle(Theme.accent)
                            Text(entry.label)
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(Theme.textPrimary)
                        }
                        .padding(.horizontal, 12)
                        .frame(minHeight: 36)
                        .background(Theme.surface, in: Capsule())
                        .overlay { Capsule().strokeBorder(Theme.hairline, lineWidth: 0.5) }
                    }
                    .buttonStyle(.pressable(scale: 0.96))
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("支持聚合检索全网公开磁力源（BT4G · BTDig · Knaben · TorrentsCSV · Nyaa · 动漫花园），找到后点击「保存到 115」即可提交云端离线下载，不占手机存储。")
                    .font(.caption)
                    .foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface.opacity(0.6), in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
        }
        .padding(.top, 4)
    }

    // MARK: - 结果状态栏与多选底栏

    private var resultHeaderRow: some View {
        HStack(spacing: 8) {
            Text("找到 \(results.count) 条磁力资源")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.textSecondary)

            if isRefreshingMore {
                ProgressView()
                    .controlSize(.mini)
                    .tint(Theme.accent)
                Text("聚合更多来源…")
                    .font(.caption)
                    .foregroundStyle(Theme.textTertiary)
            }

            Spacer(minLength: 8)

            if !isRefreshingMore {
                Button {
                    Haptics.select()
                    runSearch(activeQuery, forceRefresh: true)
                } label: {
                    HStack(spacing: 4) {
                        Image(appIconNamed: AppIcon.refresh.name)
                            .font(.scaled(12, weight: .semibold))
                        Text("刷新")
                            .font(.caption.weight(.medium))
                    }
                    .foregroundStyle(Theme.accent)
                    .frame(minHeight: 32)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var batchSelectionBar: some View {
        let count = selectedHashes.count
        let allSelected = !selectableItems.isEmpty && selectableItems.allSatisfy { selectedHashes.contains($0.infoHash) }
        return HStack(spacing: 12) {
            Button {
                Haptics.select()
                if allSelected {
                    selectedHashes.removeAll()
                } else {
                    selectedHashes = Set(selectableItems.prefix(Direct115Client.offlineAddLimit).map(\.infoHash))
                }
            } label: {
                HStack(spacing: 6) {
                    Image(appIconNamed: allSelected ? AppIcon.selected.name : AppIcon.unselected.name)
                        .font(.scaled(16))
                        .foregroundStyle(allSelected ? Theme.accent : Theme.textSecondary)
                    Text(allSelected ? "取消全选" : "全选")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.textPrimary)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer(minLength: 8)

            Button {
                saveSelectedBatch()
            } label: {
                HStack(spacing: 6) {
                    if isBatchSaving {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(appIconNamed: AppIcon.cloudDownload.name)
                            .font(.scaled(14, weight: .semibold))
                    }
                    Text(isBatchSaving ? "正在保存…" : "保存到 115（\(count)）")
                }
                .padding(.horizontal, 16)
            }
            .buttonStyle(MagnetActionStyle(prominent: true))
            .frame(maxWidth: 210)
            .disabled(count == 0 || isBatchSaving)
            .accessibilityIdentifier("magnet.resourceSearch.batchSave")
        }
        .padding(.horizontal, Theme.contentInset)
        .padding(.vertical, 10)
        .background(Theme.surface)
        .overlay(alignment: .top) {
            Rectangle().fill(Theme.hairline).frame(height: 0.5)
        }
    }

    // MARK: - 搜索与 115 保存逻辑

    private func submitSearch() {
        let q = trimmedQuery
        guard !q.isEmpty, detectedLink == nil else { return }
        searchFocused = false
        runSearch(q)
    }

    private func clearQuery() {
        searchTask?.cancel()
        query = ""
        activeQuery = ""
        results = []
        errorMessage = nil
        isLoading = false
        isRefreshingMore = false
        hasSearched = false
        isSelecting = false
        selectedHashes.removeAll()
    }

    private func runSearch(_ keyword: String, forceRefresh: Bool = false) {
        let cleaned = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        searchTask?.cancel()
        searchFocused = false
        activeQuery = cleaned
        hasSearched = true
        isLoading = true
        isRefreshingMore = true
        errorMessage = nil
        results = []
        isSelecting = false
        selectedHashes.removeAll()
        history = GeneralMagnetSearchHistory.record(cleaned)

        let selectedCategory = category
        let selectedSort = sort
        searchTask = Task { @MainActor in
            do {
                let finalItems = try await GeneralMagnetSearchService.shared.search(
                    keyword: cleaned,
                    category: selectedCategory,
                    sort: selectedSort,
                    forceRefresh: forceRefresh
                ) { partial in
                    guard !Task.isCancelled else { return }
                    results = partial
                    if !partial.isEmpty {
                        isLoading = false
                    }
                }
                guard !Task.isCancelled else { return }
                results = finalItems
                isLoading = false
                isRefreshingMore = false
            } catch {
                guard !Task.isCancelled, !(error is CancellationError) else { return }
                if results.isEmpty {
                    errorMessage = error.userMessage
                }
                isLoading = false
                isRefreshingMore = false
            }
        }
    }

    private func toggleSelection(for item: GeneralMagnetItem) {
        guard saveStates[item.infoHash] != .saved else { return }
        Haptics.select()
        if selectedHashes.contains(item.infoHash) {
            selectedHashes.remove(item.infoHash)
        } else if selectedHashes.count < Direct115Client.offlineAddLimit {
            selectedHashes.insert(item.infoHash)
        } else {
            HUD.show("一次最多批量保存 \(Direct115Client.offlineAddLimit) 项", .warning)
        }
    }

    private func saveSingle(_ item: GeneralMagnetItem) {
        guard let client = appState.directClient() else {
            HUD.show("请先在「网盘」页登录 115", .warning)
            return
        }
        guard saveStates[item.infoHash] != .saving else { return }
        Haptics.tap()
        let hash = item.infoHash
        let uri = item.cloudOfflineURI
        let folderID: String? = savedFolderID.isEmpty ? nil : savedFolderID
        saveStates[hash] = .saving

        Task { @MainActor in
            do {
                let userID = try await client.cachedUserID()
                let summary = try await client.addOfflineTasks([uri], userID: userID, folderID: folderID)
                if let failure = summary.failures.first {
                    Haptics.warning()
                    saveStates[hash] = .failed(failure.error.errorDescription ?? "保存失败")
                } else {
                    Haptics.success()
                    saveStates[hash] = .saved
                    HUD.show("已保存到 115 网盘", .success)
                }
            } catch {
                Haptics.warning()
                saveStates[hash] = .failed(error.userMessage)
            }
        }
    }

    private func saveLinkDirectly(_ link: MagnetLink) {
        guard let client = appState.directClient() else {
            HUD.show("请先在「网盘」页登录 115", .warning)
            return
        }
        let hash = link.infoHash.lowercased()
        guard saveStates[hash] != .saving else { return }
        Haptics.tap()
        let folderID: String? = savedFolderID.isEmpty ? nil : savedFolderID
        saveStates[hash] = .saving

        Task { @MainActor in
            do {
                let userID = try await client.cachedUserID()
                let summary = try await client.addOfflineTasks([link.cloudOfflineURI], userID: userID, folderID: folderID)
                if let failure = summary.failures.first {
                    Haptics.warning()
                    saveStates[hash] = .failed(failure.error.errorDescription ?? "保存失败")
                    HUD.show(failure.error.errorDescription ?? "保存失败", .error)
                } else {
                    Haptics.success()
                    saveStates[hash] = .saved
                    HUD.show("已保存到 115 网盘", .success)
                }
            } catch {
                Haptics.warning()
                saveStates[hash] = .failed(error.userMessage)
                HUD.show(error.userMessage, .error)
            }
        }
    }

    private func saveSelectedBatch() {
        guard let client = appState.directClient(), !isBatchSaving else { return }
        let chosen = results.filter { selectedHashes.contains($0.infoHash) }
        guard !chosen.isEmpty else { return }
        Haptics.tap()
        isBatchSaving = true
        let folderID: String? = savedFolderID.isEmpty ? nil : savedFolderID
        let pairs = chosen.map { (hash: $0.infoHash, uri: $0.cloudOfflineURI) }
        for pair in pairs {
            saveStates[pair.hash] = .saving
        }

        Task { @MainActor in
            do {
                let userID = try await client.cachedUserID()
                let summary = try await client.addOfflineTasks(pairs.map(\.uri), userID: userID, folderID: folderID)
                let failedByURI = Dictionary(summary.failures.map { ($0.link, $0.error.errorDescription ?? "保存失败") },
                                             uniquingKeysWith: { first, _ in first })
                for pair in pairs {
                    if let reason = failedByURI[pair.uri] {
                        saveStates[pair.hash] = .failed(reason)
                    } else {
                        saveStates[pair.hash] = .saved
                    }
                }
                isBatchSaving = false
                if summary.failures.isEmpty {
                    Haptics.success()
                    selectedHashes.removeAll()
                    isSelecting = false
                    HUD.show("已保存 \(summary.succeeded) 项到 115 网盘", .success)
                } else {
                    Haptics.warning()
                    selectedHashes = Set(pairs.filter { failedByURI[$0.uri] != nil }.map(\.hash))
                    HUD.show("成功 \(summary.succeeded) 项，\(summary.failures.count) 项失败", .warning)
                }
            } catch {
                isBatchSaving = false
                Haptics.warning()
                for pair in pairs {
                    saveStates[pair.hash] = .failed(error.userMessage)
                }
                HUD.show(error.userMessage, .error)
            }
        }
    }

    private func playItem(_ item: GeneralMagnetItem) {
        Haptics.tap()
        let mode: MagnetPlaybackRequest.Mode = appState.isAuthenticated ? .cloud : .bt
        playLaunch = MagnetPlaybackRequest(magnet: item.magnetURL, title: item.title, mode: mode)
    }

    private func saveButtonTitle(_ status: GeneralMagnetSaveStatus) -> String {
        switch status {
        case .idle: return "一键保存到 115 网盘"
        case .saving: return "正在保存到 115…"
        case .saved: return "已保存到 115 网盘"
        case .failed: return "重试保存到 115"
        }
    }

    private func icon(for category: GeneralMagnetCategory) -> AppIcon {
        switch category {
        case .all: return .sparkles
        case .audio: return .musicNote
        case .video: return .video
        case .anime: return .tv
        case .other: return .archive
        }
    }
}

// MARK: - 单条磁力资源结果卡片

private struct GeneralMagnetResultCard: View {
    let item: GeneralMagnetItem
    let isAuthenticated: Bool
    let saveStatus: GeneralMagnetSaveStatus
    let isSelecting: Bool
    let isSelected: Bool
    let onToggleSelect: () -> Void
    let onSave115: () -> Void
    let onPlay: () -> Void

    @StateObject private var copier = CopyFeedback()

    var body: some View {
        let content = VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 6) {
                if isSelecting {
                    Image(appIconNamed: (saveStatus == .saved || isSelected) ? AppIcon.selected.name : AppIcon.unselected.name)
                        .font(.scaled(18))
                        .foregroundStyle(saveStatus == .saved ? Theme.textTertiary : (isSelected ? Theme.accent : Theme.textSecondary))
                }

                Text(item.category.badgeTitle)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Theme.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Theme.accentWash, in: RoundedRectangle(cornerRadius: Theme.Radius.poster, style: .continuous))

                ForEach(item.qualityBadges, id: \.self) { badge in
                    Text(badge)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Theme.onPrimary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Theme.primaryAction, in: RoundedRectangle(cornerRadius: Theme.Radius.poster, style: .continuous))
                }

                Text(item.sizeDisplay)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)

                Spacer(minLength: 6)

                if let date = item.date {
                    Text(MagnetDates.short(date))
                        .font(.caption)
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                }
            }

            Text(item.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(3)
                .multilineTextAlignment(.leading)

            HStack(spacing: 6) {
                Text(metaLine)
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }

            if case .failed(let reason) = saveStatus {
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(Theme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !isSelecting {
                actionRow
            }
        }
        .padding(14)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .strokeBorder(borderColor, lineWidth: isSelected ? 1.2 : 0.5)
        }

        if isSelecting {
            Button(action: onToggleSelect) { content }
                .buttonStyle(.plain)
        } else {
            content
        }
    }

    private var borderColor: Color {
        if isSelecting && isSelected { return Theme.accent }
        if saveStatus == .saved { return Theme.accent.opacity(0.45) }
        return Theme.hairline
    }

    private var metaLine: String {
        var parts = [item.source]
        if let seeders = item.seeders, seeders > 0 {
            parts.append("\(seeders) 做种")
        }
        let shortHash = item.infoHash.count > 12
            ? "\(item.infoHash.prefix(6))…\(item.infoHash.suffix(6))".uppercased()
            : item.infoHash.uppercased()
        parts.append(shortHash)
        return parts.joined(separator: " · ")
    }

    private var actionRow: some View {
        HStack(spacing: 8) {
            if isAuthenticated {
                Button(action: onSave115) {
                    HStack(spacing: 6) {
                        if saveStatus == .saving {
                            ProgressView()
                                .controlSize(.small)
                                .tint(Theme.onPrimary)
                        } else {
                            Image(appIconNamed: saveStatus == .saved ? AppIcon.cloudReady.name : AppIcon.cloudDownload.name)
                                .font(.scaled(14, weight: .semibold))
                        }
                        Text(saveLabel)
                            .lineLimit(1)
                    }
                }
                .buttonStyle(MagnetActionStyle(prominent: saveStatus != .saved))
                .disabled(saveStatus == .saving || saveStatus == .saved)
                .accessibilityIdentifier("magnet.resourceSearch.save115")

                Button(action: onPlay) {
                    HStack(spacing: 5) {
                        Image(appIconNamed: AppIcon.play.name)
                            .font(.scaled(11))
                        Text("播放")
                            .lineLimit(1)
                    }
                }
                .buttonStyle(MagnetActionStyle(prominent: false))
                .frame(width: 78)
                .accessibilityLabel("播放该磁力资源")
            } else {
                Button(action: onPlay) {
                    HStack(spacing: 6) {
                        Image(appIconNamed: AppIcon.play.name)
                            .font(.scaled(12))
                        Text("磁力播放")
                    }
                }
                .buttonStyle(MagnetActionStyle(prominent: true))
            }

            Button {
                copier.copy(item.magnetURL)
            } label: {
                Image(appIconNamed: copier.isCopied() ? AppIcon.check.name : AppIcon.copy.name)
                    .font(.scaled(14))
                    .foregroundStyle(copier.isCopied() ? Theme.accent : Color.primary)
            }
            .buttonStyle(MagnetActionStyle(prominent: false))
            .frame(width: 48)
            .successPop(copier.isCopied())
            .accessibilityLabel(copier.isCopied() ? "已复制" : "复制磁力链接")
        }
    }

    private var saveLabel: String {
        switch saveStatus {
        case .idle: return "保存到 115"
        case .saving: return "正在保存…"
        case .saved: return "已保存到 115"
        case .failed: return "重试保存"
        }
    }
}

// MARK: - 自动换行标签流布局

private struct FlowChipGrid<Item, ID: Hashable, Content: View>: View {
    let items: [Item]
    let id: KeyPath<Item, ID>
    let spacing: CGFloat
    let content: (Item) -> Content

    init(items: [Item], id: KeyPath<Item, ID>, spacing: CGFloat = 8, @ViewBuilder content: @escaping (Item) -> Content) {
        self.items = items
        self.id = id
        self.spacing = spacing
        self.content = content
    }

    var body: some View {
        FlowChipLayout(spacing: spacing) {
            ForEach(items, id: id) { item in
                content(item)
            }
        }
    }
}

private struct FlowChipLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0

        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
        }
        return CGSize(width: proposal.width ?? x, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
        }
    }
}
