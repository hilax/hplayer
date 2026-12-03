import SwiftUI

/// 115 网盘批量清理：按自定义大小阈值（默认 50 MB）扫描网盘或指定文件夹内的小文件，
/// 展示清单并支持筛选、排序、复选，确认后分批移入 115 回收站。
struct CloudBatchCleanupView: View {
    var initialFolder: Crumb? = nil
    var onOpenRecycleBin: (() -> Void)? = nil

    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var mediaLibrary: MediaLibraryStore
    @Environment(\.libraryStoreRefs) private var storeRefs

    var body: some View {
        CloudBatchCleanupContent(
            appState: appState,
            library: mediaLibrary,
            scanner: storeRefs?.scanner,
            initialFolder: initialFolder,
            onOpenRecycleBin: onOpenRecycleBin
        )
    }
}

private struct CloudBatchCleanupContent: View {
    @StateObject private var cleanup: CloudBatchCleanup
    private let appState: AppState
    private let onOpenRecycleBin: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @AppStorage("hplayer.files.removeFromLibrary") private var removeFromLibrary = false

    @State private var customSizeText: String
    @State private var customUnit: CloudCleanupSizeUnit
    @State private var pickingFolder = false
    @State private var confirmingDelete = false
    @State private var showThresholdSheet = false
    @FocusState private var sizeFieldFocused: Bool

    init(
        appState: AppState,
        library: MediaLibraryStore,
        scanner: CloudLibraryScanner?,
        initialFolder: Crumb?,
        onOpenRecycleBin: (() -> Void)?
    ) {
        self.appState = appState
        self.onOpenRecycleBin = onOpenRecycleBin
        let initialScope: [ScanFolderTarget] = {
            guard let folder = initialFolder, !folder.cid.isEmpty, folder.cid != "0" else { return [] }
            return [ScanFolderTarget(id: folder.cid, name: folder.name)]
        }()
        let model = CloudBatchCleanup(
            appState: appState,
            library: library,
            scanner: scanner,
            initialScope: initialScope
        )
        let decomposed = CloudCleanupThreshold.decompose(model.thresholdBytes)
        _cleanup = StateObject(wrappedValue: model)
        _customSizeText = State(initialValue: decomposed.text)
        _customUnit = State(initialValue: decomposed.unit)
    }

    private var parsedCustomBytes: Int64? {
        CloudCleanupThreshold.parse(customSizeText, unit: customUnit)
    }

    private var canStartScan: Bool {
        appState.isAuthenticated && parsedCustomBytes != nil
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

    var body: some View {
        content
            .background(Theme.pageBackground.ignoresSafeArea())
            .navigationTitle("批量清理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .toolbar {
                toolbarContent
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { sizeFieldFocused = false }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if case .review = cleanup.phase {
                    reviewDock
                }
            }
            .sheet(isPresented: $pickingFolder) {
                ScanFolderPicker(
                    onSelectFolders: { targets in cleanup.setScope(targets) },
                    copy: .batchCleanup
                )
                .environmentObject(appState)
            }
            .sheet(isPresented: $confirmingDelete) {
                let chosen = cleanup.visibleSelectedCandidates
                let totalSize = DownloadFormat.bytes(cleanup.visibleSelectedBytes)
                DeleteConfirmSheet(
                    files: chosen.map(\.file),
                    libraryVideoCount: cleanup.affectedLibraryVideoCount,
                    removeFromLibrary: $removeFromLibrary,
                    titleOverride: "移入回收站（\(chosen.count) 个文件）？",
                    explanationOverride: "选中的 \(chosen.count) 个文件（共 \(totalSize)）将移入 115 回收站，可在「网盘 › 回收站」中还原。",
                    confirmTitle: "移入 115 回收站"
                ) {
                    cleanup.deleteSelected(removeFromLibrary: removeFromLibrary)
                }
            }
            .sheet(isPresented: $showThresholdSheet) {
                ThresholdEditorSheet(initialBytes: cleanup.thresholdBytes) { newBytes in
                    cleanup.updateThresholdInReview(newBytes)
                    syncCustomInput(with: newBytes)
                }
            }
            .alert("批量删除未完全完成", isPresented: deletionFailureBinding) {
                Button("好", role: .cancel) { cleanup.deletionFailure = nil }
            } message: {
                Text(cleanup.deletionFailure ?? "")
            }
            .onDisappear { cleanup.cancel() }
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
        case .done(let deletedCount, let freedBytes, let removedFromLibrary):
            doneView(deletedCount: deletedCount, freedBytes: freedBytes, removedFromLibrary: removedFromLibrary)
        case .failed(let reason, let canResumeScan):
            failedView(reason: reason, canResumeScan: canResumeScan)
        }
    }

    // MARK: 1. 配置阶段

    private var configuringView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xl) {
                ManagementBanner(
                    text: "扫描 115 网盘中小于指定大小的文件，先展示清单供你勾选核对，确认后再批量移入 115 回收站。"
                )

                thresholdSection
                scopeSection

                VStack(alignment: .leading, spacing: Theme.Space.md) {
                    Button {
                        sizeFieldFocused = false
                        Haptics.tap()
                        if let bytes = parsedCustomBytes {
                            cleanup.thresholdBytes = bytes
                            cleanup.startScan()
                        }
                    } label: {
                        Label("开始扫描小于 \(cleanup.thresholdText) 的文件", icon: .scan)
                    }
                    .buttonStyle(PrimaryActionStyle())
                    .disabled(!canStartScan)
                    .accessibilityIdentifier("cloud.cleanup.start")

                    DesignNotice(
                        symbol: AppIcon.privacy.name,
                        text: "仅筛选普通文件，不会删除文件夹本身；已删文件会保留在 115 回收站，随时可还原。"
                    )
                }
            }
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Theme.contentInset)
            .padding(.top, Theme.Space.md)
            .padding(.bottom, Theme.Space.section + Theme.Space.sm)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
    }

    private var thresholdSection: some View {
        VStack(alignment: .leading, spacing: Theme.Space.sm) {
            GroupLabel(title: "清理大小阈值")
            VStack(alignment: .leading, spacing: Theme.Space.lg) {
                HStack(alignment: .firstTextBaseline) {
                    Text("清理小于")
                        .font(Theme.Typo.row.weight(.medium))
                        .foregroundStyle(Theme.textPrimary)
                    Spacer(minLength: Theme.Space.sm)
                    Text(cleanup.thresholdText)
                        .font(Theme.Typo.headline.monospacedDigit())
                        .foregroundStyle(Theme.accent)
                        .accessibilityIdentifier("cloud.cleanup.thresholdValue")
                }

                FlowLayout(spacing: Theme.Space.sm) {
                    ForEach(CloudCleanupThreshold.presetsMB, id: \.self) { mb in
                        let bytes = CloudCleanupThreshold.presetBytes(mb: mb)
                        SelectionPill(
                            title: CloudCleanupThreshold.presetLabel(mb: mb),
                            selected: cleanup.thresholdBytes == bytes
                        ) {
                            sizeFieldFocused = false
                            cleanup.thresholdBytes = bytes
                            syncCustomInput(with: bytes)
                        }
                        .accessibilityIdentifier("cloud.cleanup.preset.\(Int(mb))")
                    }
                }

                RowDivider(leading: 0)

                VStack(alignment: .leading, spacing: Theme.Space.sm) {
                    Text("自定义大小")
                        .font(Theme.Typo.meta.weight(.medium))
                        .foregroundStyle(sizeFieldFocused ? Theme.accent : Theme.textSecondary)

                    HStack(spacing: Theme.Space.sm) {
                        HStack(spacing: Theme.Space.xs) {
                            TextField(
                                "50",
                                text: $customSizeText,
                                prompt: Text("输入数值").foregroundColor(Theme.textMuted)
                            )
                            .keyboardType(.decimalPad)
                            .focused($sizeFieldFocused)
                            .font(Theme.Typo.body.monospacedDigit())
                            .foregroundStyle(Theme.textPrimary)
                            .tint(Theme.accent)
                            .frame(minHeight: 44)
                            .onChange(of: customSizeText) { newValue in
                                applyCustomInput(text: newValue, unit: customUnit)
                            }
                            .accessibilityIdentifier("cloud.cleanup.customInput")

                            if !customSizeText.isEmpty {
                                Button {
                                    customSizeText = ""
                                } label: {
                                    Image(icon: .clear)
                                        .font(.scaled(15, weight: Theme.iconWeight))
                                        .foregroundStyle(Theme.textTertiary)
                                        .frame(width: 32, height: 32)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("清除数值")
                            }
                        }
                        .padding(.horizontal, Theme.Space.md)
                        .fieldChrome(focused: sizeFieldFocused, enabled: true)

                        unitSelector(selection: $customUnit) { nextUnit in
                            applyCustomInput(text: customSizeText, unit: nextUnit)
                        }
                    }

                    if parsedCustomBytes == nil {
                        Text("请输入大于 0 的数字（例如 50 MB、200 MB 或 0.5 GB）")
                            .font(Theme.Typo.caption)
                            .foregroundStyle(Theme.warning)
                            .accessibilityIdentifier("cloud.cleanup.invalidThreshold")
                    }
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
                        metricColumn(
                            title: "小于 \(cleanup.thresholdText)",
                            value: "\(cleanup.liveMatchedCount)",
                            highlighted: cleanup.liveMatchedCount > 0
                        )
                    }

                    if cleanup.liveMatchedCount > 0 {
                        Text("已发现可清理空间约 \(DownloadFormat.bytes(cleanup.liveMatchedBytes))")
                            .font(Theme.Typo.meta.monospacedDigit())
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                .padding(Theme.Space.lg)
                .surfaceCard()
                .accessibilityIdentifier("cloud.cleanup.progress")

                VStack(spacing: Theme.Space.md) {
                    if cleanup.totalScannedFiles > 0 {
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
                EmptyStateView(
                    icon: AppIcon.success.name,
                    title: "没有找到小于 \(cleanup.thresholdText) 的文件",
                    message: "在「\(cleanup.scopeLabel)」共扫描了 \(cleanup.totalScannedFiles) 个文件，均不小于 \(cleanup.thresholdText)。可以直接调大阈值重新筛选，无需重复扫描。",
                    actionTitle: "调整大小阈值",
                    action: { showThresholdSheet = true }
                )
            } else if visible.isEmpty {
                EmptyStateView(
                    icon: AppIcon.file.name,
                    title: "当前分类下没有匹配文件",
                    message: "切换到「全部」或调大阈值可查看其他小文件。",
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

    private func reviewHeader(counts: (all: Int, nonVideo: Int, video: Int)) -> some View {
        let segments = [
            CountSegment(id: CloudCleanupFileFilter.all.rawValue, title: "全部", count: counts.all),
            CountSegment(id: CloudCleanupFileFilter.nonVideo.rawValue, title: "非视频", count: counts.nonVideo),
            CountSegment(id: CloudCleanupFileFilter.video.rawValue, title: "视频", count: counts.video),
        ]
        return VStack(spacing: Theme.Space.md) {
            HStack(spacing: Theme.Space.md) {
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    Text("小于 \(cleanup.thresholdText) · 共 \(counts.all) 个文件")
                        .font(Theme.Typo.row.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                    Text("\(cleanup.scopeLabel) · 合计 \(DownloadFormat.bytes(cleanup.liveMatchedBytes))")
                        .font(Theme.Typo.caption.monospacedDigit())
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: Theme.Space.sm)
                Button {
                    Haptics.tap()
                    showThresholdSheet = true
                } label: {
                    HStack(spacing: Theme.Space.xs) {
                        Image(icon: .tune)
                            .font(.scaled(13, weight: Theme.iconWeight))
                        Text("改阈值")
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
            .padding(Theme.Space.md)
            .surfaceCard()

            if counts.all > 0 {
                CountSegmentedControl(
                    segments: segments,
                    selection: filterBinding,
                    identifierPrefix: "cloud.cleanup.filter"
                )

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
        return Button {
            Haptics.select()
            cleanup.toggleSelection(item.id)
        } label: {
            HStack(spacing: Theme.Space.md) {
                CheckBadge(selected: selected, size: 22)
                Image(icon: item.file.isVideo ? .video : .file)
                    .font(.scaled(18, weight: Theme.iconWeight))
                    .foregroundStyle(Theme.textSecondary)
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
            VStack(spacing: Theme.Space.sm) {
                Text(
                    selected.isEmpty
                        ? "勾选要移入 115 回收站的文件"
                        : "已选 \(selected.count) 个文件 · 共 \(DownloadFormat.bytes(cleanup.visibleSelectedBytes))"
                )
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
                    Text("已完成 \(completed) / \(total) 个文件")
                        .font(Theme.Typo.meta.monospacedDigit())
                        .foregroundStyle(Theme.textSecondary)
                }
                .padding(Theme.Space.lg)
                .surfaceCard()

                DesignNotice(text: "为避免触发 115 频率限制，大批量文件会自动按每批 100 个分批处理，请稍候。")
            }
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Theme.contentInset)
            .padding(.top, Theme.Space.lg)
        }
        .scrollIndicators(.hidden)
    }

    // MARK: 5. 完成

    private func doneView(deletedCount: Int, freedBytes: Int64, removedFromLibrary: Int) -> some View {
        let detail: String = {
            var lines = [
                "已将 \(deletedCount) 个文件（共 \(DownloadFormat.bytes(freedBytes))）移入 115 回收站，如需找回可随时在回收站还原。"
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
                    if cleanup.hasRemainingUnderThreshold {
                        Button("继续查看剩余小文件") {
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

                    Button("完成") {
                        dismiss()
                    }
                    .buttonStyle(
                        ActionButtonStyle(
                            kind: cleanup.hasRemainingUnderThreshold ? .secondary : .primary,
                            minHeight: cleanup.hasRemainingUnderThreshold ? 46 : 48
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

                    if !cleanup.allScannedFiles.isEmpty {
                        Button("查看已扫到的 \(cleanup.liveMatchedCount) 个小文件") {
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

    // MARK: 辅助控件

    private func unitSelector(
        selection: Binding<CloudCleanupSizeUnit>,
        onChange: @escaping (CloudCleanupSizeUnit) -> Void
    ) -> some View {
        HStack(spacing: 2) {
            ForEach(CloudCleanupSizeUnit.allCases) { unit in
                let selected = selection.wrappedValue == unit
                Button {
                    guard !selected else { return }
                    Haptics.select()
                    selection.wrappedValue = unit
                    onChange(unit)
                } label: {
                    Text(unit.rawValue)
                        .font(Theme.Typo.meta.weight(selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Theme.textPrimary : Theme.textSecondary)
                        .frame(minWidth: 42, minHeight: 38)
                        .background(
                            selected ? Theme.surfaceHigh : Color.clear,
                            in: RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("cloud.cleanup.unit.\(unit.rawValue)")
            }
        }
        .padding(3)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: Theme.Stroke.hairline)
        }
    }

    private func applyCustomInput(text: String, unit: CloudCleanupSizeUnit) {
        if let bytes = CloudCleanupThreshold.parse(text, unit: unit) {
            cleanup.thresholdBytes = bytes
        }
    }

    private func syncCustomInput(with bytes: Int64) {
        let decomposed = CloudCleanupThreshold.decompose(bytes)
        customSizeText = decomposed.text
        customUnit = decomposed.unit
    }
}

// MARK: - 结果页快捷调整阈值弹层

private struct ThresholdEditorSheet: View {
    let onApply: (Int64) -> Void

    @State private var text: String
    @State private var unit: CloudCleanupSizeUnit
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    init(initialBytes: Int64, onApply: @escaping (Int64) -> Void) {
        self.onApply = onApply
        let decomposed = CloudCleanupThreshold.decompose(initialBytes)
        _text = State(initialValue: decomposed.text)
        _unit = State(initialValue: decomposed.unit)
    }

    private var parsedBytes: Int64? {
        CloudCleanupThreshold.parse(text, unit: unit)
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

            FlowLayout(spacing: Theme.Space.sm) {
                ForEach(CloudCleanupThreshold.presetsMB, id: \.self) { mb in
                    let bytes = CloudCleanupThreshold.presetBytes(mb: mb)
                    SelectionPill(
                        title: CloudCleanupThreshold.presetLabel(mb: mb),
                        selected: parsedBytes == bytes
                    ) {
                        let decomposed = CloudCleanupThreshold.decompose(bytes)
                        text = decomposed.text
                        unit = decomposed.unit
                    }
                }
            }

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
                .frame(minHeight: 46)
                .fieldChrome(focused: focused, enabled: true)
                .accessibilityIdentifier("cloud.cleanup.sheet.input")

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
                                .frame(minWidth: 42, minHeight: 38)
                                .background(
                                    selected ? Theme.surfaceHigh : Color.clear,
                                    in: RoundedRectangle(cornerRadius: Theme.Radius.chip, style: .continuous)
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
            }

            Button {
                guard let bytes = parsedBytes else { return }
                Haptics.tap()
                dismiss()
                onApply(bytes)
            } label: {
                Text(parsedBytes.map { "筛选小于 \(CloudCleanupThreshold.formatted($0)) 的文件" } ?? "请输入大于 0 的数字")
            }
            .buttonStyle(PrimaryActionStyle())
            .disabled(parsedBytes == nil)
            .accessibilityIdentifier("cloud.cleanup.sheet.apply")

            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.Space.lg)
        .padding(.top, Theme.Space.lg)
        .background(Theme.surface.ignoresSafeArea())
        .designSheet()
        .presentationDetents([.medium])
    }
}
