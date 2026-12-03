import Foundation
#if canImport(UIKit)
import UIKit
#endif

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

/// 批量清理大小阈值的滑动档位、换算、校验与格式化。
/// 默认 50 MB，支持通过进度条拖动（1 MB ~ 2 GB，非线性精细刻度）以及手动精确输入任意正数。
enum CloudCleanupThreshold {
    static let defaultMB: Double = 50
    static let defaultBytes: Int64 = 50 * 1_048_576
    static let storageKey = "hplayer.cloudBatchCleanup.thresholdBytes"
    static let presetsMB: [Double] = [10, 20, 50, 100, 200, 500, 1024]
    /// 上限 100 TB，避免极端输入溢出 Int64
    static let maxBytes: Int64 = 100 * 1_099_511_627_776

    /// 33 档（索引 0...32）非线性拖动刻度：
    /// 0% = 1 MB · 25% = 50 MB（默认）· 50% = 200 MB · 75% = 500 MB · 100% = 2 GB。
    /// 小容量区间步长更密，拖动选择 10/20/50/100 MB 更顺手。
    static let sliderStopsMB: [Int] = [
        1, 2, 5, 10, 15, 20, 30, 40,
        50, 60, 70, 80, 90, 100, 120, 150,
        200, 220, 250, 280, 300, 350, 400, 450,
        500, 600, 700, 800, 900, 1024, 1280, 1536,
        2048,
    ]

    /// 进度条下方显示的五个等距主刻度（对应 0% / 25% / 50% / 75% / 100%）。
    static let sliderTickIndices: [Int] = [0, 8, 16, 24, 32]

    static var maxSliderIndex: Int { sliderStopsMB.count - 1 }

    static func bytes(atSliderIndex index: Int) -> Int64 {
        let clamped = min(max(0, index), sliderStopsMB.count - 1)
        return Int64(sliderStopsMB[clamped]) * CloudCleanupSizeUnit.mb.bytesMultiplier
    }

    static func label(atSliderIndex index: Int) -> String {
        formatted(bytes(atSliderIndex: index))
    }

    static func nearestSliderIndex(for totalBytes: Int64) -> Int {
        var bestIndex = 0
        var bestDistance = Int64.max
        for index in sliderStopsMB.indices {
            let stopBytes = bytes(atSliderIndex: index)
            let distance = abs(stopBytes - totalBytes)
            if distance < bestDistance {
                bestDistance = distance
                bestIndex = index
            }
        }
        return bestIndex
    }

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
            let quarters = (gbValue * 4).rounded()
            if abs(gbValue * 4 - quarters) < 0.001 || abs(gbValue * 10 - (gbValue * 10).rounded()) < 0.001 {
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

/// 批量清理列表的类型筛选
enum CloudCleanupFileFilter: String, CaseIterable, Identifiable {
    case all
    case nonVideo
    case video
    case emptyFolder

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "全部"
        case .nonVideo: return "非视频"
        case .video: return "视频"
        case .emptyFolder: return "空文件夹"
        }
    }

    func matches(_ candidate: CloudCleanupCandidate) -> Bool {
        switch self {
        case .all: return true
        case .nonVideo: return !candidate.isEmptyFolder && !candidate.file.isVideo
        case .video: return !candidate.isEmptyFolder && candidate.file.isVideo
        case .emptyFolder: return candidate.isEmptyFolder
        }
    }

    func matches(_ file: P115File) -> Bool {
        switch self {
        case .all: return true
        case .nonVideo: return !file.isDir && !file.isVideo
        case .video: return !file.isDir && file.isVideo
        case .emptyFolder: return file.isDir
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

/// 扫描到的一个网盘文件或可清理的空文件夹
struct CloudCleanupCandidate: Identifiable, Equatable, Hashable {
    let file: P115File
    let folderPath: String
    /// 扫描该条目时实际所属的父目录 ID（用于准确判断目录是否为空）
    let parentFolderID: String
    /// 空文件夹内部嵌套的空子文件夹数量（非目录恒为 0）
    let nestedEmptyFolderCount: Int

    init(
        file: P115File,
        folderPath: String,
        parentFolderID: String? = nil,
        nestedEmptyFolderCount: Int = 0
    ) {
        self.file = file
        self.folderPath = folderPath
        self.parentFolderID = parentFolderID ?? file.parentId
        self.nestedEmptyFolderCount = max(0, nestedEmptyFolderCount)
    }

    var id: String { file.id }
    var isEmptyFolder: Bool { file.isDir }

    var sizeBytes: Int64 {
        isEmptyFolder ? 0 : Int64(max(0, file.size))
    }

    var sizeText: String {
        if isEmptyFolder {
            return nestedEmptyFolderCount > 0 ? "空文件夹 · 含 \(nestedEmptyFolderCount) 个空子目录" : "空文件夹"
        }
        return file.size <= 0 ? "0 B" : formatSize(file.size)
    }
}

/// 扫描过程中记录的目录节点，用于安全判定空文件夹与嵌套空目录树。
struct CloudCleanupFolderNode: Equatable, Hashable {
    let id: String
    let parentID: String?
    let name: String
    /// 该文件夹自身所在的父路径（用于在列表中展示位置，例如「网盘 / 电影」）
    let parentPath: String
    /// 该文件夹自身的完整路径（例如「网盘 / 电影 / 空目录」）
    let fullPath: String
    var childFolderIDs: [String]
    /// 仅在该文件夹全部分页均完整读取完毕后才置为 true；未读完的目录绝不判为空。
    var completed: Bool
}

/// 自底向上计算空文件夹：
/// - 只有本身完整扫完、无任何直接文件、且所有子文件夹也完整扫完并为空的目录才判为空；
/// - 排除网盘根目录 `"0"` 及用户选择的顶层扫描根目录；
/// - 对嵌套空目录只返回最外层的空目录，一次删除即可连带清理内部空子目录，避免重复删 ID。
enum CloudEmptyFolderFinder {
    static func findTopmostEmptyFolders(
        nodes: [String: CloudCleanupFolderNode],
        remainingFiles: [CloudCleanupCandidate],
        protectedRootIDs: Set<String>
    ) -> [CloudCleanupCandidate] {
        guard !nodes.isEmpty else { return [] }

        var foldersWithFiles = Set<String>()
        for candidate in remainingFiles where !candidate.isEmptyFolder {
            if !candidate.parentFolderID.isEmpty { foldersWithFiles.insert(candidate.parentFolderID) }
            if !candidate.file.parentId.isEmpty { foldersWithFiles.insert(candidate.file.parentId) }
        }

        var memo: [String: Bool] = [:]
        var visiting = Set<String>()

        func isSubtreeEmpty(_ id: String) -> Bool {
            if let cached = memo[id] { return cached }
            guard !visiting.contains(id), let node = nodes[id], node.completed else {
                return false
            }
            if foldersWithFiles.contains(id) {
                memo[id] = false
                return false
            }
            visiting.insert(id)
            var empty = true
            for childID in node.childFolderIDs {
                if !isSubtreeEmpty(childID) {
                    empty = false
                    break
                }
            }
            visiting.remove(id)
            memo[id] = empty
            return empty
        }

        func countDescendants(_ id: String, seen: inout Set<String>) -> Int {
            guard let node = nodes[id] else { return 0 }
            var total = 0
            for childID in node.childFolderIDs where seen.insert(childID).inserted {
                total += 1 + countDescendants(childID, seen: &seen)
            }
            return total
        }

        var results: [CloudCleanupCandidate] = []
        for (id, node) in nodes {
            guard id != "0", !protectedRootIDs.contains(id), isSubtreeEmpty(id) else { continue }
            if let parentID = node.parentID,
               parentID != "0",
               !protectedRootIDs.contains(parentID),
               isSubtreeEmpty(parentID) {
                // 父目录本身就是空目录，保留最外层空目录即可
                continue
            }
            var seen: Set<String> = [id]
            let nested = countDescendants(id, seen: &seen)
            let dirFile = P115File(
                id: node.id,
                parentId: node.parentID ?? "0",
                name: node.name,
                isDir: true,
                kind: "folder",
                size: 0,
                pickCode: "",
                sha1: "",
                updatedAt: "",
                thumbUrl: ""
            )
            results.append(CloudCleanupCandidate(
                file: dirFile,
                folderPath: node.parentPath.isEmpty ? "网盘" : node.parentPath,
                parentFolderID: node.parentID ?? "0",
                nestedEmptyFolderCount: nested
            ))
        }

        return results.sorted { lhs, rhs in
            let pathOrder = lhs.folderPath.localizedStandardCompare(rhs.folderPath)
            if pathOrder != .orderedSame { return pathOrder == .orderedAscending }
            let nameOrder = lhs.file.name.localizedStandardCompare(rhs.file.name)
            if nameOrder != .orderedSame { return nameOrder == .orderedAscending }
            return lhs.id < rhs.id
        }
    }

    /// 收集某个文件夹及所有已记录子孙目录的 ID，用于删除后同步移出内存目录树。
    static func subtreeIDs(rootID: String, nodes: [String: CloudCleanupFolderNode]) -> Set<String> {
        var result: Set<String> = [rootID]
        var stack = [rootID]
        while let current = stack.popLast() {
            for childID in nodes[current]?.childFolderIDs ?? [] where result.insert(childID).inserted {
                stack.append(childID)
            }
        }
        return result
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
            matches($0.file, thresholdBytes: thresholdBytes) && kind.matches($0)
        }
        return sortCandidates(filtered, by: sort)
    }

    static func sortCandidates(_ candidates: [CloudCleanupCandidate], by sort: CloudCleanupSort) -> [CloudCleanupCandidate] {
        candidates.sorted { lhs, rhs in
            switch sort {
            case .sizeDescending:
                if lhs.isEmptyFolder != rhs.isEmptyFolder { return !lhs.isEmptyFolder }
                if lhs.sizeBytes != rhs.sizeBytes { return lhs.sizeBytes > rhs.sizeBytes }
            case .sizeAscending:
                if lhs.isEmptyFolder != rhs.isEmptyFolder { return lhs.isEmptyFolder }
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

/// 115 网盘批量清理控制器（长期存活于 `HomeStoreBag`，返回上一页或切换标签均不中断）：
/// 1. 支持按大小阈值清理小文件（进度条拖动 1 MB ~ 2 GB 或手动精确输入，默认 50 MB）；
/// 2. 支持同时或单独清理空文件夹（自底向上识别嵌套空目录，仅删除最外层空文件夹）；
/// 3. 支持选择整个网盘或指定一个/多个文件夹，扫描后可随时调整阈值/开关而无需重复扫描；
/// 4. 分批调用 `rb/delete` 移入 115 回收站，支持后台继续执行并在完成时弹出轻提示。
@MainActor
final class CloudBatchCleanup: ObservableObject {
    enum Phase: Equatable {
        case configuring
        case scanning
        case review
        case deleting(completed: Int, total: Int)
        case done(deletedFiles: Int, deletedFolders: Int, freedBytes: Int64, removedFromLibrary: Int)
        case failed(String, canResumeScan: Bool)
    }

    typealias FetchPage = @MainActor (String, Int) async throws -> Direct115FilePage
    typealias DeleteBatch = @MainActor ([String]) async throws -> Void

    private static let includeSmallFilesKey = "hplayer.cloudBatchCleanup.includeSmallFiles"
    private static let includeEmptyFoldersKey = "hplayer.cloudBatchCleanup.includeEmptyFolders"

    private struct PendingFolder {
        let id: String
        let parentID: String?
        let name: String
        let parentPath: String
        let fullPath: String
        var offset = 0
        var previousSignature = ""
    }

    @Published private(set) var phase: Phase = .configuring
    @Published var scopeTargets: [ScanFolderTarget]
    @Published var includeSmallFiles: Bool {
        didSet {
            defaults.set(includeSmallFiles, forKey: Self.includeSmallFilesKey)
            recalculateLiveStats()
        }
    }
    @Published var includeEmptyFolders: Bool {
        didSet {
            defaults.set(includeEmptyFolders, forKey: Self.includeEmptyFoldersKey)
            recalculateLiveStats()
        }
    }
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
    @Published private(set) var liveMatchedFileCount = 0
    @Published private(set) var liveMatchedEmptyFolderCount = 0
    @Published private(set) var liveMatchedBytes: Int64 = 0

    @Published private(set) var allScannedFiles: [CloudCleanupCandidate] = []
    @Published private(set) var emptyFolderCandidates: [CloudCleanupCandidate] = []
    @Published var selectedIDs: Set<String> = []
    @Published var deletionFailure: String?

    /// 当前批量清理页面是否正在屏幕展示：用于决定后台完成时是否弹出全局 HUD 轻提示。
    var isViewVisible = false
    /// 后台完成/失败时的通知回调（默认在 App 内弹 `HUD.show`，测试可替换）。
    var onBackgroundNotification: (@MainActor (String, HUDTone) -> Void)?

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
    private var scannedFolderNodes: [String: CloudCleanupFolderNode] = [:]
    private var protectedRootIDs: Set<String> = ["0"]
    private var activeSessionID: UUID?
    private var scanTask: Task<Void, Never>?
    private var deleteTask: Task<Void, Never>?
    private var scanGeneration: UInt64 = 0
    #if canImport(UIKit)
    private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    #endif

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
        retryBaseDelayNanoseconds: UInt64 = 600_000_000,
        onBackgroundNotification: (@MainActor (String, HUDTone) -> Void)? = nil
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
        self.onBackgroundNotification = onBackgroundNotification

        let normalized = CloudLibraryScanner.normalizedRoots(initialScope.map { (id: $0.id, name: $0.name) })
        self.scopeTargets = normalized.map { ScanFolderTarget(id: $0.id, name: $0.name) }

        var resolvedSmallFiles = defaults.object(forKey: Self.includeSmallFilesKey) != nil
            ? defaults.bool(forKey: Self.includeSmallFilesKey)
            : true
        let resolvedEmptyFolders = defaults.object(forKey: Self.includeEmptyFoldersKey) != nil
            ? defaults.bool(forKey: Self.includeEmptyFoldersKey)
            : false
        if !resolvedSmallFiles && !resolvedEmptyFolders {
            resolvedSmallFiles = true
        }
        self.includeSmallFiles = resolvedSmallFiles
        self.includeEmptyFolders = resolvedEmptyFolders

        if let stored = defaults.object(forKey: CloudCleanupThreshold.storageKey) as? NSNumber,
           stored.int64Value > 0,
           stored.int64Value <= CloudCleanupThreshold.maxBytes {
            self.thresholdBytes = stored.int64Value
        } else {
            self.thresholdBytes = CloudCleanupThreshold.defaultBytes
        }
    }

    // MARK: 派生状态

    var isBusy: Bool {
        switch phase {
        case .scanning, .deleting: return true
        default: return false
        }
    }

    /// 供网盘根页「批量清理」快捷入口显示的简短进行中状态。
    var rootBadgeText: String? {
        switch phase {
        case .scanning:
            return "扫描中"
        case .deleting(let completed, let total):
            return total > 0 ? "清理 \(completed)/\(total)" : "清理中"
        case .review:
            let count = allMatchedCandidates.count
            return count > 0 ? "待清理 \(count)" : nil
        default:
            return nil
        }
    }

    var hasAnyCleanupMode: Bool { includeSmallFiles || includeEmptyFolders }

    var isWholeDrive: Bool { scopeTargets.isEmpty }

    var scopeLabel: String {
        guard !scopeTargets.isEmpty else { return "整个网盘" }
        return CloudLibraryScanner.scopeSummary(for: scopeTargets.map { (id: $0.id, name: $0.name) }) ?? "整个网盘"
    }

    var thresholdText: String {
        CloudCleanupThreshold.formatted(thresholdBytes)
    }

    /// 兼容旧名：符合当前大小阈值的小文件数
    var liveMatchedCount: Int { liveMatchedFileCount }

    /// 当前启用清理模式下的全部匹配项（小文件 + 空文件夹）
    var allMatchedCandidates: [CloudCleanupCandidate] {
        var combined: [CloudCleanupCandidate] = []
        if includeSmallFiles {
            combined.append(contentsOf: allScannedFiles.filter {
                CloudSmallFileFilter.matches($0.file, thresholdBytes: thresholdBytes)
            })
        }
        if includeEmptyFolders {
            combined.append(contentsOf: emptyFolderCandidates)
        }
        return CloudSmallFileFilter.sortCandidates(combined, by: sortOrder)
    }

    /// 兼容旧名：当前阈值下的全部待清理项
    var allUnderThreshold: [CloudCleanupCandidate] { allMatchedCandidates }

    /// 当前界面中显示的匹配项（应用了「全部 / 非视频 / 视频 / 空文件夹」筛选与排序）
    var visibleCandidates: [CloudCleanupCandidate] {
        let filtered = allMatchedCandidates.filter { filterKind.matches($0) }
        return CloudSmallFileFilter.sortCandidates(filtered, by: sortOrder)
    }

    /// 供分段控件显示的各分类数量
    var countsByKind: (all: Int, nonVideo: Int, video: Int, emptyFolders: Int) {
        var nonVideo = 0
        var video = 0
        if includeSmallFiles {
            for item in allScannedFiles where CloudSmallFileFilter.matches(item.file, thresholdBytes: thresholdBytes) {
                if item.file.isVideo { video += 1 } else { nonVideo += 1 }
            }
        }
        let folders = includeEmptyFolders ? emptyFolderCandidates.count : 0
        return (all: nonVideo + video + folders, nonVideo: nonVideo, video: video, emptyFolders: folders)
    }

    /// 扫描已发现、但当前未开启「清理空文件夹」开关的空文件夹数（用于在结果页提供一键查看提示）
    var hiddenEmptyFolderCount: Int {
        includeEmptyFolders ? 0 : emptyFolderCandidates.count
    }

    /// 当前可见列表中被勾选的条目（删除只作用于可见且选中的项，避免误删其他筛选标签里未看到的条目）
    var visibleSelectedCandidates: [CloudCleanupCandidate] {
        visibleCandidates.filter { selectedIDs.contains($0.id) }
    }

    var visibleSelectedFileCount: Int {
        visibleSelectedCandidates.filter { !$0.isEmptyFolder }.count
    }

    var visibleSelectedFolderCount: Int {
        visibleSelectedCandidates.filter(\.isEmptyFolder).count
    }

    var visibleSelectedBytes: Int64 {
        visibleSelectedCandidates.reduce(0) { $0 + $1.sizeBytes }
    }

    var allVisibleSelected: Bool {
        let visible = visibleCandidates
        return !visible.isEmpty && visible.allSatisfy { selectedIDs.contains($0.id) }
    }

    /// 选中条目中已存在于 HPlayer 本机片库的视频数量
    var affectedLibraryVideoCount: Int {
        LibraryFileSync.affectedVideos(visibleSelectedCandidates.map(\.file), library: library, appState: appState).count
    }

    var hasRemainingUnderThreshold: Bool {
        !allMatchedCandidates.isEmpty
    }

    // MARK: 生命周期与会话同步

    /// 打开页面时调用：有进行中/待核对任务时保持原状不打断；空闲时按入口预填目录。
    func prepareForOpen(initialFolder: Crumb?) {
        syncSession()
        switch phase {
        case .configuring:
            if let folder = initialFolder, !folder.cid.isEmpty, folder.cid != "0" {
                setScope([ScanFolderTarget(id: folder.cid, name: folder.name)])
            }
        case .done:
            if let folder = initialFolder, !folder.cid.isEmpty, folder.cid != "0" {
                resetToConfigure()
                setScope([ScanFolderTarget(id: folder.cid, name: folder.name)])
            }
        case .scanning, .deleting, .review, .failed:
            break
        }
    }

    /// 账号切换或退出登录时终止旧账号的后台清理任务，避免跨账号误操作。
    func syncSession() {
        guard let activeSessionID, activeSessionID != appState.sessionID else { return }
        cancel()
        allScannedFiles = []
        emptyFolderCandidates = []
        scannedFolderNodes = [:]
        pendingFolders = []
        selectedIDs = []
        deletionFailure = nil
        scannedFolders = 0
        discoveredFolders = 0
        totalScannedFiles = 0
        liveMatchedFileCount = 0
        liveMatchedEmptyFolderCount = 0
        liveMatchedBytes = 0
        self.activeSessionID = nil
        phase = .configuring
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

    /// 在结果页调整阈值后，自动选中当前条件下的全部符合项，避免勾选状态残留。
    func updateThresholdInReview(_ newBytes: Int64) {
        thresholdBytes = newBytes
        selectedIDs = Set(allMatchedCandidates.map(\.id))
    }

    /// 在结果页一键展开已扫描到的空文件夹并切到「空文件夹」分类。
    func revealDiscoveredEmptyFolders() {
        includeEmptyFolders = true
        selectedIDs.formUnion(emptyFolderCandidates.map(\.id))
        filterKind = includeSmallFiles ? .emptyFolder : .all
    }

    // MARK: 扫描流程

    func startScan(fetchPage: FetchPage? = nil) {
        guard hasAnyCleanupMode else {
            phase = .failed("请至少开启「清理小文件」或「清理空文件夹」中的一项", canResumeScan: false)
            return
        }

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
        activeSessionID = appState.sessionID
        allScannedFiles = []
        emptyFolderCandidates = []
        scannedFolderNodes = [:]
        selectedIDs = []
        deletionFailure = nil
        seenFileIDs = []
        scannedFolders = 0
        totalScannedFiles = 0
        liveMatchedFileCount = 0
        liveMatchedEmptyFolderCount = 0
        liveMatchedBytes = 0
        filterKind = .all

        let roots: [PendingFolder]
        if scopeTargets.isEmpty {
            roots = [PendingFolder(id: "0", parentID: nil, name: "115 网盘", parentPath: "", fullPath: "网盘")]
            protectedRootIDs = ["0"]
        } else {
            roots = scopeTargets.map {
                PendingFolder(id: $0.id, parentID: nil, name: $0.name, parentPath: "网盘", fullPath: $0.name)
            }
            protectedRootIDs = Set(["0"] + scopeTargets.map(\.id))
        }

        for root in roots {
            scannedFolderNodes[root.id] = CloudCleanupFolderNode(
                id: root.id,
                parentID: root.parentID,
                name: root.name,
                parentPath: root.parentPath,
                fullPath: root.fullPath,
                childFolderIDs: [],
                completed: false
            )
        }

        pendingFolders = roots
        visitedFolders = Set(roots.map(\.id))
        discoveredFolders = roots.count
        currentFolderName = roots.first?.name ?? ""
        phase = .scanning
        beginSystemBackgroundTask()
        launchScanLoop(fetchPage: resolvedFetch)
    }

    func resumeScan(fetchPage: FetchPage? = nil) {
        guard !pendingFolders.isEmpty else {
            enterReview(notifyIfHidden: false)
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
        activeSessionID = appState.sessionID
        phase = .scanning
        beginSystemBackgroundTask()
        launchScanLoop(fetchPage: resolvedFetch)
    }

    /// 停止扫描：可以选择直接查看目前已扫到的结果，或者回到配置页。
    func stopScan(showPartialResults: Bool = false) {
        cancelTasks()
        endSystemBackgroundTask()
        if showPartialResults && (!allScannedFiles.isEmpty || !emptyFolderCandidates.isEmpty) {
            enterReview(notifyIfHidden: false)
        } else {
            pendingFolders = []
            phase = .configuring
        }
    }

    func resetToConfigure() {
        cancelTasks()
        endSystemBackgroundTask()
        pendingFolders = []
        deletionFailure = nil
        phase = .configuring
    }

    func returnToReview() {
        deletionFailure = nil
        recomputeEmptyFolders()
        if !includeSmallFiles {
            filterKind = .all
        } else if !includeEmptyFolders && filterKind == .emptyFolder {
            filterKind = .all
        }
        selectedIDs = Set(allMatchedCandidates.map(\.id))
        phase = .review
    }

    func cancel() {
        cancelTasks()
        endSystemBackgroundTask()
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
        activeSessionID = sessionID
        let total = targets.count
        let batches = Direct115Client.batches(targets, size: Direct115Client.fileBatchSize)

        deleteTask?.cancel()
        deletionFailure = nil
        phase = .deleting(completed: 0, total: total)
        beginSystemBackgroundTask()

        deleteTask = Task { [weak self] in
            guard let self else { return }
            defer { self.endSystemBackgroundTask() }
            var completedCount = 0
            var deletedFilesCount = 0
            var deletedFoldersCount = 0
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
                    let deletedFolderIDs = batch.filter(\.isEmptyFolder).map(\.id)
                    let deletedFileIDs = Set(batch.filter { !$0.isEmptyFolder }.map(\.id))

                    if !deletedFileIDs.isEmpty {
                        self.allScannedFiles.removeAll { deletedFileIDs.contains($0.id) }
                    }
                    if !deletedFolderIDs.isEmpty {
                        self.removeFoldersFromTree(deletedFolderIDs)
                    }
                    self.selectedIDs.subtract(batchIDs)
                    self.recomputeEmptyFolders()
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
                    deletedFilesCount += deletedFileIDs.count
                    deletedFoldersCount += deletedFolderIDs.count
                    freedBytes += batch.reduce(0) { $0 + $1.sizeBytes }
                    self.phase = .deleting(completed: completedCount, total: total)
                } catch is CancellationError {
                    if removedLibraryCount > 0 { self.library.flush(background: true) }
                    self.phase = .review
                    return
                } catch {
                    if removedLibraryCount > 0 { self.library.flush(background: true) }
                    let remaining = total - completedCount
                    let message: String
                    if completedCount > 0 {
                        message = "已将 \(completedCount) 项移入回收站，剩余 \(remaining) 项失败：\(error.userMessage)"
                    } else {
                        message = error.userMessage
                    }
                    self.deletionFailure = message
                    self.phase = .review
                    self.notifyIfBackground("批量清理未完全完成：\(message)", tone: .warning)
                    return
                }
            }

            if removedLibraryCount > 0 {
                self.library.flush(background: true)
            }
            self.phase = .done(
                deletedFiles: deletedFilesCount,
                deletedFolders: deletedFoldersCount,
                freedBytes: freedBytes,
                removedFromLibrary: removedLibraryCount
            )
            let summary = Self.deletedSummaryText(files: deletedFilesCount, folders: deletedFoldersCount)
            self.notifyIfBackground("批量清理完成，已将 \(summary)移入 115 回收站", tone: .success)
        }
    }

    static func deletedSummaryText(files: Int, folders: Int) -> String {
        var parts: [String] = []
        if files > 0 { parts.append("\(files) 个文件") }
        if folders > 0 { parts.append("\(folders) 个空文件夹") }
        return parts.joined(separator: "、")
    }

    // MARK: 内部实现

    private func cancelTasks() {
        scanGeneration &+= 1
        scanTask?.cancel()
        scanTask = nil
        deleteTask?.cancel()
        deleteTask = nil
    }

    private func enterReview(notifyIfHidden: Bool) {
        recomputeEmptyFolders()
        recalculateLiveStats()
        if !includeSmallFiles {
            filterKind = .all
        }
        selectedIDs = Set(allMatchedCandidates.map(\.id))
        phase = .review
        if notifyIfHidden {
            let count = allMatchedCandidates.count
            if count > 0 {
                notifyIfBackground("批量清理扫描完成，发现 \(count) 项可清理", tone: .success)
            } else {
                notifyIfBackground("批量清理扫描完成，未发现需要清理的项目", tone: .neutral)
            }
        }
    }

    private func recomputeEmptyFolders() {
        emptyFolderCandidates = CloudEmptyFolderFinder.findTopmostEmptyFolders(
            nodes: scannedFolderNodes,
            remainingFiles: allScannedFiles,
            protectedRootIDs: protectedRootIDs
        )
        liveMatchedEmptyFolderCount = emptyFolderCandidates.count
    }

    private func removeFoldersFromTree(_ folderIDs: [String]) {
        var toRemove = Set<String>()
        for id in folderIDs {
            toRemove.formUnion(CloudEmptyFolderFinder.subtreeIDs(rootID: id, nodes: scannedFolderNodes))
        }
        for id in toRemove {
            if let parentID = scannedFolderNodes[id]?.parentID {
                scannedFolderNodes[parentID]?.childFolderIDs.removeAll { toRemove.contains($0) }
            }
        }
        for id in toRemove {
            scannedFolderNodes.removeValue(forKey: id)
        }
    }

    private func recalculateLiveStats() {
        var count = 0
        var bytes: Int64 = 0
        for item in allScannedFiles where CloudSmallFileFilter.matches(item.file, thresholdBytes: thresholdBytes) {
            count += 1
            bytes += item.sizeBytes
        }
        liveMatchedFileCount = count
        liveMatchedBytes = bytes
        liveMatchedEmptyFolderCount = emptyFolderCandidates.count
    }

    private func notifyIfBackground(_ message: String, tone: HUDTone) {
        guard !isViewVisible else { return }
        if let onBackgroundNotification {
            onBackgroundNotification(message, tone)
        } else {
            HUD.show(message, tone)
        }
    }

    private func beginSystemBackgroundTask() {
        #if canImport(UIKit)
        guard backgroundTaskID == .invalid else { return }
        backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "hplayer.cloudBatchCleanup") { [weak self] in
            Task { @MainActor in
                self?.endSystemBackgroundTask()
            }
        }
        #endif
    }

    private func endSystemBackgroundTask() {
        #if canImport(UIKit)
        guard backgroundTaskID != .invalid else { return }
        let id = backgroundTaskID
        backgroundTaskID = .invalid
        UIApplication.shared.endBackgroundTask(id)
        #endif
    }

    private func launchScanLoop(fetchPage: @escaping FetchPage) {
        let token = scanGeneration
        let sessionID = appState.sessionID
        scanTask = Task { [weak self] in
            guard let self else { return }
            defer { self.endSystemBackgroundTask() }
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

                    var newlyAdded: [CloudCleanupCandidate] = []
                    for item in page.files {
                        if item.isDir {
                            let childID = item.id.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !childID.isEmpty, childID.allSatisfy(\.isNumber), childID != "0" else { continue }
                            if self.scannedFolderNodes[current.id]?.childFolderIDs.contains(childID) == false {
                                self.scannedFolderNodes[current.id]?.childFolderIDs.append(childID)
                            }
                            if self.visitedFolders.insert(childID).inserted {
                                let childFullPath = current.fullPath.isEmpty ? item.name : "\(current.fullPath) / \(item.name)"
                                self.scannedFolderNodes[childID] = CloudCleanupFolderNode(
                                    id: childID,
                                    parentID: current.id,
                                    name: item.name,
                                    parentPath: current.fullPath,
                                    fullPath: childFullPath,
                                    childFolderIDs: [],
                                    completed: false
                                )
                                self.pendingFolders.append(PendingFolder(
                                    id: childID,
                                    parentID: current.id,
                                    name: item.name,
                                    parentPath: current.fullPath,
                                    fullPath: childFullPath
                                ))
                                self.discoveredFolders += 1
                            }
                        } else {
                            let fileID = item.id.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !fileID.isEmpty, fileID != "0", self.seenFileIDs.insert(fileID).inserted else { continue }
                            let candidate = CloudCleanupCandidate(
                                file: item,
                                folderPath: current.fullPath,
                                parentFolderID: current.id
                            )
                            newlyAdded.append(candidate)
                            if CloudSmallFileFilter.matches(item, thresholdBytes: self.thresholdBytes) {
                                self.liveMatchedFileCount += 1
                                self.liveMatchedBytes += candidate.sizeBytes
                            }
                        }
                    }

                    if !newlyAdded.isEmpty {
                        self.allScannedFiles.append(contentsOf: newlyAdded)
                        self.totalScannedFiles = self.allScannedFiles.count
                    }

                    if let next = page.nextOffset {
                        guard next > current.offset, !page.files.isEmpty else {
                            throw APIError.server("115 文件分页未前进，请稍后重试")
                        }
                        self.pendingFolders[0].offset = next
                        self.pendingFolders[0].previousSignature = signature
                    } else {
                        self.scannedFolderNodes[current.id]?.completed = true
                        self.pendingFolders.removeFirst()
                        self.scannedFolders += 1
                        if self.includeEmptyFolders {
                            self.recomputeEmptyFolders()
                        }
                    }
                } catch is CancellationError {
                    return
                } catch {
                    guard token == self.scanGeneration, sessionID == self.appState.sessionID else { return }
                    let folder = self.pendingFolders.first?.name ?? "115 网盘"
                    let reason = "\(folder)：\(error.userMessage)"
                    self.phase = .failed(reason, canResumeScan: !self.pendingFolders.isEmpty)
                    self.notifyIfBackground("批量清理扫描暂停：\(reason)", tone: .warning)
                    return
                }
            }
            guard !Task.isCancelled, token == self.scanGeneration, sessionID == self.appState.sessionID else { return }
            self.enterReview(notifyIfHidden: true)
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
