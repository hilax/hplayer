import XCTest
@testable import HPlayer

final class StarMagnetBatchSaverTests: XCTestCase {

    // MARK: - 辅助构造

    private func makeMovie(
        code: String,
        title: String? = nil,
        detailPath: String? = nil
    ) -> MagnetSearchItem {
        MagnetSearchItem(
            code: code,
            title: title ?? "\(code) 测试影片",
            coverURL: nil,
            releaseDate: "2026-01-01",
            detailPath: detailPath ?? "/\(code)"
        )
    }

    private func makeTorrent(
        hash: String,
        name: String,
        size: String = "4.50GB",
        date: String? = "2026-01-01",
        isHD: Bool = true,
        hasSubtitles: Bool = false,
        seeders: Int? = nil,
        dn: String? = nil
    ) -> MagnetTorrentItem {
        let padded = hash.count >= 40
            ? String(hash.prefix(40))
            : hash + String(repeating: "0", count: 40 - hash.count)
        var url = "magnet:?xt=urn:btih:\(padded)"
        if let dn, let encoded = dn.addingPercentEncoding(withAllowedCharacters: .alphanumerics) {
            url += "&dn=\(encoded)"
        }
        return MagnetTorrentItem(
            magnetURL: url,
            name: name,
            size: size,
            date: date,
            isHD: isHD,
            hasSubtitles: hasSubtitles,
            seeders: seeders,
            source: "JavBus"
        )
    }

    private func makeStar(id: String = "/star/abc", name: String = "测试女优") -> MagnetStarItem {
        MagnetStarItem(id: id, name: name, avatarURL: nil, detailPath: id)
    }

    // MARK: - 文件大小解析与 1G 门槛

    func testParseSizeBytesAndMinimumThreshold() {
        XCTAssertEqual(StarMagnetSelector.parseSizeBytes("1GB"), 1_073_741_824)
        XCTAssertEqual(StarMagnetSelector.parseSizeBytes("1.00GB"), 1_073_741_824)
        XCTAssertEqual(StarMagnetSelector.parseSizeBytes("1.0 GiB"), 1_073_741_824)
        XCTAssertEqual(StarMagnetSelector.parseSizeBytes("1G"), 1_073_741_824)
        XCTAssertEqual(StarMagnetSelector.parseSizeBytes("1024MB"), 1_073_741_824)
        XCTAssertEqual(StarMagnetSelector.parseSizeBytes("1024 MiB"), 1_073_741_824)
        XCTAssertEqual(StarMagnetSelector.parseSizeBytes("1TB"), 1_099_511_627_776)
        XCTAssertNil(StarMagnetSelector.parseSizeBytes("未知大小"))
        XCTAssertNil(StarMagnetSelector.parseSizeBytes(""))

        XCTAssertTrue(StarMagnetSelector.meetsMinimumSize(makeTorrent(hash: "1", name: "SONE-456.mp4", size: "1.00GB")))
        XCTAssertTrue(StarMagnetSelector.meetsMinimumSize(makeTorrent(hash: "2", name: "SONE-456.mp4", size: "1.0 GiB")))
        XCTAssertTrue(StarMagnetSelector.meetsMinimumSize(makeTorrent(hash: "3", name: "SONE-456.mp4", size: "1024MB")))
        XCTAssertTrue(StarMagnetSelector.meetsMinimumSize(makeTorrent(hash: "4", name: "SONE-456.mp4", size: "5.20GB")))
        XCTAssertTrue(StarMagnetSelector.meetsMinimumSize(makeTorrent(hash: "5", name: "SONE-456.mp4", size: "1.2TB")))

        XCTAssertFalse(StarMagnetSelector.meetsMinimumSize(makeTorrent(hash: "6", name: "SONE-456.mp4", size: "1023MB")))
        XCTAssertFalse(StarMagnetSelector.meetsMinimumSize(makeTorrent(hash: "7", name: "SONE-456.mp4", size: "999MB")))
        XCTAssertFalse(StarMagnetSelector.meetsMinimumSize(makeTorrent(hash: "8", name: "SONE-456.mp4", size: "0.99GB")))
        XCTAssertFalse(StarMagnetSelector.meetsMinimumSize(makeTorrent(hash: "9", name: "SONE-456.mp4", size: "850 MiB")))
        XCTAssertFalse(StarMagnetSelector.meetsMinimumSize(makeTorrent(hash: "a", name: "SONE-456.mp4", size: "512KB")))
        XCTAssertFalse(StarMagnetSelector.meetsMinimumSize(makeTorrent(hash: "b", name: "SONE-456.mp4", size: "未知大小")))
    }

    // MARK: - VR 识别与排除

    func testVRCodeTitleMagnetAndHTMLDetection() {
        let vrCodes = [
            "SIVR-312", "KAVR-401", "IPVR-210", "MDVR-100", "EBVR-055",
            "DSVR-1024", "JUVR-088", "VRKM-1234", "VRTM-500", "3DSVR-1000",
            "13DSVR-1000", "WVR9-012", "WVR9C-001", "KIWVR-005", "SOD-VR-001",
            "SIVR312",
        ]
        for code in vrCodes {
            XCTAssertTrue(StarMagnetSelector.isVRCode(code), "\(code) should be detected as VR")
        }

        let nonVRCodes = [
            "SONE-456", "SSIS-888", "ABF-159", "IPZZ-100", "STARS-900",
            "RVG-100", "CHRV-001", "MVSD-500", "AVSA-200", "VENX-100",
            "DVAJ-600", "XVSR-700", "MIDV-600", "MIDA-010", "FC2-PPV-1234567",
        ]
        for code in nonVRCodes {
            XCTAssertFalse(StarMagnetSelector.isVRCode(code), "\(code) must not be detected as VR")
        }

        XCTAssertTrue(StarMagnetSelector.isVRText("【VR】独占新作"))
        XCTAssertTrue(StarMagnetSelector.isVRText("【8KVR】ハイクオリティVR 作品"))
        XCTAssertTrue(StarMagnetSelector.isVRText("VR専用 沉浸体验"))
        XCTAssertTrue(StarMagnetSelector.isVRText("SONE-456-VR.mp4"))
        XCTAssertTrue(StarMagnetSelector.isVRText("SONE-456_180x180.mp4"))
        XCTAssertTrue(StarMagnetSelector.isVRText("WVR9-012-C.mp4"))

        // 普通英文词与站点水印里的 vr 不误判
        XCTAssertFalse(StarMagnetSelector.isVRText("Every Lover Over Fever Cover"))
        XCTAssertFalse(StarMagnetSelector.isVRText("avvr.com@SONE-456-C.mp4"))
        XCTAssertFalse(StarMagnetSelector.isVRText("https://vr88.cc/SONE-456.mp4"))

        let vrHTML = """
        <div class="info">
          <span class="genre"><label><a href="https://www.javbus.com/genre/6o">VR專用</a></label></span>
          <span class="genre"><label><a href="https://www.javbus.com/genre/1">單體作品</a></label></span>
        </div>
        """
        let normalHTML = """
        <div class="info">
          <span class="genre"><label><a href="https://www.javbus.com/genre/1">單體作品</a></label></span>
          <span class="genre"><label><a href="https://www.javbus.com/genre/2">高畫質</a></label></span>
        </div>
        """
        XCTAssertTrue(JavBusSource.isVRDetailHTML(vrHTML))
        XCTAssertFalse(JavBusSource.isVRDetailHTML(normalHTML))
    }

    // MARK: - 磁力优先级：LTX > -C > ch > 完整番号

    func testPriorityOrderLTXOverDashCOverChOverFullCode() {
        let movie = makeMovie(code: "SONE-456")
        let full = makeTorrent(hash: "1111", name: "SONE-456.mp4", size: "5.20GB", isHD: true, hasSubtitles: false)
        let ch = makeTorrent(hash: "2222", name: "SONE-456_ch.mp4", size: "4.80GB", isHD: true, hasSubtitles: true)
        let dashC = makeTorrent(hash: "3333", name: "SONE-456-C.mp4", size: "4.50GB", isHD: true, hasSubtitles: true)
        let ltx = makeTorrent(hash: "4444", name: "SONE-456-LTX.mp4", size: "3.20GB", isHD: false, hasSubtitles: false)

        // 1. 有 LTX 时优先 LTX
        XCTAssertEqual(
            StarMagnetSelector.select(from: [full, ch, dashC, ltx], for: movie),
            .selected(ltx, tier: .ltx)
        )
        // 2. 无 LTX 时优先 -C
        XCTAssertEqual(
            StarMagnetSelector.select(from: [full, ch, dashC], for: movie),
            .selected(dashC, tier: .dashC)
        )
        // 3. 无 LTX、无 -C 时优先 ch
        XCTAssertEqual(
            StarMagnetSelector.select(from: [full, ch], for: movie),
            .selected(ch, tier: .ch)
        )
        // 4. 仅剩完整番号时选完整番号
        XCTAssertEqual(
            StarMagnetSelector.select(from: [full], for: movie),
            .selected(full, tier: .fullCode)
        )
    }

    func testPrioritySkipsBelowOneGBAndVRMagnets() {
        let movie = makeMovie(code: "SONE-456")
        let smallLTX = makeTorrent(hash: "1111", name: "SONE-456-LTX.mp4", size: "850MB")
        let vrDashC = makeTorrent(hash: "2222", name: "SONE-456-C-VR.mp4", size: "8.20GB")
        let validCh = makeTorrent(hash: "3333", name: "SONE-456-CH.mp4", size: "4.10GB")
        let validFull = makeTorrent(hash: "4444", name: "SONE-456.mp4", size: "5.00GB")

        XCTAssertEqual(
            StarMagnetSelector.select(from: [smallLTX, vrDashC, validCh, validFull], for: movie),
            .selected(validCh, tier: .ch)
        )

        // 全都小于 1G
        XCTAssertEqual(
            StarMagnetSelector.select(from: [smallLTX, makeTorrent(hash: "5555", name: "SONE-456.mp4", size: "0.95GB")], for: movie),
            .belowMinSize
        )

        // 全是 VR 磁力
        XCTAssertEqual(
            StarMagnetSelector.select(from: [vrDashC], for: movie),
            .excludedVR
        )

        // 影片本身就是 VR
        XCTAssertEqual(
            StarMagnetSelector.select(from: [validFull], for: makeMovie(code: "SIVR-312")),
            .excludedVR
        )
    }

    func testFullCodeExactPreferredOverSuffixedAndVariant() {
        let movie = makeMovie(code: "SSIS-888")
        let variant = makeTorrent(hash: "1111", name: "SSIS888.mp4", size: "5.50GB", isHD: true)
        let suffixed = makeTorrent(hash: "2222", name: "SSIS-888-FHD.mp4", size: "6.20GB", isHD: true)
        let exact = makeTorrent(hash: "3333", name: "SSIS-888.mp4", size: "5.00GB", isHD: true)

        XCTAssertEqual(
            StarMagnetSelector.select(from: [variant, suffixed, exact], for: movie),
            .selected(exact, tier: .fullCode)
        )
    }

    func testFalsePositiveProtectionForDashCChLTXAndSiteWatermarks() {
        let movie = makeMovie(code: "SONE-456")
        // CD1 不应被误判为 -C；teacher/watch 不应被误判为 ch；域名里的 -c / ltx 不应误判
        let cd1 = makeTorrent(hash: "1111", name: "SONE-456-CD1.mp4", size: "3.00GB")
        let teacher = makeTorrent(hash: "2222", name: "SONE-456_teacher.mp4", size: "3.50GB")
        let siteDashC = makeTorrent(hash: "3333", name: "site-c.com@SONE-456.mp4", size: "4.00GB")
        let siteLTX = makeTorrent(hash: "4444", name: "ltx.com@SONE-456.mp4", size: "4.00GB")
        let realCh = makeTorrent(hash: "5555", name: "hhd800.com@SONE-456ch.mp4", size: "3.80GB")

        XCTAssertEqual(
            StarMagnetSelector.select(from: [cd1, teacher, siteDashC, siteLTX, realCh], for: movie),
            .selected(realCh, tier: .ch)
        )

        // 番号本身前缀就是 LTX / CH 时不自触发 LTX / ch 档位
        let ltxMovie = makeMovie(code: "LTX-123")
        let ltxPlain = makeTorrent(hash: "6666", name: "LTX-123.mp4", size: "4.00GB")
        let ltxDashC = makeTorrent(hash: "7777", name: "LTX-123-C.mp4", size: "4.00GB")
        XCTAssertEqual(
            StarMagnetSelector.select(from: [ltxPlain, ltxDashC], for: ltxMovie),
            .selected(ltxDashC, tier: .dashC)
        )
        let ltxTagged = makeTorrent(hash: "8888", name: "LTX-123-LTX.mp4", size: "4.00GB")
        XCTAssertEqual(
            StarMagnetSelector.select(from: [ltxPlain, ltxDashC, ltxTagged], for: ltxMovie),
            .selected(ltxTagged, tier: .ltx)
        )

        // 主标题是占位符「磁力资源」时，回退检查磁力链接里的 dn 参数
        let dnLTX = makeTorrent(hash: "9999", name: "磁力资源", size: "4.20GB", dn: "SONE-456-LTX.mp4")
        XCTAssertEqual(
            StarMagnetSelector.select(from: [cd1, dnLTX], for: movie),
            .selected(dnLTX, tier: .ltx)
        )
    }

    // MARK: - 端到端批量流程

    @MainActor
    func testBatchSaverPaginatesSkipsVRAndSmallAndSubmitsInChunks() async {
        let star = makeStar()
        // 第 1 页预加载（2 部，其中 1 部 VR）
        let page1 = [
            makeMovie(code: "SONE-001"),
            makeMovie(code: "SIVR-100", title: "【VR】跳过这部"),
        ]
        // 第 2 页：包含重复番号 + 1 部详情页 VR + 1 部均小于 1G + 3 部有效影片
        let page2 = [
            makeMovie(code: "SONE-001"), // 跨页重复，应去重
            makeMovie(code: "SONE-002", title: "普通标题但详情是VR"),
            makeMovie(code: "SONE-003"),
            makeMovie(code: "SONE-004"),
            makeMovie(code: "SONE-005"),
        ]

        let fetchedCodes = LockedArray<String>()
        let submittedBatches = LockedArray<([String], String?)>()

        let saver = StarMagnetBatchSaver(
            leadPageFetcher: { _, page in
                switch page {
                case 2: return page2
                default: return []
                }
            },
            movieDetailFetcher: { movie in
                fetchedCodes.append(movie.code)
                switch movie.code {
                case "SONE-001":
                    return ([
                        self.makeTorrent(hash: "aaaa", name: "SONE-001-C.mp4", size: "4.5GB"),
                        self.makeTorrent(hash: "bbbb", name: "SONE-001-LTX.mp4", size: "3.8GB"),
                    ], false)
                case "SONE-002":
                    return ([], true) // 详情页 VR 标签
                case "SONE-003":
                    return ([self.makeTorrent(hash: "cccc", name: "SONE-003-C.mp4", size: "700MB")], false)
                case "SONE-004":
                    return ([
                        self.makeTorrent(hash: "dddd", name: "SONE-004.mp4", size: "4.2GB"),
                        self.makeTorrent(hash: "eeee", name: "SONE-004-ch.mp4", size: "4.1GB"),
                    ], false)
                case "SONE-005":
                    return ([self.makeTorrent(hash: "ffff", name: "SONE-005.mp4", size: "5.0GB")], false)
                default:
                    return ([], false)
                }
            },
            customSubmitter: { links, folderID in
                submittedBatches.append((links, folderID))
                return Direct115OfflineAddSummary(succeeded: links.count, failures: [])
            },
            fetchConcurrency: 2,
            submitBatchSize: 2,
            requestPauseNanoseconds: 0,
            batchPauseNanoseconds: 0,
            onSubmittedSuccess: {},
            notifyBackgroundResult: { _, _ in }
        )

        saver.start(
            star: star,
            initialMovies: page1,
            initialPage: 1,
            hasMorePages: true,
            client: nil,
            folderID: "88888",
            folderLabel: "网盘 / 收藏"
        )
        await saver.waitForCompletion(for: star.id)

        // SIVR-100 在抓详情前就被直接过滤，不会触发详情请求
        XCTAssertFalse(fetchedCodes.values.contains("SIVR-100"))

        guard case .finished(let summary) = saver.state(for: star.id).phase else {
            return XCTFail("Expected finished phase, got \(saver.state(for: star.id).phase)")
        }

        XCTAssertEqual(summary.totalMovies, 6)
        XCTAssertEqual(summary.submittedCount, 3)
        XCTAssertEqual(summary.tierCounts[.ltx], 1)
        XCTAssertEqual(summary.tierCounts[.ch], 1)
        XCTAssertEqual(summary.tierCounts[.fullCode], 1)
        XCTAssertEqual(summary.skippedVRCount, 2) // SIVR-100 + SONE-002
        XCTAssertEqual(summary.skippedBelowMinSizeCount, 1) // SONE-003
        XCTAssertEqual(summary.failedCount, 0)
        XCTAssertEqual(summary.folderLabel, "网盘 / 收藏")

        // submitBatchSize = 2，3 条磁力应分成 [2, 1] 两批并携带目标目录
        let batches = submittedBatches.values
        XCTAssertEqual(batches.count, 2)
        XCTAssertEqual(batches[0].0.count, 2)
        XCTAssertEqual(batches[1].0.count, 1)
        XCTAssertEqual(batches[0].1, "88888")
        XCTAssertEqual(batches[1].1, "88888")
        XCTAssertTrue(batches[0].0[0].contains("bbbb"))
        XCTAssertTrue(batches[0].0[1].contains("eeee"))
        XCTAssertTrue(batches[1].0[0].contains("ffff"))
    }

    @MainActor
    func testRetryFailedOnlyRetriesFailedMovies() async {
        let star = makeStar()
        let movies = [
            makeMovie(code: "SONE-010"),
            makeMovie(code: "SONE-011"),
            makeMovie(code: "SONE-012"),
        ]

        let fetchAttempt = LockedCounter()
        let fetchedInRetry = LockedArray<String>()
        let shouldFail = LockedFlag(true)

        let saver = StarMagnetBatchSaver(
            leadPageFetcher: { _, _ in [] },
            movieDetailFetcher: { movie in
                let count = fetchAttempt.increment()
                if !shouldFail.value {
                    fetchedInRetry.append(movie.code)
                }
                if movie.code == "SONE-011", shouldFail.value {
                    throw JavBusError.serverError(502)
                }
                return ([self.makeTorrent(hash: "\(count)aaa", name: "\(movie.code)-C.mp4", size: "4.0GB")], false)
            },
            customSubmitter: { links, _ in
                if shouldFail.value, let target = links.first(where: { $0.contains("3aaa") }) {
                    return Direct115OfflineAddSummary(
                        succeeded: links.count - 1,
                        failures: [.init(link: target, error: .server("临时错误"))]
                    )
                }
                return Direct115OfflineAddSummary(succeeded: links.count, failures: [])
            },
            fetchConcurrency: 1,
            submitBatchSize: 10,
            requestPauseNanoseconds: 0,
            batchPauseNanoseconds: 0,
            onSubmittedSuccess: {},
            notifyBackgroundResult: { _, _ in }
        )

        saver.start(
            star: star,
            initialMovies: movies,
            initialPage: 1,
            hasMorePages: false,
            client: nil,
            folderID: nil,
            folderLabel: nil
        )
        await saver.waitForCompletion(for: star.id)

        guard case .finished(let firstSummary) = saver.state(for: star.id).phase else {
            return XCTFail("Expected finished summary")
        }
        XCTAssertEqual(firstSummary.submittedCount, 1) // SONE-010 成功
        XCTAssertEqual(firstSummary.failedFetchCount, 1) // SONE-011 抓取失败
        XCTAssertEqual(firstSummary.failedSubmitCount, 1) // SONE-012 提交失败

        shouldFail.value = false
        saver.retryFailed(for: star, client: nil, folderID: nil, folderLabel: nil)
        await saver.waitForCompletion(for: star.id)

        // 重试时只应重新抓取 SONE-011，SONE-010（已成功）与 SONE-012（仅提交失败）不重复抓详情
        XCTAssertEqual(fetchedInRetry.values, ["SONE-011"])

        guard case .finished(let retrySummary) = saver.state(for: star.id).phase else {
            return XCTFail("Expected finished summary after retry")
        }
        XCTAssertEqual(retrySummary.submittedCount, 3)
        XCTAssertEqual(retrySummary.failedCount, 0)
    }

    @MainActor
    func testQuotaExhaustedStopsFurtherBatchesAndPreservesSubmittedCount() async {
        let star = makeStar()
        let movies = (1...5).map { makeMovie(code: String(format: "SONE-%03d", $0)) }
        let batchCalls = LockedCounter()

        let saver = StarMagnetBatchSaver(
            leadPageFetcher: { _, _ in [] },
            movieDetailFetcher: { movie in
                let suffix = movie.code.split(separator: "-").last.map(String.init) ?? "001"
                return ([self.makeTorrent(hash: "abcd\(suffix)",
                                          name: "\(movie.code)-C.mp4",
                                          size: "4.0GB")], false)
            },
            customSubmitter: { links, _ in
                let call = batchCalls.increment()
                if call == 1 {
                    return Direct115OfflineAddSummary(succeeded: links.count, failures: [])
                }
                throw Direct115OfflineError.quotaExhausted
            },
            fetchConcurrency: 2,
            submitBatchSize: 2,
            requestPauseNanoseconds: 0,
            batchPauseNanoseconds: 0,
            onSubmittedSuccess: {},
            notifyBackgroundResult: { _, _ in }
        )

        saver.start(
            star: star,
            initialMovies: movies,
            initialPage: 1,
            hasMorePages: false,
            client: nil,
            folderID: nil,
            folderLabel: nil
        )
        await saver.waitForCompletion(for: star.id)

        // 5 条按 2 条一批共 3 批：第 1 批成功、第 2 批额度耗尽后直接停止，不发第 3 批
        XCTAssertEqual(batchCalls.value, 2)
        guard case .finished(let summary) = saver.state(for: star.id).phase else {
            return XCTFail("Expected finished summary")
        }
        XCTAssertEqual(summary.submittedCount, 2)
        XCTAssertEqual(summary.failedSubmitCount, 3)
        XCTAssertEqual(summary.warningMessage, Direct115OfflineError.quotaExhausted.errorDescription)
    }

    @MainActor
    func testDuplicateInfoHashAcrossMoviesIsSubmittedOnce() async {
        let star = makeStar()
        let movies = [makeMovie(code: "SONE-101"), makeMovie(code: "SONE-102")]
        let submitted = LockedArray<String>()

        let saver = StarMagnetBatchSaver(
            leadPageFetcher: { _, _ in [] },
            movieDetailFetcher: { movie in
                ([self.makeTorrent(hash: "1234567890abcdef", name: "\(movie.code)-C.mp4", size: "4.5GB")], false)
            },
            customSubmitter: { links, _ in
                for link in links { submitted.append(link) }
                return Direct115OfflineAddSummary(succeeded: links.count, failures: [])
            },
            fetchConcurrency: 1,
            submitBatchSize: 10,
            requestPauseNanoseconds: 0,
            batchPauseNanoseconds: 0,
            onSubmittedSuccess: {},
            notifyBackgroundResult: { _, _ in }
        )

        saver.start(star: star, initialMovies: movies, initialPage: 1, hasMorePages: false, client: nil, folderID: nil, folderLabel: nil)
        await saver.waitForCompletion(for: star.id)

        XCTAssertEqual(submitted.values.count, 1)
        guard case .finished(let summary) = saver.state(for: star.id).phase else {
            return XCTFail("Expected finished summary")
        }
        XCTAssertEqual(summary.submittedCount, 1)
        XCTAssertEqual(summary.duplicateHashSkippedCount, 1)
    }

    @MainActor
    func testSkipsMoviesAlreadyIn115AndZeroPaddedDuplicateCodes() async {
        let star = makeStar()
        let page1 = [
            makeMovie(code: "SONE-456"),
            makeMovie(code: "SONE-00456"), // 与 SONE-456 属于同一部影片，应规范化去重
            makeMovie(code: "SSIS-888"),   // 115 目录已有，应直接跳过且不抓详情
            makeMovie(code: "ABF-159"),    // 新片，应提交 1 条
        ]
        let fetched = LockedArray<String>()
        let submitted = LockedArray<String>()

        let saver = StarMagnetBatchSaver(
            leadPageFetcher: { _, _ in [] },
            movieDetailFetcher: { movie in
                fetched.append(movie.code)
                if movie.code == "SONE-456" {
                    // 即使同一部影片有 3 条不同磁力，也只提交最优的 1 条
                    return ([
                        self.makeTorrent(hash: "1111", name: "SONE-456.mp4", size: "4.0GB"),
                        self.makeTorrent(hash: "2222", name: "SONE-456-C.mp4", size: "4.5GB"),
                        self.makeTorrent(hash: "3333", name: "SONE-456-LTX.mp4", size: "3.9GB"),
                    ], false)
                }
                return ([self.makeTorrent(hash: "4444", name: "ABF-159-C.mp4", size: "4.2GB")], false)
            },
            customSubmitter: { links, _ in
                for link in links { submitted.append(link) }
                return Direct115OfflineAddSummary(succeeded: links.count, failures: [])
            },
            customCloudIndexFetcher: { _ in
                StarExistingCloudIndex(codes: ["SSIS-888"], infoHashes: [])
            },
            fetchConcurrency: 2,
            submitBatchSize: 10,
            requestPauseNanoseconds: 0,
            batchPauseNanoseconds: 0,
            onSubmittedSuccess: {},
            notifyBackgroundResult: { _, _ in }
        )

        saver.start(star: star, initialMovies: page1, initialPage: 1, hasMorePages: false, client: nil, folderID: "99", folderLabel: "网盘 / 收藏")
        await saver.waitForCompletion(for: star.id)

        // SSIS-888 不会触发详情抓取；SONE-00456 已被去重，只处理 SONE-456 与 ABF-159
        XCTAssertEqual(Set(fetched.values), ["SONE-456", "ABF-159"])
        XCTAssertEqual(submitted.values.count, 2)
        XCTAssertTrue(submitted.values[0].contains("3333"))
        XCTAssertTrue(submitted.values[1].contains("4444"))

        guard case .finished(let summary) = saver.state(for: star.id).phase else {
            return XCTFail("Expected finished summary")
        }
        XCTAssertEqual(summary.totalMovies, 3)
        XCTAssertEqual(summary.submittedCount, 2)
        XCTAssertEqual(summary.alreadyInCloudCount, 1)
    }

    func testFetchExistingCloudIndexCollectsFolderAndNonFailedOfflineTasks() async {
        RoutedURLProtocol.install { request in
            let url = request.url?.absoluteString ?? ""
            if url.contains("ac=task_lists") {
                return .json([
                    "state": true,
                    "count": 3,
                    "page_count": 1,
                    "tasks": [
                        [
                            "info_hash": "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
                            "name": "SONE-456-C.mp4",
                            "size": "5000000000",
                            "status": 2,
                            "percentDone": 100,
                            "file_id": "101",
                            "wp_path_id": "777",
                            "url": "magnet:?xt=urn:btih:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
                        ],
                        [
                            "info_hash": "BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB",
                            "name": "FAILED-999-C.mp4",
                            "size": "5000000000",
                            "status": -1, // 失败任务不应算作已存在
                            "percentDone": 0,
                            "file_id": "",
                            "wp_path_id": "777",
                            "url": "magnet:?xt=urn:btih:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
                        ],
                        [
                            "info_hash": "CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC",
                            "name": "无番号文件名",
                            "size": "5000000000",
                            "status": 1,
                            "percentDone": 40,
                            "file_id": "",
                            "wp_path_id": "777",
                            "url": "magnet:?xt=urn:btih:cccccccccccccccccccccccccccccccccccccccc&dn=ABF-159-LTX.mp4",
                        ],
                    ],
                ])
            }
            if url.contains("webapi.115.com/files") {
                return .json([
                    "state": true,
                    "count": 2,
                    "data": [
                        ["cid": "801", "n": "SSIS-888-C", "s": 0],
                        ["fid": "802", "n": "hhd800.com@IPZZ-100.mp4", "s": 4_500_000_000, "pc": "pc1", "isv": "1"],
                    ],
                ])
            }
            return .json(["state": true])
        }

        let client = Direct115Client(
            cookie: "UID=1_test; CID=abc",
            protocolClasses: [RoutedURLProtocol.self],
            retryDelaysNanoseconds: [0]
        )

        let index = await StarMagnetBatchSaver.fetchExistingCloudIndex(client: client, folderID: "777")
        XCTAssertTrue(index.codes.contains("SONE-456"))
        XCTAssertTrue(index.codes.contains("ABF-159"))
        XCTAssertTrue(index.codes.contains("SSIS-888"))
        XCTAssertTrue(index.codes.contains("IPZZ-100"))
        XCTAssertFalse(index.codes.contains("FAILED-999"))
        XCTAssertTrue(index.containsHash("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"))
        XCTAssertTrue(index.containsHash("cccccccccccccccccccccccccccccccccccccccc"))
        XCTAssertFalse(index.containsHash("bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"))
    }
}

private final class LockedArray<Element>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Element] = []
    func append(_ element: Element) {
        lock.lock()
        storage.append(element)
        lock.unlock()
    }
    var values: [Element] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}

private final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = 0
    @discardableResult
    func increment() -> Int {
        lock.lock()
        storage += 1
        let value = storage
        lock.unlock()
        return value
    }
    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: Bool
    init(_ initial: Bool) { storage = initial }
    var value: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storage
        }
        set {
            lock.lock()
            storage = newValue
            lock.unlock()
        }
    }
}
