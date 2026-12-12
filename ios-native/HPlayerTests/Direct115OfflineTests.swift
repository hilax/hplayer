import XCTest
@testable import HPlayer

final class Direct115OfflineTests: XCTestCase {
    private func client(retryDelaysNanoseconds: [UInt64] = [0, 0]) -> Direct115Client {
        Direct115Client(
            cookie: "UID=1_test; CID=abc",
            protocolClasses: [RoutedURLProtocol.self],
            retryDelaysNanoseconds: retryDelaysNanoseconds
        )
    }

    private func rawTask(_ hash: String, status: Int, percent: Double, extra: [String: Any] = [:]) -> [String: Any] {
        var task: [String: Any] = [
            "info_hash": hash, "name": "示例影片 \(hash)", "size": "1048576", "status": status, "percentDone": percent,
            "file_id": "900", "wp_path_id": "55", "url": "magnet:?xt=urn:btih:\(hash)",
            "add_time": 1_700_000_000, "rateDownload": 2048.5, "left_time": 120,
        ]
        task.merge(extra) { _, new in new }
        return task
    }

    // MARK: 解析

    func testParsesTaskFields() {
        let task = Direct115Client.parseTask(rawTask("ABCDEF", status: 1, percent: 63.5))
        XCTAssertEqual(task.infoHash, "abcdef")
        XCTAssertEqual(task.remoteHash, "ABCDEF")
        XCTAssertEqual(task.status, .downloading)
        XCTAssertEqual(task.percent, 63.5, accuracy: 0.001)
        XCTAssertEqual(task.size, 1_048_576)
        XCTAssertEqual(task.folderID, "55")
        XCTAssertEqual(task.sourceLabel, "磁力链接")
        XCTAssertEqual(task.addedAt, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(task.speed, 2048.5, accuracy: 0.001)
        XCTAssertEqual(task.remainingSeconds, 120)
    }

    func testTaskStatusMapping() {
        XCTAssertEqual(Direct115Client.parseTask(rawTask("a", status: 2, percent: 100)).status, .done)
        XCTAssertEqual(Direct115Client.parseTask(rawTask("a", status: 1, percent: 100)).status, .done)
        XCTAssertEqual(Direct115Client.parseTask(rawTask("a", status: 0, percent: 0)).status, .waiting)
        XCTAssertEqual(Direct115Client.parseTask(rawTask("a", status: -1, percent: 12)).status, .failed)
    }

    func testNegativeSpeedAndTimeAreClamped() {
        let task = Direct115Client.parseTask(rawTask("a", status: 1, percent: 5, extra: ["rateDownload": -1, "left_time": -1]))
        XCTAssertEqual(task.speed, 0)
        XCTAssertEqual(task.remainingSeconds, 0)
    }

    func testSourceLabels() {
        func label(_ url: String) -> String {
            Direct115Client.parseTask(rawTask("a", status: 1, percent: 1, extra: ["url": url])).sourceLabel
        }
        XCTAssertEqual(label("https://example.com/a.mp4"), "HTTP 链接")
        XCTAssertEqual(label("ed2k://|file|a|1|x|/"), "电驴链接")
        XCTAssertEqual(label("ftp://example.com/a"), "FTP 链接")
        XCTAssertEqual(label(""), "离线任务")
    }

    func testParsesTaskPageAndPaging() throws {
        let page = try XCTUnwrap(Direct115Client.parseTaskPage(
            ["state": true, "count": 45, "page_count": 2, "tasks": [rawTask("a", status: 2, percent: 100), rawTask("b", status: 1, percent: 3)]],
            requestedPage: 1))
        XCTAssertEqual(page.tasks.map(\.infoHash), ["a", "b"])
        XCTAssertEqual(page.total, 45)
        XCTAssertEqual(page.pageCount, 2)
        XCTAssertTrue(page.hasMore)

        let last = try XCTUnwrap(Direct115Client.parseTaskPage(
            ["state": true, "count": 45, "page_count": 2, "tasks": [rawTask("c", status: 2, percent: 100)]], requestedPage: 2))
        XCTAssertFalse(last.hasMore)
        XCTAssertNil(Direct115Client.parseTaskPage(["state": true, "tasks": NSNull()], requestedPage: 1))
    }

    func testOfflineCountDistinguishesUnknownZeroAndLongNumbers() {
        func text(_ count: Int?) -> String { CountSegment(id: "done", title: "已完成", count: count).countText }
        XCTAssertEqual(text(nil), "—")
        XCTAssertEqual(text(0), "0")
        XCTAssertEqual(text(12345), "12345")
    }

    func testOfflineListCountsBeyondTenPagesInServerOrder() async throws {
        RoutedURLProtocol.install { request in
            let page = Int(RoutedURLProtocol.form(of: request)["page"] ?? "") ?? 0
            let rows = (0..<30).map { offset in
                self.rawTask("\(page)-\(offset)", status: page == 11 && offset == 29 ? -1 : 2, percent: 100)
            }
            return .json(["state": true, "data": ["count": 330, "page_row": 30, "tasks": rows]])
        }
        let api = client()
        let first = try await api.offlinePage(1)
        XCTAssertEqual(first.pageCount, 11)
        let list = try await api.offlineList(startingWith: first)
        XCTAssertEqual(RoutedURLProtocol.requests().count, 11)
        XCTAssertEqual(list.filter { OfflineFilter.done.includes($0.status) }.count, 329)
        XCTAssertEqual(list.filter { OfflineFilter.failed.includes($0.status) }.count, 1)
        XCTAssertEqual(list.first?.id, "1-0")
        XCTAssertEqual(list.last?.id, "11-29")
    }

    func testPollingKeepsHistoryAndRefreshesRunningTasksOutsideFirstPage() async throws {
        let previous = ["a", "b", "c"].map {
            Direct115Client.parseTask(rawTask($0, status: $0 == "b" ? -1 : 1, percent: 40))
        }
        RoutedURLProtocol.install { request in
            let page = RoutedURLProtocol.form(of: request)["page"]
            XCTAssertEqual(page, "3")
            return .json(["state": true, "count": 3, "page_count": 3,
                          "tasks": [self.rawTask("c", status: 2, percent: 100)]])
        }
        let first = Direct115OfflinePage(tasks: [previous[0]], total: 3, page: 1, pageCount: 3)
        let result = try await client().offlineList(startingWith: first, polling: previous)
        XCTAssertEqual(result.map(\.status), [.downloading, .failed, .done])
        XCTAssertEqual(RoutedURLProtocol.requests().count, 1)
        let empty = Direct115OfflinePage(tasks: [], total: 0, page: 1, pageCount: 0)
        let cleared = try await client().offlineList(startingWith: empty, polling: previous)
        XCTAssertTrue(cleared.isEmpty)
    }

    func testOfflineListRejectsIncompleteOrShiftedPages() async throws {
        let task = rawTask("a", status: 2, percent: 100)
        let first = Direct115OfflinePage(tasks: [Direct115Client.parseTask(task)], total: 2, page: 1, pageCount: 2)
        for rows in [[], [task]] {
            RoutedURLProtocol.install { _ in
                .json(["state": true, "count": 2, "page_count": 2, "tasks": rows])
            }
            do {
                _ = try await client().offlineList(startingWith: first)
                XCTFail("不能用缺页或重复页覆盖完整缓存")
            } catch {
                XCTAssertTrue(error is Direct115OfflineError)
            }
        }
    }

    func testOfflineListKeepsDistinctRowsWithoutDeletionHashes() async throws {
        let rows = ["first", "second"].map {
            Direct115Client.parseTask(rawTask("", status: 2, percent: 100, extra: ["name": $0]))
        }
        let first = Direct115OfflinePage(tasks: rows, total: 2, page: 1, pageCount: 1)
        let list = try await client().offlineList(startingWith: first)
        XCTAssertEqual(list.map(\.name), ["first", "second"])
        XCTAssertTrue(list.allSatisfy { $0.infoHash.isEmpty && $0.remoteHash.isEmpty })
    }

    func testParsesFolderPath() {
        let path = Direct115Client.parseFolderPath(["path": [["cid": 0, "name": "根目录"], ["cid": "5", "name": "电影"], ["cid": "6", "name": "2024"]]])
        XCTAssertEqual(path, ["网盘", "电影", "2024"])
        XCTAssertTrue(Direct115Client.parseFolderPath([:]).isEmpty)
    }

    // MARK: 添加结果

    func testAddSummaryReportsEachLink() {
        let links = ["magnet:?xt=urn:btih:aa", "magnet:?xt=urn:btih:bb", "https://bad", "https://quota"]
        let summary = Direct115Client.addSummary(results: [
            ["state": true],
            ["state": false, "errcode": 10008],
            ["state": false, "errcode": 10004],
            ["state": false, "errcode": 10010],
        ], links: links)
        XCTAssertEqual(summary.succeeded, 2)
        XCTAssertEqual(summary.failures.map(\.link), ["https://bad", "https://quota"])
        XCTAssertEqual(summary.failures.map { $0.error.errorDescription },
                       [Direct115OfflineError.invalidLink.errorDescription, Direct115OfflineError.quotaExhausted.errorDescription])
    }

    func testAddSummaryTrustsLinksWithoutAResult() {
        let summary = Direct115Client.addSummary(results: [], links: ["a", "b"])
        XCTAssertEqual(summary.succeeded, 2)
        XCTAssertTrue(summary.failures.isEmpty)
    }

    func testAddRejectsEmptyAndTooManyLinks() async {
        do {
            _ = try await client().addOfflineTasks(["  ", ""], userID: 1, folderID: nil)
            XCTFail("应该失败")
        } catch {
            XCTAssertEqual(error.localizedDescription, Direct115OfflineError.invalidLink.errorDescription)
        }
        do {
            let links = (0...Direct115Client.offlineAddLimit).map { "https://example.com/\($0)" }
            _ = try await client().addOfflineTasks(links, userID: 1, folderID: nil)
            XCTFail("应该失败")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("最多"))
        }
        do {
            _ = try await client().addOfflineTasks(["https://example.com/a"], userID: 1, folderID: "abc")
            XCTFail("应该失败")
        } catch {
            XCTAssertEqual(error as? Direct115FileError, .invalidID)
        }
    }

    // MARK: 请求

    func testReadsOneTaskPage() async throws {
        RoutedURLProtocol.install { _ in
            .json(["state": true, "count": 1, "page_count": 1, "tasks": [self.rawTask("abc", status: 2, percent: 100)]])
        }
        let page = try await client().offlinePage(2)
        XCTAssertEqual(page.tasks.count, 1)
        let request = try XCTUnwrap(RoutedURLProtocol.requests().first)
        XCTAssertTrue(request.url?.absoluteString.contains("ac=task_lists") == true)
        XCTAssertTrue(request.url?.absoluteString.contains("page=2") == true)
    }

    func testEmptyListIsNotAnError() async throws {
        RoutedURLProtocol.install { _ in .json(["state": true, "tasks": NSNull(), "count": 0]) }
        let page = try await client().offlinePage(1)
        XCTAssertTrue(page.tasks.isEmpty)
        XCTAssertFalse(page.hasMore)
    }

    func testDeleteSendsIndexedHashesAndFlag() async throws {
        RoutedURLProtocol.install { _ in .json(["state": true]) }
        try await client().deleteOfflineTasks(["H1", "h2"], deleteFiles: true)
        let request = try XCTUnwrap(RoutedURLProtocol.requests().first)
        XCTAssertTrue(request.url?.absoluteString.contains("ac=task_del") == true)
        let form = RoutedURLProtocol.form(of: request)
        XCTAssertEqual(form["hash[0]"], "H1")
        XCTAssertEqual(form["hash[1]"], "h2")
        XCTAssertEqual(form["flag"], "1")
        XCTAssertEqual(form["ac"], "task_del")
    }

    func testDeleteWithoutFilesUsesFlagZeroAndEmptyListDoesNothing() async throws {
        RoutedURLProtocol.install { _ in .json(["state": true]) }
        try await client().deleteOfflineTasks([], deleteFiles: false)
        XCTAssertTrue(RoutedURLProtocol.requests().isEmpty)
        try await client().deleteOfflineTasks(["h"], deleteFiles: false)
        XCTAssertEqual(RoutedURLProtocol.form(of: try XCTUnwrap(RoutedURLProtocol.requests().first))["flag"], "0")
    }

    func testClearUsesTheScopeFlag() async throws {
        RoutedURLProtocol.install { _ in .json(["state": true]) }
        try await client().clearOfflineTasks(.failed)
        let request = try XCTUnwrap(RoutedURLProtocol.requests().first)
        XCTAssertTrue(request.url?.absoluteString.contains("ac=task_clear") == true)
        XCTAssertEqual(RoutedURLProtocol.form(of: request)["flag"], "2")
    }

    func testActionFallsBackToTheSecondEndpointOnlyWhenTheFirstIsUnrecognised() async throws {
        RoutedURLProtocol.install { request in
            request.url?.host == "lixian.115.com" ? .init(status: 404) : .json(["state": true])
        }
        try await client().clearOfflineTasks(.completed)
        XCTAssertEqual(RoutedURLProtocol.requests().compactMap { $0.url?.host }, ["lixian.115.com", "clouddownload.115.com"])

        RoutedURLProtocol.install { _ in .json(["state": false, "error_msg": "任务不存在"]) }
        do {
            try await client().deleteOfflineTasks(["h"], deleteFiles: false)
            XCTFail("应该失败")
        } catch {
            XCTAssertEqual(error.localizedDescription, "任务不存在")
            XCTAssertEqual(RoutedURLProtocol.requests().count, 1)
        }
    }

    func testLoggedOutIsReported() async {
        RoutedURLProtocol.install { _ in .json(["state": false, "errno": 99]) }
        do {
            try await client().clearOfflineTasks(.all)
            XCTFail("应该失败")
        } catch {
            XCTAssertEqual(error as? Direct115FileError, .notLoggedIn)
        }
    }

    func testFolderPathReadsOneRow() async throws {
        RoutedURLProtocol.install { _ in
            .json(["state": true, "data": [], "path": [["cid": 0, "name": "根目录"], ["cid": "5", "name": "电影"]]])
        }
        let path = try await client().folderPath(id: "5")
        XCTAssertEqual(path, ["网盘", "电影"])
        let query = try XCTUnwrap(RoutedURLProtocol.requests().first?.url?.query)
        XCTAssertTrue(query.contains("limit=1"))
        XCTAssertTrue(query.contains("cid=5"))
    }

    func testOfflineTaskQueriesRemainingPagesConcurrentlyAndStopsWhenNoMore() async throws {
        RoutedURLProtocol.install { request in
            let query = request.url?.query ?? ""
            if query.contains("page=1") {
                return .json(["state": true, "count": 90, "page_count": 3, "tasks": [self.rawTask("other", status: 2, percent: 100)]])
            }
            if query.contains("page=2") {
                return .json(["state": true, "count": 90, "page_count": 3, "tasks": [self.rawTask("other2", status: 2, percent: 100)]])
            }
            return .json(["state": true, "count": 90, "page_count": 3, "tasks": [self.rawTask("target", status: 2, percent: 100)]])
        }
        let found = try await client().offlineTask(infoHash: "TARGET")
        XCTAssertEqual(found?.infoHash, "target")
        XCTAssertEqual(RoutedURLProtocol.requests().count, 3)

        RoutedURLProtocol.install { _ in
            .json(["state": true, "count": 1, "page_count": 1, "tasks": [self.rawTask("only", status: 2, percent: 100)]])
        }
        let missed = try await client().offlineTask(infoHash: "missing")
        XCTAssertNil(missed)
        XCTAssertEqual(RoutedURLProtocol.requests().count, 1)
    }

    func testOfflineVideosCollectsNestedDirectories() async throws {
        RoutedURLProtocol.install { request in
            let url = request.url?.absoluteString ?? ""
            if url.contains("cid=900") {
                return .json(["state": true, "cid": "900", "data": [
                    ["fid": "1", "n": "root.mp4", "s": 1000, "pc": "pc0", "isv": 1],
                    ["cid": "901", "n": "Season1"],
                    ["cid": "902", "n": "Specials"],
                ]])
            }
            if url.contains("cid=901") {
                return .json(["state": true, "cid": "901", "data": [
                    ["fid": "2", "n": "ep01.mkv", "s": 2000, "pc": "pc1", "isv": 1],
                ]])
            }
            if url.contains("cid=902") {
                return .json(["state": true, "cid": "902", "data": [
                    ["fid": "3", "n": "sp01.mp4", "s": 500, "pc": "pc2", "isv": 1],
                ]])
            }
            return .json(["state": false])
        }
        let task = Direct115Client.parseTask(rawTask("abc", status: 2, percent: 100))
        let videos = try await client().offlineVideos(for: task)
        XCTAssertEqual(Set(videos.map(\.file.pickCode)), ["pc0", "pc1", "pc2"])
        XCTAssertEqual(videos.first { $0.file.pickCode == "pc1" }?.folder, "Season1")
        XCTAssertEqual(videos.first { $0.file.pickCode == "pc2" }?.folder, "Specials")
    }

    func testSessionCacheIsolatesCookiesAndExpiresOriginalURLs() throws {
        let cache = Direct115SessionCache()
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        cache.storeUserID(101, for: "UID=101_a")
        cache.storeUserID(202, for: "UID=202_b")
        XCTAssertEqual(cache.userID(for: "UID=101_a"), 101)
        XCTAssertEqual(cache.userID(for: "UID=202_b"), 202)

        let url = try XCTUnwrap(URL(string: "https://cdn.example.com/file.mp4"))
        cache.storeOriginalURL(url, cookie: "UID=101_a", pickCode: "pc1", now: now)
        XCTAssertEqual(cache.originalURL(cookie: "UID=101_a", pickCode: "pc1", now: now.addingTimeInterval(Direct115SessionCache.defaultOriginalURLTTL - 10)), url)
        XCTAssertNil(cache.originalURL(cookie: "UID=202_b", pickCode: "pc1", now: now.addingTimeInterval(30)))
        XCTAssertNil(cache.originalURL(cookie: "UID=101_a", pickCode: "pc1", now: now.addingTimeInterval(Direct115SessionCache.defaultOriginalURLTTL + 1)))

        cache.storeOriginalURL(url, cookie: "UID=101_a", pickCode: "pc2", now: now)
        cache.invalidateOriginalURL(cookie: "UID=101_a", pickCode: "pc2")
        XCTAssertNil(cache.originalURL(cookie: "UID=101_a", pickCode: "pc2", now: now))
    }

    func testCookieHelpersMergeSetCookieAndAllow115CDNHosts() throws {
        XCTAssertTrue(Direct115Client.is115CookieHost("115.com"))
        XCTAssertTrue(Direct115Client.is115CookieHost("vip.115.com"))
        XCTAssertTrue(Direct115Client.is115CookieHost("cdnfhnfile.115cdn.net"))
        XCTAssertTrue(Direct115Client.is115CookieHost("node.115cdn.com"))
        XCTAssertTrue(Direct115Client.is115CookieHost("edge.115rc.com"))
        XCTAssertFalse(Direct115Client.is115CookieHost("evil115cdn.net"))
        XCTAssertFalse(Direct115Client.is115CookieHost("oss.example.com"))

        let url = try XCTUnwrap(URL(string: "https://proapi.115.com/app/chrome/downurl"))
        let response = try XCTUnwrap(HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: [
                "Set-Cookie": "acw_tc=fresh_token; Path=/; Expires=Wed, 21 Oct 2037 07:28:00 GMT; HttpOnly, CID=updated; Domain=.115.com; Secure"
            ]
        ))
        let merged = Direct115Client.mergeCookies(base: "UID=1_test; CID=old; Path=/", response: response)
        XCTAssertTrue(merged.contains("UID=1_test"))
        XCTAssertTrue(merged.contains("CID=updated"))
        XCTAssertFalse(merged.contains("CID=old"))
        XCTAssertTrue(merged.contains("acw_tc=fresh_token"))
        XCTAssertFalse(merged.lowercased().contains("path="))
        XCTAssertFalse(merged.lowercased().contains("httponly"))
    }

    func testSessionCacheDeduplicatesConcurrentOriginalStreamResolves() async throws {
        final class CallCounter: @unchecked Sendable {
            private let lock = NSLock()
            private var count = 0
            var value: Int { lock.lock(); defer { lock.unlock() }; return count }
            func increment() { lock.lock(); count += 1; lock.unlock() }
        }

        let cache = Direct115SessionCache()
        let fetchCalls = CallCounter()
        let expected = Direct115ResolvedStream(
            url: try XCTUnwrap(URL(string: "https://cdn.115cdn.net/video.mkv")),
            userAgent: Direct115Client.userAgent,
            cookie: "UID=1_test; acw_tc=abc"
        )

        async let first = cache.resolveOriginalStream(cookie: "UID=1_test", pickCode: "pc_dedup", useCache: true) {
            fetchCalls.increment()
            try await Task.sleep(nanoseconds: 60_000_000)
            return expected
        }
        async let second = cache.resolveOriginalStream(cookie: "UID=1_test", pickCode: "pc_dedup", useCache: true) {
            fetchCalls.increment()
            try await Task.sleep(nanoseconds: 60_000_000)
            return expected
        }

        let results = try await [first, second]
        XCTAssertEqual(results, [expected, expected])
        XCTAssertEqual(fetchCalls.value, 1)
    }

    func testMagnetCloudVideoCacheIsolatesAccountsAndExpires() {
        let suiteName = "hplayer.test.cloudCache.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let cache = MagnetCloudVideoCache(defaults: defaults, storageKey: "testCache")
        let file = P115File(id: "1", parentId: "0", name: "movie.mkv", isDir: false, kind: "video",
                            size: 1024, pickCode: "pc1", sha1: "", updatedAt: "", thumbUrl: "")
        let videos = [Direct115CloudVideo(file: file, folder: "")]
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        cache.save(infoHash: "ABCDEF", cookie: "UID=111_dev", name: "Movie", totalSize: 1024, videos: videos, now: now)
        XCTAssertEqual(cache.get(infoHash: "abcdef", cookie: "UID=111_dev", now: now.addingTimeInterval(60))?.videos, videos)
        XCTAssertEqual(cache.pickCodes(forInfoHash: "ABCDEF"), ["pc1"])
        XCTAssertEqual(cache.infoHashes(containingPickCode: "pc1"), ["abcdef"])
        XCTAssertNil(cache.get(infoHash: "abcdef", cookie: "UID=222_dev", now: now.addingTimeInterval(60)))
        XCTAssertNil(cache.get(infoHash: "abcdef", cookie: "UID=111_dev", now: now.addingTimeInterval(15 * 24 * 3600)))
    }

    // MARK: -1005 断连重试与兜底

    func testAddOfflineTaskRetriesConnectionLostWithCloseHeader() async throws {
        var attempts = 0
        RoutedURLProtocol.install { _ in
            attempts += 1
            if attempts == 1 {
                return .fail(URLError(.networkConnectionLost))
            }
            return .json(["state": true])
        }

        try await client().addOfflineTask("magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567", userID: 1)

        let requests = RoutedURLProtocol.requests()
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests.compactMap { $0.url?.host }, ["lixian.115.com", "lixian.115.com"])
        XCTAssertNil(requests[0].value(forHTTPHeaderField: "Connection"))
        XCTAssertEqual(requests[1].value(forHTTPHeaderField: "Connection"), "close")
        XCTAssertFalse(requests[0].assumesHTTP3Capable)
        XCTAssertFalse(requests[1].assumesHTTP3Capable)
    }

    func testAddOfflineTaskFallsBackAcrossAllThreeHostsOnConnectionLoss() async throws {
        RoutedURLProtocol.install { request in
            if request.url?.host == "115.com" {
                return .json(["state": true])
            }
            return .fail(URLError(.networkConnectionLost))
        }

        try await client().addOfflineTask("magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567", userID: 1)

        let requests = RoutedURLProtocol.requests()
        XCTAssertEqual(
            requests.compactMap { $0.url?.host },
            ["lixian.115.com", "lixian.115.com", "clouddownload.115.com", "clouddownload.115.com", "115.com"]
        )
        XCTAssertEqual(requests[2].value(forHTTPHeaderField: "Connection"), "close")
        XCTAssertEqual(requests[4].value(forHTTPHeaderField: "Connection"), "close")
    }

    func testOfflinePageRetriesAndFallsBackToMainHostOnConnectionLoss() async throws {
        RoutedURLProtocol.install { request in
            if request.url?.host == "115.com" {
                return .json(["state": true, "count": 1, "page_count": 1, "tasks": [self.rawTask("okhash", status: 2, percent: 100)]])
            }
            return .fail(URLError(.networkConnectionLost))
        }

        let page = try await client().offlinePage(1)
        XCTAssertEqual(page.tasks.map(\.infoHash), ["okhash"])
        let hosts = RoutedURLProtocol.requests().compactMap { $0.url?.host }
        XCTAssertEqual(hosts, ["lixian.115.com", "lixian.115.com", "clouddownload.115.com", "clouddownload.115.com", "115.com"])
    }

    func testCachedUserIDFallsBackToCookieUIDOnConnectionLossOnly() async throws {
        let testClient = Direct115Client(
            cookie: "UID=123456_A1_1700000000; CID=abc; Path=/",
            protocolClasses: [RoutedURLProtocol.self],
            retryDelaysNanoseconds: [0]
        )

        RoutedURLProtocol.install { _ in .fail(URLError(.networkConnectionLost)) }
        let fallbackID = try await testClient.cachedUserID()
        XCTAssertEqual(fallbackID, 123456)
        XCTAssertEqual(RoutedURLProtocol.requests().count, 2)

        RoutedURLProtocol.install { _ in .json(["state": false, "error": "请先登录"]) }
        do {
            _ = try await testClient.cachedUserID()
            XCTFail("认证失败不应回退到 Cookie UID")
        } catch {
            XCTAssertTrue(error is APIError)
        }
    }

    func testIsRetryableConnectionErrorMatchesNetworkAndPOSIXDrops() {
        XCTAssertTrue(Direct115Client.isRetryableConnectionError(URLError(.networkConnectionLost)))
        XCTAssertTrue(Direct115Client.isRetryableConnectionError(URLError(.timedOut)))
        XCTAssertTrue(Direct115Client.isRetryableConnectionError(NSError(domain: "kCFErrorDomainCFNetwork", code: -1005)))
        XCTAssertTrue(Direct115Client.isRetryableConnectionError(NSError(domain: NSPOSIXErrorDomain, code: Int(ECONNRESET))))
        let wrapped = NSError(
            domain: "CustomDomain",
            code: 1,
            userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(EPIPE))]
        )
        XCTAssertTrue(Direct115Client.isRetryableConnectionError(wrapped))
        XCTAssertFalse(Direct115Client.isRetryableConnectionError(CancellationError()))
        XCTAssertFalse(Direct115Client.isRetryableConnectionError(APIError.server("登录已失效")))
    }

    func testCloudOfflineURICompactsOversizedTrackerLists() throws {
        let short = try XCTUnwrap(MagnetLink.parse("magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567&dn=SSIS-001"))
        XCTAssertEqual(short.cloudOfflineURI, short.uri)

        let trackers = (0..<30).map { "tr=udp%3A%2F%2Ftracker\($0).example-tracker.org%3A6969%2Fannounce" }.joined(separator: "&")
        let long = try XCTUnwrap(MagnetLink.parse("magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567&dn=SSIS-001&\(trackers)"))
        XCTAssertGreaterThan(long.uri.utf8.count, 1024)
        XCTAssertLessThanOrEqual(long.cloudOfflineURI.utf8.count, 1024)
        XCTAssertTrue(long.cloudOfflineURI.contains("xt=urn:btih:0123456789abcdef0123456789abcdef01234567"))
        XCTAssertTrue(long.cloudOfflineURI.contains("dn=SSIS-001"))
    }
}

final class OfflineLinksTests: XCTestCase {
    func testClassifiesTheSupportedKinds() {
        let batch = OfflineLinkBatch.parse("""
        magnet:?xt=urn:btih:8E3F1C7A92B04D5E6F8091A2B3C4D5E6F7081920&dn=sample
        https://example.com/files/sample-movie.mp4
        HTTP://EXAMPLE.COM/a
        ed2k://|file|a.mkv|123|ABCDEF|/
        ftp://example.com/pub/a.iso
        """)
        XCTAssertEqual(batch.links.map(\.kind), [.magnet, .http, .http, .ed2k, .ftp])
        XCTAssertTrue(batch.rejected.isEmpty)
        XCTAssertEqual(batch.kindSummary, "磁力 1 · HTTP 2 · 电驴 1 · FTP 1")
    }

    func testIgnoresBlankLinesAndCountsDuplicates() {
        let batch = OfflineLinkBatch.parse("\n  https://example.com/a  \n\nhttps://example.com/a\r\nhttps://example.com/b\n")
        XCTAssertEqual(batch.links.map(\.text), ["https://example.com/a", "https://example.com/b"])
        XCTAssertEqual(batch.duplicates, 1)
    }

    func testRejectsGarbage() {
        let batch = OfflineLinkBatch.parse("hello\nmagnet:?dn=no-hash\nhttps://\nhttps:// spaced.com\nhttp:///path\nftp://")
        XCTAssertTrue(batch.links.isEmpty)
        XCTAssertEqual(batch.rejected.count, 6)
        XCTAssertTrue(batch.isEmpty)
    }

    func testBareHashBecomesAMagnetLink() {
        let hex = "8e3f1c7a92b04d5e6f8091a2b3c4d5e6f7081920"
        let base32 = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567"
        let batch = OfflineLinkBatch.parse("\(hex)\n\(base32)\n\(hex.dropLast())")
        XCTAssertEqual(batch.links.map(\.text), ["magnet:?xt=urn:btih:\(hex)", "magnet:?xt=urn:btih:\(base32)"])
        XCTAssertEqual(batch.rejected.count, 1)
    }

    func testNonASCIIHTTPLinksAreAccepted() {
        let batch = OfflineLinkBatch.parse("https://example.com/电影/示例.mp4")
        XCTAssertEqual(batch.links.count, 1)
    }
}
