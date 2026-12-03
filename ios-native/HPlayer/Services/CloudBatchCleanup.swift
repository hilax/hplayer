import Foundation

/// 批量清理阈值单位（按二进制 1024 换算，与网盘文件大小显示一致）
enum CloudCleanupSizeUnit: String, CaseIterable, Identifiable, Codable {
    case kb = "KB"
    case mb = "MB"
    case gb = "GB"

    var id: String { rawValue }

    var bytesMultiplier: Int64 {
        switch self {
        case .kb: return 1_024
        case .mb: return 1_048_576
        case .gb: return 1_073_741_824
        }
    }
}

/// 批量清理大小阈值的换算、校验与格式化。默认 50 MB，支持用户自定义任意正数。
enum CloudCleanupThreshold {
    static let defaultMB: Double = 50
    static let defaultBytes: Int64 = 50 * 1_048_576
    static let storageKey = "hplayer.cloudBatchCleanup.thresholdBytes"
    static let presetsMB: [Double] = [10, 20, 50, 100, 200, 500, 1024]
    /// 上限 100 TB，避免极端输入溢出 Int64
    static let maxBytes: Int64 = 100 * 1_099_511_627_776

    static func presetBytes(mb: Double) -> Int64 {
        Int64((mb * Double(CloudCleanupSizeUnit.mb.bytesMultiplier)).rounded())
    }

    static func presetLabel(mb: Double) -> String {
        if mb >= 1024, mb.truncatingRemainder(dividingBy: 1024) == 0 {
            return "\(Int(mb / 1024)) GB"
        }
        return "\(Int(mb)) MB"
    }

    /// 把数值与单位换算为字节数；非正数或越界返回 nil。
    static func bytes(value: Double, unit: CloudCleanupSizeUnit) -> Int64? {
        guard value.isFinite, value > 0 else { return nil }
        let raw = value * Double(unit.bytesMultiplier)
        guard raw.isFinite, raw >= 1, raw <= Double(maxBytes) else { return nil }
        return Int64(raw.rounded())
    }

    /// 解析用户输入的自定义阈值文本（支持小数及全角小数点）。
    static func parse(_ rawText: String, unit: CloudCleanupSizeUnit) -> Int64? {
        let cleaned = rawText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "。", with: ".")
            .replacingOccurrences(of: "，", with: "")
            .replacingOccurrences(of: ",", with: "")
        guard !cleaned.isEmpty, let value = Double(cleaned) else { return nil }
        return bytes(value: value, unit: unit)
    }

    /// 拆回最合适的「输入数字 + 单位」，用于回显上次自定义的阈值。
    static func decompose(_ totalBytes: Int64) -> (text: String, unit: CloudCleanupSizeUnit) {
        let clamped = max(1, totalBytes)
        let gb = Double(CloudCleanupSizeUnit.gb.bytesMultiplier)
        let mb = Double(CloudCleanupSizeUnit.mb.bytesMultiplier)
        let kb = Double(CloudCleanupSizeUnit.kb.bytesMultiplier)
        if clamped >= CloudCleanupSizeUnit.gb.bytesMultiplier {
            let gbValue = Double(clamped) / gb
            let tenths = (gbValue * 10).rounded()
            if abs(gbValue * 10 - tenths) < 0.001 {
                return (formatInputNumber(gbValue), .gb)
            }
        }
        if clamped >= CloudCleanupSizeUnit.mb.bytesMultiplier {
            return (formatInputNumber(Double(clamped) / mb), .mb)
        }
        return (formatInputNumber(Double(clamped) / kb), .kb)
    }

    /// 供文案展示的紧凑阈值文字，例如「50 MB」「1.5 GB」「512 KB」。
    static func formatted(_ totalBytes: Int64) -> String {
        guard totalBytes > 0 else { return "0 B" }
        let gb = Double(CloudCleanupSizeUnit.gb.bytesMultiplier)
        let mb = Double(CloudCleanupSizeUnit.mb.bytesMultiplier)
        let kb = Double(CloudCleanupSizeUnit.kb.bytesMultiplier)
        let value = Double(totalBytes)
        if value >= gb {
            return "\(formatInputNumber(value / gb)) GB"
        }
        if value >= mb {
            return "\(formatInputNumber(value / mb)) MB"
        }
        if value >= kb {
            return "\(formatInputNumber(value / kb)) KB"
        }
        return "\(totalBytes) B"
    }

    static func formatInputNumber(_ value: Double) -> String {
        let rounded = (value * 100).rounded() / 100
        if abs(rounded.rounded() - rounded) < 0.005 {
            return String(Int(rounded.rounded()))
        }
        let oneDecimal = (value * 10).rounded() / 10
        if abs(oneDecimal - rounded) < 0.005 {
            return String(format: "%.1f", oneDecimal)
        }
        return String(format: "%.2f", rounded)
    }
}

/// 批量清理列表的文件类型筛选
enum CloudCleanupFileFilter: String, CaseIterable, Identifiable {
    case all
    case nonVideo
    case video

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "全部"
        case .nonVideo: return "非视频"
        case .video: return "视频"
        }
    }

    func matches(_ file: P115File) -> Bool {
        switch self {
        case .all: return true
        case .nonVideo: return !file.isVideo
        case .video: return file.isVideo
        }
    }
}

/// 批量清理结果排序方式
enum CloudCleanupSort: String, CaseIterable, Identifiable {
    case sizeDescending
    case sizeAscending
    case name
    case folder

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sizeDescending: return "大小从大到小"
        case .sizeAscending: return "大小从小到大"
        case .name: return "按名称"
        case .folder: return "按所在目录"
        }
    }
}

/// 扫描到的一个网盘文件及其所在路径
struct CloudCleanupCandidate: Identifiable, Equatable, Hashable {
    let file: P115File
    let folderPath: String

    var id: String { file.id }

    var sizeBytes: Int64 {
        Int64(max(0, file.size))
    }

    var sizeText: String {
        file.size <= 0 ? "0 B" : formatSize(file.size)
    }
}

/// 纯逻辑筛选与排序，便于无网络单测覆盖边界条件。
enum CloudSmallFileFilter {
    /// 仅匹配非文件夹、有效编号且大小严格小于 `thresholdBytes` 的文件。
    static func matches(_ file: P115File, thresholdBytes: Int64) -> Bool {
        guard thresholdBytes > 0, !file.isDir else { return false }
        let id = file.id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty, id != "0", file.size >= 0 else { return false }
        return Int64(file.size) < thresholdBytes
    }

    static func filter(
        _ candidates: [CloudCleanupCandidate],
        thresholdBytes: Int64,
        kind: CloudCleanupFileFilter = .all,
        sort: CloudCleanupSort = .sizeDescending
    ) -> [CloudCleanupCandidate] {
        let filtered = candidates.filter {
            matches($0.file, thresholdBytes: thresholdBytes) && kind.matches($0.file)
        }
        return filtered.sorted { lhs, rhs in
            switch sort {
            case .sizeDescending:
                if lhs.sizeBytes != rhs.sizeBytes { return lhs.sizeBytes > rhs.sizeBytes }
            case .sizeAscending:
                if lhs.sizeBytes != rhs.sizeBytes { return lhs.sizeBytes < rhs.sizeBytes }
            case .name:
                let order = lhs.file.name.localizedStandardCompare(rhs.file.name)
                if order != .orderedSame { return order == .orderedAscending }
            case .folder:
                let folderOrder = lhs.folderPath.localizedStandardCompare(rhs.folderPath)
                if folderOrder != .orderedSame { return folderOrder == .orderedAscending }
            }
            let nameOrder = lhs.file.name.localizedStandardCompare(rhs.file.name)
            if nameOrder != .orderedSame { return nameOrder == .orderedAscending }
            return lhs.id < rhs.id
        }
    }
}

/// 115 网盘批量清理控制器：
/// 1. 支持选择整个网盘或指定一个/多个文件夹作为清理范围；
/// 2. 支持默认 50 MB 与任意自定义大小阈值（KB / MB / GB）；
/// 3. 递归分页扫描所有非文件夹文件，保留目录路径，扫描完后可随时调整阈值与类型筛选而无需重复请求 115；
/// 4. 分批调用 `rb/delete` 移入 115 回收站，实时汇报进度，部分失败时保留已完成进度并允许重试剩余项。
@MainActor
final class CloudBatchCleanup: ObservableObject {
    enum Phase: Equatable {
        case configuring
        case scanning
        case review
        case deleting(completed: Int, total: Int)
        case done(deletedCount: Int, freedBytes: Int64, removedFromLibrary: Int)
        case failed(String, canResumeScan: Bool)
    }

    typealias FetchPage = @MainActor (String, Int) async throws -> Direct115FilePage
    typealias DeleteBatch = @MainActor ([String]) async throws -> Void

    private struct PendingFolder {
        let id: String
        let name: String
        let path: String
        var offset = 0
        var previousSignature = ""
    }

    @Published private(set) var phase: Phase = .configuring
    @Published var scopeTargets: [ScanFolderTarget]
    @Published var thresholdBytes: Int64 {
        didSet {
            let clamped = min(max(1, thresholdBytes), CloudCleanupThreshold.maxBytes)
            if clamped != thresholdBytes {
                thresholdBytes = clamped
                return
            }
            defaults.set(NSNumber(value: clamped), forKey: CloudCleanupThreshold.storageKey)
            recalculateLiveStats()
        }
    }
    @Published var filterKind: CloudCleanupFileFilter = .all
    @Published var sortOrder: CloudCleanupSort = .sizeDescending

    @Published private(set) var scannedFolders = 0
    @Published private(set) var discoveredFolders = 0
    @Published private(set) var totalScannedFiles = 0
    @Published private(set) var currentFolderName = ""
    @Published private(set) var liveMatchedCount = 0
    @Published private(set) var liveMatchedBytes: Int64 = 0

    @Published private(set) var allScannedFiles: [CloudCleanupCandidate] = []
    @Published var selectedIDs: Set<String> = []
    @Published var deletionFailure: String?

    private let appState: AppState
    private let library: MediaLibraryStore
    private let scanner: CloudLibraryScanner?
    private let recents: RecentStore?
    private let defaults: UserDefaults
    private let pageDelayNanoseconds: UInt64
    private let deleteBatchDelayNanoseconds: UInt64
    private let maxPageAttempts: Int
    private let retryBaseDelayNanoseconds: UInt64

    private var pendingFolders: [PendingFolder] = []
    private var visitedFolders = Set<String>()
    private var seenFileIDs = Set<String>()
    private var scanTask: Task<Void, Never>?
    private var deleteTask: Task<Void, Never>?
    private var scanGeneration: UInt64 = 0

    init(
        appState: AppState,
        library: MediaLibraryStore,
        scanner: CloudLibraryScanner? = nil,
        recents: RecentStore? = RecentStore.shared,
        initialScope: [ScanFolderTarget] = [],
        defaults: UserDefaults = .standard,
        pageDelayNanoseconds: UInt64 = 350_000_000,
        deleteBatchDelayNanoseconds: UInt64 = 300_000_000,
        maxPageAttempts: Int = 3,
        retryBaseDelayNanoseconds: UInt64 = 600_000_000
    ) {
        self.appState = appState
        self.library = library
        self.scanner = scanner
        self.recents = recents
        self.defaults = defaults
        self.pageDelayNanoseconds = pageDelayNanoseconds
        self.deleteBatchDelayNanoseconds = deleteBatchDelayNanoseconds
        self.maxPageAttempts = max(1, maxPageAttempts)
        self.retryBaseDelayNanoseconds = retryBaseDelayNanoseconds

        let normalized = CloudLibraryScanner.normalizedRoots(initialScope.map { (id: $0.id, name: $0.name) })
        self.scopeTargets = normalized.map { ScanFolderTarget(id: $0.id, name: $0.name) }

        if let stored = defaults.object(forKey: CloudCleanupThreshold.storageKey) as? NSNumber,
           stored.int64Value > 0,
           stored.int64Value <= CloudCleanupThreshold.maxBytes {
            self.thresholdBytes = stored.int64Value
        } else {
            self.thresholdBytes = CloudCleanupThreshold.defaultBytes
        }
    }

    // MARK: 派生数据

    var isWholeDrive: Bool { scopeTargets.isEmpty }

    var scopeLabel: String {
        guard !scopeTargets.isEmpty else { return "整个网盘" }
        return CloudLibraryScanner.scopeSummary(for: scopeTargets.map { (id: $0.id, name: $0.name) }) ?? "整个网盘"
    }

    var thresholdText: String {
        CloudCleanupThreshold.formatted(thresholdBytes)
    }

    /// 当前阈值下所有符合条件的文件（不受「全部 / 非视频 / 视频」分段影响）
    var allUnderThreshold: [CloudCleanupCandidate] {
        CloudSmallFileFilter.filter(allScannedFiles, thresholdBytes: thresholdBytes, kind: .all, sort: sortOrder)
    }

    /// 当前阈值 + 当前文件类型筛选 + 当前排序后显示在列表中的文件
    var visibleCandidates: [CloudCleanupCandidate] {
        CloudSmallFileFilter.filter(allScannedFiles, thresholdBytes: thresholdBytes, kind: filterKind, sort: sortOrder)
    }

    /// 供分段控件显示的各分类数量
    var countsByKind: (all: Int, nonVideo: Int, video: Int) {
        var nonVideo = 0
        var video = 0
        for item in allScannedFiles where CloudSmallFileFilter.matches(item.file, thresholdBytes: thresholdBytes) {
            if item.file.isVideo { video += 1 } else { nonVideo += 1 }
        }
        return (all: nonVideo + video, nonVideo: nonVideo, video: video)
    }

    /// 当前可见列表中被勾选的文件（删除只作用于可见且选中的项，避免误删其他筛选标签里未看到的文件）
    var visibleSelectedCandidates: [CloudCleanupCandidate] {
        visibleCandidates.filter { selectedIDs.contains($0.id) }
    }

    var visibleSelectedBytes: Int64 {
        visibleSelectedCandidates.reduce(0) { $0 + $1.sizeBytes }
    }

    var allVisibleSelected: Bool {
        let visible = visibleCandidates
        return !visible.isEmpty && visible.allSatisfy { selectedIDs.contains($0.id) }
    }

    /// 选中文件中已存在于 HPlayer 本机片库的视频数量
    var affectedLibraryVideoCount: Int {
        LibraryFileSync.affectedVideos(visibleSelectedCandidates.map(\.file), library: library, appState: appState).count
    }

    var hasRemainingUnderThreshold: Bool {
        !allUnderThreshold.isEmpty
    }

    // MARK: 范围与选择控制

    func setScope(_ targets: [ScanFolderTarget]) {
        let normalized = CloudLibraryScanner.normalizedRoots(targets.map { (id: $0.id, name: $0.name) })
        scopeTargets = normalized.map { ScanFolderTarget(id: $0.id, name: $0.name) }
    }

    func toggleSelection(_ id: String) {
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
        } else {
            selectedIDs.insert(id)
        }
    }

    func toggleSelectAllVisible() {
        let visibleIDs = Set(visibleCandidates.map(\.id))
        if allVisibleSelected {
            selectedIDs.subtract(visibleIDs)
        } else {
            selectedIDs.formUnion(visibleIDs)
        }
    }

    /// 在结果页调整阈值后，自动选中当前阈值下的全部符合条件文件，避免勾选状态残留。
    func updateThresholdInReview(_ newBytes: Int64) {
        thresholdBytes = newBytes
        selectedIDs = Set(allUnderThreshold.map(\.id))
    }

    // MARK: 扫描流程

    func startScan(fetchPage: FetchPage? = nil) {
        let resolvedFetch: FetchPage
        if let fetchPage {
            resolvedFetch = fetchPage
        } else {
            guard appState.isAuthenticated, let client = appState.directClient() else {
                phase = .failed("请先登录 115 网盘后再进行批量清理", canResumeScan: false)
                return
            }
            resolvedFetch = { cid, offset in
                try await client.filesPage(cid: cid, offset: offset, limit: 500)
            }
        }

        cancelTasks()
        allScannedFiles = []
        selectedIDs = []
        deletionFailure = nil
        seenFileIDs = []
        scannedFolders = 0
        totalScannedFiles = 0
        liveMatchedCount = 0
        liveMatchedBytes = 0

        let roots: [PendingFolder]
        if scopeTargets.isEmpty {
            roots = [PendingFolder(id: "0", name: "115 网盘", path: "网盘")]
        } else {
            roots = scopeTargets.map { PendingFolder(id: $0.id, name: $0.name, path: $0.name) }
        }
        pendingFolders = roots
        visitedFolders = Set(roots.map(\.id))
        discoveredFolders = roots.count
        currentFolderName = roots.first?.name ?? ""
        phase = .scanning
        launchScanLoop(fetchPage: resolvedFetch)
    }

    func resumeScan(fetchPage: FetchPage? = nil) {
        guard !pendingFolders.isEmpty else {
            enterReview()
            return
        }
        let resolvedFetch: FetchPage
        if let fetchPage {
            resolvedFetch = fetchPage
        } else {
            guard appState.isAuthenticated, let client = appState.directClient() else {
                phase = .failed("请先登录 115 网盘后再继续扫描", canResumeScan: false)
                return
            }
            resolvedFetch = { cid, offset in
                try await client.filesPage(cid: cid, offset: offset, limit: 500)
            }
        }

        cancelTasks()
        phase = .scanning
        launchScanLoop(fetchPage: resolvedFetch)
    }

    /// 停止扫描：可以选择直接查看目前已扫到的结果，或者回到配置页。
    func stopScan(showPartialResults: Bool = false) {
        cancelTasks()
        if showPartialResults && !allScannedFiles.isEmpty {
            enterReview()
        } else {
            pendingFolders = []
            phase = .configuring
        }
    }

    func resetToConfigure() {
        cancelTasks()
        pendingFolders = []
        deletionFailure = nil
        phase = .configuring
    }

    func returnToReview() {
        deletionFailure = nil
        selectedIDs = Set(allUnderThreshold.map(\.id))
        phase = .review
    }

    func cancel() {
        cancelTasks()
    }

    // MARK: 批量删除

    func deleteSelected(removeFromLibrary: Bool, deleteBatch: DeleteBatch? = nil) {
        let targets = visibleSelectedCandidates
        guard !targets.isEmpty else { return }

        let resolvedDelete: DeleteBatch
        if let deleteBatch {
            resolvedDelete = deleteBatch
        } else {
            guard appState.isAuthenticated, let client = appState.directClient() else {
                deletionFailure = "115 登录已失效，请重新登录后再试"
                return
            }
            resolvedDelete = { ids in
                try await client.moveToRecycleBin(ids)
            }
        }

        let sessionID = appState.sessionID
        let total = targets.count
        let batches = Direct115Client.batches(targets, size: Direct115Client.fileBatchSize)

        deleteTask?.cancel()
        deletionFailure = nil
        phase = .deleting(completed: 0, total: total)

        deleteTask = Task { [weak self] in
            guard let self else { return }
            var completedCount = 0
            var freedBytes: Int64 = 0
            var removedLibraryCount = 0

            for (index, batch) in batches.enumerated() {
                if Task.isCancelled || sessionID != self.appState.sessionID {
                    self.phase = .review
                    return
                }
                if index > 0 && self.deleteBatchDelayNanoseconds > 0 {
                    try? await Task.sleep(nanoseconds: self.deleteBatchDelayNanoseconds)
                }
                if Task.isCancelled || sessionID != self.appState.sessionID {
                    self.phase = .review
                    return
                }
                do {
                    try await resolvedDelete(batch.map(\.id))
                    guard sessionID == self.appState.sessionID else {
                        self.phase = .review
                        return
                    }
                    let batchIDs = Set(batch.map(\.id))
                    self.allScannedFiles.removeAll { batchIDs.contains($0.id) }
                    self.selectedIDs.subtract(batchIDs)
                    self.recalculateLiveStats()

                    let removed = LibraryFileSync.didDelete(
                        batch.map(\.file),
                        removeFromLibrary: removeFromLibrary,
                        library: self.library,
                        recents: self.recents,
                        scanner: self.scanner,
                        appState: self.appState
                    )
                    removedLibraryCount += removed
                    completedCount += batch.count
                    freedBytes += batch.reduce(0) { $0 + $1.sizeBytes }
                    self.phase = .deleting(completed: completedCount, total: total)
                } catch is CancellationError {
                    if removedLibraryCount > 0 { self.library.flush(background: true) }
                    self.phase = .review
                    return
                } catch {
                    if removedLibraryCount > 0 { self.library.flush(background: true) }
                    let remaining = total - completedCount
                    if completedCount > 0 {
                        self.deletionFailure = "已将 \(completedCount) 个文件移入回收站，剩余 \(remaining) 个失败：\(error.userMessage)"
                    } else {
                        self.deletionFailure = error.userMessage
                    }
                    self.phase = .review
                    return
                }
            }

            if removedLibraryCount > 0 {
                self.library.flush(background: true)
            }
            self.phase = .done(deletedCount: completedCount, freedBytes: freedBytes, removedFromLibrary: removedLibraryCount)
        }
    }

    // MARK: 内部实现

    private func cancelTasks() {
        scanGeneration &+= 1
        scanTask?.cancel()
        scanTask = nil
        deleteTask?.cancel()
        deleteTask = nil
    }

    private func enterReview() {
        selectedIDs = Set(allUnderThreshold.map(\.id))
        phase = .review
    }

    private func recalculateLiveStats() {
        var count = 0
        var bytes: Int64 = 0
        for item in allScannedFiles where CloudSmallFileFilter.matches(item.file, thresholdBytes: thresholdBytes) {
            count += 1
            bytes += item.sizeBytes
        }
        liveMatchedCount = count
        liveMatchedBytes = bytes
    }

    private func launchScanLoop(fetchPage: @escaping FetchPage) {
        let token = scanGeneration
        let sessionID = appState.sessionID
        scanTask = Task { [weak self] in
            guard let self else { return }
            var requestCount = 0
            while !Task.isCancelled, token == self.scanGeneration, sessionID == self.appState.sessionID,
                  let current = self.pendingFolders.first {
                self.currentFolderName = current.name
                if requestCount > 0 && self.pageDelayNanoseconds > 0 {
                    do {
                        try await Task.sleep(nanoseconds: self.pageDelayNanoseconds)
                    } catch {
                        return
                    }
                }
                guard !Task.isCancelled, token == self.scanGeneration, sessionID == self.appState.sessionID else { return }
                requestCount += 1
                do {
                    let page = try await self.fetchWithRetry(cid: current.id, offset: current.offset, fetchPage: fetchPage)
                    guard !Task.isCancelled, token == self.scanGeneration, sessionID == self.appState.sessionID else { return }

                    let signature = page.files.map { "\($0.isDir ? "d" : "f"):\($0.id)" }.joined(separator: ",")
                    if current.offset > 0, !page.files.isEmpty, signature == current.previousSignature {
                        throw APIError.server("115 返回了重复的文件分页，请稍后重试")
                    }

                    if let next = page.nextOffset {
                        guard next > current.offset, !page.files.isEmpty else {
                            throw APIError.server("115 文件分页未前进，请稍后重试")
                        }
                        self.pendingFolders[0].offset = next
                        self.pendingFolders[0].previousSignature = signature
                    } else {
                        self.pendingFolders.removeFirst()
                        self.scannedFolders += 1
                    }

                    var newlyAdded: [CloudCleanupCandidate] = []
                    for item in page.files {
                        if item.isDir {
                            let childID = item.id.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !childID.isEmpty, childID.allSatisfy(\.isNumber), childID != "0" else { continue }
                            if self.visitedFolders.insert(childID).inserted {
                                let childPath = current.path.isEmpty ? item.name : "\(current.path) / \(item.name)"
                                self.pendingFolders.append(PendingFolder(id: childID, name: item.name, path: childPath))
                                self.discoveredFolders += 1
                            }
                        } else {
                            let fileID = item.id.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !fileID.isEmpty, fileID != "0", self.seenFileIDs.insert(fileID).inserted else { continue }
                            let candidate = CloudCleanupCandidate(file: item, folderPath: current.path)
                            newlyAdded.append(candidate)
                            if CloudSmallFileFilter.matches(item, thresholdBytes: self.thresholdBytes) {
                                self.liveMatchedCount += 1
                                self.liveMatchedBytes += candidate.sizeBytes
                            }
                        }
                    }
                    if !newlyAdded.isEmpty {
                        self.allScannedFiles.append(contentsOf: newlyAdded)
                        self.totalScannedFiles = self.allScannedFiles.count
                    }
                } catch is CancellationError {
                    return
                } catch {
                    guard token == self.scanGeneration, sessionID == self.appState.sessionID else { return }
                    let folder = self.pendingFolders.first?.name ?? "115 网盘"
                    self.phase = .failed("\(folder)：\(error.userMessage)", canResumeScan: !self.pendingFolders.isEmpty)
                    return
                }
            }
            guard !Task.isCancelled, token == self.scanGeneration, sessionID == self.appState.sessionID else { return }
            self.enterReview()
        }
    }

    private func fetchWithRetry(cid: String, offset: Int, fetchPage: FetchPage) async throws -> Direct115FilePage {
        for attempt in 0..<maxPageAttempts {
            try Task.checkCancellation()
            do {
                return try await fetchPage(cid, offset)
            } catch {
                if error is CancellationError { throw error }
                guard attempt + 1 < maxPageAttempts, Self.isTransient(error) else { throw error }
                let delay = retryBaseDelayNanoseconds * UInt64(1 << attempt)
                if delay > 0 {
                    try await Task.sleep(nanoseconds: delay)
                }
            }
        }
        throw APIError.server("读取网盘目录失败，请重试")
    }

    private static func isTransient(_ error: Error) -> Bool {
        if let http = error as? Direct115HTTPError {
            return http.statusCode == 429 || (500...599).contains(http.statusCode)
        }
        return Direct115Client.isRetryableConnectionError(error)
    }
}
