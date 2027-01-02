import Foundation
import XCTest
@testable import HPlayer

final class GeneralMagnetSearchTests: XCTestCase {
    func testParsesBT4GRSSIncludingMalformedSiblingItemAndCategorySize() {
        let xml = """
        <rss version="2.0"><channel><title>BT4G - Search RSS for 周杰伦</title>
        <item>
          <title>2026周杰伦《魔杰座》专辑无损合集 &amp; 特典</title>
          <link>magnet:?xt=urn:btih:9342cb65efa36e0701012f1f9ca9e0fd42c119ea&amp;dn=Jay</link>
          <pubDate>Thu,10 Dec 2026 03:41:58 -0000</pubDate>
          <description>2026周杰伦《魔杰座》专辑无损合集<br>524.11MB<br>Audio<br>9342cb65efa36e0701012f1f9ca9e0fd42c119ea</description>
        </item>
        <item>
          <title>Bad <unescaped> & raw item without hash</title>
          <link>https://bt4gprx.com/invalid</link>
          <description>broken</description>
        </item>
        <item>
          <title>周杰伦 - 太阳之子 环球豪华日版 (2026) [WAV]</title>
          <link>magnet:?xt=urn:btih:a0f6b600f95e27bd44715a6c2d469399ec1ae855&amp;dn=Sun</link>
          <pubDate>Fri,27 Nov 2026 14:26:39 -0000</pubDate>
          <description>周杰伦 - 太阳之子<br>4.18GB<br>Audio<br>a0f6b600f95e27bd44715a6c2d469399ec1ae855</description>
        </item>
        </channel></rss>
        """

        let items = GeneralMagnetSearchService.parseBT4GRSS(xml)
        XCTAssertEqual(items.count, 2)

        XCTAssertEqual(items[0].infoHash, "9342cb65efa36e0701012f1f9ca9e0fd42c119ea")
        XCTAssertEqual(items[0].title, "2026周杰伦《魔杰座》专辑无损合集 & 特典")
        XCTAssertEqual(items[0].category, .audio)
        XCTAssertEqual(items[0].date, "2026-12-10")
        XCTAssertEqual(items[0].source, "BT4G")
        XCTAssertEqual(items[0].qualityBadges, ["无损"])
        XCTAssertNotNil(items[0].sizeBytes)
        XCTAssertGreaterThan(items[0].sizeBytes ?? 0, 500_000_000)

        XCTAssertEqual(items[1].infoHash, "a0f6b600f95e27bd44715a6c2d469399ec1ae855")
        XCTAssertEqual(items[1].category, .audio)
        XCTAssertEqual(items[1].qualityBadges, ["WAV"])
        XCTAssertEqual(items[1].date, "2026-11-27")
    }

    func testParsesBTDigHTMLResultsWithSizeAndHash() {
        let html = """
        <div class="one_result">
          <div class="torrent_name"><a href="https://btdig.com/5c38236c999360a45aed7fe98f4e770901d897cb/周杰伦"><b>周杰伦</b>Jay音乐320K合集</a></div>
          <span class="torrent_size">2.43\u{00A0}GB</span>
          <a href="magnet:?xt=urn:btih:5c38236c999360a45aed7fe98f4e770901d897cb&amp;dn=Jay">magnet</a>
        </div>
        """
        let items = GeneralMagnetSearchService.parseBTDigHTML(html)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].infoHash, "5c38236c999360a45aed7fe98f4e770901d897cb")
        XCTAssertEqual(items[0].title, "周杰伦Jay音乐320K合集")
        XCTAssertEqual(items[0].category, .audio)
        XCTAssertEqual(items[0].source, "BTDig")
        XCTAssertGreaterThan(items[0].sizeBytes ?? 0, 2_400_000_000)
    }

    func testParsesKnabenJSONAndTorrentsCSVJSON() throws {
        let knabenJSON = Data("""
        {
          "hits": [
            {
              "title": "魔天伦世界巡回演唱会 - 周杰伦 [FLAC 48kHz 24bit]",
              "hash": "92E0660D02DEA93E5D4686B59EB6893B99B3282A",
              "bytes": 1181116006,
              "seeders": 12,
              "peers": 3,
              "date": "2022-05-20T15:16:00+00:00",
              "category": "Audio / Lossless",
              "cachedOrigin": "Nyaa.si"
            }
          ]
        }
        """.utf8)
        let knabenItems = GeneralMagnetSearchService.parseKnabenJSON(knabenJSON)
        XCTAssertEqual(knabenItems.count, 1)
        XCTAssertEqual(knabenItems[0].infoHash, "92e0660d02dea93e5d4686b59eb6893b99b3282a")
        XCTAssertEqual(knabenItems[0].seeders, 12)
        XCTAssertEqual(knabenItems[0].category, .audio)
        XCTAssertEqual(knabenItems[0].qualityBadges, ["FLAC"])
        XCTAssertEqual(knabenItems[0].date, "2022-05-20")
        XCTAssertEqual(knabenItems[0].source, "Nyaa")

        let csvJSON = Data("""
        {
          "torrents": [
            {
              "infohash": "a144fa5d83b9308bdbfe1bab671cf8635085f519",
              "name": "周杰伦 - 太阳之子 (2026) [FLAC]",
              "size_bytes": 647430055,
              "created_unix": 1796105173,
              "seeders": 4,
              "leechers": 1
            }
          ]
        }
        """.utf8)
        let csvItems = GeneralMagnetSearchService.parseTorrentsCSVJSON(csvJSON)
        XCTAssertEqual(csvItems.count, 1)
        XCTAssertEqual(csvItems[0].infoHash, "a144fa5d83b9308bdbfe1bab671cf8635085f519")
        XCTAssertEqual(csvItems[0].seeders, 4)
        XCTAssertEqual(csvItems[0].category, .audio)
        XCTAssertEqual(csvItems[0].source, "TorrentsCSV")
    }

    func testParsesDMHYBase32HashIntoHexFor115OfflineCompatibility() {
        let dmhyXML = """
        <rss version="2.0"><channel>
        <item>
          <title><![CDATA[[字幕组] 鬼灭之刃 无限城篇 [2160p]]]></title>
          <category>動畫</category>
          <pubDate>Thu, 06 Aug 2026 03:29:02 +0800</pubDate>
          <enclosure url="magnet:?xt=urn:btih:4F7NZYMA4GN3YDT4NQU3N3I6RHIXP3LZ&amp;tr=http%3A%2F%2Ftracker.example.com%2Fannounce" length="1" type="application/x-bittorrent" />
        </item>
        </channel></rss>
        """
        let items = GeneralMagnetSearchService.parseDMHYRSS(dmhyXML)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].infoHash.count, 40, "Base32 btih 必须规范化为 40 位十六进制以便 115 离线识别")
        XCTAssertTrue(items[0].infoHash.allSatisfy(\.isHexDigit))
        XCTAssertTrue(items[0].cloudOfflineURI.hasPrefix("magnet:?xt=urn:btih:\(items[0].infoHash)"))
        XCTAssertEqual(items[0].category, .anime)
        XCTAssertEqual(items[0].qualityBadges, ["4K"])
    }

    func testDeduplicatesEnrichesAndRanksBySeederTiers() {
        let hashA = String(repeating: "a", count: 40)
        let hashB = String(repeating: "b", count: 40)
        let hashC = String(repeating: "c", count: 40)

        let bt4gHot = GeneralMagnetItem(
            infoHash: hashB,
            magnetURL: "magnet:?xt=urn:btih:\(hashB)",
            title: "周杰伦2000-2016专辑[flac]整轨.7z",
            sizeBytes: 5_000_000_000,
            seeders: nil,
            category: .audio,
            source: "BT4G",
            sourceRank: 0
        )
        let deadTorrent = GeneralMagnetItem(
            infoHash: hashC,
            magnetURL: "magnet:?xt=urn:btih:\(hashC)",
            title: "周杰伦 旧档 FLAC",
            sizeBytes: 1_000_000_000,
            seeders: 0,
            category: .audio,
            source: "Nyaa",
            sourceRank: 0
        )
        let liveTorrent = GeneralMagnetItem(
            infoHash: hashA,
            magnetURL: "magnet:?xt=urn:btih:\(hashA)",
            title: "周杰伦 - 太阳之子 (2026) [FLAC]",
            sizeBytes: 647_000_000,
            seeders: 6,
            category: .audio,
            source: "TorrentsCSV",
            sourceRank: 0
        )
        let duplicateOfB = GeneralMagnetItem(
            infoHash: hashB,
            magnetURL: "magnet:?xt=urn:btih:\(hashB)",
            title: "周杰伦2000-2016专辑[flac]",
            sizeBytes: nil,
            date: "2026-01-02",
            seeders: nil,
            category: .other,
            source: "Knaben",
            sourceRank: 3
        )

        let merged = GeneralMagnetSearchService.mergeAndSort(
            existing: [deadTorrent, bt4gHot],
            incoming: [liveTorrent, duplicateOfB],
            category: .audio,
            sort: .seeders
        )
        XCTAssertEqual(merged.map(\.infoHash), [hashA, hashB, hashC], "活跃做种 > BT4G 热度顺位 > 0 做种")
        XCTAssertEqual(merged[1].date, "2026-01-02", "跨源重复条目应补齐缺失日期")
        XCTAssertEqual(merged[1].sizeBytes, 5_000_000_000, "跨源重复条目应保留已有体积")

        let bySize = GeneralMagnetSearchService.sortItems(merged, by: .size)
        XCTAssertEqual(bySize.map(\.infoHash), [hashB, hashC, hashA])
    }

    func testConcurrentSearchToleratesSingleSourceRateLimitAndCachesResult() async throws {
        let bt4gHash = "9342cb65efa36e0701012f1f9ca9e0fd42c119ea"
        let csvHash = "a144fa5d83b9308bdbfe1bab671cf8635085f519"
        GeneralSearchMockProtocol.install { request in
            let host = request.url?.host ?? ""
            if host.contains("bt4gprx") {
                let xml = """
                <rss version="2.0"><channel><item>
                <title>2026周杰伦《魔杰座》专辑无损合集</title>
                <link>magnet:?xt=urn:btih:\(bt4gHash)</link>
                <pubDate>Thu,10 Dec 2026 03:41:58 -0000</pubDate>
                <description>2026周杰伦《魔杰座》专辑无损合集<br>524.11MB<br>Audio<br>\(bt4gHash)</description>
                </item></channel></rss>
                """
                return (200, Data(xml.utf8))
            }
            if host.contains("torrents-csv") {
                let json = """
                {"torrents":[{"infohash":"\(csvHash)","name":"周杰伦 - 太阳之子 (2026) [FLAC]","size_bytes":647430055,"created_unix":1796105173,"seeders":4,"leechers":1}]}
                """
                return (200, Data(json.utf8))
            }
            if host.contains("knaben") {
                return (429, Data())
            }
            return (200, Data("<rss version=\"2.0\"><channel></channel></rss>".utf8))
        }

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [GeneralSearchMockProtocol.self]
        let service = GeneralMagnetSearchService(session: URLSession(configuration: config), cacheLifetime: 180)

        let results = try await service.search(keyword: "周杰伦", category: .audio, sort: .seeders)
        XCTAssertEqual(results.count, 2)
        XCTAssertEqual(results.first?.infoHash, csvHash)
        XCTAssertEqual(results.last?.infoHash, bt4gHash)
        let firstCallRequests = GeneralSearchMockProtocol.requestCount()
        XCTAssertGreaterThanOrEqual(firstCallRequests, 3)

        // 相同参数再次搜索应命中内存缓存，不重复发网络请求
        let cached = try await service.search(keyword: "周杰伦", category: .audio, sort: .seeders)
        XCTAssertEqual(cached, results)
        XCTAssertEqual(GeneralSearchMockProtocol.requestCount(), firstCallRequests)
    }

    func testSearchHistoryPersistsDeduplicatesAndCapsAtTwelve() {
        let suiteName = "GeneralMagnetSearchHistoryTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        for i in 1...15 {
            GeneralMagnetSearchHistory.record("歌曲\(i)", in: defaults)
        }
        let afterCap = GeneralMagnetSearchHistory.load(from: defaults)
        XCTAssertEqual(afterCap.count, 12)
        XCTAssertEqual(afterCap.first, "歌曲15")

        GeneralMagnetSearchHistory.record("周杰伦", in: defaults)
        GeneralMagnetSearchHistory.record("陈奕迅", in: defaults)
        GeneralMagnetSearchHistory.record("周杰伦", in: defaults)
        let deduped = GeneralMagnetSearchHistory.load(from: defaults)
        XCTAssertEqual(deduped.prefix(2), ["周杰伦", "陈奕迅"])
        XCTAssertEqual(deduped.filter { $0 == "周杰伦" }.count, 1)

        GeneralMagnetSearchHistory.clear(in: defaults)
        XCTAssertTrue(GeneralMagnetSearchHistory.load(from: defaults).isEmpty)
    }
}

private final class GeneralSearchMockProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var handler: ((URLRequest) -> (Int, Data))?
    private static var count = 0

    static func install(_ handler: @escaping (URLRequest) -> (Int, Data)) {
        lock.lock()
        self.handler = handler
        self.count = 0
        lock.unlock()
    }

    static func requestCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        Self.count += 1
        let active = Self.handler
        Self.lock.unlock()

        let (status, body) = active?(request) ?? (500, Data())
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !body.isEmpty { client?.urlProtocol(self, didLoad: body) }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
