import XCTest
@testable import HPlayer

private func cleanupFile(
    _ id: String,
    parent: String = "0",
    name: String? = nil,
    isDir: Bool = false,
    isVideo: Bool = false,
    size: Int = 0
) -> P115File {
    let resolvedName = name ?? (isDir ? "folder-\(id)" : "\(id).\(isVideo ? "mp4" : "txt")")
    return P115File(
        id: id,
        parentId: parent,
        name: resolvedName,
        isDir: isDir,
        kind: isDir ? "folder" : (isVideo ? "video" : "txt"),
        size: size,
        pickCode: isDir ? "" : "pc-\(id)",
        sha1: "",
        updatedAt: "",
        thumbUrl: ""
    )
}

// MARK: - 阈值解析、进度条刻度与格式化

final class CloudCleanupThresholdTests: XCTestCase {
    func testDefaultThresholdIs50MB() {
        XCTAssertEqual(CloudCleanupThreshold.defaultBytes, 50 * 1_048_576)
        XCTAssertEqual(CloudCleanupThreshold.formatted(CloudCleanupThreshold.defaultBytes), "50 MB")
    }

    func testSliderStopsAndQuarterTicksMatchExpectedScale() {
        XCTAssertEqual(CloudCleanupThreshold.sliderTickIndices, [0, 8, 16, 24, 32])
        XCTAssertEqual(CloudCleanupThreshold.label(atSliderIndex: 0), "1 MB")
        XCTAssertEqual(CloudCleanupThreshold.label(atSliderIndex: 8), "50 MB")
        XCTAssertEqual(CloudCleanupThreshold.label(atSliderIndex: 16), "200 MB")
        XCTAssertEqual(CloudCleanupThreshold.label(atSliderIndex: 24), "500 MB")
        XCTAssertEqual(CloudCleanupThreshold.label(atSliderIndex: 32), "2 GB")

        XCTAssertEqual(CloudCleanupThreshold.nearestSliderIndex(for: CloudCleanupThreshold.defaultBytes), 8)
        XCTAssertEqual(CloudCleanupThreshold.nearestSliderIndex(for: 1_073_741_824), 29)
        XCTAssertEqual(CloudCleanupThreshold.nearestSliderIndex(for: 512 * 1_024), 0)
        XCTAssertEqual(CloudCleanupThreshold.nearestSliderIndex(for: 5 * 1_073_741_824), 32)
    }

    func testParsesValidCustomSizesAcrossUnits() {
        XCTAssertEqual(CloudCleanupThreshold.parse("50", unit: .mb), 50 * 1_048_576)
        XCTAssertEqual(CloudCleanupThreshold.parse("512", unit: .kb), 512 * 1_024)
        XCTAssertEqual(CloudCleanupThreshold.parse("1.5", unit: .gb), Int64(1.5 * 1_073_741_824))
        XCTAssertEqual(CloudCleanupThreshold.parse(" 12。5 ", unit: .mb), Int64(12.5 * 1_048_576))
    }

    func testRejectsZeroNegativeEmptyAndOverflow() {
        XCTAssertNil(CloudCleanupThreshold.parse("", unit: .mb))
        XCTAssertNil(CloudCleanupThreshold.parse("   ", unit: .mb))
        XCTAssertNil(CloudCleanupThreshold.parse("0", unit: .mb))
        XCTAssertNil(CloudCleanupThreshold.parse("-5", unit: .mb))
        XCTAssertNil(CloudCleanupThreshold.parse("abc", unit: .mb))
        XCTAssertNil(CloudCleanupThreshold.parse("999999999", unit: .gb))
    }

    func testDecomposeAndFormatRoundTrip() {
        let fifty = CloudCleanupThreshold.decompose(50 * 1_048_576)
        XCTAssertEqual(fifty.text, "50")
        XCTAssertEqual(fifty.unit, .mb)

        let oneGB = CloudCleanupThreshold.decompose(1_073_741_824)
        XCTAssertEqual(oneGB.text, "1")
        XCTAssertEqual(oneGB.unit, .gb)

        let halfMB = CloudCleanupThreshold.decompose(512 * 1_024)
        XCTAssertEqual(halfMB.text, "512")
        XCTAssertEqual(halfMB.unit, .kb)
        XCTAssertEqual(CloudCleanupThreshold.formatted(512 * 1_024), "512 KB")
    }
}

// MARK: - 小文件筛选与排序

final class CloudSmallFileFilterTests: XCTestCase {
    func testStrictlyLessThanThresholdAndExcludesFolders() {
        let threshold = CloudCleanupThreshold.defaultBytes // 50 MB
        let folder = cleanupFile("100", isDir: true, size: 0)
        let emptyFile = cleanupFile("101", isVideo: false, size: 0)
        let smallTxt = cleanupFile("102", isVideo: false, size: 12 * 1_048_576)
        let justUnder = cleanupFile("103", isVideo: true, size: Int(threshold - 1))
        let exactThreshold = cleanupFile("104", isVideo: true, size: Int(threshold))
        let largeVideo = cleanupFile("105", isVideo: true, size: 800 * 1_048_576)

        let candidates = [folder, emptyFile, smallTxt, justUnder, exactThreshold, largeVideo]
            .map { CloudCleanupCandidate(file: $0, folderPath: "网盘") }

        let matched = CloudSmallFileFilter.filter(candidates, thresholdBytes: threshold)
        XCTAssertEqual(matched.map(\.id), ["103", "102", "101"], "Size-descending order; folders and >= threshold excluded")
    }

    func testFiltersByKindAndSortsByOrder() {
        let a = CloudCleanupCandidate(file: cleanupFile("1", name: "b.txt", isVideo: false, size: 100), folderPath: "网盘 / B")
        let b = CloudCleanupCandidate(file: cleanupFile("2", name: "a.mp4", isVideo: true, size: 200), folderPath: "网盘 / A")
        let c = CloudCleanupCandidate(file: cleanupFile("3", name: "c.nfo", isVideo: false, size: 50), folderPath: "网盘 / A")

        let nonVideos = CloudSmallFileFilter.filter([a, b, c], thresholdBytes: 1_000, kind: .nonVideo, sort: .sizeAscending)
        XCTAssertEqual(nonVideos.map(\.id), ["3", "1"])

        let videos = CloudSmallFileFilter.filter([a, b, c], thresholdBytes: 1_000, kind: .video, sort: .sizeDescending)
        XCTAssertEqual(videos.map(\.id), ["2"])

        let byName = CloudSmallFileFilter.filter([a, b, c], thresholdBytes: 1_000, kind: .all, sort: .name)
        XCTAssertEqual(byName.map(\.id), ["2", "1", "3"])

        let byFolder = CloudSmallFileFilter.filter([a, b, c], thresholdBytes: 1_000, kind: .all, sort: .folder)
        XCTAssertEqual(byFolder.map(\.id), ["2", "3", "1"])
    }
}

// MARK: - 空文件夹判定

final class CloudEmptyFolderFinderTests: XCTestCase {
    private func node(
        _ id: String,
        parent: String? = "0",
        name: String,
        parentPath: String = "网盘",
        children: [String] = [],
        completed: Bool = true
    ) -> CloudCleanupFolderNode {
        let full = parentPath.isEmpty ? name : "\(parentPath) / \(name)"
        return CloudCleanupFolderNode(
            id: id,
            parentID: parent,
            name: name,
            parentPath: parentPath,
            fullPath: full,
            childFolderIDs: children,
            completed: completed
        )
    }

    func testFindsDirectAndCollapsesNestedEmptyFoldersWhileProtectingRootsAndIncompleteSubtrees() {
        let nodes: [String: CloudCleanupFolderNode] = [
            "0": node("0", parent: nil, name: "115 网盘", parentPath: "", children: ["10", "20", "30", "40"]),
            // 10 有电影文件，但里面 11 是空目录 -> 只报 11
            "10": node("10", parent: "0", name: "电影", children: ["11"]),
            "11": node("11", parent: "10", name: "空子目录", parentPath: "网盘 / 电影"),
            // 20 下面只有嵌套空目录 21 -> 22 -> 只报最外层 20，并记录含 2 个空子目录
            "20": node("20", parent: "0", name: "嵌套空目录", children: ["21"]),
            "21": node("21", parent: "20", name: "层2", parentPath: "网盘 / 嵌套空目录", children: ["22"]),
            "22": node("22", parent: "21", name: "层3", parentPath: "网盘 / 嵌套空目录 / 层2"),
            // 30 还没扫完 -> 绝对不能判为空
            "30": node("30", parent: "0", name: "未扫完目录", completed: false),
            // 40 含未扫完的子目录 41 -> 40 也绝不能判为空
            "40": node("40", parent: "0", name: "含未扫完子目录", children: ["41"]),
            "41": node("41", parent: "40", name: "未扫完子目录", parentPath: "网盘 / 含未扫完子目录", completed: false),
        ]
        let files = [
            CloudCleanupCandidate(
                file: cleanupFile("901", parent: "10", name: "movie.mkv", isVideo: true, size: 1_000_000_000),
                folderPath: "网盘 / 电影",
                parentFolderID: "10"
            )
        ]

        let found = CloudEmptyFolderFinder.findTopmostEmptyFolders(
            nodes: nodes,
            remainingFiles: files,
            protectedRootIDs: ["0"]
        )
        XCTAssertEqual(Set(found.map(\.id)), Set(["11", "20"]))
        let nested = found.first { $0.id == "20" }
        XCTAssertEqual(nested?.nestedEmptyFolderCount, 2)
        XCTAssertEqual(nested?.sizeText, "空文件夹 · 含 2 个空子目录")

        let direct = found.first { $0.id == "11" }
        XCTAssertEqual(direct?.nestedEmptyFolderCount, 0)
        XCTAssertEqual(direct?.folderPath, "网盘 / 电影")
    }

    func testProtectedScopeRootIsNeverDeletedEvenWhenEmpty() {
        let nodes: [String: CloudCleanupFolderNode] = [
            "50": node("50", parent: nil, name: "下载目录", parentPath: "网盘", children: ["51"]),
            "51": node("51", parent: "50", name: "空任务目录", parentPath: "下载目录"),
        ]
        let found = CloudEmptyFolderFinder.findTopmostEmptyFolders(
            nodes: nodes,
            remainingFiles: [],
            protectedRootIDs: ["0", "50"]
        )
        XCTAssertEqual(found.map(\.id), ["51"], "Protected scope root 50 must remain intact")
    }

    func testCycleInFolderGraphDoesNotHangAndIsNotMarkedEmpty() {
        let nodes: [String: CloudCleanupFolderNode] = [
            "0": node("0", parent: nil, name: "115 网盘", parentPath: "", children: ["60"]),
            "60": node("60", parent: "0", name: "A", children: ["61"]),
            "61": node("61", parent: "60", name: "B", children: ["60"]),
        ]
        let found = CloudEmptyFolderFinder.findTopmostEmptyFolders(
            nodes: nodes,
            remainingFiles: [],
            protectedRootIDs: ["0"]
        )
        XCTAssertTrue(found.isEmpty)
    }
}

// MARK: - 批量清理控制器状态机

@MainActor
final class CloudBatchCleanupTests: XCTestCase {
    private func makeFixture(
        initialScope: [ScanFolderTarget] = [],
        onBackgroundNotification: (@MainActor (String, HUDTone) -> Void)? = nil
    ) -> (CloudBatchCleanup, MediaLibraryStore, AppState, UserDefaults) {
        let suite = "CloudBatchCleanupTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let appState = AppState(cookieLoader: { "UID=998877_1; CID=test" })
        let library = MediaLibraryStore(defaults: defaults)
        let cleanup = CloudBatchCleanup(
            appState: appState,
            library: library,
            scanner: nil,
            recents: nil,
            initialScope: initialScope,
            defaults: defaults,
            pageDelayNanoseconds: 0,
            deleteBatchDelayNanoseconds: 0,
            maxPageAttempts: 2,
            retryBaseDelayNanoseconds: 0,
            onBackgroundNotification: onBackgroundNotification
        )
        return (cleanup, library, appState, defaults)
    }

    private func waitUntil(_ predicate: @escaping @MainActor () -> Bool, timeout: TimeInterval = 3.0) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !predicate(), Date() < deadline {
            try? await Task.sleep(nanoseconds: 15_000_000)
        }
    }

    func testPersistsCustomThresholdAcrossInstances() {
        let (first, library, appState, defaults) = makeFixture()
        XCTAssertEqual(first.thresholdBytes, 50 * 1_048_576)

        let custom: Int64 = 120 * 1_048_576
        first.thresholdBytes = custom

        let second = CloudBatchCleanup(
            appState: appState,
            library: library,
            scanner: nil,
            recents: nil,
            defaults: defaults,
            pageDelayNanoseconds: 0,
            deleteBatchDelayNanoseconds: 0
        )
        XCTAssertEqual(second.thresholdBytes, custom)
    }

    func testScansRecursivelyWithPaginationAndAllowsLiveThresholdAdjustment() async {
        let (cleanup, _, _, _) = makeFixture()
        let pages: [String: [Direct115FilePage]] = [
            "0": [
                Direct115FilePage(
                    files: [
                        cleanupFile("10", parent: "0", name: "电影", isDir: true),
                        cleanupFile("101", parent: "0", name: "readme.txt", isVideo: false, size: 5 * 1_048_576),
                    ],
                    nextOffset: 2
                ),
                Direct115FilePage(
                    files: [
                        cleanupFile("102", parent: "0", name: "trailer.mp4", isVideo: true, size: 80 * 1_048_576),
                    ],
                    nextOffset: nil
                ),
            ],
            "10": [
                Direct115FilePage(
                    files: [
                        cleanupFile("10", parent: "10", name: "循环目录", isDir: true), // 循环保护
                        cleanupFile("201", parent: "10", name: "ad.mp4", isVideo: true, size: 25 * 1_048_576),
                        cleanupFile("202", parent: "10", name: "movie.mkv", isVideo: true, size: 2_000 * 1_048_576),
                    ],
                    nextOffset: nil
                ),
            ],
        ]

        var offsetsRead: [String] = []
        cleanup.startScan { cid, offset in
            offsetsRead.append("\(cid):\(offset)")
            let list = pages[cid] ?? []
            if offset == 0, let first = list.first { return first }
            if offset == 2, list.count > 1 { return list[1] }
            return Direct115FilePage(files: [], nextOffset: nil)
        }

        await waitUntil { cleanup.phase == .review }
        XCTAssertEqual(cleanup.phase, .review)
        XCTAssertEqual(cleanup.scannedFolders, 2)
        XCTAssertEqual(cleanup.totalScannedFiles, 4)
        XCTAssertEqual(Set(cleanup.visibleCandidates.map(\.id)), Set(["101", "201"]))
        XCTAssertEqual(cleanup.visibleCandidates.first { $0.id == "201" }?.folderPath, "网盘 / 电影")
        XCTAssertEqual(cleanup.selectedIDs, Set(["101", "201"]))

        // 不重扫网盘，直接把阈值改成 100 MB -> 80 MB 的 trailer.mp4 立即出现
        let requestsBefore = offsetsRead.count
        cleanup.updateThresholdInReview(100 * 1_048_576)
        XCTAssertEqual(offsetsRead.count, requestsBefore)
        XCTAssertEqual(Set(cleanup.visibleCandidates.map(\.id)), Set(["101", "102", "201"]))
        XCTAssertEqual(cleanup.selectedIDs, Set(["101", "102", "201"]))
    }

    func testEmptyFolderModeAndDynamicDetectionAfterDeletingSmallFiles() async {
        let (cleanup, library, appState, _) = makeFixture()
        cleanup.includeSmallFiles = true
        cleanup.includeEmptyFolders = true
        library.recordFolders(["20": CloudFolderEntry(parent: "0", name: "本来就空")], for: appState)

        cleanup.startScan { cid, _ in
            switch cid {
            case "0":
                return Direct115FilePage(
                    files: [
                        cleanupFile("20", parent: "0", name: "本来就空", isDir: true),
                        cleanupFile("30", parent: "0", name: "只有小文件", isDir: true),
                    ],
                    nextOffset: nil
                )
            case "20":
                return Direct115FilePage(files: [], nextOffset: nil)
            case "30":
                return Direct115FilePage(
                    files: [cleanupFile("301", parent: "30", name: "ad.txt", isVideo: false, size: 1024)],
                    nextOffset: nil
                )
            default:
                return Direct115FilePage(files: [], nextOffset: nil)
            }
        }

        await waitUntil { cleanup.phase == .review }
        XCTAssertEqual(Set(cleanup.visibleCandidates.map(\.id)), Set(["20", "301"]))
        XCTAssertEqual(cleanup.countsByKind.emptyFolders, 1)

        var deletedIDs: [String] = []
        cleanup.deleteSelected(removeFromLibrary: true) { batch in
            deletedIDs.append(contentsOf: batch)
        }
        await waitUntil {
            if case .done = cleanup.phase { return true }
            return false
        }

        XCTAssertEqual(Set(deletedIDs), Set(["20", "301"]))
        if case .done(let files, let folders, let bytes, _) = cleanup.phase {
            XCTAssertEqual(files, 1)
            XCTAssertEqual(folders, 1)
            XCTAssertEqual(bytes, 1024)
        } else {
            XCTFail("Expected .done phase")
        }
        XCTAssertNil(library.folders(for: appState)["20"], "Deleted folder should be removed from local folder records")

        // 删掉 301 后，文件夹 30 自动成为新的空文件夹，无需重新扫描
        XCTAssertEqual(cleanup.emptyFolderCandidates.map(\.id), ["30"])
        XCTAssertTrue(cleanup.hasRemainingUnderThreshold)
    }

    func testBackgroundSurvivalDoesNotInterruptWhenLeavingPageAndNotifiesOnCompletion() async {
        var notifications: [(String, HUDTone)] = []
        let (cleanup, _, _, _) = makeFixture { message, tone in
            notifications.append((message, tone))
        }
        cleanup.isViewVisible = true

        cleanup.startScan { cid, _ in
            try await Task.sleep(nanoseconds: 60_000_000)
            if cid == "0" {
                return Direct115FilePage(
                    files: [cleanupFile("401", parent: "0", name: "small.txt", isVideo: false, size: 2048)],
                    nextOffset: nil
                )
            }
            return Direct115FilePage(files: [], nextOffset: nil)
        }

        // 模拟用户返回上一页：页面消失，但任务继续运行
        cleanup.isViewVisible = false
        XCTAssertTrue(cleanup.isBusy)
        XCTAssertEqual(cleanup.rootBadgeText, "扫描中")

        // 模拟用户中途从另一个目录重新打开入口：正在扫描时不覆盖状态
        cleanup.prepareForOpen(initialFolder: Crumb(cid: "999", name: "其他目录"))
        XCTAssertTrue(cleanup.isWholeDrive)

        await waitUntil { cleanup.phase == .review }
        XCTAssertEqual(cleanup.visibleCandidates.map(\.id), ["401"])
        XCTAssertEqual(notifications.count, 1)
        XCTAssertEqual(notifications.first?.1, .success)

        // 删除期间也模拟返回上一页：后台继续删除并完成通知
        cleanup.isViewVisible = false
        cleanup.deleteSelected(removeFromLibrary: false) { _ in
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertTrue(cleanup.isBusy)

        await waitUntil {
            if case .done = cleanup.phase { return true }
            return false
        }
        XCTAssertEqual(notifications.count, 2)
        XCTAssertTrue(notifications.last?.0.contains("1 个文件") == true)
    }

    func testDeleteRespectsVisibleFilterBatchesBy100AndSyncsLibrary() async {
        let (cleanup, library, appState, _) = makeFixture()
        let smallVideo = cleanupFile("301", parent: "0", name: "sample.mp4", isVideo: true, size: 10 * 1_048_576)
        let smallDocs = (1...120).map { idx in
            cleanupFile("\(1000 + idx)", parent: "0", name: "junk-\(idx).txt", isVideo: false, size: 1_024)
        }
        library.add([smallVideo], for: appState)

        cleanup.startScan { _, _ in
            Direct115FilePage(files: [smallVideo] + smallDocs, nextOffset: nil)
        }
        await waitUntil { cleanup.phase == .review }
        XCTAssertEqual(cleanup.visibleCandidates.count, 121)

        // 切到「非视频」标签，只删除非视频文件；视频文件虽然也被选中，但不可见，不应被误删
        cleanup.filterKind = .nonVideo
        var batchesSent: [[String]] = []
        cleanup.deleteSelected(removeFromLibrary: true) { batch in
            batchesSent.append(batch)
        }
        await waitUntil {
            if case .done = cleanup.phase { return true }
            return false
        }

        XCTAssertEqual(batchesSent.map(\.count), [100, 20])
        if case .done(let deletedFiles, let deletedFolders, let freedBytes, let removedFromLibrary) = cleanup.phase {
            XCTAssertEqual(deletedFiles, 120)
            XCTAssertEqual(deletedFolders, 0)
            XCTAssertEqual(freedBytes, 120 * 1_024)
            XCTAssertEqual(removedFromLibrary, 0)
        } else {
            XCTFail("Expected .done phase")
        }
        XCTAssertEqual(library.files(for: appState).map(\.id), ["301"], "Hidden video must stay untouched")

        // 返回结果页并切回全部，再删除剩余的视频并同步清理片库
        cleanup.returnToReview()
        cleanup.filterKind = .all
        XCTAssertEqual(cleanup.visibleCandidates.map(\.id), ["301"])
        cleanup.deleteSelected(removeFromLibrary: true) { _ in }
        await waitUntil {
            if case .done = cleanup.phase { return true }
            return false
        }
        if case .done(let deletedFiles, _, _, let removedFromLibrary) = cleanup.phase {
            XCTAssertEqual(deletedFiles, 1)
            XCTAssertEqual(removedFromLibrary, 1)
        } else {
            XCTFail("Expected .done phase")
        }
        XCTAssertTrue(library.files(for: appState).isEmpty)
    }

    func testPartialBatchDeleteFailurePreservesCompletedProgress() async {
        let (cleanup, _, _, _) = makeFixture()
        let files = (1...120).map { idx in
            cleanupFile("\(2000 + idx)", parent: "0", name: "f-\(idx).nfo", isVideo: false, size: 2_048)
        }
        cleanup.startScan { _, _ in Direct115FilePage(files: files, nextOffset: nil) }
        await waitUntil { cleanup.phase == .review }

        var callCount = 0
        cleanup.deleteSelected(removeFromLibrary: false) { _ in
            callCount += 1
            if callCount == 2 {
                throw APIError.server("网络波动")
            }
        }
        await waitUntil { cleanup.phase == .review && cleanup.deletionFailure != nil }

        XCTAssertEqual(cleanup.visibleCandidates.count, 20, "First 100 deleted items must be removed")
        XCTAssertEqual(cleanup.selectedIDs.count, 20, "Remaining 20 items stay selected for retry")
        XCTAssertTrue(cleanup.deletionFailure?.contains("100") == true)
        XCTAssertTrue(cleanup.deletionFailure?.contains("20") == true)
    }

    func testResumeScanContinuesFromFailedFolder() async {
        let (cleanup, _, _, _) = makeFixture()
        var failSecondFolder = true
        cleanup.startScan { cid, _ in
            if cid == "0" {
                return Direct115FilePage(
                    files: [
                        cleanupFile("50", parent: "0", name: "子目录", isDir: true),
                        cleanupFile("501", parent: "0", name: "a.txt", isVideo: false, size: 100),
                    ],
                    nextOffset: nil
                )
            }
            if failSecondFolder {
                throw APIError.server("115 限流")
            }
            return Direct115FilePage(
                files: [cleanupFile("502", parent: "50", name: "b.txt", isVideo: false, size: 200)],
                nextOffset: nil
            )
        }

        await waitUntil {
            if case .failed = cleanup.phase { return true }
            return false
        }
        if case .failed(_, let canResume) = cleanup.phase {
            XCTAssertTrue(canResume)
        } else {
            XCTFail("Expected .failed phase")
        }

        failSecondFolder = false
        cleanup.resumeScan { cid, _ in
            XCTAssertEqual(cid, "50", "Resume should continue directly from the failed folder")
            return Direct115FilePage(
                files: [cleanupFile("502", parent: "50", name: "b.txt", isVideo: false, size: 200)],
                nextOffset: nil
            )
        }
        await waitUntil { cleanup.phase == .review }
        XCTAssertEqual(Set(cleanup.visibleCandidates.map(\.id)), Set(["501", "502"]))
    }
}
