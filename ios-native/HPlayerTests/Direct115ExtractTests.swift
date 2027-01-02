import XCTest
@testable import HPlayer

final class Direct115ExtractTests: XCTestCase {
    private func client() -> Direct115Client {
        Direct115Client(cookie: "UID=1_test; CID=abc; path=/; domain=.115.com", protocolClasses: [RoutedURLProtocol.self])
    }

    private func formPairs(of request: URLRequest) -> [(String, String)] {
        let text = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
        return text.split(separator: "&").compactMap { pair in
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard let key = parts.first?.removingPercentEncoding else { return nil }
            let value = parts.count > 1 ? (parts[1].removingPercentEncoding ?? "") : ""
            return (key, value)
        }
    }

    private func makeFile(
        id: String = "1",
        name: String,
        isDir: Bool = false,
        kind: String = "",
        size: Int = 1024,
        pickCode: String = "pc123456"
    ) -> P115File {
        P115File(
            id: id,
            parentId: "0",
            name: name,
            isDir: isDir,
            kind: kind,
            size: size,
            pickCode: pickCode,
            sha1: "",
            updatedAt: "",
            thumbUrl: ""
        )
    }

    // MARK: - 压缩包文件识别与显示规则

    func testArchiveDetectionFormatBadgeAndBaseName() {
        let zip = makeFile(name: "演唱会合集.zip")
        XCTAssertTrue(zip.isArchive)
        XCTAssertFalse(zip.isVideo)
        XCTAssertFalse(zip.isAudio)
        XCTAssertFalse(zip.isLikelySplitArchive)
        XCTAssertEqual(zip.archiveFormatBadge, "ZIP")
        XCTAssertEqual(zip.archiveBaseName, "演唱会合集")

        let rar = makeFile(name: "电影原盘.RAR")
        XCTAssertTrue(rar.isArchive)
        XCTAssertEqual(rar.archiveFormatBadge, "RAR")
        XCTAssertEqual(rar.archiveBaseName, "电影原盘")

        let sevenZ = makeFile(name: "资料备份.7z")
        XCTAssertTrue(sevenZ.isArchive)
        XCTAssertEqual(sevenZ.archiveFormatBadge, "7Z")
        XCTAssertEqual(sevenZ.archiveBaseName, "资料备份")

        let tarGz = makeFile(name: "archive-backup.tar.gz")
        XCTAssertTrue(tarGz.isArchive)
        XCTAssertEqual(tarGz.archiveFormatBadge, "TAR.GZ")
        XCTAssertEqual(tarGz.archiveBaseName, "archive-backup")

        let iso = makeFile(name: "BDMV.iso")
        XCTAssertTrue(iso.isArchive)
        XCTAssertEqual(iso.archiveFormatBadge, "ISO")
        XCTAssertEqual(iso.archiveBaseName, "BDMV")

        let splitRar = makeFile(name: "Movie.part1.rar")
        XCTAssertTrue(splitRar.isArchive)
        XCTAssertTrue(splitRar.isLikelySplitArchive)
        XCTAssertEqual(splitRar.archiveFormatBadge, "RAR")
        XCTAssertEqual(splitRar.archiveBaseName, "Movie")

        let split7z = makeFile(name: "Pack.7z.001")
        XCTAssertTrue(split7z.isArchive)
        XCTAssertTrue(split7z.isLikelySplitArchive)
        XCTAssertEqual(split7z.archiveFormatBadge, "7Z")
        XCTAssertEqual(split7z.archiveBaseName, "Pack")

        let splitZ01 = makeFile(name: "Album.z01")
        XCTAssertTrue(splitZ01.isArchive)
        XCTAssertTrue(splitZ01.isLikelySplitArchive)
        XCTAssertEqual(splitZ01.archiveFormatBadge, "ZIP")

        let video = makeFile(name: "clip.mp4", kind: "video")
        XCTAssertFalse(video.isArchive)
        XCTAssertTrue(video.isVideo)

        let audio = makeFile(name: "song.flac", kind: "audio")
        XCTAssertFalse(audio.isArchive)
        XCTAssertTrue(audio.isAudio)

        let folder = makeFile(name: "photos.zip", isDir: true, kind: "folder")
        XCTAssertFalse(folder.isArchive)
        XCTAssertTrue(folder.isDir)
    }

    func testFilesPageRecognizesArchivesAlongsideVideosAndFolders() throws {
        let json: [String: Any] = [
            "state": true,
            "count": 4,
            "offset": 0,
            "data": [
                ["cid": "10", "n": "字幕包", "pid": "0"],
                ["fid": "11", "n": "Movie.mkv", "pid": "0", "s": 2_000_000, "pc": "pcv1", "isv": 1, "ico": "mkv"],
                ["fid": "12", "n": "Subtitles.7z", "pid": "0", "s": 500_000, "pc": "pca1", "ico": "7z"],
                ["fid": "13", "n": "Split.7z.001", "pid": "0", "s": 900_000, "pc": "pca2", "ico": "001"],
            ],
        ]
        let page = try Direct115Client.parseFilesPage(json, cid: "0", requestedOffset: 0, limit: 100)
        XCTAssertEqual(page.files.count, 4)
        XCTAssertTrue(page.files[0].isDir)
        XCTAssertTrue(page.files[1].isVideo)
        XCTAssertEqual(page.files[2].kind, "archive")
        XCTAssertTrue(page.files[2].isArchive)
        XCTAssertEqual(page.files[3].kind, "archive")
        XCTAssertTrue(page.files[3].isArchive)
        XCTAssertTrue(page.files[3].isLikelySplitArchive)
    }

    @MainActor
    func testCloudSearchStoreIncludesArchivesAndVideosOnly() async {
        let store = CloudSearchStore()
        let video = makeFile(id: "v1", name: "周杰伦演唱会.mp4", kind: "video")
        let archive = makeFile(id: "a1", name: "周杰伦无损合集.zip", kind: "archive")
        let folder = makeFile(id: "d1", name: "周杰伦", isDir: true, kind: "folder")
        let doc = makeFile(id: "t1", name: "歌单.txt", kind: "txt")

        await store.search("周杰伦") { _ in [folder, video, archive, doc] }
        XCTAssertEqual(store.results.map(\.id), ["v1", "a1"])
    }

    // MARK: - 表单编码与协议解析

    func testFormBodyPreservesRepeatedExtractArrayKeys() {
        let body = Direct115Client.formBody([
            ("pick_code", "abc123"),
            ("paths", "文件/子目录"),
            ("to_pid", "0"),
            ("extract_file[]", "01.mp4"),
            ("extract_file[]", "02.srt"),
            ("extract_dir[]", "Extras"),
        ])
        XCTAssertTrue(body.contains("extract_file%5B%5D=01.mp4"))
        XCTAssertTrue(body.contains("extract_file%5B%5D=02.srt"))
        XCTAssertTrue(body.contains("extract_dir%5B%5D=Extras"))
        XCTAssertTrue(body.contains("paths=%E6%96%87%E4%BB%B6%2F%E5%AD%90%E7%9B%AE%E5%BD%95"))
    }

    func testParsePushExtractStates() throws {
        let notStarted = try Direct115Client.parsePushExtractState([
            "state": true,
            "data": ["unzip_status": 0],
        ], submittedSecret: "")
        XCTAssertEqual(notStarted.status, .notStarted)

        let preparing = try Direct115Client.parsePushExtractState([
            "state": true,
            "data": ["extract_status": ["unzip_status": 1, "progress": 42]],
        ], submittedSecret: "")
        XCTAssertEqual(preparing.status, .preparing(percent: 42))

        let ready = try Direct115Client.parsePushExtractState([
            "state": true,
            "data": ["unzip_status": 4],
        ], submittedSecret: "")
        XCTAssertEqual(ready.status, .ready)

        let needPwd = try Direct115Client.parsePushExtractState([
            "state": true,
            "data": ["unzip_status": 6],
        ], submittedSecret: "")
        if case .passwordRequired = needPwd.status {} else {
            XCTFail("期望需要密码，实际：\(needPwd.status)")
        }

        let wrongPwd = try Direct115Client.parsePushExtractState([
            "state": false,
            "message": "解压密码错误",
        ], submittedSecret: "1234")
        XCTAssertEqual(wrongPwd.status, .passwordRequired("解压密码错误"))

        let failed = try Direct115Client.parsePushExtractState([
            "state": true,
            "data": ["unzip_status": 7, "error_msg": "压缩包已损坏"],
        ], submittedSecret: "")
        XCTAssertEqual(failed.status, .failed("压缩包已损坏"))

        XCTAssertThrowsError(try Direct115Client.parsePushExtractState([
            "state": false,
            "errno": 99,
        ], submittedSecret: "")) { error in
            XCTAssertEqual(error as? Direct115ExtractError, .notLoggedIn)
        }
    }

    func testParseArchivePageAndProgress() throws {
        let page = try Direct115Client.parseArchivePage([
            "state": true,
            "data": [
                "next_marker": "cursor_2",
                "list": [
                    ["file_name": "电影.mp4", "file_category": 1, "size": 1_500_000_000, "ico": "mp4", "time": 1_700_000_000],
                    ["file_name": "字幕", "file_category": 0, "size": 0, "ico": "folder", "time": 1_700_000_001],
                ],
            ],
        ], path: "Root")
        XCTAssertEqual(page.nextMarker, "cursor_2")
        XCTAssertEqual(page.entries.count, 2)
        XCTAssertFalse(page.entries[0].isDir)
        XCTAssertTrue(page.entries[0].isVideo)
        XCTAssertEqual(page.entries[0].size, 1_500_000_000)
        XCTAssertTrue(page.entries[1].isDir)
        XCTAssertEqual(page.entries[1].id, "Root/字幕/")

        let extractID = try Direct115Client.parseStartExtractID([
            "state": true,
            "data": ["extract_id": 987654],
        ])
        XCTAssertEqual(extractID, "987654")

        let halfway = try Direct115Client.parseExtractProgress([
            "state": true,
            "data": ["percent": 58],
        ], extractID: extractID)
        XCTAssertEqual(halfway.percent, 58)
        XCTAssertFalse(halfway.isDone)

        let done = try Direct115Client.parseExtractProgress([
            "state": true,
            "data": ["percent": 100],
        ], extractID: extractID)
        XCTAssertEqual(done.percent, 100)
        XCTAssertTrue(done.isDone)
    }

    // MARK: - 端到端 Mock 网络流程

    func testFullCloudExtractFlowEndToEnd() async throws {
        var progressCalls = 0
        RoutedURLProtocol.install { request in
            let path = request.url?.path ?? ""
            let method = request.httpMethod ?? "GET"
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let queryMap = Dictionary(uniqueKeysWithValues: query.map { ($0.name, $0.value ?? "") })

            switch (method, path) {
            case ("POST", "/files/push_extract"):
                return .json(["state": true, "data": ["unzip_status": 1, "progress": 30]])
            case ("GET", "/files/push_extract"):
                return .json(["state": true, "data": ["unzip_status": 4]])
            case ("GET", "/files/extract_info"):
                if queryMap["next_marker"] == "p2" {
                    return .json([
                        "state": true,
                        "data": [
                            "next_marker": "",
                            "list": [
                                ["file_name": "B.mp4", "file_category": 1, "size": 2048, "ico": "mp4"],
                            ],
                        ],
                    ])
                }
                return .json([
                    "state": true,
                    "data": [
                        "next_marker": "p2",
                        "list": [
                            ["file_name": "A.mp4", "file_category": 1, "size": 1024, "ico": "mp4"],
                            ["file_name": "Extras", "file_category": 0, "size": 0, "ico": "folder"],
                        ],
                    ],
                ])
            case ("POST", "/files/add_extract_file"):
                return .json(["state": true, "data": ["extract_id": "556677"]])
            case ("GET", "/files/add_extract_file"):
                progressCalls += 1
                return .json(["state": true, "data": ["percent": progressCalls == 1 ? 65 : 100]])
            default:
                return .json(["state": false, "error": "unexpected \(method) \(path)"], status: 404)
            }
        }

        let api = client()
        let pushed = try await api.pushExtract(pickCode: "ab12cd34", secret: "pass123")
        XCTAssertEqual(pushed.status, .preparing(percent: 30))

        let ready = try await api.extractPushProgress(pickCode: "ab12cd34")
        XCTAssertEqual(ready.status, .ready)

        let entries = try await api.extractListAll(pickCode: "ab12cd34")
        XCTAssertEqual(entries.map(\.name), ["Extras", "A.mp4", "B.mp4"])

        // 不传 files/dirs 时自动枚举全部文件与目录并提交
        let extractID = try await api.startExtractToFolder(pickCode: "ab12cd34", toParentID: "888")
        XCTAssertEqual(extractID, "556677")

        let firstProgress = try await api.extractTaskProgress(extractID: extractID)
        XCTAssertEqual(firstProgress.percent, 65)
        XCTAssertFalse(firstProgress.isDone)

        let finalProgress = try await api.extractTaskProgress(extractID: extractID)
        XCTAssertEqual(finalProgress.percent, 100)
        XCTAssertTrue(finalProgress.isDone)

        let requests = RoutedURLProtocol.requests()
        let pushReq = try XCTUnwrap(requests.first { $0.httpMethod == "POST" && $0.url?.path == "/files/push_extract" })
        XCTAssertEqual(RoutedURLProtocol.form(of: pushReq), ["pick_code": "ab12cd34", "secret": "pass123"])

        let addReq = try XCTUnwrap(requests.first { $0.httpMethod == "POST" && $0.url?.path == "/files/add_extract_file" })
        let pairs = formPairs(of: addReq)
        XCTAssertTrue(pairs.contains { $0.0 == "pick_code" && $0.1 == "ab12cd34" })
        XCTAssertTrue(pairs.contains { $0.0 == "paths" && $0.1 == "文件" })
        XCTAssertTrue(pairs.contains { $0.0 == "to_pid" && $0.1 == "888" })
        XCTAssertTrue(pairs.contains { $0.0 == "extract_dir[]" && $0.1 == "Extras" })
        XCTAssertTrue(pairs.contains { $0.0 == "extract_file[]" && $0.1 == "A.mp4" })
        XCTAssertTrue(pairs.contains { $0.0 == "extract_file[]" && $0.1 == "B.mp4" })
    }
}
