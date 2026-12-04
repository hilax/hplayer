import SwiftUI

/// 115 网盘批量清理：
/// - 通过进度条拖动（1 MB ~ 2 GB，默认 50 MB）或精确输入自定义小文件清理阈值；
/// - 支持同时或单独扫描并清理空文件夹（自动合并嵌套空目录）；
/// - 控制器托管于 `HomeStoreBag`，清理/扫描期间返回上一页或切换标签均不会中断。
struct CloudBatchCleanupView: View {
    var initialFolder: Crumb? = nil
    var onOpenRecycleBin: (() -> Void)? = nil

    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var mediaLibrary: MediaLibraryStore
    @Environment(\.libraryStoreRefs) private var storeRefs

    var body: some View {
        if let shared = storeRefs?.batchCleanup {
            CloudBatchCleanupContent(
                cleanup: shared,
                appState: appState,
                initialFolder: initialFolder,
                onOpenRecycleBin: onOpenRecycleBin
            )
        } else {
            CloudBatchCleanupFallbackHost(
                appState: appState,
                library: mediaLibrary,
                scanner: storeRefs?.scanner,
                initialFolder: initialFolder,
                onOpenRecycleBin: onOpenRecycleBin
            )
        }
    }
}

/// 预览或独立页面测试没有挂载 `HomeStoreBag` 时的兜底宿主。
private struct CloudBatchCleanupFallbackHost: View {
    @StateObject private var cleanup: CloudBatchCleanup
    private let appState: AppState
    private let initialFolder: Crumb?
    private let onOpenRecycleBin: (() -> Void)?

    init(
        appState: AppState,
        library: MediaLibraryStore,
        scanner: CloudLibraryScanner?,
        initialFolder: Crumb?,
        onOpenRecycleBin: (() -> Void)?
    ) {
        self.appState = appState
        self.initialFolder = initialFolder
        self.onOpenRecycleBin = onOpenRecycleBin
        _cleanup = StateObject(wrappedValue: CloudBatchCleanup(
            appState: appState,
            library: library,
            scanner: scanner
        ))
    }

    var body: some View {
        CloudBatchCleanupContent(
            cleanup: cleanup,
            appState: appState,
            initialFolder: initialFolder,
            onOpenRecycleBin: onOpenRecycleBin
        )
    }
}

private struct CloudBatchCleanupContent: View {
    @ObservedObject var cleanup: CloudBatchCleanup
    let appState: AppState
    let initialFolder: Crumb?
    let onOpenRecycleBin: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @AppStorage("hplayer.files.removeFromLibrary") private var removeFromLibrary = false

    @State private var pickingFolder = false
    @State private var confirmingDelete = false
    @State private var showThresholdSheet = false
    @State private var showReviewThreshold = false
    @State private var showInlineManualInput = false
    @State private var lastSliderIndex: Int

    init(
        cleanup: CloudBatchCleanup,
        appState: AppState,
        initialFolder: Crumb?,
        onOpenRecycleBin: (() -> Void)?
    ) {
        self.cleanup = cleanup
        self.appState = appState
        self.initialFolder = initialFolder
        self.onOpenRecycleBin = onOpenRecycleBin
        _lastSliderIndex = State(initialValue: CloudCleanupThreshold.nearestSliderIndex(for: cleanup.thresholdBytes))
    }

    private var canStartScan: Bool {
        appState.isAuthenticated && cleanup.hasAnyCleanupMode
    }

    private var sliderBinding: Binding<Double> {
        Binding(
            get: { Double(CloudCleanupThreshold.nearestSliderIndex(for: cleanup.thresholdBytes)) },
            set: { raw in
                let index = min(max(0, Int(raw.rounded())), CloudCleanupThreshold.maxSliderIndex)
                if index != lastSliderIndex {
                    lastSliderIndex = index
                    Haptics.select()
                }
                cleanup.thresholdBytes = CloudCleanupThreshold.bytes(atSliderIndex: index)
            }
        )
    }

    private var filterBinding: Binding<String> {
        Binding(
            get: { cleanup.filterKind.rawValue },
            set: { next in
                if let kind = CloudCleanupFileFilter(rawValue: next) {
                    cleanup.filterKind = kind
                }
            }
        )
    }

    private var deletionFailureBinding: Binding<Bool> {
        Binding(
            get: { cleanup.deletionFailure != nil },
            set: { if !$0 { cleanup.deletionFailure = nil } }
        )
    }

    private var startButtonTitle: String {
        switch (cleanup.includeSmallFiles, cleanup.includeEmptyFolders) {
        case (true, true):
            return "开始扫描（小于 \(cleanup.thresholdText) + 空文件夹）"
        case (true, false):
            return "开始扫描小于 \(cleanup.thresholdText) 的文件"
        case (false, true):
            return "开始扫描空文件夹"
        case (false, false):
            return "请至少选择一项清理内容"
        }
    }

    var body: some View {
        content
            .background(Theme.pageBackground.ignoresSafeArea())
            .navigationTitle("批量清理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .toolbar { toolbarContent }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if case .review = cleanup.phase {
                    reviewDock
                }
            }
            .navigationDestination(isPresented: $pickingFolder) {
                ScanFolderPicker(
                    onSelectFolders: { targets in cleanup.setScope(targets) },
                    copy: .batchCleanup
                )
                .environmentObject(appState)
            }
            .sheet(isPresented: $confirmingDelete) {
                let chosen = cleanup.visibleSelectedCandidates
                let fileCount = cleanup.visibleSelectedFileCount
                let folderCount = cleanup.visibleSelectedFolderCount
                let summaryParts = CloudBatchCleanup.deletedSummaryText(files: fileCount, folders: folderCount)
                let sizeSuffix = cleanup.visibleSelectedBytes > 0 ? "（共 \(DownloadFormat.bytes(cleanup.visibleSelectedBytes))）" : ""
                DeleteConfirmSheet(
                    files: chosen.map(\.file),
                    libraryVideoCount: cleanup.affectedLibraryVideoCount,
                    removeFromLibrary: $removeFromLibrary,
                    titleOverride: "移入回收站（\(chosen.count) 项）？",
                    explanationOverride: "选中的 \(summaryParts)\(sizeSuffix) 将移入 115 回收站，可在「网盘 › 回收站」中还原。",
                    confirmTitle: "移入 115 回收站"
                ) {
                    cleanup.deleteSelected(removeFromLibrary: removeFromLibrary)
                }
            }
            .sheet(isPresented: $showThresholdSheet) {
                ThresholdSliderSheet(initialBytes: cleanup.thresholdBytes) { newBytes in
                    cleanup.updateThresholdInReview(newBytes)
                    lastSliderIndex = CloudCleanupThreshold.nearestSliderIndex(for: newBytes)
                }
            }
            .alert("批量删除未完全完成", isPresented: deletionFailureBinding) {
                Button("好", role: .cancel) { cleanup.deletionFailure = nil }
            } message: {
                Text(cleanup.deletionFailure ?? "")
            }
            .onAppear {
                cleanup.isViewVisible = true
                cleanup.prepareForOpen(initialFolder: initialFolder)
                lastSliderIndex = CloudCleanupThreshold.nearestSliderIndex(for: cleanup.thresholdBytes)
            }
            .onDisappear {
                // 返回上一页或切标签时不取消任务，让扫描和批量删除在后台持续完成
                cleanup.isViewVisible = false
            }
            .onChange(of: appState.sessionID) { _ in
                cleanup.syncSession()
            }
            .designScreen("cloud-batch-cleanup")
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if case .review = cleanup.phase {
            ToolbarItem(placement: .primaryAction) {
                Button("重新设置") {
                    Haptics.tap()
                    cleanup.resetToConfigure()
                }
                .accessibilityIdentifier("cloud.cleanup.reconfigure")
            }
        }
    }

    // MARK: 阶段分发

    @ViewBuilder
    private var content: some View {
        switch cleanup.phase {
        case .configuring:
            configuringView
        case .scanning:
            scanningView
        case .review:
            reviewView
        case .deleting(let completed, let total):
            deletingView(completed: completed, total: total)
        case .done(let deletedFiles, let deletedFolders, let freedBytes, let removedFromLibrary):
            doneView(
                deletedFiles: deletedFiles,
                deletedFolders: deletedFolders,
                freedBytes: freedBytes,
                removedFromLibrary: removedFromLibrary
            )
        case .failed(let reason, let canResumeScan):
            failedView(reason: reason, canResumeScan: canResumeScan)
        }
    }

    // MARK: 1. 配置阶段

    private var configuringView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xl) {
                ManagementBanner(
                    text: "按大小筛选 115 网盘中的小文件或查找空文件夹，扫描后先展示清单确认，再批量移入 115 回收站。扫描与清理期间返回上一页不会中断。"
                )

                cleanupTargetsSection

                if cleanup.includeSmallFiles {
                    thresholdSliderSection
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                scopeSection

                VStack(alignment: .leading, spacing: Theme.Space.md) {
                    Button {
                        Haptics.tap()
                        cleanup.startScan()
                    } label: {
                        Label(startButtonTitle, icon: .scan)
                    }
                    .buttonStyle(PrimaryActionStyle())
                    .disabled(!canStartScan)
                    .accessibilityIdentifier("cloud.cleanup.start")

                    DesignNotice(
                        symbol: AppIcon.privacy.name,
                        text: "删除操作只会把选中的文件或空文件夹移入 115 回收站，随时可在回收站还原；不会删除所选根目录本身。"
                    )
                }
            }
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Theme.contentInset)
            .padding(.top, Theme.Space.md)
            .padding(.bottom, Theme.Space.section + Theme.Space.sm)
            .animation(Motion.smooth, value: cleanup.includeSmallFiles)
        }
        .scrollIndicators(.hidden)
    }

    private var cleanupTargetsSection: some View {
        SettingsSection(title: "清理项目") {
            SettingRow(
                icon: .file,
                title: "清理小于指定大小的文件",
                subtitle: "筛选普通文件，不会因大小误删非空文件夹"
            ) {
                Toggle("清理小于指定大小的文件", isOn: $cleanup.includeSmallFiles)
                    .labelsHidden()
                    .tint(Theme.accentFill)
                    .accessibilityIdentifier("cloud.cleanup.toggleSmallFiles")
            }

            RowDivider()

            SettingRow(
                icon: .folder,
                title: "清理空文件夹",
                subtitle: "自动识别空目录及嵌套空目录（仅删除最外层）"
            ) {
                Toggle("清理空文件夹", isOn: $cleanup.includeEmptyFolders)
                    .labelsHidden()
                    .tint(Theme.accentFill)
                    .accessibilityIdentifier("cloud.cleanup.toggleEmptyFolders")
            }
        }
    }

    private var thresholdSliderSection: some View {
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            GroupLabel(title: "清理大小阈值")
            VStack(alignment: .leading, spacing: Theme.Space.md) {
                HStack(alignment: .center, spacing: Theme.Space.sm) {
                    VStack(alignment: .leading, spacing: Theme.Space.hair) {
                        Text("清理小于")
                            .font(Theme.Typo.row.weight(.medium))
                            .foregroundStyle(Theme.textPrimary)
                        Text("拖动进度条调整大小上限")
                            .font(Theme.Typo.caption)
                            .foregroundStyle(Theme.textTertiary)
                    }
                    Spacer(minLength: Theme.Space.sm)
                    Text(cleanup.thresholdText)
                        .font(Theme.Typo.detailTitle.monospacedDigit())
                        .foregroundStyle(Theme.accent)
                        .accessibilityIdentifier("cloud.cleanup.thresholdValue")
                    Button {
                        Haptics.tap()
                        withAnimation(Motion.snappy) { showInlineManualInput.toggle() }
                    } label: {
                        Text(showInlineManualInput ? "收起输入" : "精确输入")
                            .font(Theme.Typo.caption.weight(.medium))
                            .foregroundStyle(showInlineManualInput ? Theme.accent : Theme.textSecondary)
                            .padding(.horizontal, Theme.Space.sm + 2)
                            .frame(minHeight: 28)
                            .background(Theme.surfaceRaised, in: Capsule())
                            .contentShape(VerticalHitArea(extra: 8))
                    }
                    .buttonStyle(.pressable(scale: 0.95))
                    .accessibilityIdentifier("cloud.cleanup.manualInput")
                }

                ThresholdSliderControl(
                    value: sliderBinding,
                    currentBytes: cleanup.thresholdBytes,
                    sliderIdentifier: "cloud.cleanup.slider",
                    tickIdentifierPrefix: "cloud.cleanup.tick"
                ) { chosenIndex in
                    lastSliderIndex = chosenIndex
                    cleanup.thresholdBytes = CloudCleanupThreshold.bytes(atSliderIndex: chosenIndex)
                }

                if showInlineManualInput {
                    ManualThresholdInlineEditor(initialBytes: cleanup.thresholdBytes) { newBytes in
                        cleanup.thresholdBytes = newBytes
                        lastSliderIndex = CloudCleanupThreshold.nearestSliderIndex(for: newBytes)
                        withAnimation(Motion.snappy) { showInlineManualInput = false }
                    }
                    .padding(.top, Theme.Space.xs)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .padding(Theme.Space.lg)
            .surfaceCard()
        }
    }

    private var scopeSection: some View {
        SettingsSection(
            title: "扫描范围",
            footnote: "默认扫描整个 115 网盘；文件很多时可改为指定一个或多个文件夹，速度更快。"
        ) {
            Button {
                Haptics.select()
                cleanup.setScope([])
            } label: {
                HStack(spacing: 14) {
                    RowIcon(icon: .cloud, tint: Theme.textPrimary)
                    VStack(alignment: .leading, spacing: Theme.Space.xs) {
                        Text("整个网盘")
                            .font(Theme.Typo.row)
                            .foregroundStyle(Theme.textPrimary)
                        Text("扫描 115 根目录及全部子文件夹")
                            .font(Theme.Typo.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    Spacer(minLength: Theme.Space.sm)
                    CheckBadge(selected: cleanup.isWholeDrive, size: 22)
                }
                .padding(.horizontal, Theme.Space.lg)
                .padding(.vertical, Theme.Space.md)
                .frame(minHeight: 54)
                .contentShape(Rectangle())
            }
            .buttonStyle(.pressable(scale: 0.985))
            .accessibilityIdentifier("cloud.cleanup.scopeAll")

            RowDivider()

            Button {
                Haptics.tap()
                pickingFolder = true
            } label: {
                LibraryActionRow(
                    symbol: AppIcon.folder.name,
                    title: "指定文件夹",
                    subtitle: cleanup.isWholeDrive ? "可选择一个或多个目录" : "点按重新选择目录",
                    value: cleanup.isWholeDrive ? "未指定" : cleanup.scopeLabel,
                    valueHighlighted: !cleanup.isWholeDrive
                )
            }
            .buttonStyle(.pressable(scale: 0.985))
            .accessibilityIdentifier("cloud.cleanup.scopeFolder")
        }
    }

    // MARK: 2. 扫描进度

    private var scanningView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xl) {
                VStack(alignment: .leading, spacing: Theme.Space.lg) {
                    HStack(spacing: Theme.Space.md) {
                        ProgressView()
                            .tint(Theme.accent)
                        VStack(alignment: .leading, spacing: Theme.Space.xs) {
                            Text("正在扫描「\(cleanup.scopeLabel)」")
                                .font(Theme.Typo.headline)
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                            Text(cleanup.currentFolderName.isEmpty ? "准备读取目录…" : "当前目录：\(cleanup.currentFolderName)")
                                .font(Theme.Typo.caption)
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(1)
                        }
                    }

                    ThinProgressBar(fraction: scanProgressFraction)

                    HStack(spacing: 0) {
                        metricColumn(
                            title: "已读文件夹",
                            value: "\(cleanup.scannedFolders)/\(max(cleanup.discoveredFolders, 1))",
                            highlighted: false
                        )
                        Rectangle()
                            .fill(Theme.hairline)
                            .frame(width: Theme.Stroke.hairline, height: 32)
                        metricColumn(
                            title: "已扫文件",
                            value: "\(cleanup.totalScannedFiles)",
                            highlighted: false
                        )
                        Rectangle()
                            .fill(Theme.hairline)
                            .frame(width: Theme.Stroke.hairline, height: 32)
                        if cleanup.includeSmallFiles && cleanup.includeEmptyFolders {
                            metricColumn(
                                title: "待清理项",
                                value: "\(cleanup.liveMatchedFileCount + cleanup.liveMatchedEmptyFolderCount)",
                                highlighted: (cleanup.liveMatchedFileCount + cleanup.liveMatchedEmptyFolderCount) > 0
                            )
                        } else if cleanup.includeEmptyFolders {
                            metricColumn(
                                title: "空文件夹",
                                value: "\(cleanup.liveMatchedEmptyFolderCount)",
                                highlighted: cleanup.liveMatchedEmptyFolderCount > 0
                            )
                        } else {
                            metricColumn(
                                title: "小于 \(cleanup.thresholdText)",
                                value: "\(cleanup.liveMatchedFileCount)",
                                highlighted: cleanup.liveMatchedFileCount > 0
                            )
                        }
                    }

                    if cleanup.includeSmallFiles && cleanup.liveMatchedFileCount > 0 {
                        Text("已发现 \(cleanup.liveMatchedFileCount) 个小文件，可清理约 \(DownloadFormat.bytes(cleanup.liveMatchedBytes))")
                            .font(Theme.Typo.meta.monospacedDigit())
                            .foregroundStyle(Theme.textSecondary)
                    } else if cleanup.includeEmptyFolders && cleanup.liveMatchedEmptyFolderCount > 0 {
                        Text("已发现 \(cleanup.liveMatchedEmptyFolderCount) 个空文件夹")
                            .font(Theme.Typo.meta.monospacedDigit())
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                .padding(Theme.Space.lg)
                .surfaceCard()
                .accessibilityIdentifier("cloud.cleanup.progress")

                DesignNotice(
                    symbol: AppIcon.info.name,
                    text: "返回上一页或切换其他页面不会中断扫描，任务将在后台继续并在完成后通知你。"
                )

                VStack(spacing: Theme.Space.md) {
                    if cleanup.totalScannedFiles > 0 || cleanup.liveMatchedEmptyFolderCount > 0 {
                        Button("停止并查看已扫结果") {
                            Haptics.tap()
                            cleanup.stopScan(showPartialResults: true)
                        }
                        .buttonStyle(PrimaryActionStyle())
                        .accessibilityIdentifier("cloud.cleanup.stopAndReview")
                    }

                    Button("取消扫描") {
                        Haptics.tap()
                        cleanup.stopScan(showPartialResults: false)
                    }
                    .buttonStyle(SecondaryActionStyle())
                    .accessibilityIdentifier("cloud.cleanup.cancelScan")
                }
            }
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Theme.contentInset)
            .padding(.top, Theme.Space.lg)
            .padding(.bottom, Theme.Space.section)
        }
        .scrollIndicators(.hidden)
    }

    private var scanProgressFraction: Double {
        let total = max(cleanup.discoveredFolders, 1)
        return min(Double(cleanup.scannedFolders) / Double(total), 1)
    }

    private func metricColumn(title: String, value: String, highlighted: Bool) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Text(value)
                .font(Theme.Typo.headline.monospacedDigit())
                .foregroundStyle(highlighted ? Theme.accent : Theme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(title)
                .font(Theme.Typo.caption)
                .foregroundStyle(Theme.textTertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Theme.Space.sm)
    }

    // MARK: 3. 结果清单

    private var reviewView: some View {
        let counts = cleanup.countsByKind
        let visible = cleanup.visibleCandidates
        return VStack(spacing: 0) {
            reviewHeader(counts: counts)

            if counts.all == 0 {
                emptyReviewState
            } else if visible.isEmpty {
                EmptyStateView(
                    icon: AppIcon.file.name,
                    title: "当前分类下没有匹配项",
                    message: "切换到「全部」或调整大小阈值查看其他待清理项。",
                    actionTitle: "查看全部",
                    action: { cleanup.filterKind = .all }
                )
            } else {
                List {
                    ForEach(visible) { item in
                        candidateRow(item)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
    }

    @ViewBuilder
    private var emptyReviewState: some View {
        if cleanup.includeSmallFiles && !cleanup.includeEmptyFolders {
            EmptyStateView(
                icon: AppIcon.success.name,
                title: "没有找到小于 \(cleanup.thresholdText) 的文件",
                message: "在「\(cleanup.scopeLabel)」共扫描了 \(cleanup.totalScannedFiles) 个文件，均不小于 \(cleanup.thresholdText)。可以拖动进度条调大阈值立即重新筛选，无需重复扫描。",
                actionTitle: "调整大小阈值",
                action: { showThresholdSheet = true }
            )
        } else if !cleanup.includeSmallFiles && cleanup.includeEmptyFolders {
            EmptyStateView(
                icon: AppIcon.success.name,
                title: "没有发现空文件夹",
                message: "「\(cleanup.scopeLabel)」已扫描 \(cleanup.scannedFolders) 个目录，均包含文件。",
                actionTitle: "返回设置",
                action: { cleanup.resetToConfigure() }
            )
        } else {
            EmptyStateView(
                icon: AppIcon.success.name,
                title: "没有找到需要清理的项目",
                message: "在「\(cleanup.scopeLabel)」未发现小于 \(cleanup.thresholdText) 的文件或空文件夹。可调大大小阈值即时重新筛选。",
                actionTitle: "调整大小阈值",
                action: { showThresholdSheet = true }
            )
        }
    }

    private func reviewHeader(counts: (all: Int, nonVideo: Int, video: Int, emptyFolders: Int)) -> some View {
        let smallFileTotal = counts.nonVideo + counts.video
        let titleText: String = {
            switch (cleanup.includeSmallFiles, cleanup.includeEmptyFolders) {
            case (true, true):
                return "共 \(counts.all) 项 · \(smallFileTotal) 个文件，\(counts.emptyFolders) 个空目录"
            case (true, false):
                return "小于 \(cleanup.thresholdText) · 共 \(smallFileTotal) 个文件"
            case (false, true):
                return "共发现 \(counts.emptyFolders) 个空文件夹"
            case (false, false):
                return "共 0 项"
            }
        }()

        let subtitleText: String = {
            if cleanup.includeSmallFiles && smallFileTotal > 0 {
                return "\(cleanup.scopeLabel) · 可释放约 \(DownloadFormat.bytes(cleanup.liveMatchedBytes))"
            }
            return "\(cleanup.scopeLabel) · 已扫 \(cleanup.scannedFolders) 个目录"
        }()

        return VStack(spacing: Theme.Space.md) {
            HStack(spacing: Theme.Space.md) {
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    Text(titleText)
                        .font(Theme.Typo.row.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    Text(subtitleText)
                        .font(Theme.Typo.caption.monospacedDigit())
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: Theme.Space.sm)
                if cleanup.includeSmallFiles {
                    Button {
                        Haptics.tap()
                        withAnimation(Motion.snappy) { showReviewThreshold.toggle() }
                    } label: {
                        HStack(spacing: Theme.Space.xs) {
                            Image(icon: .tune)
                                .font(.scaled(13, weight: Theme.iconWeight))
                            Text(showReviewThreshold ? "收起阈值" : "改阈值")
                                .font(Theme.Typo.caption.weight(.semibold))
                        }
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, Theme.Space.md)
                        .frame(minHeight: 32)
                        .background(Theme.tileTint, in: Capsule())
                        .contentShape(VerticalHitArea(extra: 6))
                    }
                    .buttonStyle(.pressable(scale: 0.95))
                    .accessibilityIdentifier("cloud.cleanup.editThreshold")
                }
            }
            .padding(Theme.Space.md)
            .surfaceCard()

            if showReviewThreshold && cleanup.includeSmallFiles {
                ReviewInlineThresholdCard(initialBytes: cleanup.thresholdBytes) { newBytes in
                    cleanup.updateThresholdInReview(newBytes)
                    lastSliderIndex = CloudCleanupThreshold.nearestSliderIndex(for: newBytes)
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if cleanup.hiddenEmptyFolderCount > 0 {
                HStack(spacing: Theme.Space.sm) {
                    Image(icon: .folder)
                        .font(.scaled(15, weight: Theme.iconWeight))
                        .foregroundStyle(Theme.accent)
                    Text("同时发现 \(cleanup.hiddenEmptyFolderCount) 个空文件夹")
                        .font(Theme.Typo.meta)
                        .foregroundStyle(Theme.textSecondary)
                    Spacer(minLength: Theme.Space.xs)
                    Button("一并查看") {
                        Haptics.select()
                        cleanup.revealDiscoveredEmptyFolders()
                    }
                    .font(Theme.Typo.caption.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .accessibilityIdentifier("cloud.cleanup.revealEmptyFolders")
                }
                .padding(.horizontal, Theme.Space.md)
                .padding(.vertical, Theme.Space.sm + 2)
                .surfaceCard()
            }

            if counts.all > 0 {
                if cleanup.includeSmallFiles {
                    let segments: [CountSegment] = {
                        var list = [
                            CountSegment(id: CloudCleanupFileFilter.all.rawValue, title: "全部", count: counts.all),
                            CountSegment(id: CloudCleanupFileFilter.nonVideo.rawValue, title: "非视频", count: counts.nonVideo),
                            CountSegment(id: CloudCleanupFileFilter.video.rawValue, title: "视频", count: counts.video),
                        ]
                        if cleanup.includeEmptyFolders {
                            list.append(CountSegment(
                                id: CloudCleanupFileFilter.emptyFolder.rawValue,
                                title: "空目录",
                                count: counts.emptyFolders
                            ))
                        }
                        return list
                    }()
                    CountSegmentedControl(
                        segments: segments,
                        selection: filterBinding,
                        identifierPrefix: "cloud.cleanup.filter"
                    )
                }

                HStack {
                    Menu {
                        ForEach(CloudCleanupSort.allCases) { option in
                            Button {
                                cleanup.sortOrder = option
                            } label: {
                                if cleanup.sortOrder == option {
                                    Label(option.title, icon: .check)
                                } else {
                                    Text(option.title)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: Theme.Space.xs) {
                            Image(icon: .sort)
                                .font(.scaled(13, weight: Theme.iconWeight))
                            Text(cleanup.sortOrder.title)
                                .font(Theme.Typo.meta.weight(.medium))
                        }
                        .foregroundStyle(Theme.textSecondary)
                        .frame(minHeight: 32)
                        .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("cloud.cleanup.sort")

                    Spacer(minLength: Theme.Space.sm)

                    Button(cleanup.allVisibleSelected ? "取消全选" : "全选") {
                        Haptics.select()
                        cleanup.toggleSelectAllVisible()
                    }
                    .font(Theme.Typo.meta.weight(.medium))
                    .foregroundStyle(Theme.accent)
                    .frame(minHeight: 32)
                    .disabled(cleanup.visibleCandidates.isEmpty)
                    .accessibilityIdentifier("cloud.cleanup.selectAll")
                }
            }
        }
        .padding(.horizontal, Theme.contentInset)
        .padding(.top, Theme.Space.sm)
        .padding(.bottom, Theme.Space.xs)
    }

    private func candidateRow(_ item: CloudCleanupCandidate) -> some View {
        let selected = cleanup.selectedIDs.contains(item.id)
        let rowIcon: AppIcon = item.isEmptyFolder ? .folder : (item.file.isVideo ? .video : .file)
        return Button {
            Haptics.select()
            cleanup.toggleSelection(item.id)
        } label: {
            HStack(spacing: Theme.Space.md) {
                CheckBadge(selected: selected, size: 22)
                Image(icon: rowIcon)
                    .font(.scaled(18, weight: Theme.iconWeight))
                    .foregroundStyle(item.isEmptyFolder ? Theme.accent : Theme.textSecondary)
                    .frame(width: 40, height: 40)
                    .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                            .strokeBorder(Theme.hairline, lineWidth: Theme.Stroke.hairline)
                    }
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    Text(item.file.name)
                        .font(Theme.Typo.row.weight(.medium))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    HStack(spacing: Theme.Space.sm) {
                        Text(item.sizeText)
                            .font(Theme.Typo.caption.weight(.medium).monospacedDigit())
                            .foregroundStyle(Theme.accent)
                            .lineLimit(1)
                        Text(item.folderPath)
                            .font(Theme.Typo.caption)
                            .foregroundStyle(Theme.textTertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("cloud.cleanup.row.\(item.id)")
        .listRowBackground(selected ? Theme.tileTint : Color.clear)
        .listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(
            top: Theme.Space.sm,
            leading: Theme.contentInset,
            bottom: Theme.Space.sm,
            trailing: Theme.contentInset
        ))
    }

    @ViewBuilder
    private var reviewDock: some View {
        let selected = cleanup.visibleSelectedCandidates
        if !cleanup.visibleCandidates.isEmpty {
            let summaryText: String = {
                guard !selected.isEmpty else { return "勾选要移入 115 回收站的项目" }
                let itemsText = CloudBatchCleanup.deletedSummaryText(
                    files: cleanup.visibleSelectedFileCount,
                    folders: cleanup.visibleSelectedFolderCount
                )
                if cleanup.visibleSelectedBytes > 0 {
                    return "已选 \(itemsText) · 共 \(DownloadFormat.bytes(cleanup.visibleSelectedBytes))"
                }
                return "已选 \(itemsText)"
            }()
            VStack(spacing: Theme.Space.sm) {
                Text(summaryText)
                    .font(Theme.Typo.caption.monospacedDigit())
                    .foregroundStyle(Theme.textSecondary)
                    .accessibilityIdentifier("cloud.cleanup.dock.summary")

                Button {
                    Haptics.tap()
                    confirmingDelete = true
                } label: {
                    Label(
                        selected.isEmpty ? "移入回收站" : "移入回收站（\(selected.count)）",
                        icon: .trash
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(DestructiveActionStyle())
                .disabled(selected.isEmpty)
                .accessibilityIdentifier("cloud.cleanup.delete")
            }
            .padding(Theme.Space.md)
            .floatingSurface(cornerRadius: Theme.Radius.sheet)
            .padding(.horizontal, Theme.Space.md)
            .padding(.bottom, Theme.Space.sm)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("cloud.cleanup.dock")
        }
    }

    // MARK: 4. 删除进度

    private func deletingView(completed: Int, total: Int) -> some View {
        let fraction = total > 0 ? Double(completed) / Double(total) : 0
        return ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.lg) {
                VStack(alignment: .leading, spacing: Theme.Space.md) {
                    HStack(spacing: Theme.Space.md) {
                        ProgressView()
                            .tint(Theme.accent)
                        Text("正在移入 115 回收站")
                            .font(Theme.Typo.headline)
                            .foregroundStyle(Theme.textPrimary)
                    }
                    ThinProgressBar(fraction: fraction)
                    Text("已完成 \(completed) / \(total) 项")
                        .font(Theme.Typo.meta.monospacedDigit())
                        .foregroundStyle(Theme.textSecondary)
                }
                .padding(Theme.Space.lg)
                .surfaceCard()

                DesignNotice(text: "返回上一页或切换其他页面不会中断清理，大批量项目会按每批 100 项在后台自动处理，完成后会弹出提示。")
            }
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Theme.contentInset)
            .padding(.top, Theme.Space.lg)
        }
        .scrollIndicators(.hidden)
    }

    // MARK: 5. 完成

    private func doneView(
        deletedFiles: Int,
        deletedFolders: Int,
        freedBytes: Int64,
        removedFromLibrary: Int
    ) -> some View {
        let deletedText = CloudBatchCleanup.deletedSummaryText(files: deletedFiles, folders: deletedFolders)
        let sizeClause = freedBytes > 0 ? "（共释放约 \(DownloadFormat.bytes(freedBytes))）" : ""
        let detail: String = {
            var lines = [
                "已将 \(deletedText)\(sizeClause) 移入 115 回收站，如需找回可随时在回收站还原。"
            ]
            if removedFromLibrary > 0 {
                lines.append("同时已从 HPlayer 资料库移除 \(removedFromLibrary) 个视频记录。")
            }
            return lines.joined(separator: "\n")
        }()
        return ScrollView {
            VStack(spacing: Theme.Space.lg) {
                VStack(spacing: Theme.Space.md) {
                    EmptyStateMark(icon: AppIcon.success.name)
                    Text("清理完成")
                        .font(Theme.Typo.detailTitle)
                        .foregroundStyle(Theme.textPrimary)
                    Text(detail)
                        .font(Theme.Typo.meta)
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(Theme.Space.xl)
                .frame(maxWidth: .infinity)
                .surfaceCard()

                VStack(spacing: Theme.Space.md) {
                    if cleanup.hiddenEmptyFolderCount > 0 {
                        Button {
                            Haptics.tap()
                            cleanup.revealDiscoveredEmptyFolders()
                            cleanup.returnToReview()
                        } label: {
                            Label("顺便清理 \(cleanup.hiddenEmptyFolderCount) 个空文件夹", icon: .folder)
                        }
                        .buttonStyle(PrimaryActionStyle())
                        .accessibilityIdentifier("cloud.cleanup.cleanNewlyEmpty")
                    } else if cleanup.hasRemainingUnderThreshold {
                        Button("继续查看剩余待清理项") {
                            Haptics.tap()
                            cleanup.returnToReview()
                        }
                        .buttonStyle(PrimaryActionStyle())
                        .accessibilityIdentifier("cloud.cleanup.continueReview")
                    }

                    if let onOpenRecycleBin {
                        Button {
                            Haptics.tap()
                            onOpenRecycleBin()
                        } label: {
                            Label("前往 115 回收站", icon: .recycleBin)
                        }
                        .buttonStyle(SecondaryActionStyle())
                        .accessibilityIdentifier("cloud.cleanup.openRecycleBin")
                    }

                    let hasPrimaryAbove = cleanup.hiddenEmptyFolderCount > 0 || cleanup.hasRemainingUnderThreshold
                    Button("完成") {
                        cleanup.resetToConfigure()
                        dismiss()
                    }
                    .buttonStyle(
                        ActionButtonStyle(
                            kind: hasPrimaryAbove ? .secondary : .primary,
                            minHeight: hasPrimaryAbove ? 46 : 48
                        )
                    )
                    .accessibilityIdentifier("cloud.cleanup.done")
                }
            }
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Theme.contentInset)
            .padding(.top, Theme.Space.xl)
        }
        .scrollIndicators(.hidden)
    }

    // MARK: 6. 失败

    private func failedView(reason: String, canResumeScan: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.lg) {
                DesignNotice(symbol: AppIcon.alert.name, text: reason, warning: true)
                    .padding(Theme.Space.lg)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .surfaceCard()

                VStack(spacing: Theme.Space.md) {
                    if canResumeScan {
                        Button {
                            Haptics.tap()
                            cleanup.resumeScan()
                        } label: {
                            Label("继续扫描", icon: .refresh)
                        }
                        .buttonStyle(PrimaryActionStyle())
                        .accessibilityIdentifier("cloud.cleanup.resume")
                    }

                    if !cleanup.allScannedFiles.isEmpty || !cleanup.emptyFolderCandidates.isEmpty {
                        Button("查看已扫到的结果") {
                            Haptics.tap()
                            cleanup.stopScan(showPartialResults: true)
                        }
                        .buttonStyle(SecondaryActionStyle())
                    }

                    Button("返回设置") {
                        Haptics.tap()
                        cleanup.resetToConfigure()
                    }
                    .buttonStyle(SecondaryActionStyle())
                }
            }
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Theme.contentInset)
            .padding(.top, Theme.Space.lg)
        }
        .scrollIndicators(.hidden)
    }
}

// MARK: - 大小阈值拖动进度条控件

private struct ThresholdSliderControl: View {
    @Binding var value: Double
    let currentBytes: Int64
    let sliderIdentifier: String
    let tickIdentifierPrefix: String
    let onSelectTick: (Int) -> Void

    var body: some View {
        VStack(spacing: Theme.Space.sm) {
            Slider(
                value: $value,
                in: 0...Double(CloudCleanupThreshold.maxSliderIndex),
                step: 1
            )
            .tint(Theme.accentFill)
            .accessibilityLabel("清理大小阈值")
            .accessibilityValue(CloudCleanupThreshold.formatted(currentBytes))
            .accessibilityIdentifier(sliderIdentifier)

            HStack(spacing: 0) {
                ForEach(Array(CloudCleanupThreshold.sliderTickIndices.enumerated()), id: \.offset) { position, tickIndex in
                    if position > 0 { Spacer(minLength: 0) }
                    let tickBytes = CloudCleanupThreshold.bytes(atSliderIndex: tickIndex)
                    let active = currentBytes == tickBytes
                    Button {
                        Haptics.select()
                        onSelectTick(tickIndex)
                    } label: {
                        Text(CloudCleanupThreshold.label(atSliderIndex: tickIndex))
                            .font(Theme.Typo.caption.weight(active ? .semibold : .regular).monospacedDigit())
                            .foregroundStyle(active ? Theme.accent : Theme.textTertiary)
                            .padding(.vertical, Theme.Space.xs)
                            .contentShape(VerticalHitArea(extra: 8))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("\(tickIdentifierPrefix).\(CloudCleanupThreshold.sliderStopsMB[tickIndex])")
                }
            }
        }
    }
}

// MARK: - 阈值调节：内联卡片 & 单层半屏（内置精确输入，消除嵌套 Sheet）

private enum ThresholdInputMode: String, CaseIterable, Identifiable {
    case slider, manual
    var id: String { rawValue }
    var title: String { self == .slider ? "滑块" : "精确输入" }
}

private struct ReviewInlineThresholdCard: View {
    let initialBytes: Int64
    let onApply: (Int64) -> Void

    @State private var mode: ThresholdInputMode = .slider
    @State private var thresholdBytes: Int64
    @State private var lastIndex: Int

    init(initialBytes: Int64, onApply: @escaping (Int64) -> Void) {
        self.initialBytes = initialBytes
        self.onApply = onApply
        _thresholdBytes = State(initialValue: initialBytes)
        _lastIndex = State(initialValue: CloudCleanupThreshold.nearestSliderIndex(for: initialBytes))
    }

    private var sliderBinding: Binding<Double> {
        Binding(
            get: { Double(CloudCleanupThreshold.nearestSliderIndex(for: thresholdBytes)) },
            set: { raw in
                let index = min(max(0, Int(raw.rounded())), CloudCleanupThreshold.maxSliderIndex)
                if index != lastIndex {
                    lastIndex = index
                    Haptics.select()
                }
                let updated = CloudCleanupThreshold.bytes(atSliderIndex: index)
                thresholdBytes = updated
                onApply(updated)
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.md) {
            HStack(spacing: Theme.Space.sm) {
                Picker("调节方式", selection: $mode) {
                    ForEach(ThresholdInputMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 168)
                Spacer(minLength: Theme.Space.sm)
                Text(CloudCleanupThreshold.formatted(thresholdBytes))
                    .font(Theme.Typo.headline.monospacedDigit())
                    .foregroundStyle(Theme.accent)
            }

            if mode == .slider {
                ThresholdSliderControl(
                    value: sliderBinding,
                    currentBytes: thresholdBytes,
                    sliderIdentifier: "cloud.cleanup.sheet.slider",
                    tickIdentifierPrefix: "cloud.cleanup.sheet.tick"
                ) { index in
                    lastIndex = index
                    let updated = CloudCleanupThreshold.bytes(atSliderIndex: index)
                    thresholdBytes = updated
                    onApply(updated)
                }
            } else {
                ManualThresholdInlineEditor(initialBytes: thresholdBytes) { newBytes in
                    thresholdBytes = newBytes
                    lastIndex = CloudCleanupThreshold.nearestSliderIndex(for: newBytes)
                    onApply(newBytes)
                }
            }
        }
        .padding(Theme.Space.md)
        .surfaceCard()
        .onChange(of: initialBytes) { next in
            if next != thresholdBytes {
                thresholdBytes = next
                lastIndex = CloudCleanupThreshold.nearestSliderIndex(for: next)
            }
        }
    }
}

/// 空结果页保留的单层半屏阈值调节面板（内置「滑块 / 精确输入」切换，不再叠第二层 Sheet）。
private struct ThresholdSliderSheet: View {
    let onApply: (Int64) -> Void

    @State private var mode: ThresholdInputMode = .slider
    @State private var thresholdBytes: Int64
    @State private var lastIndex: Int
    @Environment(\.dismiss) private var dismiss

    init(initialBytes: Int64, onApply: @escaping (Int64) -> Void) {
        self.onApply = onApply
        _thresholdBytes = State(initialValue: initialBytes)
        _lastIndex = State(initialValue: CloudCleanupThreshold.nearestSliderIndex(for: initialBytes))
    }

    private var sliderBinding: Binding<Double> {
        Binding(
            get: { Double(CloudCleanupThreshold.nearestSliderIndex(for: thresholdBytes)) },
            set: { raw in
                let index = min(max(0, Int(raw.rounded())), CloudCleanupThreshold.maxSliderIndex)
                if index != lastIndex {
                    lastIndex = index
                    Haptics.select()
                }
                thresholdBytes = CloudCleanupThreshold.bytes(atSliderIndex: index)
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.lg) {
            HStack {
                Text("调整文件大小阈值")
                    .font(Theme.Typo.headline)
                    .foregroundStyle(Theme.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                SheetCloseButton()
            }

            Picker("调节方式", selection: $mode) {
                ForEach(ThresholdInputMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)

            if mode == .slider {
                HStack(alignment: .firstTextBaseline) {
                    Text("清理小于")
                        .font(Theme.Typo.row)
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Text(CloudCleanupThreshold.formatted(thresholdBytes))
                        .font(Theme.Typo.detailTitle.monospacedDigit())
                        .foregroundStyle(Theme.accent)
                }

                ThresholdSliderControl(
                    value: sliderBinding,
                    currentBytes: thresholdBytes,
                    sliderIdentifier: "cloud.cleanup.sheet.slider",
                    tickIdentifierPrefix: "cloud.cleanup.sheet.tick"
                ) { index in
                    lastIndex = index
                    thresholdBytes = CloudCleanupThreshold.bytes(atSliderIndex: index)
                }

                Button {
                    Haptics.tap()
                    dismiss()
                    onApply(thresholdBytes)
                } label: {
                    Text("筛选小于 \(CloudCleanupThreshold.formatted(thresholdBytes)) 的文件")
                }
                .buttonStyle(PrimaryActionStyle())
                .accessibilityIdentifier("cloud.cleanup.sheet.apply")
            } else {
                ManualThresholdInlineEditor(initialBytes: thresholdBytes, autoFocus: true) { newBytes in
                    thresholdBytes = newBytes
                    lastIndex = CloudCleanupThreshold.nearestSliderIndex(for: newBytes)
                    dismiss()
                    onApply(newBytes)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.Space.lg)
        .padding(.top, Theme.Space.lg)
        .background(Theme.surface.ignoresSafeArea())
        .designSheet()
        .presentationDetents([.medium])
    }
}

// MARK: - 内联精确数值输入行（用于 KB 或超大自定义值，替代独立 Sheet）

private struct ManualThresholdInlineEditor: View {
    var autoFocus = false
    let onApply: (Int64) -> Void

    @State private var text: String
    @State private var unit: CloudCleanupSizeUnit
    @FocusState private var focused: Bool

    init(initialBytes: Int64, autoFocus: Bool = false, onApply: @escaping (Int64) -> Void) {
        self.autoFocus = autoFocus
        self.onApply = onApply
        let decomposed = CloudCleanupThreshold.decompose(initialBytes)
        _text = State(initialValue: decomposed.text)
        _unit = State(initialValue: decomposed.unit)
    }

    private var parsedBytes: Int64? {
        CloudCleanupThreshold.parse(text, unit: unit)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            HStack(spacing: Theme.Space.sm) {
                TextField(
                    "50",
                    text: $text,
                    prompt: Text("输入数值").foregroundColor(Theme.textMuted)
                )
                .keyboardType(.decimalPad)
                .focused($focused)
                .font(Theme.Typo.body.monospacedDigit())
                .foregroundStyle(Theme.textPrimary)
                .tint(Theme.accent)
                .padding(.horizontal, Theme.Space.md)
                .frame(minHeight: 44)
                .fieldChrome(focused: focused, enabled: true)
                .accessibilityIdentifier("cloud.cleanup.manual.input")

                HStack(spacing: 2) {
                    ForEach(CloudCleanupSizeUnit.allCases) { item in
                        let selected = unit == item
                        Button {
                            Haptics.select()
                            unit = item
                        } label: {
                            Text(item.rawValue)
                                .font(Theme.Typo.meta.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? Theme.textPrimary : Theme.textSecondary)
                                .frame(minWidth: 40, minHeight: 36)
                                .background(
                                    selected ? Theme.surfaceHigh : Color.clear,
                                    in: RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("cloud.cleanup.manual.unit.\(item.rawValue)")
                    }
                }
                .padding(3)
                .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
            }

            if parsedBytes == nil {
                Text("请输入大于 0 的数字（支持 KB / MB / GB）")
                    .font(Theme.Typo.caption)
                    .foregroundStyle(Theme.warning)
            }

            Button {
                guard let bytes = parsedBytes else { return }
                Haptics.tap()
                focused = false
                onApply(bytes)
            } label: {
                Text(parsedBytes.map { "设为小于 \(CloudCleanupThreshold.formatted($0))" } ?? "请输入大于 0 的数字")
            }
            .buttonStyle(PrimaryActionStyle())
            .disabled(parsedBytes == nil)
            .accessibilityIdentifier("cloud.cleanup.manual.apply")
        }
        .task {
            guard autoFocus else { return }
            try? await Task.sleep(nanoseconds: 250_000_000)
            focused = true
        }
    }
}
