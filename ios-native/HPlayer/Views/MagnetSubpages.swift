import SwiftUI
import UIKit

// 磁力聚合的三个下钻页面：女优页、片商页、磁力详情页。
// 都是普通的逐层跳转（左上角返回上一层），版式见设计稿。

// MARK: - 抬头大标题 ↔ 导航栏标题

/// 女优页、片商页的抬头里已经有一个大名字，导航栏中间先不重复显示；大名字滚到导航栏下面后再淡入（和 App Store 一样）。
/// 标题本身一直设着：再往下一层时返回键显示这一页的名字，长按返回键的列表、VoiceOver 也都能读到。
enum HeaderTitleSpace {
    static let name = "magnet.headerTitle"
}

private struct HeaderTitleBottomKey: PreferenceKey {
    static var defaultValue: CGFloat = .infinity
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = min(value, nextValue()) }
}

extension View {
    /// 标在抬头的大名字上：把它底边在滚动区里的位置报上去。
    func reportsHeaderTitlePosition() -> some View {
        background(
            GeometryReader { proxy in
                Color.clear.preference(key: HeaderTitleBottomKey.self,
                                       value: proxy.frame(in: .named(HeaderTitleSpace.name)).maxY)
            }
        )
    }

    /// 设导航标题；大名字滚出可见区域（底边到了滚动区顶端以上）后，导航栏中间才显示它。
    func collapsingHeaderTitle(_ title: String, visible: Binding<Bool>) -> some View {
        self
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                        .opacity(visible.wrappedValue ? 1 : 0)
                        .accessibilityHidden(!visible.wrappedValue)
                }
            }
            .onPreferenceChange(HeaderTitleBottomKey.self) { bottom in
                let show = bottom < 0
                guard show != visible.wrappedValue else { return }
                withAnimation(.easeInOut(duration: 0.18)) { visible.wrappedValue = show }
            }
    }
}

// MARK: - 女优作品列表页 (StarMoviesView)

/// 女优页的作品范围。
private enum StarWorksMode: String, CaseIterable, Identifiable {
    /// 她本人主演的片子（按名字搜索）。
    case lead
    /// 女优页列出的全部参演作品，包含她出镜的合集、BEST、多人作品。
    case all

    var id: String { rawValue }

    var title: String {
        switch self {
        case .lead: return "主演作品"
        case .all: return "全部参演"
        }
    }

    var hint: String {
        switch self {
        case .lead: return "只列她本人主演的作品，新片在前。"
        case .all: return "站点收录的全部参演作品，包含她出镜的合集、BEST 与多人作品。"
        }
    }
}

/// 「主演作品 / 全部参演」切换：选中项是金底深字。
private struct StarModePicker: View {
    @Binding var mode: StarWorksMode

    var body: some View {
        HStack(spacing: 4) {
            ForEach(StarWorksMode.allCases) { option in
                let selected = mode == option
                Button {
                    guard !selected else { return }
                    Haptics.select()
                    withAnimation(Motion.snappy) { mode = option }
                } label: {
                    Text(option.title)
                        .font(.scaled(14, weight: selected ? .bold : .medium))
                        .foregroundStyle(selected ? Theme.onPrimary : Theme.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous).fill(Theme.primaryAction)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("magnet.star.mode.\(option.rawValue)")
            }
        }
        .padding(3)
        .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
    }
}

struct StarMoviesView: View {
    let star: MagnetStarItem
    @EnvironmentObject private var appState: AppState
    @ObservedObject private var favorites = FavoriteStarStore.shared
    @ObservedObject private var batchSaver = StarMagnetBatchSaver.shared

    @AppStorage("hplayer.offline.saveFolderID") private var savedFolderID = ""
    @AppStorage("hplayer.offline.saveFolderPath") private var savedFolderPath = ""

    @State private var mode: StarWorksMode = .lead
    @State private var movies: [MagnetSearchItem] = []
    @State private var detailedStar: MagnetStarItem?
    @State private var isLoading = true
    @State private var errorText: String?
    @State private var paging = PagingState()
    /// 抬头里的大名字滚出屏幕后，导航栏中间才显示名字
    @State private var showsBarTitle = false
    @State private var showFolderPicker = false
    @State private var showBatchDetails = false

    private var shownStar: MagnetStarItem { detailedStar ?? star }
    private var batchJob: StarMagnetBatchSaver.JobState { batchSaver.state(for: star.id) }
    private var resolvedFolderLabel: String {
        savedFolderPath.isEmpty ? StarMagnetBatchSaver.defaultFolderLabel : savedFolderPath
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                starHeader

                VStack(alignment: .leading, spacing: 10) {
                    StarModePicker(mode: $mode)
                    Text(mode.hint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, Theme.contentInset)
                .padding(.top, 20)

                if mode == .lead || batchJob.phase != .idle {
                    StarBatchSave115Card(
                        job: batchJob,
                        isAuthenticated: appState.isAuthenticated,
                        folderLabel: resolvedFolderLabel,
                        hasCustomFolder: !savedFolderID.isEmpty,
                        showDetails: $showBatchDetails,
                        onStart: startBatchSave,
                        onCancel: { batchSaver.cancel(for: star.id) },
                        onRetry: retryBatchSave,
                        onDismiss: {
                            showBatchDetails = false
                            batchSaver.dismissResult(for: star.id)
                        },
                        onPickFolder: { showFolderPicker = true },
                        onResetFolder: {
                            Haptics.select()
                            savedFolderID = ""
                            savedFolderPath = ""
                        }
                    )
                    .padding(.horizontal, Theme.contentInset)
                    .padding(.top, 14)
                }

                MagnetMovieGridFeed(
                    emptyText: mode == .lead ? "没有找到她主演的作品，可以切换到「全部参演」查看" : "暂无参演作品",
                    movies: movies,
                    isLoading: isLoading,
                    errorText: errorText,
                    paging: paging,
                    retry: { Task { await loadFirstPage() } },
                    loadMore: { Task { await loadMore() } }
                )
                // 这一页的作品全是她：卡片上不再逐张写女优名，也不去查
                .environment(\.magnetShowsStarNames, false)
                .padding(.horizontal, Theme.contentInset)
                .padding(.top, 16)
                .padding(.bottom, 40)
            }
        }
        .scrollIndicators(.hidden)
        .background {
            // 头像上方一团暖色光晕，让抬头有层次。
            ZStack(alignment: .top) {
                Theme.pageBackground
                RadialGradient(
                    colors: [Theme.accent.opacity(0.16), Color.clear],
                    center: .top,
                    startRadius: 0,
                    endRadius: 360
                )
                .frame(height: 360)
            }
            .ignoresSafeArea()
        }
        .coordinateSpace(name: HeaderTitleSpace.name)
        .collapsingHeaderTitle(shownStar.name, visible: $showsBarTitle)
        .navigationDestination(isPresented: $showFolderPicker) {
            SaveFolderPickerSheet(client: appState.directClient()) { id, path in
                savedFolderID = id
                savedFolderPath = path
            }
        }
        .onAppear { batchSaver.markVisible(star.id) }
        .onDisappear { batchSaver.markHidden(star.id) }
        .onChange(of: mode) { _ in
            Task { await loadFirstPage() }
        }
        .task {
            // 从下一层返回时页面会再次出现，已经加载好的内容不重新加载。
            guard movies.isEmpty, errorText == nil else { return }
            async let header: Void = loadHeader()
            await loadFirstPage()
            await header
        }
    }

    private var starHeader: some View {
        VStack(spacing: 0) {
            MagnetStarAvatar(star: shownStar, size: 96, ringed: true)

            Text(shownStar.name)
                .font(.display(26))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
                .reportsHeaderTitlePosition()
                .padding(.top, 12)

            if let bio = shownStar.bio, !bio.isEmpty {
                Text(bio)
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 8)
            }

            favoriteButton
                .padding(.top, 10)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.top, 8)
    }

    /// 存进「喜欢」的条目：身份（id、详情路径）用进来时的，名字和头像用资料页更完整的
    private var favoriteEntry: MagnetStarItem {
        MagnetStarItem(id: star.id, name: shownStar.name, avatarURL: shownStar.avatarURL ?? star.avatarURL,
                       detailPath: star.detailPath)
    }

    /// 喜欢：喜欢过的人排在「女优」列表最上面。未喜欢是描边胶囊，喜欢后是琥珀浅底 + 实心红心
    private var favoriteButton: some View {
        let liked = favorites.contains(star)
        return Button {
            Haptics.select()
            withAnimation(Motion.snappy) { _ = favorites.toggle(favoriteEntry) }
        } label: {
            Label(liked ? "已喜欢" : "喜欢", image: liked ? AppIcon.heartFill.name : AppIcon.heart.name)
                .font(Theme.Typo.meta.weight(.semibold))
                .foregroundStyle(liked ? Theme.accent : Theme.textPrimary)
                .padding(.horizontal, Theme.Space.lg)
                .frame(minHeight: 36)
                .background(liked ? Theme.accentWash : Color.clear, in: Capsule())
                .overlay { Capsule().strokeBorder(liked ? Color.clear : Theme.ruleStrong, lineWidth: Theme.Stroke.rule) }
                // 胶囊看起来 36pt 高，点击区域上下各多 4pt，凑够 44
                .padding(.vertical, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable(scale: 0.94))
        .accessibilityLabel(liked ? "取消喜欢" : "喜欢")
        .accessibilityAddTraits(liked ? .isSelected : [])
        .accessibilityIdentifier("magnet.star.favorite")
    }

    /// 头部资料（身高、罩杯等）来自女优页；取不到不影响作品列表。
    @MainActor
    private func loadHeader() async {
        guard detailedStar == nil else { return }
        if let result = try? await JavBusSource.shared.fetchStarDetail(starPath: star.detailPath, page: 1) {
            detailedStar = result.star
            if result.star != nil { favorites.refresh(favoriteEntry) }
        }
    }

    @MainActor
    private func loadFirstPage() async {
        let requested = mode
        isLoading = true
        errorText = nil
        paging = PagingState()
        movies = []
        do {
            let list = try await fetch(page: 1, mode: requested)
            // 加载期间切换了范围：结果作废，由新范围的加载来写。
            guard requested == mode else { return }
            movies = mergeUnique([], with: list).merged
            paging.hasMore = !list.isEmpty
            isLoading = false
        } catch {
            // 页面被关闭时任务会被取消，不用再更新界面。
            if error is CancellationError { return }
            guard requested == mode else { return }
            errorText = error.userMessage
            isLoading = false
        }
    }

    @MainActor
    private func loadMore() async {
        guard !isLoading, paging.hasMore, !paging.isLoadingMore else { return }
        let requested = mode
        paging.isLoadingMore = true
        paging.loadMoreFailed = false
        let nextPage = paging.page + 1
        do {
            let list = try await fetch(page: nextPage, mode: requested)
            guard requested == mode else { return }
            let result = mergeUnique(movies, with: list)
            movies = result.merged
            paging.hasMore = result.added > 0
            paging.page = nextPage
            paging.isLoadingMore = false
        } catch {
            if error is CancellationError { paging.isLoadingMore = false; return }
            guard requested == mode else { return }
            paging.isLoadingMore = false
            paging.loadMoreFailed = true
        }
    }

    @MainActor
    private func fetch(page: Int, mode: StarWorksMode) async throws -> [MagnetSearchItem] {
        switch mode {
        case .lead:
            return try await JavBusSource.shared.fetchLeadMovies(starName: star.name, page: page)
        case .all:
            let (info, list) = try await JavBusSource.shared.fetchStarDetail(starPath: star.detailPath, page: page)
            if detailedStar == nil, let info { detailedStar = info }
            return list
        }
    }

    private func startBatchSave() {
        guard appState.isAuthenticated, let client = appState.directClient() else {
            Haptics.warning()
            HUD.show("请先在「网盘」登录 115 账号", .warning)
            return
        }
        Haptics.tap()
        showBatchDetails = false
        let reuseLoaded = mode == .lead && !isLoading && errorText == nil && !movies.isEmpty
        batchSaver.start(
            star: star,
            initialMovies: reuseLoaded ? movies : [],
            initialPage: reuseLoaded ? paging.page : 0,
            hasMorePages: reuseLoaded ? paging.hasMore : true,
            client: client,
            folderID: savedFolderID.isEmpty ? nil : savedFolderID,
            folderLabel: resolvedFolderLabel
        )
    }

    private func retryBatchSave() {
        guard appState.isAuthenticated, let client = appState.directClient() else {
            Haptics.warning()
            HUD.show("请先在「网盘」登录 115 账号", .warning)
            return
        }
        Haptics.tap()
        switch batchJob.phase {
        case .failed(_, let partial) where partial == nil:
            startBatchSave()
        default:
            batchSaver.retryFailed(
                for: star,
                client: client,
                folderID: savedFolderID.isEmpty ? nil : savedFolderID,
                folderLabel: resolvedFolderLabel
            )
        }
    }
}

// MARK: - 女优主演一键转存 115 卡片

private struct StarBatchSave115Card: View {
    let job: StarMagnetBatchSaver.JobState
    let isAuthenticated: Bool
    let folderLabel: String
    let hasCustomFolder: Bool
    @Binding var showDetails: Bool
    let onStart: () -> Void
    let onCancel: () -> Void
    let onRetry: () -> Void
    let onDismiss: () -> Void
    let onPickFolder: () -> Void
    let onResetFolder: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch job.phase {
            case .idle:
                idleContent
            case .collectingMovies(let loadedPages, let foundCount):
                runningContent(
                    title: "正在获取全部主演作品…",
                    fraction: 0.08,
                    primaryDetail: "已发现 \(foundCount) 部主演（第 \(max(loadedPages, 1)) 页）",
                    secondaryDetail: nil
                )
            case .fetchingMagnets(let processed, let total, let selected, let skippedVR, let skippedOther, let failed, let currentCode):
                let ratio = total > 0 ? 0.10 + 0.75 * Double(processed) / Double(total) : 0.15
                let summaryParts = [
                    "已选 \(selected) 条",
                    skippedVR > 0 ? "排除 VR \(skippedVR)" : nil,
                    skippedOther > 0 ? "跳过 \(skippedOther)" : nil,
                    failed > 0 ? "失败 \(failed)" : nil,
                ].compactMap { $0 }.joined(separator: " · ")
                runningContent(
                    title: "正在获取磁力 \(processed) / \(total)",
                    fraction: ratio,
                    primaryDetail: summaryParts,
                    secondaryDetail: currentCode.isEmpty ? nil : "当前：\(currentCode)"
                )
            case .submitting115(let submittedBatches, let totalBatches, let submittedCount, let totalToSubmit):
                let ratio = totalToSubmit > 0 ? 0.85 + 0.15 * Double(submittedCount) / Double(totalToSubmit) : 0.90
                let batchIndex = min(submittedBatches + 1, max(totalBatches, 1))
                runningContent(
                    title: "正在提交到 115（\(batchIndex) / \(max(totalBatches, 1)) 批）",
                    fraction: ratio,
                    primaryDetail: "已提交 \(submittedCount) / \(totalToSubmit) 条",
                    secondaryDetail: "保存到：\(job.folderLabel)"
                )
            case .finished(let summary):
                resultContent(summary: summary, cancelled: false, topError: nil)
            case .cancelled(let partial):
                resultContent(summary: partial, cancelled: true, topError: nil)
            case .failed(let message, let partial):
                resultContent(summary: partial, cancelled: false, topError: message)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surfaceCard()
        .animation(Motion.smooth, value: job.phase)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("magnet.star.batchSaveCard")
    }

    // MARK: 待机态

    private var idleContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                IconTile(icon: .cloudDownload, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text("批量保存主演到 115")
                        .font(Theme.Typo.row.weight(.semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text("优先 LTX › -C › ch › 完整番号 · ≥1GB · 排除 VR")
                        .font(Theme.Typo.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }

            if isAuthenticated {
                folderRow
            }

            Button(action: onStart) {
                HStack(spacing: 6) {
                    Image(icon: .cloudDownload)
                        .font(.scaled(14, weight: .semibold))
                    Text("一键保存主演到 115")
                        .lineLimit(1)
                }
            }
            .buttonStyle(MagnetActionStyle(prominent: true))
            .accessibilityIdentifier("magnet.star.batchSave115")

            if !isAuthenticated {
                Text("需先在「网盘」登录 115 账号后才能保存到网盘")
                    .font(Theme.Typo.caption)
                    .foregroundStyle(Theme.textTertiary)
            }
        }
    }

    private var folderRow: some View {
        HStack(spacing: 8) {
            Button(action: onPickFolder) {
                HStack(spacing: 6) {
                    Image(icon: .folder)
                        .font(.scaled(13, weight: Theme.iconWeight))
                        .foregroundStyle(Theme.accent)
                    Text("保存到：\(folderLabel)")
                        .font(Theme.Typo.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 4)
                    Text("更改")
                        .font(Theme.Typo.caption.weight(.medium))
                        .foregroundStyle(Theme.textPrimary)
                    Image(icon: .forward)
                        .font(.scaled(10, weight: .semibold))
                        .foregroundStyle(Theme.textTertiary)
                }
                .padding(.horizontal, 10)
                .frame(minHeight: 34)
                .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("magnet.star.batchSave.folder")

            if hasCustomFolder {
                Button(action: onResetFolder) {
                    Image(icon: .restore)
                        .font(.scaled(13, weight: Theme.iconWeight))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 34, height: 34)
                        .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("恢复默认保存位置")
                .accessibilityIdentifier("magnet.star.batchSave.resetFolder")
            }
        }
    }

    // MARK: 进行中态

    private func runningContent(
        title: String,
        fraction: Double,
        primaryDetail: String,
        secondaryDetail: String?
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                    .tint(Theme.accent)
                Text(title)
                    .font(Theme.Typo.meta.weight(.semibold).monospacedDigit())
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Button(action: onCancel) {
                    Text("取消")
                        .font(Theme.Typo.meta)
                        .foregroundStyle(Theme.textSecondary)
                        .frame(minWidth: 44, minHeight: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.vertical, -4)
                .accessibilityIdentifier("magnet.star.batchSave.cancel")
            }

            ThinProgressBar(fraction: min(max(fraction, 0.03), 1))

            Text(primaryDetail)
                .font(Theme.Typo.caption.monospacedDigit())
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            if let secondaryDetail, !secondaryDetail.isEmpty {
                Text(secondaryDetail)
                    .font(Theme.Typo.caption.monospacedDigit())
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
            }

            Text("离开本页也会在后台继续，完成后会提醒你。")
                .font(Theme.Typo.caption)
                .foregroundStyle(Theme.textTertiary)
        }
        .accessibilityIdentifier("magnet.star.batchSave.progress")
    }

    // MARK: 结果态

    private func resultContent(
        summary: StarBatchSaveSummary?,
        cancelled: Bool,
        topError: String?
    ) -> some View {
        let header = resultHeader(summary: summary, cancelled: cancelled, topError: topError)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(icon: header.icon)
                    .font(.scaled(16, weight: .semibold))
                    .foregroundStyle(header.color)
                Text(header.title)
                    .font(Theme.Typo.row.weight(.semibold).monospacedDigit())
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 8)
                Button(action: onDismiss) {
                    Image(icon: .close)
                        .font(.scaled(12, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭结果")
                .accessibilityIdentifier("magnet.star.batchSave.dismiss")
            }

            if let topError, !topError.isEmpty {
                DesignNotice(symbol: AppIcon.alert.name, text: topError, warning: true)
            }

            if let summary {
                if let tierLine = tierBreakdownText(summary), !tierLine.isEmpty {
                    Text(tierLine)
                        .font(Theme.Typo.caption.monospacedDigit())
                        .foregroundStyle(Theme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text(statsBreakdownText(summary))
                    .font(Theme.Typo.caption.monospacedDigit())
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                if summary.submittedCount > 0 {
                    Text("保存位置：\(summary.folderLabel)")
                        .font(Theme.Typo.caption)
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                if let warning = summary.warningMessage, !warning.isEmpty {
                    DesignNotice(symbol: AppIcon.alert.name, text: warning, warning: true)
                }
            }

            HStack(spacing: 8) {
                if cancelled {
                    Button("重新开始", action: onStart)
                        .buttonStyle(MagnetActionStyle(prominent: true))
                        .accessibilityIdentifier("magnet.star.batchSave.restart")
                } else if let summary, summary.hasRetryableFailures {
                    Button(action: onRetry) {
                        HStack(spacing: 5) {
                            Image(icon: .refresh)
                                .font(.scaled(13, weight: .semibold))
                            Text("重试失败（\(summary.failedCount)）")
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(MagnetActionStyle(prominent: true))
                    .accessibilityIdentifier("magnet.star.batchSave.retry")
                } else if topError != nil && summary == nil {
                    Button("重新尝试", action: onRetry)
                        .buttonStyle(MagnetActionStyle(prominent: true))
                        .accessibilityIdentifier("magnet.star.batchSave.retry")
                }

                if let summary, !summary.items.isEmpty {
                    Button {
                        Haptics.select()
                        withAnimation(Motion.snappy) { showDetails.toggle() }
                    } label: {
                        HStack(spacing: 5) {
                            Text(showDetails ? "收起明细" : "查看明细（\(summary.items.count)）")
                                .lineLimit(1)
                            Image(icon: showDetails ? .collapse : .expand)
                                .font(.scaled(11, weight: .semibold))
                        }
                    }
                    .buttonStyle(MagnetActionStyle(prominent: false))
                    .accessibilityIdentifier("magnet.star.batchSave.toggleDetails")
                }
            }

            if showDetails, let summary, !summary.items.isEmpty {
                detailList(summary.items)
            }
        }
    }

    private func detailList(_ items: [StarBatchMovieResult]) -> some View {
        let rows = LazyVStack(alignment: .leading, spacing: 8) {
            ForEach(items) { item in
                detailRow(item)
            }
        }
        return Group {
            if items.count > 6 {
                ScrollView {
                    rows
                }
                .frame(maxHeight: 280)
            } else {
                rows
            }
        }
        .padding(.top, 4)
    }

    private func detailRow(_ item: StarBatchMovieResult) -> some View {
        let code = item.movie.code.isEmpty ? item.movie.title : item.movie.code
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(code)
                    .font(.scaled(12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)

                if let tier = tierFor(item.status) {
                    TagBadge(text: tier.badgeTitle, style: tier == .ltx ? .accent : .neutral)
                }

                Spacer(minLength: 6)

                Text(statusLabel(item.status))
                    .font(Theme.Typo.caption.monospacedDigit())
                    .foregroundStyle(statusColor(item.status))
                    .lineLimit(1)
            }

            if let subtitle = detailSubtitle(item.status) {
                Text(subtitle)
                    .font(Theme.Typo.caption)
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
    }

    private func resultHeader(
        summary: StarBatchSaveSummary?,
        cancelled: Bool,
        topError: String?
    ) -> (icon: AppIcon, color: Color, title: String) {
        if cancelled {
            let count = summary?.submittedCount ?? 0
            return (.alert, Theme.textSecondary, count > 0 ? "已取消，此前已提交 \(count) 部" : "已取消批量保存")
        }
        if let summary {
            if summary.submittedCount > 0 && summary.failedCount == 0 {
                return (.success, Theme.success, "已提交 \(summary.submittedCount) 部到 115")
            }
            if summary.submittedCount > 0 && summary.failedCount > 0 {
                return (.alert, Theme.warning, "已提交 \(summary.submittedCount) 部，\(summary.failedCount) 部失败")
            }
            if summary.failedCount > 0 {
                return (.failure, Theme.danger, "批量保存失败（\(summary.failedCount) 部）")
            }
            if summary.submittedCount == 0 && summary.failedCount == 0 && summary.alreadyInCloudCount > 0 {
                return (.success, Theme.success, "主演作品均已在 115 中")
            }
            return (.info, Theme.textSecondary, "没有符合条件的磁力可保存")
        }
        return (.failure, Theme.danger, topError == nil ? "批量保存未完成" : "批量保存失败")
    }

    private func tierBreakdownText(_ summary: StarBatchSaveSummary) -> String? {
        guard summary.submittedCount > 0 else { return nil }
        let parts = StarMagnetSelector.PriorityTier.allCases.compactMap { tier -> String? in
            guard let count = summary.tierCounts[tier], count > 0 else { return nil }
            return "\(tier.badgeTitle) \(count)"
        }
        return parts.isEmpty ? nil : "命中优先级：" + parts.joined(separator: " · ")
    }

    private func statsBreakdownText(_ summary: StarBatchSaveSummary) -> String {
        var parts = ["共 \(summary.totalMovies) 部主演"]
        if summary.alreadyInCloudCount > 0 { parts.append("115 已有 \(summary.alreadyInCloudCount)") }
        if summary.skippedVRCount > 0 { parts.append("排除 VR \(summary.skippedVRCount)") }
        if summary.skippedBelowMinSizeCount > 0 { parts.append("小于 1G \(summary.skippedBelowMinSizeCount)") }
        if summary.noMagnetsCount > 0 { parts.append("无磁力 \(summary.noMagnetsCount)") }
        if summary.duplicateHashSkippedCount > 0 { parts.append("重复 \(summary.duplicateHashSkippedCount)") }
        if summary.failedCount > 0 { parts.append("失败 \(summary.failedCount)") }
        return parts.joined(separator: " · ")
    }

    private func tierFor(_ status: StarBatchMovieResult.Status) -> StarMagnetSelector.PriorityTier? {
        switch status {
        case .submitted(_, let tier), .duplicateHash(_, let tier), .submitFailed(_, let tier, _):
            return tier
        case .alreadyInCloud, .excludedVR, .belowMinSize, .noMagnets, .fetchFailed:
            return nil
        }
    }

    private func statusLabel(_ status: StarBatchMovieResult.Status) -> String {
        switch status {
        case .submitted(let torrent, _): return "已提交 · \(torrent.size)"
        case .alreadyInCloud: return "115 已有"
        case .excludedVR: return "排除 VR"
        case .belowMinSize: return "小于 1G"
        case .noMagnets: return "暂无磁力"
        case .duplicateHash: return "磁力重复已跳过"
        case .fetchFailed: return "获取失败"
        case .submitFailed: return "提交失败"
        }
    }

    private func statusColor(_ status: StarBatchMovieResult.Status) -> Color {
        switch status {
        case .submitted: return Theme.success
        case .fetchFailed, .submitFailed: return Theme.danger
        case .alreadyInCloud, .excludedVR, .belowMinSize, .noMagnets, .duplicateHash: return Theme.textTertiary
        }
    }

    private func detailSubtitle(_ status: StarBatchMovieResult.Status) -> String? {
        switch status {
        case .submitted(let torrent, _), .duplicateHash(let torrent, _):
            return torrent.name
        case .fetchFailed(let reason):
            return reason
        case .submitFailed(let torrent, _, let reason):
            return "\(reason) · \(torrent.name)"
        case .alreadyInCloud, .excludedVR, .belowMinSize, .noMagnets:
            return nil
        }
    }
}

// MARK: - 片商作品列表页 (StudioMoviesView)

struct StudioMoviesView: View {
    let studio: MagnetStudio

    @AppStorage(SukebeiSettings.enabledKey) private var sukebeiEnabled = false
    @State private var movies: [MagnetSearchItem] = []
    @State private var isLoading = true
    @State private var errorText: String?
    @State private var paging = PagingState()
    @State private var showsBarTitle = false

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                studioHeader
                    .padding(.horizontal, Theme.contentInset)
                    .padding(.top, 8)

                MagnetMovieGridFeed(
                    emptyText: "暂无作品",
                    movies: movies,
                    isLoading: isLoading,
                    errorText: errorText,
                    paging: paging,
                    retry: { Task { await loadFirstPage() } },
                    loadMore: { Task { await loadMore() } }
                )
                .padding(.horizontal, Theme.contentInset)
                .padding(.top, 20)
                .padding(.bottom, 40)
            }
        }
        .scrollIndicators(.hidden)
        .background(Theme.pageBackground.ignoresSafeArea())
        .coordinateSpace(name: HeaderTitleSpace.name)
        .collapsingHeaderTitle(studio.title, visible: $showsBarTitle)
        .task {
            guard movies.isEmpty, errorText == nil else { return }
            await loadFirstPage()
        }
        .onChange(of: sukebeiEnabled) { _ in
            Task { await loadFirstPage() }
        }
    }

    private var studioHeader: some View {
        HStack(spacing: 16) {
            Text(studio.monogram)
                .font(.display(20))
                .foregroundStyle(Theme.accent)
                .frame(width: 64, height: 64)
                .background(Theme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))

            VStack(alignment: .leading, spacing: 6) {
                Text(studio.title)
                    .font(.display(26))
                    .foregroundStyle(.primary)
                    .reportsHeaderTitlePosition()
                Text(studio.codeHint)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .bottomTrailing) {
            Text(studio.title)
                .font(.display(84))
                .foregroundStyle(Color.primary.opacity(0.05))
                .lineLimit(1)
                .fixedSize()
                .offset(x: 8, y: 22)
                .accessibilityHidden(true)
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .surfaceCard()
    }

    @MainActor
    private func loadFirstPage() async {
        isLoading = true
        errorText = nil
        paging = PagingState()
        var appliedFirstUpdate = false
        do {
            let list = try await MagnetAggregator.shared.loadStudioPage1(studio) { partial in
                guard !Task.isCancelled else { return }
                if !appliedFirstUpdate {
                    movies = MagnetAggregator.mergeUniqueMovies([], with: partial).merged
                    appliedFirstUpdate = true
                } else {
                    movies = MagnetAggregator.mergeUniqueMovies(partial, with: movies).merged
                }
                paging.hasMore = !movies.isEmpty
                isLoading = false
            }
            guard !Task.isCancelled else { return }
            if !appliedFirstUpdate {
                movies = MagnetAggregator.mergeUniqueMovies([], with: list).merged
            } else {
                movies = MagnetAggregator.mergeUniqueMovies(list, with: movies).merged
            }
            paging.hasMore = !movies.isEmpty
            isLoading = false
        } catch {
            if error is CancellationError { return }
            errorText = error.userMessage
            isLoading = false
        }
    }

    @MainActor
    private func loadMore() async {
        guard !isLoading, paging.hasMore, !paging.isLoadingMore else { return }
        paging.isLoadingMore = true
        paging.loadMoreFailed = false
        let nextPage = paging.page + 1
        do {
            let list = try await MagnetAggregator.shared.fetchStudio(studio, page: nextPage)
            let result = MagnetAggregator.mergeUniqueMovies(movies, with: list)
            movies = result.merged
            paging.hasMore = result.added > 0
            paging.page = nextPage
            paging.isLoadingMore = false
        } catch {
            paging.isLoadingMore = false
            if error is CancellationError { return }
            paging.loadMoreFailed = true
        }
    }
}

// MARK: - 磁力详情页 (MagnetDetailView，带女优下钻)

/// 一条磁力资源：标签、大小、日期、文件名，以及「115 播放」「磁力播放」「复制」。
/// 点了 115 播放，进度就显示在这张卡片上。
private struct MagnetTorrentCard: View {
    let torrent: MagnetTorrentItem
    let highlighted: Bool
    /// 115 准备好时提示里用的名字
    let title: String
    let onPlay: (MagnetPlaybackRequest.Mode) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if torrent.hasSubtitles {
                    Text("中文字幕")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Theme.onPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Theme.primaryAction, in: RoundedRectangle(cornerRadius: Theme.Radius.poster, style: .continuous))
                }

                if torrent.isHD {
                    Text("高清")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .overlay {
                            RoundedRectangle(cornerRadius: Theme.Radius.poster, style: .continuous)
                                .strokeBorder(Theme.accent.opacity(0.6), lineWidth: 1)
                        }
                }

                Text(torrent.size)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.primary)

                Spacer(minLength: 8)

                if let date = torrent.date {
                    Text(date)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Text(torrent.name)
                .font(.caption)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)

            let metaParts = [
                torrent.source,
                torrent.seeders.map { "\($0) 做种" },
            ].compactMap { $0 }
            if !metaParts.isEmpty {
                Text(metaParts.joined(separator: " · "))
                    .font(.caption2)
                    .foregroundStyle(Theme.textTertiary)
            }

            MagnetPlayActions(magnet: torrent.magnetURL, title: title, onPlay: onPlay)
        }
        .padding(14)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
                .strokeBorder(highlighted ? Theme.accent.opacity(0.4) : Theme.hairline, lineWidth: highlighted ? 1 : 0.5)
        }
    }
}

struct MagnetDetailView: View {
    let item: MagnetSearchItem

    @EnvironmentObject private var appState: AppState
    @AppStorage(SukebeiSettings.enabledKey) private var sukebeiEnabled = false
    @State private var magnets: [MagnetTorrentItem]
    @State private var stars: [MagnetStarItem] = []
    @State private var isLoading: Bool
    @State private var hasLoadedDetails = false
    @State private var errorText: String?
    /// 点了播放：直接打开播放窗口，解析进度在窗口里显示；关掉后仍停留在这一页。
    @State private var playLaunch: MagnetPlaybackRequest?

    init(item: MagnetSearchItem) {
        self.item = item
        let initialMagnets = SukebeiSettings.isEnabled ? item.prefetchedMagnets : []
        _magnets = State(initialValue: initialMagnets)
        _isLoading = State(initialValue: initialMagnets.isEmpty)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                hero

                VStack(alignment: .leading, spacing: 0) {
                    if !stars.isEmpty {
                        starsSection
                            .padding(.bottom, 28)
                    }
                    magnetSection
                }
                .padding(.horizontal, Theme.contentInset)
                .padding(.top, 20)
                .padding(.bottom, 40)
            }
        }
        .scrollIndicators(.hidden)
        .background {
            // 顶部一层暖色渐变，把封面和页面底色衔接起来。
            ZStack(alignment: .top) {
                Theme.pageBackground
                LinearGradient(
                    colors: [Theme.accent.opacity(0.28), Color.clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 360)
            }
            .ignoresSafeArea()
        }
        .navigationTitle(item.code)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .magnetPlayer(item: $playLaunch)
        // 打开详情页就让 BT 引擎热起来，并预取排在前几位的资源的种子信息，点「磁力播放」时更快
        .magnetEngineWarmup(prefetch: Array(magnets.prefix(3).map(\.magnetURL)))
        // 卡片上的 115 / 磁力解析进度走完：直接打开播放器
        .magnetCloudReady(hashes: magnets.compactMap { MagnetLink.parse($0.magnetURL)?.infoHash }) { hash, mode in
            guard let torrent = magnets.first(where: { MagnetLink.parse($0.magnetURL)?.infoHash.lowercased() == hash }) else { return }
            play(torrent, mode: mode)
        }
        .task {
            // 从女优页返回时页面会再次出现，已经拉完详情就不再重复请求。
            guard !hasLoadedDetails, errorText == nil else { return }
            await fetchDetails()
        }
        .onChange(of: sukebeiEnabled) { enabled in
            hasLoadedDetails = false
            if !enabled {
                magnets = []
            }
            Task { await fetchDetails() }
        }
    }

    // MARK: 影片信息

    private var hero: some View {
        HStack(alignment: .top, spacing: 16) {
            MagnetCover(url: item.coverURL, code: item.code)
                .frame(width: 120, height: 160)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.poster, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Theme.Radius.poster, style: .continuous)
                        .strokeBorder(Theme.hairline, lineWidth: 0.5)
                }
                .shadow(color: Color.black.opacity(Theme.Opacity.medium), radius: 14, x: 0, y: 8)

            VStack(alignment: .leading, spacing: 10) {
                if !item.code.isEmpty {
                    Text(item.code)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3)
                        .background(Theme.accent.opacity(0.16), in: Capsule())
                }

                Text(item.title)
                    .font(.display(17))
                    .foregroundStyle(.primary)
                    .lineLimit(4)
                    .multilineTextAlignment(.leading)

                Spacer(minLength: 0)

                if let date = item.releaseDate {
                    Text("发行 \(date)")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 160, alignment: .topLeading)
        }
        .padding(.horizontal, Theme.contentInset)
        .padding(.top, 8)
    }

    /// 参演女优：可点的胶囊，点进去看她的作品。
    private var starsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            MagnetSectionHeader(title: "参演女优")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(stars) { star in
                        NavigationLink {
                            StarMoviesView(star: star)
                        } label: {
                            HStack(spacing: 8) {
                                MagnetStarAvatar(star: star, size: 28)
                                Text(star.name)
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Image(appIconNamed: AppIcon.forward.name)
                                    .font(.scaled(11, weight: .bold))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.leading, 8)
                            .padding(.trailing, 12)
                            .frame(minHeight: 44)
                            .background(Theme.surface, in: Capsule())
                            .overlay { Capsule().strokeBorder(Theme.hairline, lineWidth: 0.5) }
                        }
                        .buttonStyle(.pressable(scale: 0.97))
                    }
                }
            }
        }
    }

    // MARK: 磁力资源

    @ViewBuilder
    private var magnetSection: some View {
        if isLoading {
            MagnetLoadingView(style: .list)
        } else if let error = errorText {
            MagnetErrorState(message: error) {
                hasLoadedDetails = false
                Task { await fetchDetails() }
            }
        } else if magnets.isEmpty {
            MagnetEmptyState(icon: .archive, title: "该影片暂无可用的磁力链接")
        } else {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text("磁力资源")
                        .font(.headline)
                    Spacer(minLength: 8)
                    Text("\(magnets.count) 个")
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                }

                Text(sukebeiEnabled ? "已按中文字幕、高清、做种优先排序" : "已按中文字幕、高清优先排序")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
                    .padding(.bottom, 14)

                LazyVStack(spacing: 12) {
                    ForEach(Array(magnets.enumerated()), id: \.element.id) { index, torrent in
                        MagnetTorrentCard(
                            torrent: torrent,
                            highlighted: index == 0,
                            title: displayCode,
                            onPlay: { mode in play(torrent, mode: mode) }
                        )
                    }
                }
            }
        }
    }

    private var displayCode: String { item.code.isEmpty ? item.title : item.code }

    private func play(_ torrent: MagnetTorrentItem, mode: MagnetPlaybackRequest.Mode) {
        playLaunch = MagnetPlaybackRequest(magnet: torrent.magnetURL, title: displayCode,
                                           coverURL: item.coverURL, mode: mode)
    }

    @MainActor
    private func fetchDetails() async {
        isLoading = magnets.isEmpty
        errorText = nil
        do {
            let (actresses, torrents) = try await MagnetAggregator.shared.loadDetailInfo(for: item) { partial in
                guard !Task.isCancelled else { return }
                stars = partial.stars
                magnets = partial.magnets
                isLoading = false
            }
            stars = actresses
            magnets = torrents
            hasLoadedDetails = true
            isLoading = false
            // 记下参演女优：回到列表时这张卡片直接有名字，不用再查一次
            if !actresses.isEmpty {
                let names = actresses.map(\.name)
                let movie = item
                Task { await MagnetStarNames.shared.record(names, for: movie) }
            }
        } catch {
            // 页面被关闭时任务会被取消，不用再更新界面。
            if error is CancellationError { return }
            if magnets.isEmpty {
                errorText = error.userMessage
            }
            isLoading = false
        }
    }
}

